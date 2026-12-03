# AI Usage Bar

One place to monitor all your AI usage — Claude and ChatGPT — without switching tabs or logging in.

A native macOS menu bar app that sits quietly in your status bar, showing a ring indicator of your current session usage at a glance. Click to see all your accounts, remaining quota, and time until reset.

![AI Usage Bar screenshot](screenshots/ai_usage_bar.png)

## Features

- **All-in-one** — tracks Claude (5H and weekly limits) and ChatGPT (session and weekly limits) side by side
- **Always accessible** — lives in your menu bar, one click away
- **Native macOS** — built with AppKit + SwiftUI, ~30 MB RAM footprint
- **Multiple accounts** — add as many Claude or ChatGPT accounts as you need
- **Auto-refresh** — polls every 5 minutes; manual refresh available
- **Agents tab** — which Claude Code / OpenCode versions are on disk, which session runs which version (and whether it's older than the installed one), where it was launched from (Orca, Terminal…), the MCP servers and commands each session started with their memory, and processes left running after their agent ended. Stop a process or delete unused Claude Code versions from the popover.

## Setup

**Claude**
1. Log in at [claude.ai](https://claude.ai)
2. Open DevTools (`⌘⌥I`) → Network tab
3. Refresh the page, click the `usage` request
4. Copy the full `Cookie` header value and paste it into the app

**ChatGPT**
1. Log in at [chatgpt.com](https://chatgpt.com)
2. Open DevTools (`⌘⌥I`) → Network tab
3. Refresh the page, click any API request
4. Copy the `Authorization` header value — paste the JWT without the `Bearer ` prefix

## Requirements

- macOS 13 Ventura or later
- Xcode 15+ (to build from source)

## Build

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project AiUsageBar.xcodeproj -scheme AiUsageBar \
  -destination "platform=macOS" build
```
