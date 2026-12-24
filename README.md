# aip — AI Profile Switcher

Switch between multiple accounts of your AI coding tools (Claude Code, Codex, Gemini CLI, and more) **without ever logging out**, the way you switch accounts in Google or Instagram.

Each profile keeps its login in its own folder. Log in once per profile, then switch instantly. You can even run two accounts side by side in different terminals.

## Features

- 🔀 Instant switching between accounts, no logout/login dance
- 🧠 Built-in support for **Claude Code**, **OpenAI Codex**, and **Gemini CLI**
- 🧰 A generic `any` mode for other AI CLIs (aider, etc.)
- 🌐 A `web` mode that opens isolated browser profiles for claude.ai, ChatGPT, and other sites
- 🪶 One PowerShell file, no dependencies, and no credentials ever touched by the script

## Install

Requires Windows with PowerShell 5.1+ (or PowerShell 7).

```powershell
git clone https://github.com/GittohubbonoAkuma/ai-profile-switcher.git
cd ai-profile-switcher
.\aip.ps1 list
```

To use `aip` from anywhere, put the folder on your `PATH`, or add this to your PowerShell profile (`notepad $PROFILE`):

```powershell
Set-Alias aip "C:\path\to\ai-profile-switcher\aip.ps1"
```

If scripts are blocked, allow local scripts for your user:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

## Claude desktop app: multiple accounts

Run `aip setup-login` once. After that there is nothing to type: open **Claude accounts** from the Start menu (or pin it to the taskbar) and click an account. Each account runs in its own full Claude window, side by side. **+ Add account** adds another.

The same things as commands:

```powershell
aip switch work              # Claude restarts as "work" (new account: sign in once)
aip switch main              # back to your first account, still signed in
aip open work                # run a saved account in its own window, next to the main one
aip close work               # close that window
aip setup-login              # one time: let sign-in links go to any open account
aip sync-mcp                 # give every account every MCP server (also automatic)
aip current                  # which account is active, and which are saved
aip shortcut work            # Start-menu shortcut that opens that account
```

The Claude app supports only one account at a time, so aip swaps accounts: it closes the app, renames the current account's data folder aside, renames the chosen one into place and reopens the app. Renaming is instant, nothing is copied, and no account is ever logged out. Large shared downloads (`vm_bundles`, `claude-code`) stay with the active account so they aren't downloaded again.

Once an account has signed in (via `aip switch`), `aip open <name>` runs it in a separate window at the same time as the main one, and `aip switch` reopens it afterwards. MCP servers are merged across all accounts on every switch and open, so each account has every server (the old config is kept as `claude_desktop_config.json.aip-bak`).

Windows normally sends every `claude://` sign-in link to the main window. Run `aip setup-login` once and choose **aip** for CLAUDE in the Settings page it opens. After that, when a sign-in comes back from the browser and more than one account is open, aip asks which account it is for. To undo it, choose Claude again on the same Settings page.

Notes:
- Switching closes every Claude window and reopens the background ones, because they share program files with the main window. If a folder is still in use, nothing is changed and aip tells you, so finish or pause running Claude Code sessions first.
- Each account keeps its own chats, sessions and settings.
- A log of switches is kept in `~/.aip/switch.log`.

## Usage

```powershell
aip add work claude          # create a Claude Code profile
aip add personal claude
aip run work                 # launch Claude Code as "work" (log in the first time)
aip run personal             # launch as "personal", with no logout needed

aip add codex2 codex         # OpenAI Codex profile
aip add gem gemini           # Gemini CLI profile
aip add other any            # any other CLI
aip run other aider          # run any command inside that profile

aip add chat web             # isolated browser profile
aip web chat https://chatgpt.com

aip shell work               # open a terminal with the profile active
aip list                     # show profiles (* = active in this shell)
aip remove work              # delete a profile and its saved login
```

Extra arguments are passed through: `aip run work --continue`.

## How it works

Most AI CLIs read their login and settings from a folder chosen by an environment variable. `aip` points that variable at a per-profile folder under `~/.aip/<profile>` before launching the tool:

| Tool        | Variable set                 |
|-------------|------------------------------|
| `claude`    | `CLAUDE_CONFIG_DIR`          |
| `codex`     | `CODEX_HOME`                 |
| `gemini`    | `GEMINI_CLI_HOME`            |
| `any`       | `HOME` and `USERPROFILE`     |
| `web`       | Chrome/Edge `--user-data-dir`|

The variables are only set for the launched process, so your global setup is never changed.

## Security

- `aip` never reads, stores, or sends passwords or tokens. Each tool handles its own login as usual.
- Saved logins live in `~/.aip/`. Treat that folder like any credentials folder and don't share or commit it.

## Contributing

Issues and pull requests are welcome. Ideas: macOS/Linux (bash) version, more built-in tools, a tray-menu UI.

## License

[MIT](LICENSE)
