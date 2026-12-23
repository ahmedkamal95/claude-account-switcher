<p align="center"><img src="docs/icon.png" width="96" alt="Claude Switcher icon"></p>

<h1 align="center">Claude Switcher</h1>

<p align="center">
Use more than one Claude account on your Mac.<br>
Switch Claude Desktop and Claude Code separately, and see how much of each limit is left.
</p>

<p align="center">
<a href="https://github.com/ahmedkamal95/claude-account-switcher/releases/latest"><img src="https://img.shields.io/github/v/release/ahmedkamal95/claude-account-switcher?label=Download&style=for-the-badge&color=5B4FCF" alt="Download the latest version"></a>
</p>

<p align="center">
<img src="https://img.shields.io/badge/macOS-14%20or%20later-555" alt="macOS 14 or later">
<img src="https://img.shields.io/badge/Mac-Apple%20silicon%20and%20Intel-555" alt="Apple silicon and Intel">
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-1C9A6C" alt="MIT license"></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/header-dark.png">
  <img src="docs/header-light.png" alt="The menu with a Work and a Personal account, each with 5-hour and 7-day usage and buttons for Desktop and CLI, in front of the settings window.">
</picture>

<p align="center"><sub>All pictures show sample accounts.</sub></p>

## What it does

| Feature | What you get |
| --- | --- |
| **Two switches, not one** | Use Work in the terminal while Claude Desktop stays on Personal, or the other way round. |
| **Usage at a glance** | 5-hour and 7-day usage with reset times for every account, in the menu bar. |
| **Separate tools** | Each account has its own MCP servers, plugins and GitHub login. |
| **Alerts** | A notification at the usage levels you choose, and when a limit resets. |
| **Private** | Your logins stay with Claude. The app never sees a Claude password or token. [How that works](#privacy) |

**Contents:** [Install](#install) · [Add an account](#add-an-account) · [Switch accounts](#switch-accounts) · [Privacy](#privacy) · [Settings](#settings) · [Updates](#updates) · [Uninstall](#uninstall) · [Limits to know about](#limits-to-know-about) · [Help](#help) · [Build and test](#build-and-test)

## Install

You need macOS 14 or later and [Claude Code](https://code.claude.com/docs/en/setup). Claude Desktop is optional.

### 1. Download

Open the **[latest release](https://github.com/ahmedkamal95/claude-account-switcher/releases/latest)** and download the file that ends in `.dmg`. The `.zip` is only for the app's own updates.

### 2. Drag the app to Applications

Open the downloaded file and drag **Claude Switcher** onto the **Applications** folder.

<p align="center"><img src="docs/install.png" width="560" alt="The installer window, with the app on the left and the Applications folder on the right."></p>

### 3. Allow it to open

Open Claude Switcher from Applications. The first time, macOS blocks it, because it isn't signed with a paid Apple Developer ID.

1. Close the message from macOS.
2. Open **System Settings > Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to Claude Switcher, and confirm.

You do this once for each DMG you download. The code is all here if you'd rather [build it yourself](#build-and-test).

### 4. Add your first account

<img src="docs/popover-empty-light.png" width="300" align="right" alt="The menu before any account is added, with buttons to use the Claude on this Mac or add a different account.">

The icon appears in the menu bar, and Settings opens.

- **Use the Claude on this Mac** keeps the sign-in, settings and history you already have.
- **Add a different account** starts a new, separate one.

macOS also asks whether the app may send notifications. They tell you when an account is close to a limit. You can change this later in **Settings > Alerts**.

<br clear="right">

## Add an account

| 1. Name it | 2. Sign in |
| --- | --- |
| <img src="docs/dialog-add-light.png" width="380" alt="The Add account dialog, with name, colour, GitHub account and browser."> | <img src="docs/dialog-sign-in-light.png" width="380" alt="The Sign in dialog, with a separate sign-in for CLI and Desktop."> |

1. Click **Add account**. Choose a name and colour, and optionally a GitHub account and the browser profile you sign in with.
2. Claude Code creates a sign-in link. Open it in the right browser profile, or copy it.
3. Sign in on Claude's own website. Claude Code finishes the sign-in and saves the login itself.
4. To use the account in Claude Desktop too, click **Open Claude** on the Accounts page and sign in there. Desktop and Claude Code keep separate logins.

Browser profiles work in Chrome, Edge, Brave, Vivaldi, Chromium, Dia and Firefox. Any other browser works without profiles.

## Switch accounts

Click **Desktop** or **CLI** on an account in the menu. Each one changes on its own.

| | What happens |
| --- | --- |
| **CLI** | New terminal sessions start with that account. Sessions that are already open keep theirs. |
| **Desktop** | Claude closes and opens again with that account, after asking you. Or choose **Side by side** in Settings to keep both open. |

<img src="docs/popover-switch-light.png" width="400" alt="The menu asking before it closes Claude Desktop to switch accounts.">

For the CLI, turn on **Terminal switching** in Settings > Terminal once, and open a new terminal window.

The app warns you when Claude Desktop is signed in as a different account than the one it is listed under, and offers to fix it. It never switches accounts by itself.

## Privacy

Every account has its own folder, the way a browser has profiles. Switching changes which folder Claude opens. No login is copied, moved or read.

```mermaid
flowchart LR
    A[Claude Switcher] -->|chooses a folder| B[Claude Code]
    A -->|chooses a folder| C[Claude Desktop]
    B --- D[(macOS Keychain)]
    C --- E[("Claude's encrypted storage")]
```

**Where your Claude logins are**

| | Kept by | Can this app read it? |
| --- | --- | --- |
| Claude Code login | Claude Code, in the macOS Keychain | It never opens it |
| Claude Desktop login | Claude Desktop, encrypted in its own folder | It checks that a login exists, and never decrypts it |
| Your password | Nobody here. You type it on Claude's website | No |

**What the app reads:** whether you're signed in, your email and plan (from `claude auth status`), your usage (from `claude -p "/usage"`), account ids to notice mix-ups, and the MCP servers and plugins in Claude's settings files.

**What the app saves,** in `~/.claude-switcher`: account names, colours, emails, the browser and GitHub account you chose, your settings, and the last usage numbers. The folders of accounts you add are there too, and Claude writes to those. If you choose a notification sound, a copy goes to `~/Library/Sounds`, because macOS plays it from there. Uninstalling removes it.

**Keys for MCP servers** go straight to Claude Code, which saves them in that account's settings file. This app keeps only the name of the key.

**GitHub:** if you choose a GitHub account, the launcher asks `gh` for its token when a session starts, and passes it to that session in memory. It isn't saved.

**Network:** the app itself contacts only GitHub, to look for updates. It sends no account details and has no analytics. Everything else goes through Claude's own programs.

## Settings

### Accounts

Change the name, colour, GitHub account and sign-in browser, or remove an account. Removing an account you added signs it out and moves its folder to the Trash. The Claude that was already on this Mac stays signed in unless you ask otherwise.

<img src="docs/settings-accounts-light.png" width="720" alt="The Accounts page, with two accounts and their sign-in state.">

### MCP servers

Turn servers and plugins on or off for each account, such as Jira for Work and your own GitHub for Personal. Add your own by web address or command.

<img src="docs/settings-mcp-servers-light.png" width="720" alt="The MCP servers page, with a switch for each server and account.">

### Toolbar

Choose what the menu bar shows: one account or both, 5-hour, 7-day, bars, numbers and reset times. The page previews it as you change it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/toolbar-dark.png">
  <img src="docs/toolbar-light.png" width="331" alt="Four menu bar styles, from only a number to both accounts with usage.">
</picture>

<img src="docs/settings-toolbar-light.png" width="720" alt="The Toolbar page, with presets, a preview and options.">

### Desktop and Terminal

Choose how Claude Desktop switches and whether it asks before closing. Turn terminal switching on or off, pick the active account, and share your skills and agents between accounts.

### Alerts

Pick the two usage levels that notify you, which limits and accounts count, and the notification sound. Use one that comes with macOS, or your own file of up to 30 seconds. **Send test** shows a sample.

<img src="docs/settings-alerts-light.png" width="720" alt="The Alerts page, with alert levels, limits, accounts and a test button.">

### Shortcuts

Record your own keys to open the menu, switch to the next CLI or Desktop account, or refresh usage.

<img src="docs/settings-shortcuts-light.png" width="720" alt="The Shortcuts page, with two recorded shortcuts.">

### General

Light, dark or follow system. Open at login, how often usage refreshes, updates and uninstall.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/settings-general-dark.png">
  <img src="docs/settings-general-light.png" width="720" alt="The General page, with appearance, open at login, updates and privacy.">
</picture>

## Updates

In **Settings > General**, choose what happens with new versions:

- **Install automatically:** checks when the app opens and once a day, and installs while the menu and Settings are closed.
- **Tell me:** checks at the same times, sends one notification, and shows an **Update** button. This is the default.
- **Only when I check:** nothing happens until you click **Check now**.

If a daily check fails, for example because you're offline, the app tries again after 30 minutes.

Before replacing anything, the app compares the download with the checksum GitHub publishes, and checks its version, identifier and code signature. If a check fails, the installed version stays.

After an update, macOS may ask again for permissions you already gave, unless the build is signed with a Developer ID.

## Uninstall

Click **Uninstall** in **Settings > General**. It signs out the accounts you added, moves their folders and the app to the Trash, and removes its lines from `~/.zshrc`. The Claude you already had on this Mac stays signed in.

Deleting only the app keeps your accounts, so they are there if you install it again.

## Limits to know about

- **Claude Desktop:** the app opens it with `--user-data-dir`, which Anthropic doesn't document. An update to Claude could change how that works.
- **Code sessions in Desktop** stay with the account they were started in.
- **The Claude that was already on this Mac** uses the MCP servers and settings in `~/.claude`, exactly as when you open it from the Dock.
- **Usage** is read from the text Claude Code prints. If that text changes, the app shows "Unavailable" instead of a guess.
- **Dia:** macOS asks once whether Claude Switcher may control it, because Dia opens a profile only that way.
- **Firefox:** if it's already open, the link opens in the profile it is showing.

## Help

Found a problem or have an idea? [Open an issue](https://github.com/ahmedkamal95/claude-account-switcher/issues). Leave out emails and account details.

## Build and test

You need Xcode. This builds the DMG for new installs and the zip that installed copies update from, both in `dist`. A release needs both files.

```bash
./scripts/build-dmg.sh
```

Set `SIGN_IDENTITY` to a Developer ID certificate and `NOTARY_PROFILE` to a `notarytool` profile for a build that opens without a warning.

| Command | What it checks |
| --- | --- |
| `swift test` | The rules: usage, alerts, accounts, launcher, updates |
| `swift run ClaudeSwitcher --check` | The real app and real Claude, with a throwaway accounts folder. It briefly opens its own Claude window |
| `./scripts/check-settings.sh` | Settings, Open at login, and updating a throwaway copy from a local feed |
| `./scripts/check-uninstall.sh` | Uninstalling a throwaway copy in an empty home folder |
| `swift run ClaudeSwitcher --demo` | Nothing: it opens the app with sample accounts |

`ClaudeSwitcher --snapshots <folder>` draws the app pictures on this page, and `scripts/make-readme-images.swift` draws the header and the install window.

## License

[MIT](LICENSE). An independent app, not made by Anthropic.
