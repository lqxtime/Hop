# hop

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform: macOS, Linux, Windows (WSL)](https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Windows%20(WSL)-lightgrey.svg)](#requirements)

```
 _
| |__   ___  _ __
| '_ \ / _ \| '_ \
| | | | (_) | |_) |
|_| |_|\___/| .__/  Smarter SSH, one hop away.
            |_|
```

**hop** is an AI-native SSH manager for macOS, Linux, and Windows (via WSL). Connection profiles stay as plain `~/.ssh/scripts/ssh-<name>` expect scripts, passwords live in the system keyring instead of inside the files, and a mole-style interactive menu keeps everyday connections one keystroke away.

AI is where hop is heading: creating connections from natural language, explaining failed logins, and surfacing stale or risky credentials. This release focuses on the foundation — script management, system keyring security, and a fast terminal workflow.

## Features

- Create a password-filling SSH connection script in one command; the password is entered through the system keyring (macOS Keychain, Linux / WSL Secret Service)
- Scripts only reference the credential service `hop:<name>`; passwords never appear in files or shell history
- Full lifecycle: list, show (masked by default), edit, delete, backup, restore
- Works with legacy inline-password `ssh-*` scripts: masked display, editing, and cleanup on delete
- Shell completion for bash, zsh, and fish
- Respects `NO_COLOR`, `TERM=dumb`, and non-terminal output
- Requires only bash (macOS 3.2 compatible), `expect`, and the platform keyring tool

## Requirements

- macOS, Linux, or Windows via WSL (native Windows is not supported)
- `expect` (`brew install expect` on macOS, `apt install expect` on Debian/Ubuntu)
- Keyring tool:
  - macOS: built-in Keychain (`/usr/bin/security`), nothing to install
  - Linux / WSL: `secret-tool` from libsecret (`apt install libsecret-tools`) and a running Secret Service provider (for example `gnome-keyring-daemon` or KWallet). In a minimal WSL install, start the provider first: `gnome-keyring-daemon --start --components=secrets`

## Install

```bash
git clone https://github.com/lqxtime/hop.git ~/Desktop/Program/hop
cd ~/Desktop/Program/hop
./install.sh
```

`install.sh` symlinks `hop` into `~/.local/bin/hop`; if that directory is not on your `PATH`, the script prints the line to add to your shell profile (`~/.zshrc` or `~/.bashrc`). You can also skip the installer and run `./hop` directly.

### Shell completion

```bash
# zsh (after compinit)
echo 'eval "$(hop completion zsh)"' >> ~/.zshrc

# bash
echo 'eval "$(hop completion bash)"' >> ~/.bashrc

# fish
hop completion fish > ~/.config/fish/completions/hop.fish
```

## Quick start

Run `hop` with no arguments to open the interactive menu:

```text
██╗  ██╗ ██████╗ ██████╗
██║  ██║██╔═══██╗██╔══██╗
███████║██║   ██║██████╔╝  github.com/lqxtime/hop
██╔══██║██║   ██║██╔═══╝   Smarter SSH, one hop away.
██║  ██║╚██████╔╝██║
╚═╝  ╚═╝ ╚═════╝ ╚═╝

➤ 1. Create      Create a new connection script
  2. List        List all scripts
  3. Show        Show script content
  4. Edit        Edit a script
  5. Delete      Delete a script and its stored credential

↑↓  |  Enter  |  M More  |  V Version  |  Q Quit
```

`↑↓` / `j` / `k` move the cursor, `Enter` runs the item, number keys jump straight to an item, `M` shows full help, `V` shows the version, and `Q` quits. Show / Edit / Delete open a script picker first. On non-terminal runs (pipes, scripts), `hop` prints help instead of the menu.

Or use subcommands directly:

```bash
hop create myserver user 192.168.1.100   # create a script; password prompts via system keyring
hop list                                 # list all scripts
~/.ssh/scripts/ssh-myserver              # connect
```

Add `~/.ssh/scripts` to `PATH` to run `ssh-myserver` directly.

```text
$ hop list

SSH Scripts (2)

  ➤ 1. ssh-A100
  ➤ 2. ssh-x60

  • Total: 2 script(s)
```

## Commands

| Command | Description |
| --- | --- |
| `create <name> <user> <host>` | Create a connection script; password is prompted and saved in the system keyring |
| `list` / `ls` | List all scripts |
| `show` / `cat` `<index\|name> [--reveal]` | Show script content, masked by default |
| `edit` / `vi` / `nano` `<index\|name>` | Edit a script in `$EDITOR` (default: nano) |
| `delete` / `rm` / `del` `<index\|name>` | Delete a script and its stored credential |
| `backup` / `bak` | Back up all scripts to `~/.ssh/scripts_backup_<timestamp>` |
| `restore <backup-dir>` | Restore from a backup (only `~/.ssh/scripts_backup_*` accepted) |
| `completion <bash\|zsh\|fish>` | Print the completion script for a shell |
| `help [command]` | Show help |
| `version` | Show version |

Indexes from `list` work with `show` / `edit` / `delete`, for example `hop delete 1`. Every subcommand supports `-h` / `--help`.

## Credential storage

Passwords are stored in the platform keyring backend, never in the script files:

| Platform | Backend | Command |
| --- | --- | --- |
| macOS | Keychain | `/usr/bin/security add-generic-password` / `find-generic-password` / `delete-generic-password` |
| Linux / WSL | Secret Service (libsecret) | `secret-tool store` / `lookup` / `clear` |

- Service: `hop:<name>`
- Account: current login user (`$USER`)
- macOS browse: search `hop:` in Keychain Access
- macOS remove manually: `security delete-generic-password -a "$USER" -s "hop:<name>"`
- Linux / WSL remove manually: `secret-tool clear service "hop:<name>" username "$USER"`

Each generated script reads the password at run time from the `hop:<name>` service using the backend of the platform it was created on. `hop delete` removes the matching credential too. If no credential exists, the script is treated as a legacy inline-password script and no error is raised.

## Environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `HOP_SCRIPTS_DIR` | `~/.ssh/scripts` | Directory holding connection scripts |
| `HOP_SSH_DIR` | `~/.ssh` | Directory holding backup folders |
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | Path to the expect binary |
| `HOP_SECRET_TOOL_BIN` | auto-detected `secret-tool` | Path to `secret-tool` on Linux / WSL |
| `NO_COLOR` | unset | Disable colored output when non-empty |

## Layout

```
hop/
├── hop                     # Entry point: path resolution and command routing
├── install.sh              # Install (symlink into ~/.local/bin)
├── lib/
│   ├── core/
│   │   ├── base.sh         # Constants, platform detection, palette, icons, validation, script discovery
│   │   ├── common.sh       # Single loading entry
│   │   ├── keyring.sh      # System keyring backends (macOS Keychain, Linux secret-tool)
│   │   ├── log.sh          # log_* / die
│   │   └── ui.sh           # banner, help, version
│   └── commands/           # create / list / show / edit / delete / backup / restore / completion / menu
└── tests/
    └── smoke.sh            # Sandbox smoke tests
```

## Tests

```bash
bash tests/smoke.sh
```

Tests run in a temporary directory with `HOP_SCRIPTS_DIR` / `HOP_SSH_DIR` pointed at a sandbox, so they never touch real connection scripts or the system keyring.

## Roadmap

hop is building toward an AI-native SSH workflow on top of a solid connection manager:

- Natural-language connections: describe the server, user, and purpose; hop drafts and validates the script
- Failure diagnosis: explain timeouts, auth failures, and host-key changes with concrete fixes
- Credential insights: spot stale connections, inline-password scripts, and items ready to move into the system keyring
- Ops copilot: check fleet health in batches and suggest actionable next steps

## License

MIT — see [LICENSE](LICENSE).
