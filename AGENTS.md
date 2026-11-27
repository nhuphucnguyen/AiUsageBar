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

Three source files contain the entire app:

**`AiUsageBar/AiUsageBarApp.swift`** — AppKit backbone:
- `@main struct AiUsageBarApp { static func main() }` — custom entry point, no SwiftUI App protocol
- `AppDelegate` — `NSStatusItem`, `NSPopover`, event monitor, status bar ring icon (`NSBezierPath`)
- `Provider` (`.claude` / `.openai` / `.glm`), `StoredAccount` (Codable, backward-compat for old `"cookie"` key), `AccountUsage` (ObservableObject, per-account fetch + parse), `UsageManager` (orchestrates accounts, persists to UserDefaults key `"ai_usage_bar_accounts"`)

**`AiUsageBar/ContentView.swift`** — All SwiftUI views:
- `AiTheme` — light/dark color tokens matching the Claude Design spec
- `RingView` — 60×60 ring showing **remaining** quota (`100 - usedPct`), two-line center (percent + time-until-reset)
- `UsagePopoverView` / `AccountRowView` / `AccountEditorView` — popover content, 408px wide

**`AiUsageBar/OpenCodeAuth.swift`** — OpenCode Console login:
- `OpenCodeLogin` — device-authorization flow (`POST /console/auth/device/code`, poll `/console/auth/device/token`) using the public `opencode-cli` client, plus refresh-token rotation
- `OpenCodeTokens` — access/refresh token, expiry, org id and email handed to `UsageManager`

## Key decisions

- **Sandbox disabled** (`ENABLE_APP_SANDBOX = NO`) — required for outbound network requests without entitlements
- **No dock icon** (`INFOPLIST_KEY_LSUIElement = YES`) — set via build setting, no separate Info.plist
- **Claude fetch**: `POST /api/bootstrap` → extract `lastActiveOrgId` + `email_address` → `GET /api/organizations/{org}/usage` → parse `five_hour` and `seven_day` utilization
- **OpenAI fetch**: `GET https://chatgpt.com/backend-api/wham/usage` with `Authorization: Bearer <token>` → parse `rate_limit.primary_window` (session) and `rate_limit.secondary_window` (weekly); reset times are Unix timestamps
- **GLM (z.ai) fetch**: `GET https://api.z.ai/api/monitor/usage/quota/limit` with `Authorization: Bearer <token>` (no cookies or `bigmodel-*` headers needed) → `data.limits[]`. Entries typed `TOKENS_LIMIT` are the quota windows: sorted by window length, shortest is the 5h session and longest the weekly. `data.level` is the plan name. The `TIME_LIMIT` entry is a separate monthly tool-call allowance (`currentValue` used of `usage` total), shown only in the expanded detail card.
  - `limits[].unit` enumerates second, minute, hour, day, **month, week** (1...6) — 5 is month and 6 is week, not the other way round. Confirmed against observed `nextResetTime` spacing.
  - **z.ai returns HTTP 200 even for auth failures** — the real status is the envelope `code` (401 = expired token, 1001 = missing header), so `parseGLM` checks it before reading `data`.
  - The response carries no email, so the account label is derived from the JWT payload's `user_id`.
- **OpenCode Go fetch**: `GET https://opencode.ai/console/api/go/status` with `Authorization: Bearer st_…` (optional `x-org-id`) → `access.meters.fiveHour`, `week`, `month`. Values are micro-cents (`1e8 == $1`); percent = `used / limit`. `week` is a UTC calendar week. Plan comes from `product` (`go` → Go, `go-plus` → Go Plus).
  - Auth is the device-authorization flow with the same public client (`opencode-cli`) the CLI uses. Access tokens last 30 days; the stored refresh token is used a day before expiry.
  - The login lives on `UsageManager`, not the popover, so it survives the browser taking focus and closing the popover.
- Bearer token: user pastes raw JWT (without "Bearer "), the app prepends it automatically
- Status bar ring icon shows session usage percentage; refreshes every 5 minutes

## Tests

`AiUsageBarTests/` and `AiUsageBarUITests/` contain only default Xcode stubs — no real tests exist.


<claude-mem-context>
# Memory Context

# [AiUsageBar] recent context, 2026-07-06 10:28am GMT+8

No previous sessions found.
</claude-mem-context>