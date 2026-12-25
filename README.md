  ▲ alpha  → 192.0.2.10                ████████░░░░  80/100  disk 80% · gpu 84%

# 🦘 hop

**Smarter SSH, one hop away.**

An AI-native SSH manager for macOS, Linux, and Windows (WSL).

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Windows%20%28WSL%29-lightgrey.svg)](#-requirements)
[![CI](https://img.shields.io/github/actions/workflow/status/lqxtime/hop/ci.yml?branch=main&label=CI)](https://github.com/lqxtime/hop/actions/workflows/ci.yml)
[![Bash](https://img.shields.io/badge/bash-3.2%2B-4EAA25?logo=gnubash&logoColor=white)](#-requirements)

</div>

```text
 _
| |__   ___  _ __
| '_ \ / _ \| '_ \    github.com/lqxtime/hop
| | | | (_) | |_) |   Smarter SSH, one hop away.
|_| |_|\___/| .__/    v1.2.0
            |_|
```

**hop** keeps connection profiles as plain `~/.ssh/scripts/ssh-<name>` expect scripts, stores passwords in the system keyring instead of inside the files, and puts everyday connections one keystroke away in a focused Link / Add / Monitor / Edit / Settings menu.

Once you configure an OpenAI-compatible or Anthropic endpoint, AI is available where it helps: the Add form drafts connection fields from a description, and Monitor detail explains a host's probe snapshot with concrete next steps. No provider is assumed, local credentials or passwords are never sent, and remote actions run only when you ask for them.

---

## ✨ Features

- **One command to connect** — create a password-filling SSH connection script and run it with `ssh-<name>`
- **No plaintext passwords** — scripts only reference the keyring service `hop:<name>`; passwords never appear in files or shell history
- **Full lifecycle** — link, add, edit, and remove servers from one menu; delete lives inside the edit screen
- **Detailed server form** — `Add` edits an optional description, name, host, port, user, password, and comment inline with arrow-key field navigation, not step-by-step prompts
- **Readable server list** — pickers show each script's target host and note as `host - comment`; annotate with `hop comment` or `hop create ... [comment]`
- **Searchable, pinned Link picker** — type to filter by name, host, or note; `/` searches numeric text such as IP addresses; `Tab` pins favorites; recent connections are sorted ahead of the rest
- **Legacy friendly** — existing inline-password `ssh-*` scripts work with editing, cleanup on delete, and migrate to the keyring on first save
- **Focused terminal UX** — Link / Add / Monitor / Edit / Settings main menu and `hop list` connect picker; press Enter on a script to connect directly
- **Responsive full-screen UI** — the main menu, picker, Add / Edit / Settings forms, monitor, detail and inspect views are sized to the current terminal width, redraw on resize, and truncate or window content instead of wrapping; lists separate rows with width-constrained rules
- **Mole-style status dashboard** — `hop status` and `hop monitor` use a compact colored header, section headings, flat block bars with dotted tracks, and a responsive single-host detail dashboard with inline section headings, paired vitals rows, a two-column GPU grid, top processes, and network rates; the fleet overview stays one line per server and expands the selected host into live mini-bars
- **Live dashboard** — refresh every few seconds in `hop monitor`, switch between servers, and connect with one key
- **Batch read-only inspection** — mark servers with `Space` in the monitor and press `I` to run a concise read-only brief across all marked hosts in parallel
- **Doctor** — `hop doctor` checks expect / ssh / python3 / keyring / config / scripts / state and flags legacy inline passwords without ever printing secrets
- **Practical AI assist** — `Ctrl+A` in the Add form drafts matching connection fields from plain English (partial descriptions fill only the fields they provide), and `A` in Monitor detail or `hop ai diagnose` explains a host's health snapshot and suggests next steps
- **Read-only probes** — status reads fixed metrics over your existing scripts in parallel; passwords stay in the system keyring
- **Shell completion** — bash, zsh, and fish
- **Respectful output** — honors `NO_COLOR`, `TERM=dumb`, and non-terminal runs
- **Portable core** — bash 3.2 compatible, macOS Keychain and Linux/WSL Secret Service backends

## 📋 Requirements

| Platform | Keyring backend | Install dependencies |
| --- | --- | --- |
| macOS | Keychain (`/usr/bin/security`) | `brew install expect` |
| Linux | Secret Service (`secret-tool`) | `sudo apt install expect libsecret-tools` |
| Windows (WSL) | Secret Service (`secret-tool`) | same as Linux inside WSL |

- Bash (macOS 3.2 or newer)
- `expect`
- `python3` for the AI commands (`hop ai`)
- A running Secret Service provider on Linux / WSL, such as `gnome-keyring-daemon` or KWallet. In a minimal WSL install, start one first:
  ```bash
  gnome-keyring-daemon --start --components=secrets
  ```

> [!NOTE]
> Native Windows is not supported. Use hop inside WSL.

## 📦 Install

```bash
git clone https://github.com/lqxtime/hop.git ~/Desktop/Program/hop
cd ~/Desktop/Program/hop
./install.sh
```

`install.sh` symlinks `hop` into `~/.local/bin/hop`. If that directory is not on your `PATH`, the installer prints the line to add to your shell profile (`~/.zshrc` or `~/.bashrc`). You can also skip the installer and run `./hop` directly.

### Shell completion

```bash
# zsh (after compinit)
echo 'eval "$(hop completion zsh)"' >> ~/.zshrc

# bash
echo 'eval "$(hop completion bash)"' >> ~/.bashrc

# fish
hop completion fish > ~/.config/fish/completions/hop.fish
```

## 🚀 Quick start

Run `hop` with no arguments on a terminal to open the interactive menu:

```text
 _                    │
| |__   ___  _ __     │  github.com/lqxtime/hop
| '_ \ / _ \| '_ \    │  Smarter SSH, one hop away.
| | | | (_) | |_) |   │  v1.2.0
|_| |_|\___/| .__/    │
            |_|       │
▸ 1. Link        Connect to a saved server
  2. Add         Add a server with SSH settings
  3. Monitor     Live server status dashboard
  4. Edit        Edit or remove a saved server
  5. Settings    Configure monitoring, AI, and thresholds
↑↓ Move · Enter Select · M Help · Esc Quit
```

| Key | Action |
| --- | --- |
| `↑` `↓` | Move the cursor between fields |
| `Enter` | Move to the next field |
| Typing | Edit the selected field inline; `Backspace` removes a character |
| `Ctrl+P` | Show or hide the password while editing it |
| `Ctrl+S` | Save (Add / Edit) or apply settings |
| `Ctrl+A` | Run AI Draft in the Add form |
| `Ctrl+D` | Delete the server in the Edit form (press `Y` to confirm) |
| `Ctrl+R` | Reset defaults in the Settings form |
| `Esc` | Cancel the form, or go back / quit from the current screen |
| `1`–`5` | Jump straight to a menu item |
| `M` | Show full help |

`Add`, `Edit`, and `Settings` open the same full-screen Mole-style form: solid top and bottom frame rules with dashed section rules in between, open rows, a cyan caret on the active field, and keyboard shortcuts listed at the bottom for the form's actions. `↑`/`↓` moves across fields; the action shortcuts work from any field:

```text
hop ▸ add server
──────────────────────────────────────────────────────────────────────────────
● Server ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
▸ Describe  ▏plain English, then Ctrl+A to draft
  Name      myserver
  Host      192.168.1.100
  Port      22
  User      liuqianxi
  Password  stored in the system keyring
  Comment   optional note
──────────────────────────────────────────────────────────────────────────────
↑↓ Move · Enter Next · Ctrl+S Save · Ctrl+A AI Draft · Esc Cancel
```

- **Add** starts with empty fields; defaults are `port 22` and your login user. Fields are `Describe`, `Name`, `Host`, `Port`, `User`, `Password`, and `Comment`.
- **AI Draft** (`Ctrl+A`) fills whichever of `Name`, `Host`, `Port`, `User`, and `Comment` the `Describe` text provides using your configured AI provider; omitted fields keep their current value and the form reports anything still needed. It never fills or changes `Password`; review the fields and enter the password before saving. The draft stays in the same form, so nothing is saved until you press `Ctrl+S`.
- **Password** is masked while typing; press `Ctrl+P` on the password field to show or hide it. It is stored in the system keyring under `hop:<name>`.
- **Edit** loads the saved host, port, user, and comment; leaving Password blank keeps the current credential. Press `Ctrl+D` to delete the server after a `Y` confirmation.
- Validation errors appear inline above the footer hints; nothing is written until the form passes validation.

On non-terminal runs (pipes, scripts), `hop` prints help instead of the menu.

`hop list` opens a searchable connect picker on a terminal: type letters to filter by name, host, or note; press `/` first to search numeric text such as an IP address; `Tab` pins or unpins the highlighted script; `↑`/`↓` move, `Enter` connects, `1`–`N` connect directly by original index when not searching, and `Esc` returns. `Backspace` edits or clears the search. Favorites are pinned to the top and recent connections follow them; each row shows the target host and note as `host - comment`, with dashed rules between rows inside solid top and bottom frame rules. Piped or non-terminal output prints a plain list.

Set or update a note with `hop comment <index|name> "text"`; `hop comment <index|name> --clear` removes it. Notes are stored in the script as `# hop-comment: ...` and survive backup, restore, and editing.

Or use subcommands directly:

```bash
hop create myserver user 192.168.1.100 --port 2222 "Test box"   # create a script with an optional note
hop comment myserver "Primary staging box"          # set or update the note
hop list                                            # select a server and connect
~/.ssh/scripts/ssh-myserver                         # connect
```

Add `~/.ssh/scripts` to `PATH` to run `ssh-myserver` directly from any directory.

```text
$ hop list

hop ▸ SSH Scripts                                                   2 scripts
──────────────────────────────────────────────────────────────────────────────
▸ ★  2. gpu             192.0.2.20:65022 - GPU training box
─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
     1. web             192.0.2.10 - Public web server
──────────────────────────────────────────────────────────────────────────────
↑↓ Move · Enter Connect · Tab Pin · / Search · Esc Back
```

Favorites and recent names are stored in `favorites` and `recent` next to the settings file (`~/.config/hop` by default; override the directory with `HOP_STATE_DIR`).

## 🤖 AI drafts and host diagnosis

Natural-language creation is opt-in and provider-explicit. Configure an OpenAI-compatible or Anthropic endpoint in the interactive **Settings** form (AI provider, endpoint, model, and API key fields), or from the CLI first:

```bash
hop settings set ai_provider openai          # or: anthropic
hop settings set ai_endpoint http://127.0.0.1:8000/v1
hop settings set ai_model qwen3-32b
hop ai key set                               # hidden input; stored in the system keyring as hop:_ai_key
```

In the Settings form, the `AI API key` field sets or replaces the key in the system keyring; leave it blank to keep the current key. Use `hop ai key clear` to remove it. The key is optional only when the endpoint is a loopback address.

`HOP_AI_PROVIDER`, `HOP_AI_ENDPOINT`, `HOP_AI_MODEL`, and `HOP_AI_API_KEY` override the saved configuration for one run. There is no default provider or silent fallback. `hop ai status` shows the active provider, endpoint, model, and API key source without printing the key.

```bash
hop ai plan "A100 box at 10.1.4.103, login root, port 2222, name a100, training server"
hop ai create "Internal web box at 192.0.2.10, user deploy, port 2222, note staging"
hop ai diagnose A100
```

- `hop ai plan` validates the AI draft and prints it without writing anything.
- `hop ai create` previews the draft, asks for explicit `y` confirmation, then prompts for the password like `hop create` and stores it in the keyring. It refuses to overwrite an existing connection.
- In the `Add` form, type a plain-English server description into `Describe` and press `Ctrl+A` (AI Draft). The provider fills whichever of `Name`, `Host`, `Port`, `User`, and `Comment` the description provides; fields it omits keep their current value, and the form reports anything still needed. `Password` is never filled or changed, and nothing is saved until you press `Ctrl+S`.
- In Monitor detail, press `A` to diagnose the selected host. The request contains only that host's name, probe status, health issues, and metric snapshot (or the failure reason when offline), and the result opens in a scrollable view; `R` re-runs and `Esc` returns. `hop ai diagnose <name|index>` provides the same diagnosis from the CLI.
- `hop ai plan` and `hop ai create` require the AI draft to include all of `name`, `user`, `host`, and `port`; partial drafts or invalid values fail with a clear error instead of being guessed or saved. Provider errors redact the API key if it appears in the response body.
- Endpoints on `localhost`, `127.0.0.1`, or `::1` may run without an API key (useful for local vLLM or Ollama-compatible servers). Remote endpoints require a key from the keyring or `HOP_AI_API_KEY`.
- Existing credentials, passwords, and local script data are never sent. Keep passwords and tokens out of descriptions and host names.

## 📊 Server monitoring

`hop status` runs a fixed read-only probe through each connection script in parallel and renders the fleet health:

```text
Status  Health ● 80/100  2 servers · 1 online · 1 warning · 1 offline
──────────────────────────────────────────────────────────────────────────────
● Servers ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  ▲ alpha  → 192.0.2.10                ████████░░░░  80/100  disk 80% · gpu 84%
─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  ✕ web    → 192.0.2.11                ░░░░░░░░░░░░  offline  Connection failed

hop monitor for live view · hop status <name> for details
```

In `hop monitor`, moving the cursor to a host reveals its live metric mini-bars on the line below; one-shot `hop status` keeps every host to a single line. Server rows are separated by a dashed rule sized to the terminal width, framed by solid rules at the top and bottom of the screen, and the monitor redraws on resize so rules and columns never wrap.

Open one server for the detail dashboard. A hero status line with a right-aligned clock and a wrapped meta line sit above a hairline rule; metric sections run full width with their headings aligned in the left gutter, paired vitals rows, a two-column GPU grid, aligned process columns, and network rates, with dashed rules separating the system, GPU, and process blocks:

```text
Status  Health ◆ 40/100  cpu 81% · disk 88% · gpu 100%      10:08:01 · live 5s
ytaicv · 10.1.4.103 · 64 cores · up 668d 0h · RAM 503.5 GB · 8× GPU
──────────────────────────────────────────────────────────────────────────────
● CPU       Total   ██████░░ 81.0%   Load   44.85 / 47.14 / 45.45
▣ Memory    Used    ██░░░░░░  20%   Free   ██████░░  80%
            Total   503.5 GB · avail 404.5 GB · cache 297.5 GB
            Swap    ██████░░ 73.5% · 194.0 GB / 264.0 GB
▤ Disk      Usage   ███████░ 88%   / 11.1 TB / 13.6 TB · 3 mounts
            I/O     sampling...
─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
▣ GPU       8× NVIDIA A100-PCIE-40GB
  GPU0  ████████  98%  35/40G  76°C      GPU1  ░░░░░░░░   0%  1/40G  34°C
  GPU2  ░░░░░░░░   0%  1/40G  35°C       GPU3  ████████ 100%  35/40G  76°C
  GPU4  ████████  98%  35/40G  76°C      GPU5  ████████  99%  35/40G  75°C
  GPU6  ░░░░░░░░   0%  1/40G  35°C       GPU7  ████████ 100%  35/40G  76°C
─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
* Processes
  #1  ████████ 258.0%   1.9 GB  python3
  #2  ████████ 255.0%   1.9 GB  python3
  #3  ████████ 255.0%   2.0 GB  python3
⇅ Network   Rates   sampling...
```

```bash
hop status alpha          # detailed dashboard for one server
hop status --json         # machine-readable metrics for scripts/dashboards
hop monitor               # live overview; default refresh interval from hop settings (5s)
hop monitor --interval 3 alpha   # live detail view for one server
```

`hop monitor` keys:

| Key | Action |
| --- | --- |
| `↑` `↓` / `j` `k` | Move selection (scroll in the inspection view) |
| `Space` | Mark or unmark the selected server for batch inspection (overview) |
| `I` | Inspect all marked servers with a fixed read-only brief |
| `Enter` / `Tab` | Open detail or return to the overview |
| `←` `→` | Switch servers in detail view |
| `C` | Connect with the selected ssh script |
| `A` | Diagnose the selected host with AI (detail view; sends only its probe snapshot) |
| `R` | Refresh immediately; re-run inspection in the inspection view |
| `Esc` | Go back; quits from the overview |

Batch inspection runs a concise read-only report per marked host (`Host`, `Uptime`, `Load`, `Memory`, `Disk`, `Top CPU`, and `GPU` when present). Marked hosts show a green `✓`, and inspection uses the same parallel limit and timeout as probes; failures are reported per host without hiding results from the others. The inspection view supports `↑`/`↓` scrolling, `R` to re-run, and `Esc` to return to the overview.

How it works:

- Each probe is read-only and runs `hostname`, `/proc` counters, `df`, `ps`, and optional `nvidia-smi`; nothing is changed on the server.
- `hop monitor` opens immediately and probes every host in the background (up to `status_parallel`, default 8, configured in `hop settings`); rows update as each server responds and the interface stays responsive to keys while probes or refreshes are running.
- Existing `ssh-*` scripts supply the connection; passwords are read from the system keyring (or the legacy inline password) and never printed.
- Network and disk I/O rates appear after the second sample; the first sample shows `sampling...`.
- Health starts at 100 and drops for metrics crossing the warning (`70%`) and critical (`85%`) thresholds. Both thresholds are configurable in `hop settings`. The header shows overall health and fleet counts; critical, warning, offline, and clear states use distinct glyphs and colors, and bars use green / yellow / red thresholds.
- Offline hosts show an explicit reason (host key changed, authentication failed, connection failed, timeout, missing credential, etc.) instead of a blank row.

## ⚙️ Settings

Persistent settings live in `~/.config/hop/config` (override the path with `HOP_CONFIG_FILE`). Environment variables override saved values for that run. Change them from the main menu (**Settings**) or from the CLI:

```bash
hop settings                              # show current values and sources
hop settings set status_parallel 4        # limit concurrent probes
hop settings set monitor_interval 10      # default live refresh interval
hop settings reset                        # restore defaults
```

```text
● Settings ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  Parallel probes     8 hosts    default
  Probe timeout       8 seconds  default
  Monitor interval    5 seconds  default
  Warning threshold   70%        default
  Critical threshold  85%        default
  AI provider         not set    default
  AI endpoint         not set    default
  AI model            not set    default

  Config file         /home/user/.config/hop/config
```

| Key | Default | Range | Controls |
| --- | --- | --- | --- |
| `status_parallel` | `8` | 1–64 | Maximum concurrent status probes |
| `probe_timeout` | `8` | 1–120 | Seconds allowed for each probe |
| `monitor_interval` | `5` | 1–3600 | Default monitor refresh interval |
| `warn_pct` | `70` | 1–99 | Warning threshold percentage |
| `crit_pct` | `85` | 1–100 | Critical threshold; must be greater than `warn_pct` |
| `ai_provider` | empty | `openai`, `anthropic`, or empty | AI provider for drafts and diagnosis |
| `ai_endpoint` | empty | `http(s)://...` or empty | AI API base URL (loopback may run keyless) |
| `ai_model` | empty | single token or empty | AI model name |

The interactive Settings form edits both the monitoring fields and the AI section (`AI provider`, `AI endpoint`, `AI model`, and `AI API key`). `Ctrl+S` validates and saves, `Ctrl+R` resets the fields to defaults, and `Esc` cancels; each value is validated before writing and out-of-range values or `crit_pct <= warn_pct` are rejected, while invalid config or environment values fail with a clear error instead of being silently replaced. The AI API key field stores the key in the system keyring and leaving it blank keeps the current key; the key is never written to the config file. The same settings and key can be managed from the CLI with `hop settings set ai_*` and `hop ai key set`.

## 🩺 Doctor

```bash
hop doctor
```

`hop doctor` checks the bash / expect / ssh / python3 tools, the keyring backend, config file, favorite and recent lists, the scripts directory and permissions, each script's target metadata and credential style, and all settings. Any failure exits with status 1; warnings (for example legacy inline passwords or directory mode not 700) do not fail the command. Passwords are never printed.

## 🛠 Commands

| Command | Description |
| --- | --- |
| `create <name> <user> <host> [comment] [--port N]` | Create a connection script with an optional note and port; password is prompted and saved in the system keyring |
| `list` / `ls` | List scripts with host and note; `Enter` connects to the selected server (plain list when piped) |
| `edit` / `vi` / `nano` `<index\|name>` | Edit a script in `$EDITOR` (default: nano) |
| `delete` / `rm` / `del` `<index\|name>` | Delete a script and its stored credential |
| `comment` / `note` `<index\|name> [text\|--clear]` | Show or set the script note displayed in pickers |
| `status [--json] [name\|index]` | Show one-shot visualized server health and details |
| `monitor [--interval N] [name\|index]` | Open the live server monitor dashboard |
| `doctor` | Check environment, keyring, scripts, settings, and state |
| `settings [set <key> <value>\|reset]` | Show or update persistent settings |
| `ai <create\|plan\|diagnose\|status\|key>` | Draft connections, diagnose a host's probe snapshot, and manage the AI key/config |
| `backup` / `bak` | Back up all scripts to `~/.ssh/scripts_backup_<timestamp>` |
| `restore <backup-dir>` | Restore from a backup (only `~/.ssh/scripts_backup_*` accepted) |
| `completion <bash\|zsh\|fish>` | Print the completion script for a shell |
| `help [command]` | Show help |
| `version` | Show version |

Indexes from `list` work with `edit` / `delete`, for example `hop delete 1`. Every subcommand supports `-h` / `--help`.

## 🔐 Credential storage

Passwords are stored in the platform keyring backend, never in the script files:

| Platform | Backend | Command |
| --- | --- | --- |
| macOS | Keychain | `/usr/bin/security add-generic-password` / `find-generic-password` / `delete-generic-password` |
| Linux / WSL | Secret Service (libsecret) | `secret-tool store` / `lookup` / `clear` |

- **Service** — `hop:<name>`
- **Account** — current login user (`$USER`)
- **macOS browse** — search `hop:` in Keychain Access
- **macOS remove manually** — `security delete-generic-password -a "$USER" -s "hop:<name>"`
- **Linux / WSL remove manually** — `secret-tool clear service "hop:<name>" username "$USER"`

Each generated script reads the password at run time from the `hop:<name>` service using the backend of the platform it was created on. `hop delete` removes the matching credential too. If no credential exists, the script is treated as a legacy inline-password script and no error is raised.

> [!TIP]
> Moving a generated script to another operating system? Run `hop create <name> <user> <host>` on the target machine so the script uses that platform's keyring backend.

## ⚙️ Environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `HOP_SCRIPTS_DIR` | `~/.ssh/scripts` | Directory holding connection scripts |
| `HOP_SSH_DIR` | `~/.ssh` | Directory holding backup folders |
| `HOP_CONFIG_FILE` | `~/.config/hop/config` | Path to the persistent settings file |
| `HOP_STATE_DIR` | directory of `HOP_CONFIG_FILE` | Directory holding `favorites` and `recent` lists |
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | Path to the expect binary |
| `HOP_SECURITY_BIN` | `/usr/bin/security` | Path to the macOS Keychain tool (overridable for tests) |
| `HOP_SSH_BIN` | `/usr/bin/ssh` | Path to the ssh binary used by status probes |
| `HOP_REMOTE_TIMEOUT` | `8` | Seconds allowed for each status probe (`probe_timeout`) |
| `HOP_MONITOR_INTERVAL` | `5` | Default monitor refresh interval (`monitor_interval`) |
| `HOP_STATUS_PARALLEL` | `8` | Maximum concurrent status probes (`status_parallel`) |
| `HOP_STATUS_WARN_PCT` | `70` | Warning threshold for CPU, memory, disk, and GPU meters (`warn_pct`) |
| `HOP_STATUS_CRIT_PCT` | `85` | Critical threshold for CPU, memory, disk, and GPU meters (`crit_pct`) |
| `HOP_AI_PROVIDER` | empty | AI provider (`openai` or `anthropic`) for drafts and diagnosis |
| `HOP_AI_ENDPOINT` | empty | AI API base URL for drafts and diagnosis |
| `HOP_AI_MODEL` | empty | AI model name for drafts and diagnosis |
| `HOP_AI_API_KEY` | unset | AI API key override for one run; otherwise the keyring service `hop:_ai_key` is used |
| `HOP_SECRET_TOOL_BIN` | auto-detected `secret-tool` | Path to `secret-tool` on Linux / WSL |
| `NO_COLOR` | unset | Disable colored output when non-empty |

## 📁 Layout

```text
hop/
├── hop                     # Entry point: path resolution and command routing
├── install.sh              # Install (symlink into ~/.local/bin)
├── lib/
│   ├── core/
│   │   ├── base.sh         # Constants, platform detection, palette, icons, validation, discovery, metadata
│   │   ├── common.sh       # Single loading entry
│   │   ├── ai_request.py   # Provider request helper for drafts and host diagnosis
│   │   ├── format.sh       # Uptime, storage, percentage, and rate formatting
│   │   ├── input.sh        # Raw key decoding, UTF-8 input, navigation keys
│   │   ├── keyring.sh      # System keyring backends (macOS Keychain, Linux secret-tool)
│   │   ├── log.sh          # log_* / die
│   │   ├── prefs.sh        # Favorites and recent connection persistence
│   │   ├── remote.sh       # Read-only remote probe, diagnostics, and command execution
│   │   ├── remote_exec.exp # Non-interactive expect runner (password prompt handling)
│   │   ├── settings.sh     # Persistent settings load, validation, and save
│   │   ├── status_data.sh  # Per-host state arrays and blocking probe collection
│   │   ├── diag_async.sh   # Background workers for monitor batch inspection
│   │   ├── status_async.sh # Background probe workers and polling for monitor
│   │   ├── status_parse.sh # Probe output parser
│   │   ├── status_health.sh # Health scores, levels, and issue labels
│   │   ├── status_lanes.sh # Detail row primitives and CPU/Memory/Disk sections
│   │   ├── status_workload.sh # GPU grid, processes, and network sections
│   │   ├── status_render.sh # Mole-style header and one-line host rows
│   │   ├── status_detail_header.sh # Detail hero line and meta line packing
│   │   ├── status_detail.sh # Responsive single-server detail dashboard
│   │   ├── ui.sh           # banner, help, version
│   │   └── visual.sh       # Flat bars, section leaders, terminal sizing, side-by-side layout
│   └── commands/           # create / ai / ai_diagnose / list / picker / edit / delete / form / form_render / form_flow / comment / status / monitor / doctor / settings / backup / restore / completion / menu
└── tests/
    └── smoke.sh            # Sandbox smoke tests
```

## ✅ Tests

```bash
bash tests/smoke.sh
```

Tests run in a temporary directory with `HOP_SCRIPTS_DIR`, `HOP_SSH_DIR`, and `HOP_CONFIG_FILE` pointed at a sandbox, so they never touch real connection scripts, settings, or the system keyring.

## 🗺 Roadmap

Natural-language connection drafts and single-host AI diagnosis are available with explicit provider configuration. Next up:

- **Credential insights** — spot stale connections, inline-password scripts, and items ready to move into the system keyring
- **Ops copilot** — suggest actionable next steps across batch inspection results

## 📄 License

MIT — see [LICENSE](LICENSE).
