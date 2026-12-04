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

Five source files contain the entire app:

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

**`AiUsageBar/AgentScanner.swift`** — the Agents tab's data, read from the kernel (libproc / sysctl), no shell commands:
- `ProcessTable` — pids, parent, start time, executable path, argv (`KERN_PROCARGS2`), cwd, memory footprint (`ri_phys_footprint`, Activity Monitor's figure). Other users' processes fall back to `KERN_PROC_PID` for their parent, so the launcher walk can pass root's `/usr/bin/login`.
- `AgentScanner.scan()` → `AgentSnapshot`: installed builds, agent processes with their MCP servers / language servers / running shell commands, and leftovers.
- `AgentMonitor` — ObservableObject; `refresh()`, `stop(pid)` (SIGTERM to the process tree, children first), `deleteUnusedClaudeVersions()` (rescans before deleting).

**`AiUsageBar/AgentsView.swift`** — the Agents tab (sessions, versions, MCP summary, helpers, left running), with inline confirm before Stop / Delete.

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

## Agents tab rules

- **Claude Code**: versions live in `~/.local/share/claude/versions/<version>`; current = `~/.local/bin/claude` resolved. A process running another file there is outdated. Running sessions never switch version on upgrade.
- Claude roles from argv: `daemon run` → daemon; `--bg-spare <claim.sock>` → spare while the claim socket exists, background session once it's gone (claimed); `bg-pty-host` is folded into its spare.
- **OpenCode** upgrades replace `~/.opencode/bin/opencode` in place, so a process that started before the file's mtime is running an older build. `opencode serve` → background service (it owns MCP servers too); `opencode-pty` → helper.
- Children of an agent: shells → running commands (Claude wraps them as `zsh -c "source …/shell-snapshots/… && eval '<cmd>' …"`; under 10 s old are ignored), names matching LSP patterns → language servers, everything else → MCP servers. `caffeinate` is ignored.
- Shared (HTTP / SSE) MCP servers, e.g. dbhub started by launchd, are no agent's child. They're found by matching loopback URLs in the agent's MCP config (Claude: `$CLAUDE_CONFIG_DIR/.claude.json` or `~/.claude.json` user + per-project `mcpServers`, and `<cwd>/.mcp.json`; OpenCode: `opencode.json` `mcp`) plus the agent's live loopback TCP connections, against the process listening on that port. The config matters because agents close idle HTTP connections. The agent's env is read from `KERN_PROCARGS2`. Listeners inside an `.app` (Orca, VS Code, IntelliJ IDE hooks) are skipped. Shared servers count once in memory totals and are never leftovers.
- Leftovers: processes reparented to launchd that are Claude tool shells (`shell-snapshots/snapshot-`) or MCP launchers (`npm exec`, `npx`, `uvx`).
- Launcher = first ancestor that is Orca's terminal host (`/orca/daemon-host/`), an `.app` (Terminal, iTerm2, Visual Studio Code…), tmux or sshd; parent launchd → Detached.

## Tests

`AiUsageBarTests/` and `AiUsageBarUITests/` contain only default Xcode stubs — no real tests exist.


<claude-mem-context>
# Memory Context

# [AiUsageBar] recent context, 2026-07-06 10:28am GMT+8

No previous sessions found.
</claude-mem-context>