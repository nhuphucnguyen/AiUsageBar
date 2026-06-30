# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project AiUsageBar.xcodeproj -scheme AiUsageBar \
  -destination "platform=macOS" build
```

The `DEVELOPER_DIR` prefix is required because `xcode-select` may point to CommandLineTools instead of Xcode.app.

## Architecture

Two source files contain the entire app:

**`AiUsageBar/AiUsageBarApp.swift`** — AppKit backbone:
- `@main struct AiUsageBarApp { static func main() }` — custom entry point, no SwiftUI App protocol
- `AppDelegate` — `NSStatusItem`, `NSPopover`, event monitor, status bar ring icon (`NSBezierPath`)
- `Provider` (`.claude` / `.openai`), `StoredAccount` (Codable, backward-compat for old `"cookie"` key), `AccountUsage` (ObservableObject, per-account fetch + parse), `UsageManager` (orchestrates accounts, persists to UserDefaults key `"ai_usage_bar_accounts"`)

**`AiUsageBar/ContentView.swift`** — All SwiftUI views:
- `AiTheme` — light/dark color tokens matching the Claude Design spec
- `RingView` — 60×60 ring showing **remaining** quota (`100 - usedPct`), two-line center (percent + time-until-reset)
- `UsagePopoverView` / `AccountRowView` / `AccountEditorView` — popover content, 408px wide

## Key decisions

- **Sandbox disabled** (`ENABLE_APP_SANDBOX = NO`) — required for outbound network requests without entitlements
- **No dock icon** (`INFOPLIST_KEY_LSUIElement = YES`) — set via build setting, no separate Info.plist
- **Claude fetch**: `POST /api/bootstrap` → extract `lastActiveOrgId` + `email_address` → `GET /api/organizations/{org}/usage` → parse `five_hour` and `seven_day` utilization
- **OpenAI fetch**: `GET https://chatgpt.com/backend-api/wham/usage` with `Authorization: Bearer <token>` → parse `rate_limit.primary_window` (session) and `rate_limit.secondary_window` (weekly); reset times are Unix timestamps
- Bearer token: user pastes raw JWT (without "Bearer "), the app prepends it automatically
- Status bar ring icon shows session usage percentage; refreshes every 5 minutes

## Tests

`AiUsageBarTests/` and `AiUsageBarUITests/` contain only default Xcode stubs — no real tests exist.


<claude-mem-context>
# Memory Context

# [AiUsageBar] recent context, 2026-06-30 1:36pm GMT+8

No previous sessions found.
</claude-mem-context>