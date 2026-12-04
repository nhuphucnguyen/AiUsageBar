import SwiftUI
import AppKit

// The "Agents" tab: installed Claude Code / OpenCode builds, running sessions with
// their version and MCP servers, helpers, and processes left behind.

func formatBytes(_ bytes: UInt64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .memory
    formatter.allowedUnits = bytes >= 1 << 30 ? [.useGB] : [.useMB]
    return formatter.string(fromByteCount: Int64(bytes))
}

func formatAge(since date: Date) -> String {
    let minutes = max(0, Int(Date().timeIntervalSince(date)) / 60)
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours)h \(minutes % 60)m" }
    return "\(hours / 24)d \(hours % 24)h"
}

private let warnColor = Color(hex: "D89A3C")

struct AgentsView: View {
    @ObservedObject var monitor: AgentMonitor
    let theme: AiTheme

    @State private var confirmStop: pid_t?
    @State private var confirmDelete = false
    @State private var expanded: Set<pid_t> = []

    private let autoRefresh = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let snapshot = monitor.snapshot {
                summary(snapshot)
                buildsSection(snapshot)
                sessionsSection(snapshot)
                mcpSection(snapshot)
                helpersSection(snapshot)
                leftoversSection(snapshot)
                footer(snapshot)
            } else {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Text("Scanning processes…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.textDim)
                    Spacer()
                }
                .padding(.vertical, 40)
            }
        }
        .onAppear { monitor.refresh() }
        .onReceive(autoRefresh) { _ in monitor.refresh() }
    }

    // MARK: Summary

    private func summary(_ s: AgentSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                stat("\(s.sessions.count)", "sessions")
                stat("\(s.mcpCount)", "MCP servers")
                stat(formatBytes(s.totalMemory), "memory")
            }
            if s.needsAttention {
                VStack(alignment: .leading, spacing: 3) {
                    if s.outdatedCount > 0 {
                        attention("\(s.outdatedCount) running an older version than installed")
                    }
                    if !s.deletableBuilds.isEmpty {
                        attention("\(s.deletableBuilds.count) unused Claude Code version\(s.deletableBuilds.count == 1 ? "" : "s") on disk")
                    }
                    if !s.leftovers.isEmpty {
                        attention("\(s.leftovers.count) process\(s.leftovers.count == 1 ? "" : "es") left running after the agent ended")
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.bottom, 12)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundColor(theme.text)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold))
                .tracking(0.7)
                .foregroundColor(theme.textFaint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.chip))
    }

    private func attention(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
                .foregroundColor(warnColor)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.textDim)
        }
    }

    // MARK: Builds

    private func buildsSection(_ s: AgentSnapshot) -> some View {
        section("Installed versions") {
            ForEach([AgentTool.claude, .opencode], id: \.self) { tool in
                let builds = s.builds.filter { $0.tool == tool }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(tool.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(theme.text)
                        Text(builds.isEmpty ? "not found" : "\(builds.count) on disk · \(formatBytes(builds.reduce(0) { $0 + $1.bytes }))")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(theme.textFaint)
                    }
                    ForEach(builds) { build in buildRow(build) }
                }
                .padding(.vertical, 4)
            }
            if !s.deletableBuilds.isEmpty { deleteBuildsControl(s.deletableBuilds) }
        }
    }

    private func buildRow(_ b: InstalledBuild) -> some View {
        HStack(spacing: 6) {
            Text(b.version)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundColor(theme.text)
            if b.tool == .claude {
                if b.isCurrent { tag("current", color: Color(hex: "4FA67E")) }
                else if b.runningCount == 0 { tag("unused", color: theme.textFaint) }
            } else {
                Text((b.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10))
                    .foregroundColor(theme.textFaint)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(buildUsage(b))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(b.olderRunningCount > 0 ? warnColor : theme.textDim)
            Text(formatBytes(b.bytes))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(theme.textFaint)
                .frame(width: 56, alignment: .trailing)
        }
        .padding(.leading, 8)
        .help(b.path)
    }

    private func buildUsage(_ b: InstalledBuild) -> String {
        var parts: [String] = []
        if b.runningCount > 0 { parts.append("\(b.runningCount) running") }
        if b.olderRunningCount > 0 { parts.append("\(b.olderRunningCount) on an older build") }
        return parts.joined(separator: " · ")
    }

    private func deleteBuildsControl(_ builds: [InstalledBuild]) -> some View {
        let total = formatBytes(builds.reduce(0) { $0 + $1.bytes })
        return HStack(spacing: 8) {
            if confirmDelete {
                Text("Delete \(builds.map(\.version).joined(separator: ", "))?")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.textDim)
                    .lineLimit(2)
                Spacer()
                Button("Cancel") { confirmDelete = false }
                    .buttonStyle(ChipButtonStyle(theme: theme))
                Button("Delete") {
                    confirmDelete = false
                    monitor.deleteUnusedClaudeVersions()
                }
                .buttonStyle(ChipButtonStyle(theme: theme))
                .foregroundColor(Color(hex: "DB5A48"))
            } else {
                Button(action: { confirmDelete = true }) {
                    HStack(spacing: 6) {
                        Image(systemName: "trash").font(.system(size: 11, weight: .semibold))
                        Text("Delete \(builds.count) unused Claude version\(builds.count == 1 ? "" : "s") · \(total)")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .buttonStyle(ChipButtonStyle(theme: theme))
                Spacer()
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .padding(.top, 6)
    }

    // MARK: Sessions

    private func sessionsSection(_ s: AgentSnapshot) -> some View {
        section("Sessions") {
            if s.sessions.isEmpty {
                emptyLine("No Claude Code or OpenCode sessions running")
            }
            ForEach(s.sessions) { agent in agentRow(agent) }
        }
    }

    private func agentRow(_ a: AgentProcess) -> some View {
        let isExpanded = expanded.contains(a.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Group {
                    if a.tool == .claude { ClaudeAvatarView() } else { OpenCodeAvatarView() }
                }
                .scaleEffect(0.8)
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(a.role.isSession ? a.folderName : a.role.label)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if a.outdated { tag("older version", color: warnColor) }
                        if a.role == .background { tag("background", color: theme.textDim) }
                    }
                    Text(subtitle(a))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(theme.textFaint)
                        .lineLimit(1)
                    if !a.mcpServers.isEmpty || !a.languageServers.isEmpty || !a.commands.isEmpty {
                        Button(action: { toggle(a.id) }) {
                            HStack(spacing: 4) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                Text(childSummary(a))
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundColor(theme.textDim)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(formatBytes(a.totalMemory))
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(theme.text)
                    stopControl(pid: a.id, what: a.role.isSession ? "session" : a.role.label.lowercased())
                }
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(a.mcpServers) { child in
                        childLine(icon: "server.rack", name: child.name,
                                  detail: child.shared ? "shared · up \(formatAge(since: child.started))" : formatAge(since: child.started),
                                  memory: child.memory, help: child.command)
                    }
                    ForEach(a.languageServers) { child in
                        childLine(icon: "chevron.left.forwardslash.chevron.right", name: child.name,
                                  detail: "language server", memory: child.memory, help: child.command)
                    }
                    ForEach(a.commands) { child in
                        childLine(icon: "terminal", name: child.name, detail: "running \(formatAge(since: child.started))",
                                  memory: child.memory, help: child.command)
                    }
                }
                .padding(.leading, 34)
            }
        }
        .padding(.vertical, 8)
        .help(a.cwd)
    }

    private func subtitle(_ a: AgentProcess) -> String {
        var parts = ["\(a.tool.displayName) \(a.version)"]
        if a.role.isSession { parts.append(a.launcher) }
        parts.append("up \(formatAge(since: a.started))")
        parts.append("PID \(a.id)")
        return parts.joined(separator: " · ")
    }

    private func childSummary(_ a: AgentProcess) -> String {
        var parts: [String] = []
        if !a.mcpServers.isEmpty {
            let memory = formatBytes(a.mcpServers.filter { !$0.shared }.reduce(0) { $0 + $1.memory })
            parts.append("\(a.mcpServers.count) MCP server\(a.mcpServers.count == 1 ? "" : "s") · \(memory)")
        }
        if !a.languageServers.isEmpty {
            parts.append("\(a.languageServers.count) language server\(a.languageServers.count == 1 ? "" : "s")")
        }
        if !a.commands.isEmpty {
            parts.append("\(a.commands.count) running command\(a.commands.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    private func childLine(icon: String, name: String, detail: String, memory: UInt64, help: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 9))
                .foregroundColor(theme.textFaint)
                .frame(width: 12)
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.textDim)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(detail)
                .font(.system(size: 10))
                .foregroundColor(theme.textFaint)
            Spacer()
            Text(formatBytes(memory))
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundColor(theme.textFaint)
        }
        .help(help)
    }

    // MARK: MCP summary

    @ViewBuilder
    private func mcpSection(_ s: AgentSnapshot) -> some View {
        let servers = s.mcpSummary
        if !servers.isEmpty {
            section("MCP servers") {
                ForEach(servers) { server in
                    HStack(spacing: 6) {
                        Text(server.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(theme.text)
                            .lineLimit(1)
                        Text(server.shared ? "shared by \(server.clients)" : "×\(server.count)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(!server.shared && server.count > 2 ? warnColor : theme.textDim)
                        Spacer()
                        Text(formatBytes(server.memory))
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundColor(theme.textDim)
                    }
                    .padding(.vertical, 2)
                }
                Text("Each session starts its own copy of every local (stdio) MCP server it has configured; HTTP servers are shared.")
                    .font(.system(size: 10))
                    .foregroundColor(theme.textFaint)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: Helpers

    @ViewBuilder
    private func helpersSection(_ s: AgentSnapshot) -> some View {
        if !s.helpers.isEmpty {
            section("Services & helpers") {
                ForEach(s.helpers) { agent in agentRow(agent) }
            }
        }
    }

    // MARK: Leftovers

    @ViewBuilder
    private func leftoversSection(_ s: AgentSnapshot) -> some View {
        if !s.leftovers.isEmpty {
            section("Left running") {
                ForEach(s.leftovers) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.kind == .claudeCommand ? "terminal" : "server.rack")
                            .font(.system(size: 12))
                            .foregroundColor(warnColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundColor(theme.text)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Text("\(item.kind.label) · \((item.cwd as NSString).lastPathComponent) · up \(formatAge(since: item.started)) · PID \(item.id)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(theme.textFaint)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(formatBytes(item.memory))
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundColor(theme.text)
                            stopControl(pid: item.id, what: "process")
                        }
                    }
                    .padding(.vertical, 8)
                    .help(item.cwd)
                }
            }
        }
    }

    // MARK: Footer

    private func footer(_ s: AgentSnapshot) -> some View {
        VStack(spacing: 8) {
            Rectangle().fill(theme.divider).frame(height: 1)
            if let error = monitor.lastError {
                Text(error)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(hex: "DB5A48"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("Scanned \(s.scannedAt.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.textFaint)
                Spacer()
                Button(action: { monitor.refresh() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(monitor.isScanning ? 180 : 0))
                        .animation(.easeInOut(duration: 0.4), value: monitor.isScanning)
                }
                .buttonStyle(IconChipButtonStyle(theme: theme))
            }
        }
        .padding(.top, 8)
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(theme.divider).frame(height: 1)
            Text(title.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.85)
                .foregroundColor(theme.textFaint)
                .padding(.top, 10)
                .padding(.bottom, 4)
            content()
        }
        .padding(.bottom, 8)
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.14)))
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundColor(theme.textFaint)
            .padding(.vertical, 8)
    }

    @ViewBuilder
    private func stopControl(pid: pid_t, what: String) -> some View {
        if confirmStop == pid {
            HStack(spacing: 4) {
                Button("Cancel") { confirmStop = nil }
                    .buttonStyle(.plain)
                    .foregroundColor(theme.textDim)
                Button("Stop") {
                    confirmStop = nil
                    monitor.stop(pid)
                }
                .buttonStyle(.plain)
                .foregroundColor(Color(hex: "DB5A48"))
            }
            .font(.system(size: 10.5, weight: .semibold))
        } else {
            Button(action: { confirmStop = pid }) {
                Image(systemName: "stop.circle")
                    .font(.system(size: 12))
                    .foregroundColor(theme.textFaint)
            }
            .buttonStyle(.plain)
            .help("Stop this \(what) and everything it started")
        }
    }

    private func toggle(_ pid: pid_t) {
        if expanded.contains(pid) { expanded.remove(pid) } else { expanded.insert(pid) }
    }
}
