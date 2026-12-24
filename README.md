<div align="center">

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
|_| |_|\___/| .__/    v1.0.0
            |_|
```

**hop** keeps connection profiles as plain `~/.ssh/scripts/ssh-<name>` expect scripts, stores passwords in the system keyring instead of inside the files, and puts everyday connections one keystroke away in a mole-style interactive menu.

AI is where hop is heading: creating connections from natural language, explaining failed logins, and surfacing stale or risky credentials. This release focuses on the foundation — script management, system keyring security, and a fast terminal workflow.

---

## ✨ Features

- **One command to connect** — create a password-filling SSH connection script and run it with `ssh-<name>`
- **No plaintext passwords** — scripts only reference the keyring service `hop:<name>`; passwords never appear in files or shell history
- **Full lifecycle** — create, list, show (masked by default), edit, delete, backup, and restore
- **Readable server list** — pickers show each script's target host and note as `host - comment`; annotate with `hop comment` or `hop create ... [comment]`
- **Legacy friendly** — existing inline-password `ssh-*` scripts work with masked display, editing, and cleanup on delete
- **Fast terminal UX** — mole-style interactive menu and `hop list` connect picker; press Enter on a script to connect directly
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
 _
| |__   ___  _ __
| '_ \ / _ \| '_ \    github.com/lqxtime/hop
| | | | (_) | |_) |    Smarter SSH, one hop away.
|_| |_|\___/| .__/    v1.0.0
            |_|

➤ 1. Create      Create a new connection script
  2. List        List scripts and connect
  3. Show        Show script content
  4. Edit        Edit a script
  5. Delete      Delete a script and its stored credential

↑↓  |  Enter  |  M More  |  Q Quit
```

| Key | Action |
| --- | --- |
| `↑` `↓` / `j` `k` | Move the cursor |
| `Enter` | Run the selected item |
| `1`–`5` | Jump straight to an item |
| `M` | Show full help |
| `Q` | Quit |

Show, Edit, and Delete open a script picker first. On non-terminal runs (pipes, scripts), `hop` prints help instead of the menu.

`hop list` opens an arrow-key connect picker on a terminal: `↑`/`↓` move, `1`–`N` connect directly, `Enter` connects the highlighted script, and `Q` quits. Each row shows the target host and note as `host - comment`. Piped or non-terminal output prints a plain list.

Set or update a note with `hop comment <index|name> "text"`; `hop comment <index|name> --clear` removes it. Notes are stored in the script as `# hop-comment: ...` and survive backup, restore, and editing.

Or use subcommands directly:

```bash
hop create myserver user 192.168.1.100 "Test box"   # create a script with an optional note
hop comment myserver "Primary staging box"          # set or update the note
hop list                                            # select a server and connect
~/.ssh/scripts/ssh-myserver                         # connect
```

Add `~/.ssh/scripts` to `PATH` to run `ssh-myserver` directly from any directory.

```text
$ hop list

SSH Scripts (2)

➤ 1. ssh-web  192.0.2.10 - Public web server
  2. ssh-gpu  192.0.2.20:65022 - GPU training box

  ↑↓  |  Enter Connect  |  Q Quit
```

## 🛠 Commands

| Command | Description |
| --- | --- |
| `create <name> <user> <host> [comment]` | Create a connection script with an optional note; password is prompted and saved in the system keyring |
| `list` / `ls` | List scripts with host and note; `Enter` connects to the selected server (plain list when piped) |
| `show` / `cat` `<index\|name> [--reveal]` | Show script content, masked by default |
| `edit` / `vi` / `nano` `<index\|name>` | Edit a script in `$EDITOR` (default: nano) |
| `delete` / `rm` / `del` `<index\|name>` | Delete a script and its stored credential |
| `comment` / `note` `<index\|name> [text\|--clear]` | Show or set the script note displayed in pickers |
| `backup` / `bak` | Back up all scripts to `~/.ssh/scripts_backup_<timestamp>` |
| `restore <backup-dir>` | Restore from a backup (only `~/.ssh/scripts_backup_*` accepted) |
| `completion <bash\|zsh\|fish>` | Print the completion script for a shell |
| `help [command]` | Show help |
| `version` | Show version |

Indexes from `list` work with `show` / `edit` / `delete`, for example `hop delete 1`. Every subcommand supports `-h` / `--help`.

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
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | Path to the expect binary |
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
│   │   ├── keyring.sh      # System keyring backends (macOS Keychain, Linux secret-tool)
│   │   ├── log.sh          # log_* / die
│   │   └── ui.sh           # banner, help, version
│   └── commands/           # create / list / show / edit / delete / comment / backup / restore / completion / menu
└── tests/
    └── smoke.sh            # Sandbox smoke tests
```

## ✅ Tests

```bash
bash tests/smoke.sh
```

Tests run in a temporary directory with `HOP_SCRIPTS_DIR` / `HOP_SSH_DIR` pointed at a sandbox, so they never touch real connection scripts or the system keyring.

## 🗺 Roadmap

hop is building toward an AI-native SSH workflow on top of a solid connection manager:

- **Natural-language connections** — describe the server, user, and purpose; hop drafts and validates the script
- **Failure diagnosis** — explain timeouts, auth failures, and host-key changes with concrete fixes
- **Credential insights** — spot stale connections, inline-password scripts, and items ready to move into the system keyring
- **Ops copilot** — check fleet health in batches and suggest actionable next steps

## 📄 License

MIT — see [LICENSE](LICENSE).
