import Foundation
import Darwin
import Combine

// Finds the coding agents (Claude Code, OpenCode) running on this Mac, the
// versions installed on disk, the MCP servers and commands each session started,
// and processes that outlived the session that started them.
//
// Everything is read straight from the kernel (libproc / sysctl): no shell
// commands, no LLM, the same answer for the same process table.

// MARK: - Model

enum AgentTool: String {
    case claude, opencode

    var displayName: String { self == .claude ? "Claude Code" : "OpenCode" }
}

enum AgentRole {
    case session            // an interactive session in a terminal
    case background         // a Claude session moved to the background
    case service            // `opencode serve --service`
    case spare              // a Claude session started in advance, not yet used
    case daemon             // `claude daemon run`
    case helper             // opencode-pty and similar

    var label: String {
        switch self {
        case .session:    return "Session"
        case .background: return "Background session"
        case .service:    return "Background service"
        case .spare:      return "Pre-started spare"
        case .daemon:     return "Daemon"
        case .helper:     return "Helper"
        }
    }

    /// Sessions are what the user works in; the rest are listed as helpers.
    var isSession: Bool { self == .session || self == .background }
}

struct ChildProcess: Identifiable {
    let id: pid_t
    let name: String        // MCP server name, or the command a shell is running
    let command: String     // full command line
    let started: Date
    let memory: UInt64      // footprint of the child and everything under it
    var shared = false      // a standalone server (e.g. HTTP MCP) the agent connects to, not its child
}

struct AgentProcess: Identifiable {
    let id: pid_t
    let tool: AgentTool
    let role: AgentRole
    let version: String
    let executable: String
    let outdated: Bool      // running an older build than the one installed
    let launcher: String    // Orca, Terminal, iTerm, Visual Studio Code, Detached…
    let cwd: String
    let started: Date
    let ownMemory: UInt64
    let mcpServers: [ChildProcess]
    let languageServers: [ChildProcess]   // LSP plugins (sourcekit-lsp, typescript-language-server…)
    let commands: [ChildProcess]

    /// Shared servers are not the agent's own, so their memory is counted once in the snapshot.
    var totalMemory: UInt64 {
        ownMemory + (mcpServers + languageServers + commands).filter { !$0.shared }.reduce(0) { $0 + $1.memory }
    }

    var folderName: String {
        cwd.isEmpty ? "—" : (cwd as NSString).lastPathComponent
    }
}

struct InstalledBuild: Identifiable {
    var id: String { path }
    let tool: AgentTool
    let version: String
    let path: String
    let bytes: UInt64
    let isCurrent: Bool
    let runningCount: Int       // processes running this exact file
    let olderRunningCount: Int  // processes still running a build this file replaced

    var isDeletable: Bool { tool == .claude && !isCurrent && runningCount == 0 }
}

enum LeftoverKind {
    case claudeCommand      // a Claude Code shell command whose session has ended
    case orphanedMCP        // an MCP server launcher whose agent has ended

    var label: String {
        self == .claudeCommand ? "Command left by Claude Code" : "MCP server without an agent"
    }
}

struct LeftoverProcess: Identifiable {
    let id: pid_t
    let kind: LeftoverKind
    let title: String
    let cwd: String
    let started: Date
    let memory: UInt64
}

struct MCPSummary: Identifiable {
    var id: String { name }
    let name: String
    let count: Int          // processes running this server
    let clients: Int        // agents using it
    let shared: Bool        // one standalone server used by several agents
    let memory: UInt64
}

struct AgentSnapshot {
    let builds: [InstalledBuild]
    let agents: [AgentProcess]
    let leftovers: [LeftoverProcess]
    let scannedAt: Date

    var sessions: [AgentProcess] { agents.filter { $0.role.isSession } }
    var helpers: [AgentProcess] { agents.filter { !$0.role.isSession } }

    var mcpSummary: [MCPSummary] {
        var byName: [String: (pids: Set<pid_t>, clients: Int, shared: Bool, memory: UInt64)] = [:]
        for server in agents.flatMap(\.mcpServers) {
            var current = byName[server.name] ?? ([], 0, false, 0)
            current.clients += 1
            current.shared = current.shared || server.shared
            if current.pids.insert(server.id).inserted { current.memory += server.memory }
            byName[server.name] = current
        }
        return byName.map {
            MCPSummary(name: $0.key, count: $0.value.pids.count, clients: $0.value.clients,
                       shared: $0.value.shared, memory: $0.value.memory)
        }
        .sorted { $0.memory > $1.memory }
    }

    /// Standalone servers agents connect to, each once however many agents use it.
    var sharedServers: [ChildProcess] {
        var seen = Set<pid_t>()
        return agents.flatMap(\.mcpServers).filter { $0.shared && seen.insert($0.id).inserted }
    }

    var totalMemory: UInt64 {
        agents.reduce(0) { $0 + $1.totalMemory } + sharedServers.reduce(0) { $0 + $1.memory }
            + leftovers.reduce(0) { $0 + $1.memory }
    }

    var mcpCount: Int { Set(agents.flatMap(\.mcpServers).map(\.id)).count }
    var outdatedCount: Int { agents.filter(\.outdated).count }
    var deletableBuilds: [InstalledBuild] { builds.filter(\.isDeletable) }

    /// Something worth a look: old builds still running, unused versions on disk,
    /// or processes left behind.
    var needsAttention: Bool { outdatedCount > 0 || !deletableBuilds.isEmpty || !leftovers.isEmpty }
}

// MARK: - Kernel access

enum ProcessTable {
    struct Entry {
        let pid: pid_t
        let ppid: pid_t
        let uid: uid_t
        let started: Date
        let path: String
        var name: String { (path as NSString).lastPathComponent }
    }

    static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { raw in
            proc_listallpids(raw.baseAddress, Int32(raw.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count))).filter { $0 > 0 }
    }

    static func entry(_ pid: pid_t) -> Entry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            // Other users' processes (e.g. root's /usr/bin/login between a terminal app
            // and its shell) refuse proc_pidinfo; sysctl still reports their parent.
            var kinfo = kinfo_proc()
            var length = MemoryLayout<kinfo_proc>.stride
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&mib, 4, &kinfo, &length, nil, 0) == 0, length > 0 else { return nil }
            return Entry(pid: pid,
                         ppid: kinfo.kp_eproc.e_ppid,
                         uid: kinfo.kp_eproc.e_ucred.cr_uid,
                         started: Date(timeIntervalSince1970: TimeInterval(kinfo.kp_proc.p_starttime.tv_sec)),
                         path: path(pid) ?? "")
        }
        return Entry(pid: pid,
                     ppid: pid_t(info.pbi_ppid),
                     uid: info.pbi_uid,
                     started: Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)),
                     path: path(pid) ?? "")
    }

    static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// The process's launch arguments, argv[0] included.
    static func arguments(_ pid: pid_t) -> [String] {
        argumentsAndEnvironment(pid).args
    }

    /// One environment variable of the process (it follows argv in KERN_PROCARGS2).
    static func environment(_ pid: pid_t, _ name: String) -> String? {
        argumentsAndEnvironment(pid, includeEnvironment: true).env
            .first { $0.hasPrefix(name + "=") }
            .map { String($0.dropFirst(name.count + 1)) }
    }

    private static func argumentsAndEnvironment(_ pid: pid_t, includeEnvironment: Bool = false) -> (args: [String], env: [String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], []) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return ([], []) }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = MemoryLayout<Int32>.size
        while i < size && buffer[i] != 0 { i += 1 }   // executable path
        while i < size && buffer[i] == 0 { i += 1 }   // padding
        var args: [String] = []
        while args.count < Int(argc) && i < size {
            let start = i
            while i < size && buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        guard includeEnvironment else { return (args, []) }
        var env: [String] = []
        while i < size && buffer[i] != 0 {
            let start = i
            while i < size && buffer[i] != 0 { i += 1 }
            env.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        return (args, env)
    }

    static func cwd(_ pid: pid_t) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    /// Memory footprint, the figure Activity Monitor shows in its Memory column.
    static func footprint(_ pid: pid_t) -> UInt64 {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? usage.ri_phys_footprint : 0
    }

    struct TCPSockets {
        var listening: Set<Int> = []        // local ports listened on (loopback or any address)
        var loopbackPeers: Set<Int> = []    // remote ports of established connections to this Mac
    }

    /// The process's TCP sockets, read through PROC_PIDFDSOCKETINFO (what lsof uses).
    static func tcpSockets(_ pid: pid_t) -> TCPSockets {
        var result = TCPSockets()
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return result }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let filled = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return result }

        for fd in fds.prefix(Int(filled) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.stride)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            let ini = tcp.tcpsi_ini
            func port(_ raw: Int32) -> Int { Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: raw))) }
            switch tcp.tcpsi_state {
            case Int32(TSI_S_LISTEN):
                result.listening.insert(port(ini.insi_lport))
            case Int32(TSI_S_ESTABLISHED):
                if isLoopback(ini.insi_faddr, vflag: ini.insi_vflag) { result.loopbackPeers.insert(port(ini.insi_fport)) }
            default:
                break
            }
        }
        return result
    }

    private static func isLoopback<Address>(_ address: Address, vflag: UInt8) -> Bool {
        var a = address
        return withUnsafeBytes(of: &a) { raw -> Bool in
            // The union is either in4in6_addr (12 bytes of padding, then IPv4) or an in6_addr.
            if vflag & UInt8(INI_IPV4) != 0 { return raw[12] == 127 }
            return raw.prefix(15).allSatisfy { $0 == 0 } && raw[15] == 1             // ::1
                || (raw[10] == 0xff && raw[11] == 0xff && raw[12] == 127)            // ::ffff:127.x
        }
    }
}

// MARK: - Scanner

enum AgentScanner {
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static var claudeVersionsDir: String { home + "/.local/share/claude/versions" }
    private static var claudeLauncher: String { home + "/.local/bin/claude" }
    private static var openCodeCandidates: [String] {
        [home + "/.opencode/bin/opencode", "/opt/homebrew/bin/opencode",
         "/usr/local/bin/opencode", home + "/.bun/bin/opencode"]
    }
    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash"]
    private static let ignoredChildren: Set<String> = ["caffeinate"]

    /// Commands younger than this are usually the agent's own quick tool calls.
    private static let minimumCommandAge: TimeInterval = 10

    private static var versionCache: [String: String] = [:]
    private static let cacheLock = NSLock()

    static func scan() -> AgentSnapshot {
        let me = getuid()
        // Every process, for walking up to the app that launched an agent (the chain
        // passes through root-owned processes such as /usr/bin/login) …
        var allEntries: [pid_t: ProcessTable.Entry] = [:]
        // … and the user's own, which are the only ones we report on or stop.
        var entries: [pid_t: ProcessTable.Entry] = [:]
        var children: [pid_t: [pid_t]] = [:]
        for pid in ProcessTable.allPIDs() {
            guard let entry = ProcessTable.entry(pid) else { continue }
            allEntries[pid] = entry
            guard entry.uid == me else { continue }
            entries[pid] = entry
            children[entry.ppid, default: []].append(pid)
        }

        var argsCache: [pid_t: [String]] = [:]
        func args(_ pid: pid_t) -> [String] {
            if let cached = argsCache[pid] { return cached }
            let value = ProcessTable.arguments(pid)
            argsCache[pid] = value
            return value
        }

        let currentClaude = URL(fileURLWithPath: claudeLauncher).resolvingSymlinksInPath().path

        // Local servers agents reach over TCP (HTTP / SSE MCP servers such as dbhub run
        // on their own, started by launchd, so they are no agent's child).
        var tcp: [pid_t: ProcessTable.TCPSockets] = [:]
        var listenerOf: [Int: pid_t] = [:]
        for entry in entries.values {
            let sockets = ProcessTable.tcpSockets(entry.pid)
            guard !sockets.listening.isEmpty || !sockets.loopbackPeers.isEmpty else { continue }
            tcp[entry.pid] = sockets
            for port in sockets.listening { listenerOf[port] = entry.pid }
        }

        // 1. Agent processes
        func tool(of entry: ProcessTable.Entry) -> AgentTool? {
            if entry.path.hasPrefix(claudeVersionsDir + "/") || entry.name == "claude" { return .claude }
            if entry.name == "opencode" || entry.name == "opencode-pty" { return .opencode }
            return nil
        }
        let agentPIDs = Set(entries.values.filter { tool(of: $0) != nil }.map(\.pid))

        func subtree(_ pid: pid_t) -> [pid_t] {
            var result = [pid]
            for child in children[pid] ?? [] where !agentPIDs.contains(child) {
                result += subtree(child)
            }
            return result
        }
        func memory(_ pid: pid_t) -> UInt64 {
            subtree(pid).reduce(0) { $0 + ProcessTable.footprint($1) }
        }

        var agents: [AgentProcess] = []
        var hostOf: [pid_t: pid_t] = [:]   // bg-spare → its bg-pty-host

        for entry in entries.values {
            guard let tool = tool(of: entry) else { continue }
            let argv = args(entry.pid)
            let role: AgentRole
            switch tool {
            case .claude:
                if argv.contains("bg-pty-host") || argv.contains("--bg-pty-host") {
                    continue  // terminal host of a spare; folded into the spare below
                } else if argv.count > 1 && argv[1] == "daemon" {
                    role = .daemon
                } else if let i = argv.firstIndex(of: "--bg-spare"), i + 1 < argv.count {
                    // Once a spare is claimed its claim socket goes away and it is a real session.
                    role = FileManager.default.fileExists(atPath: argv[i + 1]) ? .spare : .background
                    hostOf[entry.pid] = entry.ppid
                } else {
                    role = .session
                }
            case .opencode:
                if entry.name == "opencode-pty" {
                    role = .helper
                } else if argv.count > 1 && argv[1] == "serve" {
                    role = .service
                } else {
                    role = .session
                }
            }

            var mcp: [ChildProcess] = []
            var languageServers: [ChildProcess] = []
            var commands: [ChildProcess] = []
            for child in children[entry.pid] ?? [] where !agentPIDs.contains(child) {
                guard let c = entries[child], !ignoredChildren.contains(c.name) else { continue }
                let cargs = args(child)
                let commandLine = cargs.joined(separator: " ")
                if shells.contains(c.name) {
                    guard Date().timeIntervalSince(c.started) >= minimumCommandAge else { continue }
                    commands.append(ChildProcess(id: child, name: shellCommand(cargs), command: commandLine,
                                                 started: c.started, memory: memory(child)))
                } else {
                    let server = ChildProcess(id: child, name: serverName(path: c.path, args: cargs),
                                              command: commandLine, started: c.started, memory: memory(child))
                    if isLanguageServer(server.name) { languageServers.append(server) } else { mcp.append(server) }
                }
            }

            // Standalone (HTTP / SSE) servers on this Mac: the ones in the agent's MCP
            // config, plus any it is connected to right now. Configured ones count even
            // between calls, when the agent has closed its idle connections. Apps (Orca,
            // editors' IDE integration) also listen on loopback for agents but aren't
            // MCP servers.
            let cwd = ProcessTable.cwd(entry.pid)
            let configured = localMCPServers(tool: tool, pid: entry.pid, cwd: cwd)
            let ports = Set(configured.keys).union(tcp[entry.pid]?.loopbackPeers ?? [])
            let ownChildren = Set(children[entry.pid] ?? [])
            var connected = Set<pid_t>()
            for port in ports.sorted() {
                guard let server = listenerOf[port], server != entry.pid, !agentPIDs.contains(server),
                      !ownChildren.contains(server), let s = entries[server], !s.path.contains(".app/"),
                      connected.insert(server).inserted else { continue }
                let sargs = args(server)
                var child = ChildProcess(id: server, name: configured[port] ?? serverName(path: s.path, args: sargs),
                                         command: sargs.joined(separator: " "), started: s.started,
                                         memory: memory(server))
                child.shared = true
                mcp.append(child)
            }

            var ownMemory = ProcessTable.footprint(entry.pid)
            if let host = hostOf[entry.pid] { ownMemory += ProcessTable.footprint(host) }

            agents.append(AgentProcess(
                id: entry.pid,
                tool: tool,
                role: role,
                version: version(tool: tool, entry: entry),
                executable: entry.path,
                outdated: isOutdated(tool: tool, entry: entry, currentClaude: currentClaude),
                launcher: hostOf[entry.pid] != nil ? "Claude daemon" : launcher(of: entry.pid, entries: allEntries),
                cwd: cwd,
                started: entry.started,
                ownMemory: ownMemory,
                mcpServers: mcp.sorted { $0.memory > $1.memory },
                languageServers: languageServers.sorted { $0.memory > $1.memory },
                commands: commands.sorted { $0.started < $1.started }))
        }

        // 2. Processes that outlived their agent (now owned by launchd)
        // A launcher an agent is still connected to is in use, not left behind.
        let inUse = Set(agents.flatMap(\.mcpServers).filter(\.shared).map(\.id))
        var leftovers: [LeftoverProcess] = []
        for entry in entries.values where entry.ppid == 1 && !agentPIDs.contains(entry.pid) && !inUse.contains(entry.pid) {
            let argv = args(entry.pid)
            let commandLine = argv.joined(separator: " ")
            let kind: LeftoverKind
            let title: String
            if shells.contains(entry.name) && commandLine.contains("shell-snapshots/snapshot-") {
                kind = .claudeCommand
                title = shellCommand(argv)
            } else if commandLine.hasPrefix("npm exec ") || ["npx", "uvx"].contains(entry.name) {
                kind = .orphanedMCP
                title = serverName(path: entry.path, args: argv)
            } else {
                continue
            }
            leftovers.append(LeftoverProcess(id: entry.pid, kind: kind, title: title,
                                             cwd: ProcessTable.cwd(entry.pid), started: entry.started,
                                             memory: memory(entry.pid)))
        }

        // 3. Builds on disk
        let builds = claudeBuilds(agents: agents, current: currentClaude) + openCodeBuilds(agents: agents)

        return AgentSnapshot(
            builds: builds,
            agents: agents.sorted { ($0.role.isSession ? 0 : 1, $0.started) < ($1.role.isSession ? 0 : 1, $1.started) },
            leftovers: leftovers.sorted { $0.started < $1.started },
            scannedAt: Date())
    }

    // MARK: Versions

    private static func version(tool: AgentTool, entry: ProcessTable.Entry) -> String {
        switch tool {
        case .claude:
            return claudeVersionName(forPath: entry.path) ?? "?"
        case .opencode:
            if entry.name == "opencode-pty" {
                // …/opencode-pty/0.6.0-<hash>/opencode-pty
                let folder = ((entry.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
                return folder.components(separatedBy: "-").first ?? "?"
            }
            return openCodeVersion(at: entry.path) ?? "?"
        }
    }

    private static func isOutdated(tool: AgentTool, entry: ProcessTable.Entry, currentClaude: String) -> Bool {
        switch tool {
        case .claude:
            return entry.path.hasPrefix(claudeVersionsDir + "/") && entry.path != currentClaude
        case .opencode:
            // OpenCode upgrades replace the file in place: a process started before the
            // file last changed is still running the build it replaced.
            guard let modified = modificationDate(entry.path) else { return false }
            return entry.started < modified.addingTimeInterval(-1)
        }
    }

    private static func claudeBuilds(agents: [AgentProcess], current: String) -> [InstalledBuild] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: claudeVersionsDir) else { return [] }
        return names.filter { name in
            // Only the version binaries are versions; `bundles/` holds the unfolded
            // app bundle of a running version (and .unlinked-* markers).
            guard !name.hasPrefix(".") else { return false }
            var isDirectory: ObjCBool = false
            let path = claudeVersionsDir + "/" + name
            return fm.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }.map { name in
            let path = claudeVersionsDir + "/" + name
            // Newer installs make the version an alias into `bundles/`; the running
            // process reports the resolved bundle binary as its path.
            let target = resolvedPath(path)
            return InstalledBuild(
                tool: .claude, version: name, path: path, bytes: fileSize(target),
                isCurrent: target == current,
                runningCount: agents.filter { $0.executable == path || $0.executable == target }.count,
                olderRunningCount: 0)
        }
        .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
    }

    /// The version number for a Claude process path, whether it points at the bare
    /// version binary or into the unfolded `bundles/<version>@<hash>/claude.app`.
    private static func claudeVersionName(forPath path: String) -> String? {
        guard path.hasPrefix(claudeVersionsDir + "/") else { return nil }
        let relative = path.dropFirst(claudeVersionsDir.count + 1)
        let parts = relative.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.first == "bundles", parts.count >= 2 {
            return parts[1].split(separator: "@", maxSplits: 1).first.map(String.init)
        }
        return parts.first.map(String.init)
    }

    private static func resolvedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// The `bundles/<version>@<hash>` directory backing a resolved Claude binary path.
    static func claudeBundleRoot(forResolvedPath path: String) -> String? {
        let bundlesDir = claudeVersionsDir + "/bundles/"
        guard path.hasPrefix(bundlesDir) else { return nil }
        let relative = path.dropFirst(bundlesDir.count)
        guard let folder = relative.split(separator: "/").first else { return nil }
        return bundlesDir + folder
    }

    private static func openCodeBuilds(agents: [AgentProcess]) -> [InstalledBuild] {
        let fm = FileManager.default
        let running = agents.filter { $0.tool == .opencode && $0.role != .helper }.map(\.executable)
        var seen = Set<String>()
        var builds: [InstalledBuild] = []
        for candidate in openCodeCandidates + running {
            guard fm.fileExists(atPath: candidate) else { continue }
            let path = URL(fileURLWithPath: candidate).resolvingSymlinksInPath().path
            guard seen.insert(path).inserted else { continue }
            let users = agents.filter { $0.executable == path || $0.executable == candidate }
            builds.append(InstalledBuild(
                tool: .opencode, version: openCodeVersion(at: path) ?? "?", path: path,
                bytes: fileSize(path), isCurrent: true,
                runningCount: users.filter { !$0.outdated }.count,
                olderRunningCount: users.filter(\.outdated).count))
        }
        return builds
    }

    /// `opencode --version`, cached until the file changes.
    private static func openCodeVersion(at path: String) -> String? {
        let key = path + "@" + String(modificationDate(path)?.timeIntervalSince1970 ?? 0)
        cacheLock.lock()
        if let cached = versionCache[key] { cacheLock.unlock(); return cached }
        cacheLock.unlock()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        guard (try? process.run()) != nil else { return nil }
        if done.wait(timeout: .now() + 5) == .timedOut {
            process.terminate()
            return nil
        }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard let token = output.split(whereSeparator: { $0.isWhitespace })
            .first(where: { $0.first?.isNumber == true || $0.hasPrefix("v") }) else { return nil }
        let version = token.hasPrefix("v") ? String(token.dropFirst()) : String(token)

        cacheLock.lock()
        versionCache[key] = version
        cacheLock.unlock()
        return version
    }

    private static func fileSize(_ path: String) -> UInt64 {
        // Version entries can be symlinks into `bundles/`; measure the target, not the link.
        ((try? FileManager.default.attributesOfItem(atPath: resolvedPath(path)))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    // MARK: MCP config

    private static var configCache: [String: (modified: Date, json: [String: Any])] = [:]

    private static func readJSON(_ path: String) -> [String: Any]? {
        guard let modified = modificationDate(path) else { return nil }
        cacheLock.lock()
        if let cached = configCache[path], cached.modified == modified { cacheLock.unlock(); return cached.json }
        cacheLock.unlock()
        guard let data = FileManager.default.contents(atPath: path),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        cacheLock.lock()
        configCache[path] = (modified, json)
        cacheLock.unlock()
        return json
    }

    /// Port on this Mac → server name, for the HTTP / SSE MCP servers in the agent's config.
    static func localMCPServers(tool: AgentTool, pid: pid_t, cwd: String) -> [Int: String] {
        var tables: [[String: Any]] = []
        switch tool {
        case .claude:
            // User scope and local (per-project) scope live in .claude.json, project scope in .mcp.json.
            let configDir = ProcessTable.environment(pid, "CLAUDE_CONFIG_DIR")
            let file = configDir.map { $0 + "/.claude.json" } ?? home + "/.claude.json"
            if let json = readJSON(file) {
                if let servers = json["mcpServers"] as? [String: Any] { tables.append(servers) }
                if !cwd.isEmpty, let projects = json["projects"] as? [String: Any],
                   let project = projects[cwd] as? [String: Any],
                   let servers = project["mcpServers"] as? [String: Any] { tables.append(servers) }
            }
            if !cwd.isEmpty, let servers = readJSON(cwd + "/.mcp.json")?["mcpServers"] as? [String: Any] {
                tables.append(servers)
            }
        case .opencode:
            let configDir = ProcessTable.environment(pid, "XDG_CONFIG_HOME") ?? home + "/.config"
            var files = [configDir + "/opencode/opencode.json", configDir + "/opencode/opencode.jsonc"]
            if !cwd.isEmpty { files += [cwd + "/opencode.json", cwd + "/opencode.jsonc"] }
            for file in files {
                guard let mcp = readJSON(file)?["mcp"] as? [String: Any] else { continue }
                tables.append(mcp)
                if let nested = mcp["servers"] as? [String: Any] { tables.append(nested) }
            }
        }

        var result: [Int: String] = [:]
        for table in tables {
            for (name, value) in table {
                guard let server = value as? [String: Any], let raw = server["url"] as? String,
                      let url = URL(string: raw), let host = url.host?.lowercased(),
                      ["127.0.0.1", "localhost", "::1", "[::1]", "0.0.0.0"].contains(host) else { continue }
                let port = url.port ?? (url.scheme == "https" ? 443 : 80)
                result[port] = name
            }
        }
        return result
    }

    // MARK: Naming

    /// Which app the agent was started from, found by walking up its parents.
    private static func launcher(of pid: pid_t, entries: [pid_t: ProcessTable.Entry]) -> String {
        guard let first = entries[pid] else { return "Unknown" }
        if first.ppid == 1 { return "Detached" }
        var current = first.ppid
        var hops = 0
        while current > 1, let entry = entries[current], hops < 40 {
            let path = entry.path
            if path.contains("/orca/daemon-host/") || path.contains("/Orca.app/") { return "Orca" }
            if entry.name == "tmux" { return "tmux" }
            if entry.name == "sshd" { return "SSH" }
            if let range = path.range(of: ".app/") {
                let app = (String(path[..<range.lowerBound]) as NSString).lastPathComponent
                return app == "iTerm" ? "iTerm2" : app
            }
            current = entry.ppid
            hops += 1
        }
        return "Shell"
    }

    /// The command a shell child is running. Claude Code wraps tool commands as
    /// `zsh -c "source <snapshot> … && eval '<command>' < /dev/null && pwd -P >| …"`.
    private static func shellCommand(_ argv: [String]) -> String {
        let line = argv.dropFirst().joined(separator: " ")
        if let start = line.range(of: "eval '") {
            let rest = line[start.upperBound...]
            if let end = rest.range(of: "' < /dev/null") ?? rest.range(of: "'", options: .backwards) {
                return String(rest[..<end.lowerBound])
            }
        }
        if let i = argv.firstIndex(of: "-c"), i + 1 < argv.count { return argv[i + 1] }
        return line.isEmpty ? (argv.first ?? "?") : line
    }

    static func isLanguageServer(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.contains("lsp") || n.contains("language-server") || n.contains("langserver")
            || ["gopls", "rust-analyzer", "clangd", "pyright", "jdtls", "kotlin-ls"].contains(where: n.contains)
    }

    /// A readable name for an MCP server from its command line.
    static func serverName(path: String, args argv: [String]) -> String {
        let line = argv.joined(separator: " ")
        func package(_ raw: Substring) -> String {
            var name = String(raw)
            // drop a version suffix: pkg@1.2.3 or @scope/pkg@1.2.3
            if let at = name.lastIndex(of: "@"), at != name.startIndex { name = String(name[..<at]) }
            return name
        }
        if let r = line.range(of: "npm exec ") {
            if let token = line[r.upperBound...].split(separator: " ").first(where: { !$0.hasPrefix("-") }) {
                return package(token)
            }
        }
        let tokens = argv.dropFirst()
        if ["npx", "uvx", "bunx", "pipx"].contains((path as NSString).lastPathComponent) || ["npx", "uvx", "bunx"].contains((argv.first.map { ($0 as NSString).lastPathComponent }) ?? "") {
            if let token = tokens.first(where: { !$0.hasPrefix("-") }) { return package(Substring(token)) }
        }
        if let i = argv.firstIndex(of: "-m"), i + 1 < argv.count { return argv[i + 1] }
        if let r = line.range(of: "node_modules/", options: .backwards) {
            let rest = line[r.upperBound...]
            let parts = rest.split(separator: "/")
            if parts.first == ".bin", parts.count > 1 { return String(parts[1].split(separator: " ")[0]) }
            if parts.first?.hasPrefix("@") == true, parts.count > 1 { return parts[0] + "/" + parts[1] }
            if let first = parts.first { return String(first) }
        }
        if argv.first == "docker" || (path as NSString).lastPathComponent == "docker",
           let image = tokens.last { return image }
        if let script = tokens.first(where: { $0.hasPrefix("/") && !$0.hasPrefix("-") }) {
            return (script as NSString).lastPathComponent
        }
        return (path as NSString).lastPathComponent
    }
}

// MARK: - Monitor

final class AgentMonitor: ObservableObject {
    @Published private(set) var snapshot: AgentSnapshot?
    @Published private(set) var isScanning = false
    @Published var lastError: String?

    var onChange: (() -> Void)?
    private let queue = DispatchQueue(label: "AgentMonitor.scan", qos: .utility)

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        queue.async { [weak self] in
            let result = AgentScanner.scan()
            DispatchQueue.main.async {
                self?.snapshot = result
                self?.isScanning = false
                self?.onChange?()
            }
        }
    }

    /// Stops a process and everything it started (SIGTERM, children first).
    func stop(_ pid: pid_t) {
        guard pid > 1, pid != getpid() else { return }
        queue.async { [weak self] in
            var children: [pid_t: [pid_t]] = [:]
            for p in ProcessTable.allPIDs() {
                if let e = ProcessTable.entry(p), e.uid == getuid() { children[e.ppid, default: []].append(p) }
            }
            func descendants(_ p: pid_t) -> [pid_t] {
                (children[p] ?? []).flatMap { descendants($0) + [$0] }
            }
            for target in descendants(pid) + [pid] { kill(target, SIGTERM) }
            Thread.sleep(forTimeInterval: 1.0)
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    /// Deletes Claude Code versions that are neither current nor running.
    /// Rescans first so a session started since the last scan keeps its file.
    func deleteUnusedClaudeVersions() {
        queue.async { [weak self] in
            let fresh = AgentScanner.scan()
            var failures: [String] = []
            let fm = FileManager.default
            for build in fresh.deletableBuilds
            where build.path.hasPrefix(AgentScanner.claudeVersionsDir + "/") {
                let target = URL(fileURLWithPath: build.path).resolvingSymlinksInPath().path
                var bundleRoot = AgentScanner.claudeBundleRoot(forResolvedPath: target)
                do {
                    try fm.removeItem(atPath: build.path)
                } catch {
                    failures.append(build.version)
                    continue
                }
                if let root = bundleRoot {
                    // Keep the bundle if another version entry still points into it.
                    let stillReferenced = ((try? fm.contentsOfDirectory(atPath: AgentScanner.claudeVersionsDir)) ?? [])
                        .filter { !$0.hasPrefix(".") && $0 != build.version }
                        .contains { name in
                            URL(fileURLWithPath: AgentScanner.claudeVersionsDir + "/" + name)
                                .resolvingSymlinksInPath().path.hasPrefix(root + "/")
                        }
                    if stillReferenced { bundleRoot = nil }
                    if let root = bundleRoot { try? fm.removeItem(atPath: root) }
                }
            }
            DispatchQueue.main.async {
                self?.lastError = failures.isEmpty ? nil : "Couldn't delete \(failures.joined(separator: ", "))"
                self?.refresh()
            }
        }
    }
}
