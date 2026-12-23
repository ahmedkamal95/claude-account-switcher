# Claude Switcher

A Mac menu bar app for people with more than one Claude account. It switches Claude Desktop and Claude Code (CLI) separately, and shows each account's 5-hour and 7-day usage with reset times.

![The popover](docs/popover.png)

![The settings window](docs/settings.png)

## Install

Open `Claude-Switcher-<version>.dmg` and drag the app to Applications. It works on macOS 14 or later, on Apple silicon and Intel.

A DMG built without an Apple Developer ID is blocked the first time on other Macs. To allow it, open **System Settings > Privacy & Security** and click **Open Anyway**.

The app starts with no accounts. Choose **Use the Claude on this Mac**, or add a different account.

## Uninstall

Open **Settings > General** and click **Uninstall**. This signs out the accounts you added, moves their data and the app to the Trash, and removes the lines in `~/.zshrc`. The Claude you already had on this Mac stays signed in.

Deleting only the app keeps your accounts in `~/.claude-switcher`, so they are there if you install it again.

## Build

Needs Xcode.

```bash
./scripts/build-dmg.sh
```

Set `SIGN_IDENTITY` to a Developer ID certificate and `NOTARY_PROFILE` to a `notarytool` profile to make a DMG that opens without a warning.

## How it works

- **Your Claude logins stay with Claude.** Claude Code keeps its login in the macOS Keychain, and Claude Desktop in its own encrypted storage. This app opens neither. It asks `claude auth status` whether you're signed in, and reads account ids and MCP server setup from Claude's settings files.
- **CLI:** a small `claude` launcher in `~/.claude-switcher/bin` sets `CLAUDE_CONFIG_DIR` and starts the real Claude Code. Turn it on in Settings > Terminal, which adds a marked block to `~/.zshrc`.
- **Desktop:** Claude is opened with `--user-data-dir`. Anthropic doesn't document this, so an update could change it. The app compares account ids and warns you if Desktop is signed in as someone else.
- **Code sessions in Desktop:** they stay in the Claude they were started in. The Claude that was already on this Mac always opens as it does from the Dock, with the settings and MCP servers in `~/.claude`, so its sessions are found.
- **MCP servers and plugins:** turned on and off per account with `claude mcp` and `claude plugin`. A key you enter goes straight to Claude Code, which saves it in that account's settings file.
- **Usage:** read from `claude -p "/usage"`. If the text can't be understood, the app shows "Unavailable" instead of a guess.
- **Sign-in:** opens in any installed browser. You can choose a profile in Chrome, Edge, Brave, Vivaldi, Chromium, Dia and Firefox. For Dia, macOS asks once if Claude Switcher may control it, because Dia only opens a profile that way. If Firefox is already open, the link goes to the profile it shows.
- **GitHub:** if you choose a GitHub account, the launcher asks `gh` for its token when a session starts and passes it on in memory.

This is an independent app, not made by Anthropic.

## Test

```bash
swift test
```

```bash
swift run ClaudeSwitcher --check
```

```bash
./scripts/check-uninstall.sh
```

The second command drives the real app with a throwaway accounts folder. It briefly opens its own Claude window. The third uninstalls a throwaway copy of the app in an empty home folder. Use `--demo` to run with sample accounts.
