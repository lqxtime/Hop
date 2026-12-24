# hop

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform: macOS](https://img.shields.io/badge/platform-macOS-lightgrey.svg)](#requirements)

```
 _
| |__   ___  _ __
| '_ \ / _ \| '_ \
| | | | (_) | |_) |
|_| |_|\___/| .__/  Smarter SSH, one hop away.
            |_|
```

**hop** is an AI-native SSH manager for macOS. Connection profiles stay as plain `~/.ssh/scripts/ssh-<name>` expect scripts, passwords live in the macOS Keychain instead of inside the files, and a mole-style interactive menu keeps everyday connections one keystroke away.

AI is where hop is heading: creating connections from natural language, explaining failed logins, and surfacing stale or risky credentials. This release focuses on the foundation — script management, Keychain security, and a fast terminal workflow.

## Features

- Create a password-filling SSH connection script in one command; the password is entered through the macOS Keychain
- Scripts only reference the Keychain service `hop:<name>`; passwords never appear in files or shell history
- Full lifecycle: list, show (masked by default), edit, delete, backup, restore
- Works with legacy inline-password `ssh-*` scripts: masked display, editing, and cleanup on delete
- Shell completion for bash, zsh, and fish
- Respects `NO_COLOR`, `TERM=dumb`, and non-terminal output
- Requires only macOS's built-in bash 3.2 and `expect`

## Requirements

- macOS
- `expect` (`brew install expect`)

## Install

```bash
git clone https://github.com/lqxtime/hop.git ~/Desktop/Program/hop
cd ~/Desktop/Program/hop
./install.sh
```

`install.sh` symlinks `hop` into `~/.local/bin/hop`; if that directory is not on your `PATH`, the script prints the line to add to `~/.zshrc`. You can also skip the installer and run `./hop` directly.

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
  5. Delete      Delete a script and its Keychain item

↑↓  |  Enter  |  M More  |  V Version  |  Q Quit
```

`↑↓` / `j` / `k` move the cursor, `Enter` runs the item, number keys jump straight to an item, `M` shows full help, `V` shows the version, and `Q` quits. Show / Edit / Delete open a script picker first. On non-terminal runs (pipes, scripts), `hop` prints help instead of the menu.

Or use subcommands directly:

```bash
hop create myserver user 192.168.1.100   # create a script; password prompts via Keychain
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
| `create <name> <user> <host>` | Create a connection script; password is prompted and saved via Keychain |
| `list` / `ls` | List all scripts |
| `show` / `cat` `<index\|name> [--reveal]` | Show script content, masked by default |
| `edit` / `vi` / `nano` `<index\|name>` | Edit a script in `$EDITOR` (default: nano) |
| `delete` / `rm` / `del` `<index\|name>` | Delete a script and its Keychain item |
| `backup` / `bak` | Back up all scripts to `~/.ssh/scripts_backup_<timestamp>` |
| `restore <backup-dir>` | Restore from a backup (only `~/.ssh/scripts_backup_*` accepted) |
| `completion <bash\|zsh\|fish>` | Print the completion script for a shell |
| `help [command]` | Show help |
| `version` | Show version |

Indexes from `list` work with `show` / `edit` / `delete`, for example `hop delete 1`. Every subcommand supports `-h` / `--help`.

## Keychain item

- Service: `hop:<name>`
- Account: current login user (`$USER`)
- Browse: search `hop:` in Keychain Access
- Remove manually: `security delete-generic-password -a "$USER" -s "hop:<name>"`

`hop delete` removes the matching item too. If the lookup reports "item not found", the script is treated as a legacy inline-password script and no error is raised.

## Environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `HOP_SCRIPTS_DIR` | `~/.ssh/scripts` | Directory holding connection scripts |
| `HOP_SSH_DIR` | `~/.ssh` | Directory holding backup folders |
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | Path to the expect binary |
| `NO_COLOR` | unset | Disable colored output when non-empty |

## Layout

```
hop/
├── hop                     # Entry point: path resolution and command routing
├── install.sh              # Install (symlink into ~/.local/bin)
├── lib/
│   ├── core/
│   │   ├── base.sh         # Constants, palette, icons, validation, script discovery
│   │   ├── common.sh       # Single loading entry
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

Tests run in a temporary directory with `HOP_SCRIPTS_DIR` / `HOP_SSH_DIR` pointed at a sandbox, so they never touch real connection scripts or the Keychain.

## Roadmap

hop is building toward an AI-native SSH workflow on top of a solid connection manager:

- Natural-language connections: describe the server, user, and purpose; hop drafts and validates the script
- Failure diagnosis: explain timeouts, auth failures, and host-key changes with concrete fixes
- Credential insights: spot stale connections, inline-password scripts, and items ready to move into the Keychain
- Ops copilot: check fleet health in batches and suggest actionable next steps

## License

MIT — see [LICENSE](LICENSE).
