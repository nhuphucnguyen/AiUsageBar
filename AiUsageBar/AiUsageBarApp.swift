import SwiftUI
import AppKit

// MARK: - Entry point

@main
struct AiUsageBarApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

// MARK: - App delegate

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var usageManager: UsageManager!
    let agentMonitor = AgentMonitor()
    var eventMonitor: Any?
    private let popoverScreenMargin: CGFloat = 12
    private var currentPopoverMaxHeight: CGFloat?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            updateStatusIcon(remainingPercentage: 0)
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
        }

        usageManager = UsageManager(delegate: self)
        agentMonitor.onChange = { [weak self] in
            guard let self, self.popover?.isShown == true else { return }
            self.syncPopoverWidth()
        }

        popover = NSPopover()
        popover.behavior = .transient

        usageManager.fetchAll()

        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
            self.usageManager.fetchAll()
        }
    }

    func makePopoverController(maxHeight: CGFloat? = nil) -> NSHostingController<UsagePopoverView> {
        NSHostingController(rootView: UsagePopoverView(manager: usageManager, agents: agentMonitor, maxHeight: maxHeight))
    }

    @objc func handleClick() {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(NSMenuItem(title: "Quit AI Usage Bar", action: #selector(quitApp), keyEquivalent: "q"))
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopover()
        }
    }

    @objc func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    func togglePopover() {
        popover.isShown ? closePopover() : openPopover()
    }

    func openPopover() {
        guard let button = statusItem.button else { return }
        let maxH = maximumPopoverHeight(relativeTo: button)
        currentPopoverMaxHeight = maxH
        popover.contentViewController = makePopoverController(maxHeight: maxH)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.async { [weak self] in
            self?.syncPopoverWidth()
        }
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePopover()
        }
    }

    func closePopover() {
        popover.performClose(nil)
        currentPopoverMaxHeight = nil
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func maximumPopoverHeight(relativeTo button: NSStatusBarButton) -> CGFloat {
        let screen = button.window?.screen
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let screen else { return 680 }
        let visible = screen.visibleFrame
        guard let window = button.window else {
            return max(320, visible.height - popoverScreenMargin)
        }
        let btnInScreen = window.convertToScreen(button.convert(button.bounds, to: nil))
        let available = btnInScreen.minY - visible.minY
        return max(320, min(visible.height, available) - popoverScreenMargin)
    }

    func syncPopoverWidth() {
        guard let controller = popover.contentViewController else { return }
        let windowHeight = controller.view.window?.contentLayoutRect.height ?? popover.contentSize.height
        let heightLimit = currentPopoverMaxHeight ?? max(320, windowHeight)
        let height = min(heightLimit, max(320, windowHeight))
        let size = NSSize(width: popoverWidth, height: height)
        controller.preferredContentSize = size
        popover.contentSize = size
        controller.view.window?.setContentSize(size)
    }

    func updateStatusIcon(remainingPercentage: Int) {
        guard let button = statusItem.button else { return }
        button.image = makeRingImage(remainingPercentage: remainingPercentage)
        button.title = " \(remainingPercentage)%"
    }

    private func makeRingImage(remainingPercentage: Int) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        return NSImage(size: size, flipped: false) { bounds in
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius: CGFloat = 6.0
            let lineWidth: CGFloat = 2.2
            let remainingPct = min(max(Double(remainingPercentage), 0), 100)
            let usedPct = 100 - remainingPct

            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = lineWidth
            NSColor.labelColor.withAlphaComponent(0.25).setStroke()
            track.stroke()

            if remainingPct > 0 {
                let endAngle = 90.0 - (remainingPct / 100.0) * 360.0
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius,
                              startAngle: 90, endAngle: CGFloat(endAngle), clockwise: true)
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .round
                let color: NSColor = usedPct >= 90 ? .systemRed : (usedPct >= 70 ? .systemOrange : .systemGreen)
                color.setStroke()
                arc.stroke()
            }
            return true
        }
    }
}

// MARK: - Provider

enum Provider: String, Codable {
    case claude   = "claude"
    case openai   = "openai"
    case glm      = "glm"
    case opencode = "opencode"

    var displayName: String {
        switch self {
        case .claude:   return "Claude"
        case .openai:   return "ChatGPT"
        case .glm:      return "GLM"
        case .opencode: return "OpenCode"
        }
    }

    var credentialLabel: String {
        switch self {
        case .claude: return "Session Cookie"
        case .openai, .glm: return "Bearer Token"
        case .opencode: return "OpenCode Login"
        }
    }

    /// Claude authenticates with a raw Cookie header; the others take a bearer token.
    var usesBearerToken: Bool { self != .claude }
}

// MARK: - Data models

private struct StoredAccount: Codable {
    let id: UUID
    let credential: String
    let email: String?
    let provider: Provider
    let includeInStatusBar: Bool
    /// OpenCode only: rotating OAuth state.
    let refreshToken: String?
    let tokenExpiresAt: Date?
    let orgID: String?

    init(id: UUID, credential: String, email: String?, provider: Provider, includeInStatusBar: Bool,
         refreshToken: String? = nil, tokenExpiresAt: Date? = nil, orgID: String? = nil) {
        self.id = id; self.credential = credential; self.email = email; self.provider = provider
        self.includeInStatusBar = includeInStatusBar
        self.refreshToken = refreshToken; self.tokenExpiresAt = tokenExpiresAt; self.orgID = orgID
    }

    enum CodingKeys: String, CodingKey {
        case id, credential, email, provider, includeInStatusBar
        case refreshToken, tokenExpiresAt, orgID
        case cookieLegacy = "cookie"
    }

    // Backward-compat: old records used "cookie" key and had no "provider"
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        if let v = try? c.decode(String.self, forKey: .credential) {
            credential = v
        } else {
            credential = try c.decode(String.self, forKey: .cookieLegacy)
        }
        email    = try? c.decode(String.self, forKey: .email)
        provider = (try? c.decode(Provider.self, forKey: .provider)) ?? .claude
        includeInStatusBar = (try? c.decode(Bool.self, forKey: .includeInStatusBar)) ?? true
        refreshToken   = try? c.decodeIfPresent(String.self, forKey: .refreshToken)
        tokenExpiresAt = try? c.decodeIfPresent(Date.self,   forKey: .tokenExpiresAt)
        orgID          = try? c.decodeIfPresent(String.self, forKey: .orgID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,         forKey: .id)
        try c.encode(credential, forKey: .credential)
        try c.encodeIfPresent(email, forKey: .email)
        try c.encode(provider,   forKey: .provider)
        try c.encode(includeInStatusBar, forKey: .includeInStatusBar)
        try c.encodeIfPresent(refreshToken,   forKey: .refreshToken)
        try c.encodeIfPresent(tokenExpiresAt, forKey: .tokenExpiresAt)
        try c.encodeIfPresent(orgID,          forKey: .orgID)
    }
}

class AccountUsage: ObservableObject, Identifiable {
    let id: UUID
    let provider: Provider
    @Published var credential: String
    @Published var email: String?
    @Published var plan: String?
    @Published var sessionPct: Int = 0
    @Published var weeklyPct: Int = 0
    @Published var monthPct: Int = 0
    @Published var sessionResetsAt: Date?
    @Published var weeklyResetsAt: Date?
    @Published var monthResetsAt: Date?
    @Published var usageResetsAvailable: Int?
    /// GLM only: separate monthly allowance for the search / web-reader / zread tools.
    @Published var toolCallsUsed: Int?
    @Published var toolCallsTotal: Int?
    @Published var toolCallsResetsAt: Date?
    @Published var isLoading = false
    @Published var error: String?
    @Published var hasFetched = false
    /// When false the account is still fetched and listed in the popover,
    /// but its usage is ignored by the status bar ring/percentage.
    @Published var includeInStatusBar: Bool
    /// OpenCode only: OAuth refresh state, persisted so the 30-day token can rotate.
    var refreshToken: String?
    var tokenExpiresAt: Date?
    var orgID: String?

    var onUpdated: (() -> Void)?

    init(id: UUID = UUID(), provider: Provider, credential: String, email: String? = nil,
         refreshToken: String? = nil, tokenExpiresAt: Date? = nil, orgID: String? = nil,
         includeInStatusBar: Bool = true) {
        self.id = id
        self.provider = provider
        self.credential = credential
        self.email = email
        self.refreshToken = refreshToken
        self.tokenExpiresAt = tokenExpiresAt
        self.orgID = orgID
        self.includeInStatusBar = includeInStatusBar
    }

    var displayName: String { email ?? "\(provider.displayName) account" }

    var primaryUsagePct: Int {
        switch provider {
        case .openai: return weeklyPct
        case .claude, .glm, .opencode: return sessionPct
        }
    }

    func fetch() {
        guard !credential.isEmpty else {
            DispatchQueue.main.async { self.error = "\(self.provider.credentialLabel) not set" }
            return
        }
        DispatchQueue.main.async { self.isLoading = true; self.error = nil }
        switch provider {
        case .claude:   fetchClaude()
        case .openai:   fetchOpenAI()
        case .glm:      fetchGLM()
        case .opencode: fetchOpenCode()
        }
    }

    // MARK: Claude fetch

    private func fetchClaude() {
        fetchBootstrap { orgId, email in
            if let email { DispatchQueue.main.async { self.email = email } }
            guard let org = orgId ?? self.orgFromCookie() else {
                DispatchQueue.main.async {
                    self.error = "Could not resolve org"
                    self.isLoading = false
                    self.onUpdated?()
                }
                return
            }
            self.fetchClaudeUsage(org: org)
        }
    }

    private func orgFromCookie() -> String? {
        credential.components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("lastActiveOrg=") }?
            .replacingOccurrences(of: "lastActiveOrg=", with: "")
    }

    private func fetchBootstrap(completion: @escaping (String?, String?) -> Void) {
        guard let url = URL(string: "https://claude.ai/api/bootstrap") else { return completion(nil, nil) }
        var req = URLRequest(url: url)
        req.setValue(credential, forHTTPHeaderField: "Cookie")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let acct = json["account"] as? [String: Any] else { return completion(nil, nil) }
            completion(acct["lastActiveOrgId"] as? String, acct["email_address"] as? String)
        }.resume()
    }

    private func fetchClaudeUsage(org: String) {
        guard let url = URL(string: "https://claude.ai/api/organizations/\(org)/usage") else { return }
        var req = URLRequest(url: url)
        req.setValue(credential, forHTTPHeaderField: "Cookie")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
        req.setValue("https://claude.ai", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if error != nil { self.error = "Network error"; self.onUpdated?(); return }
                guard let http = response as? HTTPURLResponse else {
                    self.error = "Invalid response"; self.onUpdated?(); return
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    self.error = "Cookie expired — update it"
                } else if http.statusCode == 200, let data {
                    self.parseClaude(data)
                } else {
                    self.error = "HTTP \(http.statusCode)"
                }
                self.onUpdated?()
            }
        }.resume()
    }

    /// Parses an ISO-8601 timestamp with or without fractional seconds.
    static func parseISO8601(_ string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    private func parseClaude(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            error = "Invalid JSON"; return
        }

        if let fiveHour = json["five_hour"] as? [String: Any] {
            sessionPct = Int((fiveHour["utilization"] as? Double) ?? 0)
            sessionResetsAt = (fiveHour["resets_at"] as? String).flatMap { Self.parseISO8601($0) }
        }
        if let sevenDay = json["seven_day"] as? [String: Any] {
            weeklyPct = Int((sevenDay["utilization"] as? Double) ?? 0)
            weeklyResetsAt = (sevenDay["resets_at"] as? String).flatMap { Self.parseISO8601($0) }
        }
        hasFetched = true
        error = nil
    }

    // MARK: OpenAI fetch

    private func fetchOpenAI() {
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else { return }
        var req = URLRequest(url: url)
        req.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if error != nil { self.error = "Network error"; self.onUpdated?(); return }
                guard let http = response as? HTTPURLResponse else {
                    self.error = "Invalid response"; self.onUpdated?(); return
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    self.error = "Token expired — update it"
                } else if http.statusCode == 200, let data {
                    self.parseOpenAI(data)
                } else {
                    self.error = "HTTP \(http.statusCode)"
                }
                self.onUpdated?()
            }
        }.resume()
    }

    private func parseOpenAI(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            error = "Invalid JSON"; return
        }
        if let emailVal = json["email"] as? String { email = emailVal }
        if let planVal  = json["plan_type"] as? String { plan = planVal }

        if let rateLimit = json["rate_limit"] as? [String: Any] {
            if let primary = rateLimit["primary_window"] as? [String: Any] {
                weeklyPct = (primary["used_percent"] as? NSNumber)?.intValue ?? 0
                if let ts = primary["reset_at"] as? NSNumber {
                    weeklyResetsAt = Date(timeIntervalSince1970: ts.doubleValue)
                }
            }
        }
        if let resetCredits = json["rate_limit_reset_credits"] as? [String: Any] {
            usageResetsAvailable = (resetCredits["available_count"] as? NSNumber)?.intValue
        } else {
            usageResetsAvailable = nil
        }
        sessionPct = 0
        sessionResetsAt = nil
        hasFetched = true
        error = nil
    }

    // MARK: GLM (z.ai) fetch

    private func fetchGLM() {
        // Derived purely from the credential, so recompute on every fetch in case it was swapped.
        if let label = glmAccountLabel() {
            DispatchQueue.main.async { self.email = label }
        }
        guard let url = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit") else { return }
        var req = URLRequest(url: url)
        req.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("https://z.ai", forHTTPHeaderField: "Origin")
        req.setValue("https://z.ai/", forHTTPHeaderField: "Referer")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if error != nil { self.error = "Network error"; self.onUpdated?(); return }
                guard let http = response as? HTTPURLResponse else {
                    self.error = "Invalid response"; self.onUpdated?(); return
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    self.error = "Token expired — update it"
                } else if http.statusCode == 200, let data {
                    self.parseGLM(data)
                } else {
                    self.error = "HTTP \(http.statusCode)"
                }
                self.onUpdated?()
            }
        }.resume()
    }

    private func parseGLM(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            error = "Invalid JSON"; return
        }
        // z.ai answers HTTP 200 even when auth fails — the real status is in the envelope.
        let code = (json["code"] as? NSNumber)?.intValue ?? 0
        guard code == 200 else {
            error = (code == 401 || code == 1001)
                ? "Token expired — update it"
                : (json["msg"] as? String ?? "Error \(code)")
            return
        }
        guard let payload = json["data"] as? [String: Any] else { error = "Invalid response"; return }
        if let level = payload["level"] as? String { plan = level }

        let limits = (payload["limits"] as? [[String: Any]]) ?? []
        // Shortest token window is the rolling session cap, longest is the weekly one.
        let tokenWindows = limits
            .filter { ($0["type"] as? String) == "TOKENS_LIMIT" }
            .sorted { glmWindowSeconds($0) < glmWindowSeconds($1) }

        sessionPct = 0; sessionResetsAt = nil
        weeklyPct = 0;  weeklyResetsAt = nil
        if let session = tokenWindows.first {
            sessionPct = (session["percentage"] as? NSNumber)?.intValue ?? 0
            sessionResetsAt = glmResetDate(session)
        }
        if tokenWindows.count > 1, let weekly = tokenWindows.last {
            weeklyPct = (weekly["percentage"] as? NSNumber)?.intValue ?? 0
            weeklyResetsAt = glmResetDate(weekly)
        }

        if let tools = limits.first(where: { ($0["type"] as? String) == "TIME_LIMIT" }) {
            toolCallsTotal = (tools["usage"] as? NSNumber)?.intValue
            toolCallsUsed = (tools["currentValue"] as? NSNumber)?.intValue
            toolCallsResetsAt = glmResetDate(tools)
        } else {
            toolCallsTotal = nil; toolCallsUsed = nil; toolCallsResetsAt = nil
        }

        usageResetsAvailable = nil
        hasFetched = true
        error = nil
    }

    /// `limits[].unit` enumerates second, minute, hour, day, month, week (1...6).
    private static let glmUnitSeconds: [Int: Double] = [
        1: 1, 2: 60, 3: 3600, 4: 86_400, 5: 2_592_000, 6: 604_800
    ]

    private func glmWindowSeconds(_ limit: [String: Any]) -> Double {
        let number = (limit["number"] as? NSNumber)?.doubleValue ?? 1
        if let unit = (limit["unit"] as? NSNumber)?.intValue,
           let seconds = Self.glmUnitSeconds[unit] {
            return seconds * number
        }
        // Unknown unit: approximate the window by how far out the next reset is.
        return glmResetDate(limit)?.timeIntervalSinceNow ?? .greatestFiniteMagnitude
    }

    private func glmResetDate(_ limit: [String: Any]) -> Date? {
        guard let millis = (limit["nextResetTime"] as? NSNumber)?.doubleValue else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    /// The z.ai response carries no email, so fall back to the JWT's user id to keep
    /// multiple GLM accounts distinguishable in the popover.
    private func glmAccountLabel() -> String? {
        let parts = credential.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: ".")
        guard parts.count > 1,
              let payload = Self.base64URLDecoded(parts[1]),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let userId = (json["user_id"] as? NSNumber)?.intValue else { return nil }
        return "z.ai #\(userId)"
    }

    private static func base64URLDecoded(_ value: String) -> Data? {
        var s = value.replacingOccurrences(of: "-", with: "+")
                     .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s.append("=") }
        return Data(base64Encoded: s)
    }

    // MARK: OpenCode (console) fetch

    private func fetchOpenCode() {
        // Access tokens last 30 days; refresh a day early so rotation happens
        // while the app is running instead of after the token has gone stale.
        if let expires = tokenExpiresAt, expires.timeIntervalSinceNow < 86_400,
           let refresh = refreshToken, !refresh.isEmpty {
            OpenCodeLogin.refresh(refresh) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if case .success(let tokens) = result {
                        self.credential = tokens.access
                        self.refreshToken = tokens.refresh
                        self.tokenExpiresAt = tokens.expiresAt
                        if let org = tokens.orgID { self.orgID = org }
                        // Persist rotated tokens before the status request.
                        self.onUpdated?()
                    }
                    self.fetchOpenCodeStatus()
                }
            }
            return
        }
        fetchOpenCodeStatus()
    }

    private func fetchOpenCodeStatus() {
        guard let url = URL(string: "https://opencode.ai/console/api/go/status") else { return }
        var req = URLRequest(url: url)
        req.setValue(authorizationHeaderValue, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let orgID, !orgID.isEmpty {
            req.setValue(orgID, forHTTPHeaderField: "x-org-id")
        }

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                if error != nil { self.error = "Network error"; self.onUpdated?(); return }
                guard let http = response as? HTTPURLResponse else {
                    self.error = "Invalid response"; self.onUpdated?(); return
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    self.error = "Session expired — sign in again"
                } else if http.statusCode == 404 {
                    self.error = "No Go subscription"
                } else if http.statusCode == 200, let data {
                    self.parseOpenCode(data)
                } else {
                    self.error = "HTTP \(http.statusCode)"
                }
                self.onUpdated?()
            }
        }.resume()
    }

    private func parseOpenCode(_ data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            error = "Invalid JSON"; return
        }
        if let product = json["product"] as? String {
            plan = Self.opencodePlanName(product)
        }
        guard let access = json["access"] as? [String: Any],
              let meters = access["meters"] as? [String: Any] else {
            error = "No active subscription"; return
        }

        // The console reports usage in micro-cents (1e8 == $1): a rolling
        // 5-hour window, a UTC calendar week and the paid period.
        func meter(_ key: String) -> (pct: Int, resetsAt: Date?) {
            guard let m = meters[key] as? [String: Any] else { return (0, nil) }
            let used = Self.int64(m["usedMicroCents"])
            let limit = Self.int64(m["limitMicroCents"])
            let pct = limit > 0 ? Int((Double(used) / Double(limit) * 100).rounded()) : 0
            return (min(max(pct, 0), 100),
                    (m["resetsAt"] as? String).flatMap { Self.parseISO8601($0) })
        }

        let session = meter("fiveHour")
        sessionPct = session.pct
        sessionResetsAt = session.resetsAt

        let weekly = meter("week")
        weeklyPct = weekly.pct
        weeklyResetsAt = weekly.resetsAt

        let monthly = meter("month")
        monthPct = monthly.pct
        monthResetsAt = monthly.resetsAt

        usageResetsAvailable = nil
        toolCallsUsed = nil
        toolCallsTotal = nil
        toolCallsResetsAt = nil
        hasFetched = true
        error = nil
    }

    private static func int64(_ value: Any?) -> Int64 {
        if let string = value as? String { return Int64(string) ?? 0 }
        if let number = value as? NSNumber { return number.int64Value }
        return 0
    }

    private static func opencodePlanName(_ product: String) -> String {
        switch product {
        case "go":       return "Go"
        case "go-plus":  return "Go Plus"
        case "go-teams": return "Go Teams"
        default:         return product.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    private var authorizationHeaderValue: String {
        let trimmed = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("bearer ") {
            return trimmed
        }
        return "Bearer \(trimmed)"
    }
}

class UsageManager: ObservableObject {
    @Published var accounts: [AccountUsage] = []
    @Published var lastUpdated: Date = Date()

    /// Device login lives on the manager so it survives the popover closing
    /// while the user approves the code in a browser.
    let openCodeLogin = OpenCodeLogin()
    private var openCodeLoginTarget: UUID?

    private weak var delegate: AppDelegate?

    init(delegate: AppDelegate) {
        self.delegate = delegate
        load()
    }

    var statusRemainingPct: Int {
        let tracked = accounts.filter { $0.includeInStatusBar }
        guard !tracked.isEmpty else { return 0 }
        let activeAccounts = tracked.filter { $0.primaryUsagePct < 100 }
        let usedPct = (activeAccounts.isEmpty ? tracked : activeAccounts)
            .map { $0.primaryUsagePct }
            .max() ?? 0
        return max(0, 100 - usedPct)
    }

    func addAccount(provider: Provider, credential: String) {
        let a = makeAccount(id: UUID(), provider: provider,
                            credential: normalizedCredential(credential, for: provider),
                            email: nil)
        accounts.append(a)
        save()
        a.fetch()
    }

    func addOpenCodeAccount(tokens: OpenCodeTokens) {
        let a = makeAccount(id: UUID(), provider: .opencode,
                            credential: normalizedCredential(tokens.access, for: .opencode),
                            email: tokens.email,
                            refreshToken: tokens.refresh,
                            tokenExpiresAt: tokens.expiresAt,
                            orgID: tokens.orgID)
        accounts.append(a)
        save()
        a.fetch()
    }

    func updateOpenCodeTokens(id: UUID, tokens: OpenCodeTokens) {
        guard let a = accounts.first(where: { $0.id == id }) else { return }
        a.credential = normalizedCredential(tokens.access, for: .opencode)
        a.refreshToken = tokens.refresh
        a.tokenExpiresAt = tokens.expiresAt
        a.orgID = tokens.orgID
        if let email = tokens.email { a.email = email }
        a.error = nil
        save()
        a.fetch()
    }

    /// Starts (or restarts) the device-authorization flow. Pass the account id
    /// when re-authenticating an existing row, or nil when adding a new one.
    func startOpenCodeLogin(replacing id: UUID?) {
        openCodeLoginTarget = id
        openCodeLogin.start { [weak self] result in
            guard let self, case .success(let tokens) = result else { return }
            if let id = self.openCodeLoginTarget {
                self.updateOpenCodeTokens(id: id, tokens: tokens)
            } else {
                self.addOpenCodeAccount(tokens: tokens)
            }
            self.openCodeLoginTarget = nil
        }
    }

    func updateCredential(id: UUID, credential: String) {
        guard let a = accounts.first(where: { $0.id == id }) else { return }
        a.credential = normalizedCredential(credential, for: a.provider)
        a.error = nil
        save()
        a.fetch()
    }

    func setIncludeInStatusBar(id: UUID, include: Bool) {
        guard let a = accounts.first(where: { $0.id == id }), a.includeInStatusBar != include else { return }
        a.includeInStatusBar = include
        save()
        updateBar()
    }

    func removeAccount(id: UUID) {
        accounts.removeAll { $0.id == id }
        save()
        updateBar()
    }

    func fetchAll() {
        if accounts.isEmpty { updateBar(); return }
        accounts.forEach { $0.fetch() }
    }

    private func makeAccount(id: UUID, provider: Provider, credential: String, email: String?,
                             refreshToken: String? = nil, tokenExpiresAt: Date? = nil,
                             orgID: String? = nil, includeInStatusBar: Bool = true) -> AccountUsage {
        let a = AccountUsage(id: id, provider: provider,
                             credential: normalizedCredential(credential, for: provider),
                             email: email,
                             refreshToken: refreshToken,
                             tokenExpiresAt: tokenExpiresAt,
                             orgID: orgID,
                             includeInStatusBar: includeInStatusBar)
        a.onUpdated = { [weak self] in
            guard let self else { return }
            self.lastUpdated = Date()
            self.save()
            self.updateBar()
            if self.delegate?.popover.isShown == true {
                self.delegate?.syncPopoverWidth()
            }
        }
        return a
    }

    private func normalizedCredential(_ credential: String, for provider: Provider) -> String {
        let trimmed = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.usesBearerToken, trimmed.lowercased().hasPrefix("bearer ") else {
            return trimmed
        }
        return String(trimmed.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateBar() {
        delegate?.updateStatusIcon(remainingPercentage: statusRemainingPct)
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: "ai_usage_bar_accounts"),
              let stored = try? JSONDecoder().decode([StoredAccount].self, from: data) else { return }
        accounts = stored.map {
            makeAccount(id: $0.id, provider: $0.provider, credential: $0.credential, email: $0.email,
                        refreshToken: $0.refreshToken, tokenExpiresAt: $0.tokenExpiresAt, orgID: $0.orgID,
                        includeInStatusBar: $0.includeInStatusBar)
        }
    }

    private func save() {
        let stored = accounts.map {
            StoredAccount(id: $0.id, credential: $0.credential, email: $0.email, provider: $0.provider,
                          includeInStatusBar: $0.includeInStatusBar,
                          refreshToken: $0.refreshToken, tokenExpiresAt: $0.tokenExpiresAt, orgID: $0.orgID)
        }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: "ai_usage_bar_accounts")
        }
    }
}
