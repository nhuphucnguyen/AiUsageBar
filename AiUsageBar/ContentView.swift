import SwiftUI
import AppKit

// MARK: - Color extension

extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        self.init(
            red:   Double((int >> 16) & 0xFF) / 255,
            green: Double((int >> 8)  & 0xFF) / 255,
            blue:  Double(int         & 0xFF) / 255
        )
    }
}

// MARK: - Theme

struct AiTheme {
    let dark: Bool
    var popBg:      Color { dark ? Color(hex: "1C1C1F") : Color(hex: "FAF9F7") }
    var cardBg:     Color { dark ? Color(hex: "29292D") : Color.white }
    var cardBorder: Color { dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06) }
    var divider:    Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07) }
    var text:       Color { dark ? Color(hex: "F3F1EC") : Color(hex: "1C1B19") }
    var textDim:    Color { dark ? Color(hex: "9D9A93") : Color(hex: "76746E") }
    var textFaint:  Color { dark ? Color(hex: "6F6C66") : Color(hex: "A7A39B") }
    var track:      Color { dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08) }
    var chip:       Color { dark ? Color.white.opacity(0.06) : Color.black.opacity(0.035) }
    var chipHover:  Color { dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07) }
    var accent:     Color { Color(hex: "C96442") }
}

// MARK: - Usage color by percentage

private func usageColor(pct: Int) -> Color {
    if pct >= 90 { return Color(hex: "DB5A48") }
    if pct >= 70 { return Color(hex: "D89A3C") }
    return Color(hex: "4FA67E")
}

// MARK: - Ring view

struct RingView: View {
    let usedPct: Int
    let resetsAt: Date?
    let isWeekly: Bool
    let theme: AiTheme

    private var remainPct: Int { max(0, 100 - usedPct) }

    var body: some View {
        let fraction = Double(remainPct) / 100.0
        ZStack {
            Circle()
                .stroke(theme.track, lineWidth: 3)
            if fraction > 0 {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(usageColor(pct: usedPct),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 1) {
                Text("\(remainPct)%")
                    .font(.system(size: 9.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                Text(timeLabel)
                    .font(.system(size: 6.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(theme.textFaint)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(width: 36, height: 36)
    }

    private var timeLabel: String {
        guard let date = resetsAt else { return "–" }
        let mins = max(0, Int(date.timeIntervalSinceNow) / 60)
        if isWeekly && mins >= 300 {
            let d = mins / 1440
            let h = (mins % 1440) / 60
            return "\(d)d \(h)h"
        }
        let h = mins / 60
        let m = mins % 60
        return h > 0 ? "\(h)h \(String(format: "%02d", m))m" : "\(m)m"
    }
}

// MARK: - Ring placeholder (loading state)

private struct RingPlaceholder: View {
    let theme: AiTheme
    var body: some View {
        ZStack {
            Circle().stroke(theme.track, lineWidth: 3)
        }
        .frame(width: 36, height: 36)
    }
}

private struct ResetCountView: View {
    let count: Int?
    let theme: AiTheme

    var body: some View {
        ZStack {
            Circle().stroke(theme.track, lineWidth: 3)
            VStack(spacing: 0.5) {
                Text(count.map(String.init) ?? "–")
                    .font(.system(size: 10.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(theme.text)
                Text("RESETS")
                    .font(.system(size: 5.5, weight: .semibold))
                    .foregroundColor(theme.textFaint)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityLabel("Usage resets available")
        .accessibilityValue(count.map(String.init) ?? "Unavailable")
    }
}

// MARK: - Provider avatars

struct ClaudeAvatarView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(hex: "C96442"))
                .frame(width: 30, height: 30)
            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                let r: CGFloat = 5.8
                for angleDeg in [0.0, 90.0, 45.0, 135.0] {
                    let rad = angleDeg * .pi / 180
                    var p = Path()
                    p.move(to:    CGPoint(x: cx - cos(rad) * r, y: cy - sin(rad) * r))
                    p.addLine(to: CGPoint(x: cx + cos(rad) * r, y: cy + sin(rad) * r))
                    ctx.stroke(p, with: .color(.white),
                               style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                }
            }
            .frame(width: 30, height: 30)
        }
    }
}

struct OpenAIAvatarView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(hex: "0E0E0D"))
                .frame(width: 30, height: 30)
            // Hexagon outline + filled center circle (OpenAI logo style)
            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                let r: CGFloat = 6.2
                // Hexagon
                var hex = Path()
                for i in 0..<6 {
                    let a = Double(i) * .pi / 3 - .pi / 6
                    let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                    i == 0 ? hex.move(to: pt) : hex.addLine(to: pt)
                }
                hex.closeSubpath()
                ctx.stroke(hex, with: .color(.white),
                           style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                // Center filled circle
                let dot = Path(ellipseIn: CGRect(x: cx - 2.2, y: cy - 2.2, width: 4.4, height: 4.4))
                ctx.fill(dot, with: .color(.white))
            }
            .frame(width: 30, height: 30)
        }
    }
}

struct GLMAvatarView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(hex: "2F6BFF"))
                .frame(width: 30, height: 30)
            // Stylised "Z" for z.ai
            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                let w: CGFloat = 5.6
                let h: CGFloat = 5.2
                var z = Path()
                z.move(to:    CGPoint(x: cx - w, y: cy - h))
                z.addLine(to: CGPoint(x: cx + w, y: cy - h))
                z.addLine(to: CGPoint(x: cx - w, y: cy + h))
                z.addLine(to: CGPoint(x: cx + w, y: cy + h))
                ctx.stroke(z, with: .color(.white),
                           style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 30, height: 30)
        }
    }
}

struct OpenCodeAvatarView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(hex: "E8A33D"))
                .frame(width: 30, height: 30)
            // Terminal prompt: ">_"
            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                var chevron = Path()
                chevron.move(to:    CGPoint(x: cx - 5.5, y: cy - 4.5))
                chevron.addLine(to: CGPoint(x: cx - 1.5, y: cy))
                chevron.addLine(to: CGPoint(x: cx - 5.5, y: cy + 4.5))
                ctx.stroke(chevron, with: .color(.white),
                           style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                var line = Path()
                line.move(to:    CGPoint(x: cx + 0.8, y: cy + 4.5))
                line.addLine(to: CGPoint(x: cx + 5.8, y: cy + 4.5))
                ctx.stroke(line, with: .color(.white),
                           style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            .frame(width: 30, height: 30)
        }
    }
}

struct ProviderAvatarView: View {
    let provider: Provider
    var body: some View {
        switch provider {
        case .claude: ClaudeAvatarView()
        case .openai: OpenAIAvatarView()
        case .glm:    GLMAvatarView()
        case .opencode: OpenCodeAvatarView()
        }
    }
}

// MARK: - Pasteable NSTextView for cookie input

private class PasteableNSTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers {
            case "v": paste(nil); return true
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "a": selectAll(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct PasteableTextField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let tv = PasteableNSTextView()
        tv.isEditable = true
        tv.isSelectable = true
        tv.font = NSFont.systemFont(ofSize: 11)
        tv.textColor = .labelColor
        tv.backgroundColor = .textBackgroundColor
        tv.drawsBackground = true
        tv.isRichText = false
        tv.delegate = context.coordinator
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let tv = nsView.documentView as? PasteableNSTextView else { return }
        if tv.string != text { tv.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PasteableTextField
        init(_ parent: PasteableTextField) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

// MARK: - Button styles

struct ChipButtonStyle: ButtonStyle {
    let theme: AiTheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(theme.text)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(configuration.isPressed ? theme.chipHover : theme.chip)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(theme.cardBorder, lineWidth: 1)
                    )
            )
    }
}

/// Borderless toolbar icon: no chrome at rest, a soft fill on hover / press.
struct IconChipButtonStyle: ButtonStyle {
    let theme: AiTheme

    func makeBody(configuration: Configuration) -> some View {
        IconChipBody(configuration: configuration, theme: theme)
    }

    private struct IconChipBody: View {
        let configuration: Configuration
        let theme: AiTheme
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(hovering || configuration.isPressed ? theme.text : theme.textDim)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(configuration.isPressed ? theme.chipHover
                              : hovering ? theme.chip : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

// MARK: - Account row

struct AccountRowView: View {
    @ObservedObject var account: AccountUsage
    @ObservedObject var manager: UsageManager
    let theme: AiTheme
    var onEditCredential: () -> Void

    @State private var expanded = false
    @State private var showingDeleteConfirmation = false

    var body: some View {
        VStack(spacing: 0) {
            // Main row
            HStack(spacing: 10) {
                ProviderAvatarView(provider: account.provider)
                    .scaleEffect(0.73)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(account.displayName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(theme.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !account.includeInStatusBar {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundColor(theme.textFaint)
                                .help("Not counted in the menu bar")
                        }
                    }
                    HStack(spacing: 3) {
                        Text(providerSubtitle)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(theme.textFaint)
                        if account.isLoading {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.6)
                        }
                        if let err = account.error {
                            Text("· \(err)")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundColor(Color(hex: "DB5A48"))
                                .lineLimit(1)
                        }
                        if needsCredentialUpdate {
                            Button("Update") { onEditCredential() }
                                .buttonStyle(.borderless)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(theme.accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if account.hasFetched {
                    if account.provider == .openai {
                        RingView(usedPct: account.weeklyPct, resetsAt: account.weeklyResetsAt,
                                 isWeekly: true, theme: theme)
                        ResetCountView(count: account.usageResetsAvailable, theme: theme)
                    } else {
                        RingView(usedPct: account.sessionPct, resetsAt: account.sessionResetsAt,
                                 isWeekly: false, theme: theme)
                        RingView(usedPct: account.weeklyPct, resetsAt: account.weeklyResetsAt,
                                 isWeekly: true, theme: theme)
                    }
                } else {
                    RingPlaceholder(theme: theme)
                    RingPlaceholder(theme: theme)
                }

                accountMenu

                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                }) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(theme.textFaint)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .animation(.easeInOut(duration: 0.22), value: expanded)
                }
                .buttonStyle(.borderless)
                .frame(width: 16)
            }

            // Expanded detail card
            if expanded && account.hasFetched {
                detailCard
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .confirmationDialog("Delete account?", isPresented: $showingDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete Account", role: .destructive) {
                manager.removeAccount(id: account.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes \(account.displayName) from AI Usage Bar.")
        }
        .contextMenu { menuItems }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Refresh") { account.fetch() }
        Button(updateCredentialTitle) { onEditCredential() }
        Divider()
        Toggle("Show in Menu Bar", isOn: Binding(
            get: { account.includeInStatusBar },
            set: { manager.setIncludeInStatusBar(id: account.id, include: $0) }
        ))
        Divider()
        Button("Delete Account", role: .destructive) {
            showingDeleteConfirmation = true
        }
    }

    private var accountMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.textDim)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6.5)
                        .fill(theme.chip)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5)
                                .stroke(theme.cardBorder, lineWidth: 1)
                        )
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var updateCredentialTitle: String {
        "Update \(account.provider.credentialLabel)"
    }

    private var needsCredentialUpdate: Bool {
        guard let error = account.error?.lowercased() else { return false }
        return error.contains("expired")
            || error.contains("not set")
            || error.contains("resolve org")
    }

    private var providerSubtitle: String {
        var parts = [account.provider.displayName]
        if let plan = account.plan, !plan.isEmpty {
            parts.append(plan.capitalized)
        }
        return parts.joined(separator: " · ")
    }

    private var detailCard: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            if account.provider == .openai {
                detailCell(label: "WEEKLY RESETS AT", value: resetTimeLabel(account.weeklyResetsAt, style: .dayAndTime))
                detailCell(label: "WEEKLY USED", value: "\(account.weeklyPct)%")
                detailCell(label: "USAGE RESETS AVAILABLE", value: account.usageResetsAvailable.map(String.init) ?? "—")
            } else if account.provider == .opencode {
                detailCell(label: "5H RESETS AT", value: resetTimeLabel(account.sessionResetsAt, style: .timeOnly))
                detailCell(label: "SESSION USED", value: "\(account.sessionPct)%")
                detailCell(label: "WEEKLY RESETS AT", value: resetTimeLabel(account.weeklyResetsAt, style: .dayAndTime))
                detailCell(label: "WEEKLY USED", value: "\(account.weeklyPct)%")
                detailCell(label: "MONTHLY RESETS AT", value: resetTimeLabel(account.monthResetsAt, style: .calendarDate))
                detailCell(label: "MONTHLY USED", value: "\(account.monthPct)%")
            } else {
                detailCell(label: "5H RESETS AT", value: resetTimeLabel(account.sessionResetsAt, style: .timeOnly))
                detailCell(label: "WEEKLY RESETS AT", value: resetTimeLabel(account.weeklyResetsAt, style: .dayAndTime))
                detailCell(label: "SESSION USED", value: "\(account.sessionPct)%")
                detailCell(label: "WEEKLY USED", value: "\(account.weeklyPct)%")
                if account.provider == .glm, let total = account.toolCallsTotal {
                    detailCell(label: "TOOL CALLS", value: "\(account.toolCallsUsed ?? 0) / \(total)")
                    detailCell(label: "TOOLS RESET", value: resetTimeLabel(account.toolCallsResetsAt, style: .calendarDate))
                }
            }
        }
        .padding(13)
        .background(theme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(theme.cardBorder, lineWidth: 1))
    }

    private enum ResetStyle { case timeOnly, dayAndTime, calendarDate }

    private func resetTimeLabel(_ date: Date?, style: ResetStyle) -> String {
        guard let date else { return "—" }
        let cal = Calendar.current
        if style == .calendarDate {
            let df = DateFormatter()
            df.dateFormat = "MMM d"
            return df.string(from: date)
        }
        let tf = DateFormatter()
        tf.dateFormat = "h:mm a"
        let timeStr = tf.string(from: date)
        if style == .timeOnly { return timeStr }
        if cal.isDateInToday(date)    { return "Today \(timeStr)" }
        if cal.isDateInTomorrow(date) { return "Tomorrow \(timeStr)" }
        let df = DateFormatter()
        df.dateFormat = "EEE"
        return "\(df.string(from: date)) \(timeStr)"
    }

    private func detailCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.7)
                .foregroundColor(theme.textFaint)
                .textCase(.uppercase)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Account editor

struct AccountEditorView: View {
    @Binding var text: String
    @Binding var selectedProvider: Provider
    @ObservedObject var openCodeLogin: OpenCodeLogin
    let isUpdate: Bool
    let theme: AiTheme
    var onSave: () -> Void
    var onOpenCodeSignIn: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(isUpdate ? "Update \(selectedProvider.credentialLabel)" : "Add an account")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.text)
                    .lineLimit(1)
                // Provider picker (only shown when adding, not updating).
                // Full-width row: an NSSegmentedControl keeps its intrinsic
                // width and would otherwise overflow the card.
                if !isUpdate {
                    Picker("", selection: $selectedProvider) {
                        Text("Claude").tag(Provider.claude)
                        Text("ChatGPT").tag(Provider.openai)
                        Text("GLM").tag(Provider.glm)
                        Text("OpenCode").tag(Provider.opencode)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .onChange(of: selectedProvider) { _ in
                        text = ""
                        openCodeLogin.cancel()
                    }
                }
            }

            if selectedProvider == .opencode {
                openCodeLoginSection
            } else {
                switch selectedProvider {
                case .claude: claudeInstructions
                case .openai: openaiInstructions
                case .glm:    glmInstructions
                case .opencode: EmptyView()
                }

                PasteableTextField(text: $text)
                    .frame(height: 56)
                    .cornerRadius(6)

                HStack(spacing: 8) {
                    Button(isUpdate ? "Update & Fetch" : "Save & Fetch") { onSave() }
                        .buttonStyle(.borderedProminent)
                        .tint(providerTint)
                        .controlSize(.small)
                    Button("Cancel") { onCancel() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(theme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(theme.cardBorder, lineWidth: 1))
        .onChange(of: openCodeLogin.succeeded) { succeeded in
            if succeeded { onCancel() }
        }
    }

    private var openCodeLoginSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Click Sign in to get a code")
                Text("2. Open the approval page and confirm")
                Text("3. Return to AI Usage Bar")
            }
            .font(.system(size: 10.5))
            .foregroundColor(theme.textFaint)

            if let code = openCodeLogin.userCode {
                HStack(spacing: 8) {
                    Text(code)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(theme.text)
                        .textSelection(.enabled)
                    Button("Open page") { openCodeLogin.openVerificationPage() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(theme.accent)
                }
            }

            if let err = openCodeLogin.error {
                Text(err)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Color(hex: "DB5A48"))
            }

            HStack(spacing: 8) {
                Button(openCodeLogin.isWaiting ? "Waiting for approval…" : "Sign in with OpenCode") {
                    onOpenCodeSignIn()
                }
                .buttonStyle(.borderedProminent)
                .tint(providerTint)
                .controlSize(.small)
                .disabled(openCodeLogin.isWaiting)

                Button("Cancel") { onCancel() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var providerTint: Color {
        switch selectedProvider {
        case .claude: return Color(hex: "C96442")
        case .openai: return Color(hex: "10A37F")
        case .glm:    return Color(hex: "2F6BFF")
        case .opencode: return Color(hex: "E8A33D")
        }
    }

    private var claudeInstructions: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("1. Log in at claude.ai")
            Text("2. Open DevTools (⌘⌥I) → Network tab")
            Text("3. Refresh the page, click the 'usage' request")
            Text("4. Copy the full Cookie header value")
        }
        .font(.system(size: 10.5))
        .foregroundColor(theme.textFaint)
    }

    private var openaiInstructions: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("1. Log in at chatgpt.com")
            Text("2. Open DevTools (⌘⌥I) → Network tab")
            Text("3. Refresh the page, click any request")
            Text("4. Copy the Authorization header value")
            Text("   (raw JWT or full \"Bearer ...\" value both work)")
        }
        .font(.system(size: 10.5))
        .foregroundColor(theme.textFaint)
    }

    private var glmInstructions: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("1. Log in at z.ai")
            Text("2. Open the coding plan usage page")
            Text("3. DevTools (⌘⌥I) → Network → click 'limit'")
            Text("4. Copy the Authorization header value")
            Text("   (raw JWT or full \"Bearer ...\" value both work)")
        }
        .font(.system(size: 10.5))
        .foregroundColor(theme.textFaint)
    }
}

// MARK: - Relative time helper

private func relativeTime(_ date: Date) -> String {
    let elapsed = Int(Date().timeIntervalSince(date))
    if elapsed < 5  { return "just now" }
    if elapsed < 60 { return "\(elapsed)s ago" }
    if elapsed < 3600 {
        let m = elapsed / 60
        return "\(m) min\(m == 1 ? "" : "s") ago"
    }
    let h = elapsed / 3600
    return "\(h) hour\(h == 1 ? "" : "s") ago"
}

// MARK: - Main popover view

let popoverWidth: CGFloat = 408

struct UsagePopoverView: View {
    @ObservedObject var manager: UsageManager
    @ObservedObject var agents: AgentMonitor
    var maxHeight: CGFloat?

    @Environment(\.colorScheme) var colorScheme
    @State private var editTarget: UUID? = nil
    @State private var editorVisible = false
    @State private var credentialText = ""
    @State private var selectedProvider: Provider = .claude
    @AppStorage("popover_tab") private var tab: String = "usage"

    private var theme: AiTheme { AiTheme(dark: colorScheme == .dark) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                tabBar
                if tab == "agents" {
                    AgentsView(monitor: agents, theme: theme)
                } else {
                    headerRow
                    accountList
                    footerSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(width: popoverWidth, alignment: .leading)
        }
        .frame(width: popoverWidth)
        .frame(maxHeight: maxHeight ?? 680)
        .background(theme.popBg)
        .onAppear {
            // If the popover was closed mid-login (the browser steals focus),
            // reopen straight into the editor so the code stays visible.
            if manager.openCodeLogin.isWaiting {
                selectedProvider = .opencode
                editorVisible = true
            }
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                tabButton("Usage", id: "usage")
                tabButton("Agents", id: "agents", warning: agents.snapshot?.needsAttention == true)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.chip))

            Spacer()

            Button(action: { manager.fetchAll() }) {
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                    .animation(isRefreshing
                               ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                               : .default,
                               value: isRefreshing)
            }
            .buttonStyle(IconChipButtonStyle(theme: theme))
            .help("Refresh all accounts")
            .accessibilityLabel("Refresh all accounts")

            Button(action: {
                editTarget = nil
                credentialText = ""
                selectedProvider = .claude
                tab = "usage"
                withAnimation { editorVisible.toggle() }
            }) {
                Image(systemName: "plus")
            }
            .buttonStyle(IconChipButtonStyle(theme: theme))
            .help("Add account")
            .accessibilityLabel("Add account")

            Button(action: openSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(IconChipButtonStyle(theme: theme))
            .help("Open System Settings")
            .accessibilityLabel("Open System Settings")
        }
        .padding(.bottom, 12)
    }

    private var isRefreshing: Bool { manager.accounts.contains { $0.isLoading } }

    private func tabButton(_ title: String, id: String, warning: Bool = false) -> some View {
        Button(action: { tab = id }) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: tab == id ? .semibold : .medium))
                if warning {
                    Circle().fill(Color(hex: "D89A3C")).frame(width: 5, height: 5)
                }
            }
            .foregroundColor(tab == id ? theme.text : theme.textDim)
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(tab == id ? theme.cardBg : Color.clear)
                    .shadow(color: .black.opacity(tab == id ? 0.10 : 0), radius: 1.5, y: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Updated \(relativeTime(manager.lastUpdated))")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.textFaint)
            Spacer()
            HStack(spacing: 10) {
                Text("5H")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.85)
                    .foregroundColor(theme.textFaint)
                    .frame(width: 36, alignment: .center)
                Text("WEEK")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.85)
                    .foregroundColor(theme.textFaint)
                    .frame(width: 36, alignment: .center)
                Spacer().frame(width: 50)
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: Account list

    @ViewBuilder
    private var accountList: some View {
        if manager.accounts.isEmpty {
            emptyState
        } else {
            ForEach(manager.accounts) { account in
                Rectangle()
                    .fill(theme.divider)
                    .frame(height: 1)
                AccountRowView(
                    account: account,
                    manager: manager,
                    theme: theme,
                    onEditCredential: {
                        editTarget = account.id
                        selectedProvider = account.provider
                        credentialText = ""
                        editorVisible = true
                    }
                )
                .padding(.vertical, 4)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No accounts yet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.textDim)
            Text("Add an account below to start tracking usage")
                .font(.system(size: 11))
                .foregroundColor(theme.textFaint)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    // MARK: Footer

    private var footerSection: some View {
        VStack(spacing: 13) {
            Rectangle()
                .fill(theme.divider)
                .frame(height: 1)
                .padding(.top, 4)

            if editorVisible {
                AccountEditorView(
                    text: $credentialText,
                    selectedProvider: $selectedProvider,
                    openCodeLogin: manager.openCodeLogin,
                    isUpdate: editTarget != nil,
                    theme: theme,
                    onSave: saveCredential,
                    onOpenCodeSignIn: { manager.startOpenCodeLogin(replacing: editTarget) },
                    onCancel: dismissEditor
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    // MARK: Actions

    private func saveCredential() {
        let c = credentialText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        if let target = editTarget {
            manager.updateCredential(id: target, credential: c)
        } else {
            manager.addAccount(provider: selectedProvider, credential: c)
        }
        dismissEditor()
    }

    private func dismissEditor() {
        withAnimation { editorVisible = false }
        credentialText = ""
        editTarget = nil
        manager.openCodeLogin.cancel()
    }

    private func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:")!)
    }
}
