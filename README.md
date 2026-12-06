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

```powershell
aip desktop work             # opens the Claude app as "work" (log in once)
aip desktop personal         # a second Claude window, signed in separately
aip desktop main             # your normal account
```

Each account gets its own app window, and all of them can stay open and signed in at once. Switch accounts by switching windows.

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
