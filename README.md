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
|_| |_|\___/| .__/    v1.8.0
            |_|
```

**hop** keeps connection profiles as plain `~/.ssh/scripts/ssh-<name>` scripts with structured `# hop-*` metadata. Password profiles read credentials from the system keyring through an expect wrapper that asks before accepting unknown host keys; key and agent profiles exec `ssh` directly with no keyring dependency. Import hosts from `~/.ssh/config`, export profiles back to OpenSSH config, and keep everyday connections one keystroke away in a focused Connect / Add / Monitor / Logs / Settings menu.

Once you configure an OpenAI-compatible or Anthropic endpoint, AI is available where it helps: the Add form drafts connection fields from a description, Monitor detail explains a host's probe snapshot with concrete next steps, and `hop ai explain` explains session logs and failed connection tests after showing the bounded context. No provider is assumed, local credentials or passwords are never sent, and remote actions run only when you ask for them.

---

## ✨ Features

- **One command to connect** — create a connection profile and run the generated `ssh-<name>` script
- **Structured connection profiles** — host, port, user, comment, group, tags, password/key/agent authentication, identity and certificate files, `ProxyJump`, connection timeout, keepalive, compression, agent forwarding, local/remote/dynamic port forwards, and extra `ssh -o` options
- **Password, key, and agent auth** — password profiles read `hop:<name>` from the system keyring; key profiles use `-i` with `IdentitiesOnly=yes` and an optional `CertificateFile`; agent profiles use the ssh-agent / default keys with no keyring entry
- **Safe host-key handling** — generated password scripts prompt explicitly for `yes`/`no` on an unknown host key and never auto-send `yes`; probes and `hop test` require strict host-key checking and report unknown, changed, or failed keys
- **Host Key Trust Center** — `hop trust list|show|scan|trust|forget` shows SHA256 fingerprints for every saved profile, trusts scanned keys only after explicit confirmation, and never auto-replaces a differing known_hosts entry; batch SFTP/operations fail explicitly on unknown keys instead of prompting
- **OpenSSH config interoperability** — `hop import` reads `~/.ssh/config` (Include expansion, wildcard Host blocks, forward and option mapping, no passwords); `hop export` writes profiles back as OpenSSH config blocks
- **Inspect and test connections** — `hop show` prints profile fields plus the exact `ssh` command; `hop test` verifies connectivity with a short non-interactive command and classifies failures
- **No plaintext passwords** — password scripts only reference the keyring service `hop:<name>`; passwords never appear in files, argv, or shell history
- **Full lifecycle** — connect, add, edit, and remove servers from one menu; delete lives inside the edit screen; validation errors move the form cursor to the offending field
- **Layered, scrollable server form** — `Add` and `Edit` group fields into Server, Authentication, Network, Forwards, Organization, and Advanced sections with arrow-key navigation; long forms scroll to keep the active field visible
- **Readable server list** — pickers show each script's target host, note, and cached status badge as `host - comment`, with structured sort/group/tag filters and `--json` output; annotate with `hop comment` or `hop create ... [comment]`
- **Searchable, pinned Connect picker** — type or pass `hop list --filter QUERY` to filter by name, host, user, port, proxy jump, note, group, or tags; structured tokens include `tag:`, `group:`, `user:`, `host:`, `port:`, `proxy:`, `auth:`, and `name:`; `/` searches numeric text such as IP addresses; `Tab` pins favorites; recent connections are sorted ahead of the rest
- **Picker actions** — press `Ctrl+K` in the Connect picker for an Actions palette covering Connect, Run command, Open SFTP, Copy ssh command, Test connection, View logs, Key check, Edit profile, Clone profile, Port forwards, Key deploy, Tunnel controls, Quick connect, and Add new server; direct hotkeys remain (`Ctrl+E` edit, `Ctrl+T` test, `Ctrl+F` forwards, `Ctrl+O` SFTP, `Ctrl+L` logs, `Ctrl+Y` copy)
- **Quick connect** — `hop quick user@host[:port]` connects once with profile-level validation, identity, `ProxyJump`, forwards, and `ssh -o` options without creating a saved script; recent targets are remembered (`hop quick --history`) and key/agent targets can be promoted to saved profiles (`hop quick --promote INDEX NAME`)
- **Remote commands** — `hop run <name> -- <command>` runs a command through a saved profile and returns the remote exit status unchanged
- **Key management and deployment** — `hop key list [--json]` shows local `~/.ssh` public keys, fingerprints, and which profiles use them; `hop key deploy <name>` installs a public key in the remote `authorized_keys` idempotently; `hop key check <name>` verifies public-key login with strict host-key checking
- **Background tunnels** — `hop tunnel start|stop|restart|status|logs|list` keeps a profile's saved port forwards running as a managed background SSH process with a private log
- **Batch execution** — `hop batch` runs one command over an explicitly selected set of hosts with dry-run, confirmation, optional continue-on-error, and per-host summaries
- **Encrypted bundles** — `hop bundle export|import` moves structured profiles between machines in an AES-256-CBC archive protected by PBKDF2; keyring passwords and private key files are never included
- **Profile cloning** — `hop clone <source> <new-name>` duplicates every profile field, forward, tag, threshold, and stored keyring password
- **tmux / screen sessions** — `hop tmux <name>` and `hop screen <name>` attach to or create a named remote session over a saved profile
- **SFTP / SCP transfers** — `hop sftp <name>` opens interactive SFTP, while `ls`, `get`, `put`, `mkdir`, `rmdir`, and `rm` run non-interactive batch operations with strict host-key checking and quoted paths; `hop scp <name> [-r] <src> <dst>` copies files with the `:path` remote prefix. Both reuse the profile's authentication, identity, `ProxyJump`, and options; password profiles read the keyring and confirm unknown host keys explicitly in interactive mode
- **Port forwarding manager** — `hop forward <name>` lists saved forwards and adds, removes, or clears LocalForward / RemoteForward / DynamicForward rules while regenerating the profile script
- **Legacy friendly** — existing inline-password `ssh-*` scripts work with editing, cleanup on delete, and migrate to the keyring on first save
- **Main menu** — flat numbered rows for Connect, Add, Monitor, Logs, Settings with `1`–`5` shortcuts; Connect merges saved servers and one-off quick connections, with an action palette for per-server operations
- **Focused terminal UX** — numbered main menu, Connect picker with an action palette, and full-screen flows that return to the picker or menu; press Enter on a script to connect directly
- **Session logs** — every interactive connection opened from hop writes a private connection log (target, timings, exit code) and raw terminal transcript; browse them with `hop logs` (press `/` in the browser to search content and `A` to explain a log with AI), filter by server, exit code, failure, date range, limit, or content (`--grep`), export readable text, standalone HTML, or JSON, mask common secret patterns with `--redact`, prune old logs by age or total size (`--older-than`, `--max-mb`), and prune automatically with `log_retention_days` and `log_max_mb`
- **Local HTML console** — `hop web` starts an authenticated, loopback-only web UI with Servers, Logs (search, viewer, redaction toggle), SFTP Files (browse, download, upload), and Host Keys pages; it invokes the same hop CLI operations and never renders passwords or private keys
- **Responsive full-screen UI** — the main menu, picker, Add / Edit / Settings forms, monitor, log viewer, detail and inspect views are sized to the current terminal width, redraw on resize, and truncate or window content instead of wrapping; forms show section progress and active-field hints, and lists separate rows with width-constrained rules
- **Mole-style status dashboard** — `hop status` and `hop monitor` use a compact colored header, section headings, flat block bars with dotted tracks, and a responsive single-host detail dashboard with inline section headings, paired vitals rows, a two-column GPU grid, top processes, and network rates; the fleet overview stays one line per server and expands the selected host into live mini-bars
- **Live dashboard** — refresh every few seconds in `hop monitor`, switch between servers, and connect with one key
- **Batch read-only inspection** — mark servers with `Space` in the monitor and press `I` to run a concise read-only brief across all marked hosts in parallel
- **History and alerts** — every probe appends a bounded sample (last 500 per host) to `monitor-history`; `hop status --history` shows recent states and metrics without re-probing, per-host `warn_pct` / `crit_pct` overrides are supported, an explicit `alert_command` hook runs when a host's health level changes, and `H` opens the selected host's probe history in `hop monitor`
- **Doctor** — `hop doctor` checks expect / ssh / python3 / script / recorder / keyring / config / scripts / state, validates structured profiles, checks key identity readability, and flags legacy inline passwords without ever printing secrets; `hop doctor <name>` focuses on one profile (auth material, known_hosts, proxy jump, forwards, thresholds) and `--json` prints machine-readable checks
- **Practical AI assist** — `Ctrl+A` in the Add form drafts matching connection fields from plain English (partial descriptions fill only the fields they provide), `A` in Monitor detail or `hop ai diagnose` explains a host's health snapshot, and `A` in the logs viewer (or `hop ai explain --log <id>` / `--test <name>`) explains a session log or failed connection test after showing the bounded context
- **Read-only probes** — status reads fixed metrics over your existing scripts in parallel; passwords stay in the system keyring
- **Shell completion** — bash, zsh, and fish
- **Respectful output** — honors `NO_COLOR`, `TERM=dumb`, and non-terminal runs
- **Portable core** — bash 3.2 compatible, macOS Keychain and Linux/WSL Secret Service backends

## 📋 Requirements

| Platform | Keyring backend | Install dependencies |
| --- | --- | --- |
| macOS | Keychain (`/usr/bin/security`) | `brew install expect` |
| Linux | Secret Service (`secret-tool`) | `sudo apt install expect libsecret-tools util-linux` |
| Windows (WSL) | Secret Service (`secret-tool`) | same as Linux inside WSL |

- Bash (macOS 3.2 or newer)
- `expect`
- `script` for session recording (`/usr/bin/script` is built into macOS; install util-linux on Linux)
- `python3` for OpenSSH config import (`hop import`), AI commands (`hop ai`), rendering recorded terminal transcripts, log JSON/HTML/redaction helpers, and the local HTML console (`hop web`)
- A running Secret Service provider on Linux / WSL, such as `gnome-keyring-daemon` or KWallet. In a minimal WSL install, start one first:
  ```bash
  gnome-keyring-daemon --start --components=secrets
  ```

> [!NOTE]
> Native Windows is not supported. Use hop inside WSL.

## 📦 Install

```bash
git clone https://github.com/lqxtime/hop.git ~/hop
cd ~/hop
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
| |__   ___  _ __     │
| '_ \ / _ \| '_ \    │  github.com/lqxtime/hop
| | | | (_) | |_) |   │  Smarter SSH, one hop away.
|_| |_|\___/| .__/    │  v1.8.0
            |_|       │
▸ 1. Connect     Saved servers, quick connect, and server actions
  2. Add         Add a server with SSH settings
  3. Monitor     Live server status dashboard
  4. Logs        Browse session logs
  5. Settings    Configure monitoring, recording, AI, and thresholds
↑↓ Move · Enter Select · M Help · Esc Quit
```

`Connect` opens the server picker with `Enter` to connect, `Ctrl+K` for the Actions palette, and `Ctrl+E` to edit the selected server. The Actions palette keeps per-server commands next to the selected server (`Run command`, `Open SFTP`, `Test connection`, `View logs`, `Key check`, `Edit profile`, `Clone profile`, `Port forwards`, `Key deploy`, `Tunnel controls`) and adds the global actions `Quick connect` and `Add new server`, so the palette opens even when no servers exist yet. `Quick connect` accepts a `user@host[:port]` target or a recent history number without saving a profile; `p NUMBER` promotes a key/agent history entry to a saved profile.

Shared operations stay available as direct CLI commands (`hop run`, `hop key`, `hop trust`, `hop tunnel`, `hop batch`, `hop clone`, `hop bundle`, `hop doctor`, `hop ai explain`, `hop web`, and `hop quick`), while per-server operations are reachable from Connect without a separate Tools menu.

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

`Add`, `Edit`, and `Settings` open the same full-screen Mole-style form: solid top and bottom frame rules with dashed section rules in between, open rows, a cyan caret on the active field, and keyboard shortcuts listed at the bottom for the form's actions. The title bar shows the current section and field position (`Server · 1/23`), required fields carry a `*` marker, and the bottom info line shows a hint for the active field. `↑`/`↓` moves across fields; the action shortcuts work from any field. The Add and Edit forms are grouped into sections and scroll within the terminal height so the active field stays visible:

```text
hop ▸ add server                                              Server · 1/23
──────────────────────────────────────────────────────────────────────────────
● Server ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  Describe         plain English, then Ctrl+A to draft
  Name *           myserver
  Host *           192.168.1.100
  Port *           22
▸ User *           liuqianxi▏
  Comment          optional note

● Authentication ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  Auth *           password
  Identity file    ~/.ssh/id_ed25519 (key auth)
  Certificate      optional, key auth only
  Password         required for password auth · stored in keyring

● Network ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  ProxyJump        user@bastion:22 (optional)
  Connect timeout  seconds, 1-3600 (optional)
  Keepalive        seconds, 1-86400 (optional)
  Compression      off
  Agent forward    off
  ... scroll for Forwards, Organization, and Advanced
  Hint  login user
──────────────────────────────────────────────────────────────────────────────
↑↓ Move · Enter Next · Ctrl+S Save · Ctrl+A AI Draft · Esc Cancel
```

- **Add** starts with empty fields; defaults are `port 22`, your login user, `Auth password`, and compression/agent forwarding `off`.
- **Server** — `Describe` (AI prompt only, not saved), `Name`, `Host`, `Port`, `User`, `Comment`.
- **Authentication** — `Auth` (`password`, `key`, or `agent`), `Identity file` (required for `key`), `Certificate` (optional, `key` auth only), and `Password` (password auth only).
- **Network** — `ProxyJump`, `Connect timeout` (1–3600 seconds), `Keepalive` (1–86400 seconds), `Compression` (`on`/`off`), and `Agent forward` (`on`/`off`).
- **Forwards** — `Local forward`, `Remote forward`, and `Dynamic forward`, entered as semicolon-separated specs such as `8080:127.0.0.1:80; 8443:10.0.0.5:443`, `9090:127.0.0.1:90`, and `1080` or `127.0.0.1:1080`.
- **Organization** — `Group` and comma-separated `Tags`, used in search.
- **Advanced** — `SSH options`, semicolon-separated `Key=Value` entries passed as `-o` (for example `ProxyCommand=ssh -W %h:%p jump`).
- **AI Draft** (`Ctrl+A`) fills whichever of `Name`, `Host`, `Port`, `User`, and `Comment` the `Describe` text provides using your configured AI provider; omitted fields keep their current value and the form reports anything still needed. It never fills or changes authentication fields or `Password`; review the fields and enter any required password before saving. The draft stays in the same form, so nothing is saved until you press `Ctrl+S`.
- **Password** is masked while typing; press `Ctrl+P` on the password field to show or hide it. It is stored in the system keyring under `hop:<name>`. Key and agent profiles do not store a password.
- **Edit** loads every profile field except `Name` and `Describe`; leaving Password blank keeps the current credential, and switching to password auth requires entering a password. Changing `Auth` between `key` and `password`/`agent` requires clearing `Identity file` and `Certificate` first. Press `Ctrl+D` to delete the server after a `Y` confirmation.
- Validation errors appear inline above the footer hints; nothing is written until the form passes validation.

On non-terminal runs (pipes, scripts), `hop` prints help instead of the menu.

`hop list` and main-menu **Connect** open the searchable Connect picker on a terminal: type letters to filter by name, host, user, port, proxy jump, note, group, or tags; structured query tokens (`tag:prod`, `group:web`, `user:root`, `host:192.0.2`, `port:2222`, `proxy:bastion`, `auth:key`, `name:api`) can be mixed with plain text and all tokens must match; press `/` first to search numeric text such as an IP address; `Tab` pins or unpins the highlighted script; `↑`/`↓` move, `Enter` connects, `1`–`N` connect directly by original index when not searching, and `Esc` returns. `Backspace` edits or clears the search. Favorites are pinned to the top and recent connections follow them; each row shows the target host, note as `host - comment`, and the latest cached status badge when available, with dashed rules between rows inside solid top and bottom frame rules. While not searching, press `Ctrl+K` for the Actions palette for the highlighted server: Connect, Run command, Open SFTP, Copy ssh command, Test connection, View logs, Key check, Edit profile, Clone profile, Port forwards, Key deploy, Tunnel controls, Quick connect, and Add new server; the direct hotkeys `Ctrl+E` edit, `Ctrl+T` test, `Ctrl+F` forwards, `Ctrl+O` SFTP, `Ctrl+L` logs, and `Ctrl+Y` copy `ssh` command still work. Actions that are not Connect return to the picker so you can pick another server; the Action palette is opened with `Ctrl+K` and closed with `Esc` or `Ctrl+K`. Quick connect and Add new server work even when no server rows are available. Piped or non-terminal output prints a plain list; `hop list --filter QUERY` preloads the search on a terminal or prints matching rows with their original indexes when piped. `--sort name|recent|status`, `--group NAME`, and `--tag TAG` order or narrow the list, and `--json` prints the same rows as machine-readable JSON.

Set or update a note with `hop comment <index|name> "text"`; `hop comment <index|name> --clear` removes it. Notes are stored in the script as `# hop-comment: ...` and survive backup, restore, and editing.

Or use subcommands directly:

```bash
hop create myserver user 192.168.1.100 --port 2222 "Test box"   # password auth; prompts for the password
hop create gpu root 192.0.2.20 --auth key --identity ~/.ssh/id_ed25519 \
    --proxy-jump ops@bastion --local-forward 8080:127.0.0.1:80  # key auth, no keyring entry
hop create lab admin 192.0.2.30 --auth agent --tags lab,gpu      # ssh-agent / default keys
hop show gpu                                         # profile fields and generated ssh command
hop test gpu                                         # short non-interactive connectivity check
hop edit gpu --port 2200 --keepalive 45              # update selected fields
hop edit gpu --raw                                   # edit the generated script in $EDITOR
hop comment myserver "Primary staging box"           # set or update the note
hop list                                             # select a server and connect
hop list --filter prod                               # preload/filter by group, tag, host, user, or note
hop quick deploy@192.0.2.10:2222 --identity ~/.ssh/id_ed25519
hop tmux gpu --session training                      # attach or create remote tmux
hop screen gpu --session build                       # attach or create remote screen
hop sftp gpu /var/log                                # interactive SFTP over the profile
hop sftp gpu ls /var/log                             # batch list with strict host-key checking
hop sftp gpu get /var/log/app.log ./app.log          # batch download
hop sftp gpu put ./config.yml /srv/app/config.yml    # batch upload
hop scp gpu -r ./dist :/srv/app/dist                 # remote paths are prefixed with :
hop trust list                                       # host-key trust status for every profile
hop trust scan gpu                                   # show live SHA256 fingerprints (read-only)
hop trust trust gpu                                  # confirm and add to known_hosts
hop key list                                         # local public keys and profile usage
hop web                                              # local HTML console on 127.0.0.1
hop forward gpu --add-local 8080:127.0.0.1:80        # manage saved port forwards
hop run gpu -- nvidia-smi                            # run a remote command
hop key deploy gpu && hop key check gpu              # install and verify a public key
hop tunnel start gpu                                 # keep saved forwards running in the background
hop batch web db -- uptime                           # run one command on selected hosts
hop clone web web-staging                            # duplicate a profile
hop bundle export ~/hop-profiles.hop --all           # encrypted profile archive
hop logs web --failed                                # logs for one server
~/.ssh/scripts/ssh-myserver                          # connect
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
↑↓ Move · Enter Connect · Tab Pin · / Search · ^K Actions · Esc Back
```

```text
hop ▸ Actions · gpu
  Choose an action for gpu
──────────────────────────────────────────────────────────────────────────────
▸ Connect           Open an interactive SSH session
  Run command       Execute a shell command on this server
  Open SFTP         Browse and transfer remote files
  Copy ssh command  Copy the generated ssh command
  Test connection   Run a non-interactive connectivity check
  View logs         View session logs recorded for this server
  Key check         Verify public-key login
  Edit profile      Change SSH settings and notes
  Clone profile     Duplicate this profile and its credential
  Port forwards     Show saved local, remote, and dynamic forwards
  Key deploy        Install a public key into authorized_keys
  Tunnel controls   Start, stop, restart, or inspect background tunnels
  Quick connect     Connect once to user@host without saving a profile
  Add new server    Create a new SSH profile
↑↓ Move · Enter Run · Esc Back
```

Favorites and recent names are stored in `favorites` and `recent` next to the settings file (`~/.config/hop` by default; override the directory with `HOP_STATE_DIR`).

## 🔌 Connection profiles and OpenSSH config

Every saved connection is a profile stored as metadata inside `~/.ssh/scripts/ssh-<name>`. Structured profiles start with `# hop-profile: 1` and `# hop-*` fields; the existing `backup` and `restore` commands preserve them. Legacy inline-password scripts load as password profiles so they keep working without a migration step.

| Auth | Generated script | Credential source | Keyring / expect |
| --- | --- | --- | --- |
| `password` | Expect wrapper | `hop:<name>` at run time | Keyring read plus expect; password never in file or argv |
| `key` | Direct `/bin/sh` launcher | `-i <identity>` with `IdentitiesOnly=yes`; optional `CertificateFile` | None for interactive connections |
| `agent` | Direct `/bin/sh` launcher | ssh-agent or default identity files | None |

Password profiles prompt before accepting an unknown host key: `ssh` prints its `yes/no` question, and the wrapper asks `Continue connecting and add this host key? (yes/no):`, forwarding `yes` only after you type it. Typing `no` or sending no answer cancels without sending the password; changed host keys and host-key verification failures stop with a clear message. Probes and `hop test` run strict host-key checking and never accept a new key on your behalf.

`hop create` accepts all profile fields, including per-host threshold overrides (`--warn-pct`, `--crit-pct`); passwords are never accepted on the command line. `hop edit <name>` applies only the field flags you pass (`--user`, `--host`, `--port`, `--auth`, `--identity`, `--certificate`, `--proxy-jump`, `--connect-timeout`, `--keepalive`, `--compression`, `--agent-forward`, `--warn-pct`, `--crit-pct`, `--set KEY=VALUE`, `--local-forward`, `--remote-forward`, `--dynamic-forward`, `--clear-forwards`, `--ssh-option`, `--clear-options`, `--group`, `--tags`, `--comment`). `--set KEY=VALUE` accepts the scalar fields (`user`, `host`, `port`, `auth`, `identity`, `certificate`, `proxy-jump`, `connect-timeout`, `keepalive`, `compression`, `agent-forward`, `group`, `tags`, `comment`, `warn-pct`, `crit-pct`) and is repeatable; passwords are rejected. On a terminal with no field flags it opens the Edit form; with no terminal it fails explicitly and points to `--raw`. `hop edit --raw <name>` opens the generated script in `$EDITOR`. `hop clone <source> <new-name>` copies every profile field, forwards, options, group, tags, thresholds, and the keyring password (to `hop:<new-name>`) without printing it; it refuses an existing or identical name.

```bash
hop show web                                     # profile plus exact ssh command
hop test web --timeout 15                        # prints Connection OK or the classified failure
hop import ~/.ssh/config --dry-run               # validate and preview
hop import ~/.ssh/config                         # import concrete Host aliases
hop import ~/.ssh/config --overwrite             # replace existing hop profiles
hop export web db --output ~/.ssh/hop_config --force
hop show web --json                              # machine-readable profile
hop edit web --set port=2222 --set tags=prod,web # update scalar fields
hop clone web web-staging                        # duplicate profile, forwards, thresholds and credential
hop doctor web --json                            # focused profile diagnostics as JSON
```

`hop import` expands `Include` files in place, applies global and wildcard `Host` blocks using OpenSSH first-value semantics, skips `Match` blocks with a warning, maps `HostName`, `User`, `Port`, `IdentityFile`, `CertificateFile`, `ProxyJump`, timeouts/keepalive, compression, agent forwarding, forwards, and preserves unknown directives as `-o` options. A host with `IdentityFile` becomes key auth; otherwise it becomes agent auth. Passwords are never imported. Existing hop profiles are skipped unless `--overwrite` is given; `--dry-run` validates without writing.

`hop export` writes one `Host` block per profile with the profile's fields and `# hop-group` / `# hop-tags` / `# hop-comment` comments; passwords are never exported. Output goes to stdout by default, or to a mode-600 file with `--output FILE` (`--force` replaces an existing file). Importing an exported file restores the same profile fields, including options with spaces.

## 🧭 Quick connect, multiplexer, transfers, and forwards

### Quick connect

`hop quick <user@host[:port]> [options]` connects once without saving a profile. The target must include the login user. Options mirror profile fields: `--port`, `--auth`, `--identity`, `--certificate`, `--proxy-jump`, `--connect-timeout`, `--keepalive`, `--compression`, `--agent-forward`, `--local-forward`, `--remote-forward`, `--dynamic-forward`, and `--ssh-option`. Authentication defaults to `agent`; `--identity` selects `key` authentication (unless `--auth` is given). `--auth password` lets `ssh` prompt interactively and stores nothing. A port can be given either in the target or with `--port`, not both. Quick sessions are not saved scripts and appear in logs as server `quick`.

Recent quick-connect targets are stored in `$HOP_STATE_DIR/quick-recent` (at most 20 entries). Run `hop quick` with no target or `hop quick --history` to list them, and `hop quick --promote INDEX NAME` to turn a key/agent history entry into a saved profile (all saved connection fields are copied). Password-prompt quick entries cannot be promoted because their password is never stored.

```bash
hop quick deploy@192.0.2.10
hop quick admin@192.0.2.20:2222 --identity ~/.ssh/id_ed25519
hop quick root@192.0.2.30 --proxy-jump ops@bastion --keepalive 30
hop quick --history
hop quick --promote 2 prod-web
```

### tmux and screen

`hop tmux <index|name> [--session NAME]` runs `tmux new-session -A -s NAME` and `hop screen <index|name> [--session NAME]` runs `screen -dR NAME` through the saved profile. The default session name is `hop`; names are limited to letters, digits, underscore, and dash. These interactive remote commands use the normal host-key prompt path for key/agent profiles instead of probe batch mode, and are recorded like other interactive sessions when recording is on. Legacy inline-password scripts cannot run remote commands; migrate them with `hop edit <name>` first.

### SFTP and SCP

`hop sftp <index|name> [remote-path]` opens interactive SFTP. Batch operations run `sftp -b` over the same profile:

```bash
hop sftp web ls [remote-path]                   # list with permissions, size, timestamp, name
hop sftp web get [-r] <remote-path> [local]     # download file or directory
hop sftp web put [-r] <local> [remote-path]     # upload file or directory
hop sftp web mkdir <remote-path>                # create directory
hop sftp web rmdir <remote-path>                # remove empty directory
hop sftp web rm <remote-path>                   # remove file
```

Batch operations always add `StrictHostKeyChecking=yes`; key/agent profiles also set `BatchMode=yes`, so they never prompt. Password profiles read `hop:<name>` from the keyring through `transfer_exec.exp` and fail on unknown or changed host keys instead of prompting. Trust a host first with `hop trust trust <name>`. Paths are single-line, cannot start with `-`, and are quoted inside a mode-600 temporary batch file (never passed as shell commands). Use `hop sftp web -- ls` when a remote directory is literally named like an action. Interactive sessions keep the yes/no host-key confirmation path.

`hop scp <index|name> [-r] <src> <dst>` copies files where exactly one path is remote, marked with a leading colon (`:path`); local paths containing `:` are rejected because scp would treat them as a remote host. Both tools reuse the profile's port, `ProxyJump`, identity, certificate, timeouts, compression, and extra options. Tool paths can be overridden for tests with `HOP_SFTP_BIN` and `HOP_SCP_BIN`.

```bash
hop sftp web /var/log
hop sftp web ls /var/log
hop sftp web get /var/log/app.log ./app.log
hop sftp web put -r ./dist /srv/app/dist
hop scp web :/var/log/app.log ./app.log
hop scp web -r ./dist :/srv/app/dist
```

### Port forwarding manager

`hop forward <index|name>` lists the profile's saved local, remote, and dynamic forwards with 1-based positions. Add rules with `--add-local SPEC`, `--add-remote SPEC`, and `--add-dynamic SPEC`; remove a position with `--remove-local N`, `--remove-remote N`, or `--remove-dynamic N`; `--clear` removes every rule. Changes apply in the order `--clear`, `--remove-*`, `--add-*`, are validated with the same rules as `hop create`/`hop edit`, and regenerate `ssh-<name>` while keeping existing credentials. `--list` (the default with no changes) cannot be combined with change options.

```bash
hop forward web
hop forward web --add-local 8080:127.0.0.1:80 --add-dynamic 1080
hop forward web --remove-local 1
hop forward web --clear --add-local 5432:db.internal:5432
```

## 🧰 Operations: run, keys, tunnels, batch, and bundles

### Remote commands

`hop run <index|name> [--timeout N] [--] <command...>` runs one remote shell command through a saved profile. The command is passed to `ssh` as a single remote shell command; `--` separates hop options from commands that start with a dash. Authentication uses the profile's existing key, agent, or keyring password, host-key checking stays strict (unknown keys fail instead of prompting), and the remote exit status is returned unchanged. `--timeout` accepts 1–86400 seconds (default 30).

```bash
hop run web uptime
hop run web -- ls -la /srv/app
hop run gpu --timeout 120 -- nvidia-smi
```

### Key management, deployment, and verification

`hop key list [--json]` scans `~/.ssh/*.pub` and key-auth profile identities, printing each public key path, bit size, type, SHA256 fingerprint, and the profiles that use it. It never reads private key material or prompts for a passphrase; a profile identity with no matching `.pub` file is reported as missing.

`hop key deploy <index|name> [--identity PATH]` installs one local OpenSSH public key into the remote user's `~/.ssh/authorized_keys` (directory mode 700, file mode 600) and never duplicates an existing line. For key-auth profiles the profile identity's `.pub` file is used unless `--identity` overrides it; password and agent profiles require `--identity PATH`. `hop key check <index|name> [--identity PATH]` verifies public-key login with `BatchMode=yes`, strict host-key checking, and public-key authentication only; it never sends a password and exits non-zero on failure. Both accept `--timeout N` (1–120 seconds, default 10).

```bash
hop key list
hop key list --json
hop key deploy web
hop key deploy web --identity ~/.ssh/id_ed25519.pub
hop key check web
hop key check web --identity ~/.ssh/id_ed25519
```

### Host keys and the trust center

`hop trust` manages OpenSSH `known_hosts` entries for saved profiles without auto-accepting keys:

```bash
hop trust list                 # status and fingerprints per saved profile
hop trust list --json          # machine-readable status
hop trust show web             # known_hosts path, status, and known fingerprints
hop trust scan web             # fetch live keys with ssh-keyscan and compare (read-only)
hop trust trust web            # show SHA256 fingerprints, confirm, then append keys
hop trust forget web --yes     # remove entries for this host:port
```

`scan` and `trust` call `ssh-keyscan -p PORT HOST` (override with `HOP_SSH_KEYSCAN_BIN`) and fingerprint the returned keys with `ssh-keygen -lf`. `trust` prints fingerprints and asks for an explicit `yes`; non-interactive runs require `--yes` after you have verified the fingerprint. If `known_hosts` already has a matching key, `trust` reports it is trusted; if it has a **different** key, `trust` refuses to replace it and tells you to run `hop trust forget <name> --yes` only after verifying the change. Non-default ports use the `[host]:port` lookup format. Override the known_hosts file with `HOP_KNOWN_HOSTS_FILE`.

### Background tunnels

`hop tunnel` turns a profile's saved port forwards into a managed background `ssh -N` process with `ExitOnForwardFailure=yes` and strict host-key checking. Password profiles read `hop:<name>` through expect; an unknown host key fails instead of prompting. Runtime PIDs and logs live under `$HOP_STATE_DIR/tunnels` with mode 700 for the directory and 600 for files.

```bash
hop forward web --add-local 8080:127.0.0.1:80
hop tunnel start web
hop tunnel list
hop tunnel status web
hop tunnel logs web --lines 80
hop tunnel restart web
hop tunnel stop web
```

`hop tunnel start` requires at least one saved forward, refuses to start a duplicate tunnel, and verifies the process is still alive shortly after launch; on failure it reports the log tail. `stop` terminates the tunnel and its child processes; `restart` stops then starts; `logs` prints the last 40 lines by default (`--lines N`, 1–2000). `list` shows profiles with configured forwards and whether each tunnel is running.

### Batch execution

`hop batch <selector> [options] -- <command...>` runs one remote shell command sequentially over an explicitly selected set of profiles. The `--` separator and command are required, and exactly one selector must be given: `--hosts A,B,C`, `--all`, `--filter QUERY` (the same structured query syntax as `hop list`), `--group NAME`, `--tag TAG`, or positional names/indices before `--`. Without `--yes`, an interactive terminal shows the full host list and asks for confirmation; non-interactive runs require `--yes`. Each host uses strict host-key checking. By default the first failure stops the batch; `--continue-on-error` keeps going; a summary reports succeeded, failed, and skipped hosts, and the command exits 1 if any host failed.

```bash
hop batch --hosts web,db -- uptime
hop batch web db -- df -h
hop batch --group prod --dry-run -- systemctl restart nginx
hop batch --filter 'tag:gpu' --yes -- nvidia-smi -L
```

### Encrypted profile bundles

`hop bundle export <file> (--all | <name...>) [--force]` writes selected structured profiles into one AES-256-CBC archive encrypted with PBKDF2 (`openssl enc -pbkdf2`, 200000 iterations), and `hop bundle import <file> [--force]` restores them. Bundles contain only structured `ssh-*` profiles and their metadata: system keyring passwords and local private key files are never included, and legacy or custom scripts are refused. After importing password profiles on another machine, run `hop edit <name>` to store the password in that machine's keyring.

The encryption password is read from `HOP_BUNDLE_PASSWORD` when set; otherwise hop prompts without echo on a terminal (with a confirmation prompt on export). It must be at least 8 characters and is never passed in argv or written to disk. Export writes atomically with mode 600 and refuses to replace an existing file unless `--force`. Import validates every entry before writing anything, is all-or-nothing, and refuses to overwrite existing profiles unless `--force`.

```bash
HOP_BUNDLE_PASSWORD='correct horse battery staple' \
  hop bundle export ~/Desktop/web-profiles.hop --all
hop bundle import ~/Desktop/web-profiles.hop
hop bundle import ~/Desktop/web-profiles.hop --force
```

## 📼 Session logs

Interactive connections opened through hop (Connect and Monitor `C`) are recorded automatically while `record_sessions` is `on` (the default). Each session gets its own private directory under `~/.config/hop/records` (override with `HOP_RECORDS_DIR`) with mode `700` and files with mode `600`:

- `connection.log` — server name, target, started and ended timestamps, duration, and exit code
- `terminal.log` — raw terminal output captured through `script(1)`

```bash
hop logs                # interactive browser on a terminal; plain list when piped
hop logs list           # print session logs newest first
hop logs web --failed   # shortcut for logs list --server web
hop logs show 1         # print connection log and readable terminal content
hop logs show 1 --grep "Connection refused"   # show only matching transcript lines
hop logs show 1 --redact                      # mask common secret patterns
hop logs show 1 --json --redact               # machine-readable log with redacted terminal
hop logs remove 1       # delete one log after confirmation
hop logs list --failed --limit 10
hop logs list --server web --since "2026-01-01 00:00:00"
hop logs list --grep "timed out"      # search connection and terminal content
hop logs list --json --limit 20       # JSON metadata for the newest 20 logs
hop logs export --server web --output hop-web-logs.txt
hop logs export --format html --output hop-logs.html
hop logs export --format json --redact --output hop-logs.json
hop logs prune --older-than 30 --dry-run
hop logs prune --older-than 30 --yes
hop logs prune --max-mb 500 --yes     # delete oldest logs until total size fits 500 MB
hop settings set record_sessions off   # stop recording new sessions
hop settings set log_retention_days 30 # auto-prune logs older than 30 days on new sessions
hop settings set log_max_mb 500        # auto-prune oldest logs above 500 MB on new sessions
```

`hop logs list` and `hop logs export` accept `--server NAME`, `--grep TEXT`, `--exit N`, `--failed`, `--since DATE`, `--until DATE` (`YYYY-MM-DD` or `"YYYY-MM-DD HH:MM:SS"`), and `--limit N`. `--grep` is a fixed-string case-insensitive search across both `connection.log` and `terminal.log`. `hop logs NAME [filters]` is a shortcut for `hop logs list --server NAME` when `NAME` is a saved connection, and `hop logs show ID --grep TEXT` filters the displayed lines. Invalid dates such as month 13 are rejected explicitly instead of normalized.

`hop logs list` supports `--format text|json` (or `--json`). `hop logs export` supports `--format text|html|json`, and `hop logs show` supports `--format text|json` plus `--grep` on text output. JSON includes parsed metadata and, for `show`/`export`, the safe rendered transcript. HTML export produces one self-contained, escaped report with an in-page filter box. `--redact` masks common secret patterns (password/token/secret assignments, `Authorization`/`Bearer`, URL userinfo, and PEM private keys) in shown or exported terminal content for both JSON and HTML; it is best effort, so review output before sharing. Export prints to stdout or writes a mode-600 file with `--output FILE` (`--force` overwrites). `hop logs prune` deletes logs older than `--older-than DAYS` (defaulting to `log_retention_days`) or deletes oldest logs until the total size is at most `--max-mb MB` (mutually exclusive with `--older-than`); pruning supports `--dry-run` and requires `--yes` when not on a terminal. When `log_retention_days` is above 0 or `log_max_mb` is above 0, starting a new recorded session prunes old logs automatically; cleanup failures are reported as warnings and never block the connection. Indexes in filtered lists remain the original newest-first log numbers for `hop logs show`/`remove`.

In the browser, `↑`/`↓` move, `Enter` opens the connection log and a scrollable terminal view, and `Esc` returns. The list marks each session with a colored status icon (completed, failed, or incomplete) beside its exit state. The viewer keeps a sticky summary header with exit status, server, target, start time, duration, and log ID; the title shows the list position and visible line range (`1-17/200`), and only the terminal transcript scrolls below the `Terminal content` rule. Press `/` to search log content inline: type a fixed string, `Enter` applies it (it updates the same content filter as `--grep` while keeping other active filters), `Esc` cancels the edit, and an empty query clears the content filter; the active filter is shown under the title. Press `A` in the list or viewer to open AI explain for that log after the bounded context confirmation. Inside the viewer, `↑`/`↓` scroll, `A` explains the log, and `Esc` returns to the list. Terminal rendering strips escape sequences and control codes, applies carriage-return/backspace overprinting, and wraps content to the terminal width; `hop logs show` uses the same safe plain-text rendering through `python3`.

Recording covers interactive sessions launched from hop, including `hop tmux`, `hop screen`, and `hop quick`; running an `ssh-<name>` script directly or running status probes is not recorded. If recording is enabled but the `script` utility or recording directory cannot be used, the connection stops with an explicit error instead of connecting unrecorded. Session logs may contain sensitive command output, so keep the records directory private and remove logs you no longer need.

## 🌐 Local HTML console

`hop web [--port N] [--no-open]` starts a loopback-only HTML console at `http://127.0.0.1:PORT/?token=...` (default port 8765; `--port 0` picks a free port). The server binds to `127.0.0.1` only, generates a random per-run token, exchanges it for an `HttpOnly; SameSite=Strict` session cookie, and serves assets with a restrictive Content-Security-Policy. It opens the browser on a terminal unless `--no-open` is passed.

Pages:

- **Servers** — saved profile name, target, auth type, cached health, group/tags, and host-key trust status; no passwords, private keys, or keyring data
- **Logs** — recent session logs with client-side filtering, a metadata/terminal viewer, and a redaction toggle (uses `hop logs show --json --redact`)
- **Files** — SFTP browser for saved profiles: open directories, download files, and upload files through `hop sftp` batch operations. Mutations require the session cookie plus an `X-Hop-Request` header; upload paths are validated and capped at 128 MB
- **Host keys** — `hop trust list --json` status and fingerprints; trust and forget remain explicit CLI actions

The console runs the same hop executable for every operation (`hop list --json`, `hop logs ...`, `hop sftp ...`, `hop trust list --json`), so profile resolution, keyring lookup, host-key policy, and logging stay consistent with the CLI. Unknown host keys fail instead of prompting in the browser. `hop web` requires `python3`. For scripted use, `hop logs export --format html` writes a standalone report without starting a server.

```bash
hop web
hop web --port 9000 --no-open
```

## 🤖 AI drafts, diagnosis, and explanations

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
hop ai explain --log 1 --dry-run
hop ai explain --test A100
```

- `hop ai plan` validates the AI draft and prints it without writing anything.
- `hop ai create` previews the draft, asks for explicit `y` confirmation, then prompts for the password like `hop create` and stores it in the keyring. It refuses to overwrite an existing connection.
- In the `Add` form, type a plain-English server description into `Describe` and press `Ctrl+A` (AI Draft). The provider fills whichever of `Name`, `Host`, `Port`, `User`, and `Comment` the description provides; fields it omits keep their current value, and the form reports anything still needed. `Password` is never filled or changed, and nothing is saved until you press `Ctrl+S`.
- In Monitor detail, press `A` to diagnose the selected host. The request contains only that host's name, probe status, health issues, and metric snapshot (or the failure reason when offline), and the result opens in a scrollable view; `R` re-runs and `Esc` returns. `hop ai diagnose <name|index>` provides the same diagnosis from the CLI.
- `hop ai explain` explains a failure with the same provider. `--log <id|index>` sends the connection metadata plus a bounded tail of the rendered terminal transcript (100 lines, 200 characters per line); `--test <name|index>` runs a non-interactive connectivity test first, sends the profile fields (never passwords), classified error, and bounded client output, and reports success without contacting the provider when the test passes. `--dry-run` prints exactly what would be sent and exits; otherwise hop shows the context and asks for confirmation before sending, while non-interactive runs require `--yes`. Passwords, key material, and keyring values are never part of the context; `--timeout N` sets the test timeout (1–120 seconds, default 10).
- `hop ai plan` and `hop ai create` require the AI draft to include all of `name`, `user`, `host`, and `port`; partial drafts or invalid values fail with a clear error instead of being guessed or saved. Provider errors redact the API key if it appears in the response body.
- Endpoints on `localhost`, `127.0.0.1`, or `::1` may run without an API key (useful for local vLLM or Ollama-compatible servers). Remote endpoints require a key from the keyring or `HOP_AI_API_KEY`.
- Existing credentials, passwords, and local script data are never sent. Keep passwords and tokens out of descriptions and host names.

## 📊 Server monitoring

`hop status` runs a fixed read-only probe through each connection script in parallel and renders the fleet health:

```text
Status  Health ● 80/100  2 servers · 1 online · 1 warning · 1 offline
──────────────────────────────────────────────────────────────────────────────
● Servers ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  ▲ alpha  → 192.0.2.10                ████████░░░░  80/100  disk 80% · GPU0 84%
─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  ✕ web    → 192.0.2.11                ░░░░░░░░░░░░  offline  Connection failed

hop monitor for live view · hop status <name> for details
```

In `hop monitor`, moving the cursor to a host reveals its live metric mini-bars on the line below in place of that row's inline issue summary, so metrics are not repeated; one-shot `hop status` keeps every host to a single line. Server rows are separated by a dashed rule sized to the terminal width, framed by solid rules at the top and bottom of the screen, and the monitor redraws on resize so rules and columns never wrap.

Open one server for the detail dashboard. A hero status line with a right-aligned clock and a wrapped meta line sit above a hairline rule; metric sections run full width with their headings aligned in the left gutter, paired vitals rows, a two-column GPU grid, aligned process columns, and network rates, with dashed rules separating the system, GPU, and process blocks:

```text
Status  Health ◆ 40/100  cpu 81% · disk 88% · GPU3 100%      10:08:01 · live 5s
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
hop status --history alpha   # recent persisted samples without re-probing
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
| `H` | Open the selected host's probe history (overview/detail); scroll with `↑`/`↓`, reload with `R`, and return with `Esc` or `H` |
| `P` | Pause or resume automatic refresh; manual refresh with `R` still works |
| `R` | Refresh immediately; re-run inspection or reload history |
| `Esc` | Go back; quits from the overview |

Batch inspection runs a concise read-only report per marked host (`Host`, `Uptime`, `Load`, `Memory`, `Disk`, `Top CPU`, and `GPU` when present). Marked hosts show a green `✓`, and inspection uses the same parallel limit and timeout as probes; failures are reported per host without hiding results from the others. The inspection view supports `↑`/`↓` scrolling, `R` to re-run, and `Esc` to return to the overview.

How it works:

- Each probe is read-only and runs `hostname`, `/proc` counters, `df`, `ps`, and optional `nvidia-smi`; nothing is changed on the server.
- `hop monitor` opens immediately and probes every host in the background (up to `status_parallel`, default 8, configured in `hop settings`); rows update as each server responds and the interface stays responsive to keys while probes or refreshes are running.
- Existing `ssh-*` scripts supply the connection; passwords are read from the system keyring (or the legacy inline password) and never printed.
- Network and disk I/O rates appear after the second sample; the first sample shows `sampling...`.
- Health starts at 100 and drops for metrics crossing the warning (`70%`) and critical (`85%`) thresholds. Both thresholds are configurable in `hop settings`, and a profile can override them with `--warn-pct` / `--crit-pct` on `hop create` or `hop edit`. The header shows overall health and fleet counts; critical, warning, offline, and clear states use distinct glyphs and colors, and bars use green / yellow / red thresholds.
- Offline hosts show an explicit reason (host key changed, authentication failed, connection failed, timeout, missing credential, etc.) instead of a blank row.
- Every probe appends a lightweight `ts|level|score|cpu|mem|disk|gpu|error` sample to `$HOP_STATE_DIR/monitor-history/<name>.log` (at most 500 samples per host, mode 600). `hop status --history [name]` prints recent samples oldest first, the Connect picker shows the latest cached level/score badge for each host without connecting, and `H` in `hop monitor` opens a scrollable history view with the latest 50 samples.
- Set `alert_command` to a shell command to run when a host's health level changes and is not `ok` (for example `hop settings set alert_command 'notify-send "hop" "$HOP_ALERT_MESSAGE"'`). The command receives `HOP_ALERT_HOST`, `HOP_ALERT_TARGET`, `HOP_ALERT_LEVEL`, `HOP_ALERT_SCORE`, `HOP_ALERT_MESSAGE`, and `HOP_ALERT_TIMESTAMP`; its output and any failure exit code are appended to `$HOP_STATE_DIR/alerts.log`. State is remembered per host in `$HOP_STATE_DIR/status-alerts`, so a continuing problem does not re-fire until the level changes; returning to `ok` clears it silently.

## ⚙️ Settings

Persistent settings live in `~/.config/hop/config` (override the path with `HOP_CONFIG_FILE`). Environment variables override saved values for that run. Change them from the main menu (**Settings**) or from the CLI:

```bash
hop settings                              # show current values and sources
hop settings set status_parallel 4        # limit concurrent probes
hop settings set monitor_interval 10      # default monitor refresh interval
hop settings set record_sessions off      # stop recording new interactive sessions
hop settings set log_max_mb 500           # prune oldest logs above 500 MB on new sessions
hop settings set alert_command 'terminal-notifier -title hop -message "$HOP_ALERT_HOST $HOP_ALERT_LEVEL"'
hop settings reset                        # restore defaults
```

```text
● Settings ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─
  Parallel probes     8 hosts    default
  Probe timeout       8 seconds  default
  Monitor interval    5 seconds  default
  Record sessions     on         default
  Log retention       0 days     default
  Log size cap        unlimited  default
  Warning threshold   70%        default
  Critical threshold  85%        default
  Alert hook          not set    default
  AI provider         not set    default
  AI endpoint         not set    default
  AI model            not set    default

  Config file         /home/user/.config/hop/config
```

| Key | Default | Range | Controls |
| --- | --- | --- | --- |
| `status_parallel` | `8` | 1–64 | Maximum concurrent status probes |
| `probe_timeout` | `8` | 1–120 | Seconds allowed for each probe |
| `monitor_interval` | `5` | 1–3600 | Default refresh interval for the monitor |
| `record_sessions` | `on` | `on` or `off` | Record interactive ssh sessions (connection log and terminal transcript) |
| `log_retention_days` | `0` | 0–3650 | Auto-prune logs older than N days when recording starts (`0` keeps logs forever) |
| `log_max_mb` | `0` | 0–1048576 | Auto-prune oldest logs when total size exceeds N MB (`0` unbounded) |
| `warn_pct` | `70` | 1–99 | Warning threshold percentage |
| `crit_pct` | `85` | 1–100 | Critical threshold; must be greater than `warn_pct` |
| `alert_command` | empty | single line, up to 512 characters | Shell command run when a host health level changes; receives `HOP_ALERT_*` variables |
| `ai_provider` | empty | `openai`, `anthropic`, or empty | AI provider for drafts, diagnosis, and explanations |
| `ai_endpoint` | empty | `http(s)://...` or empty | AI API base URL (loopback may run keyless) |
| `ai_model` | empty | single token or empty | AI model name |

The interactive Settings form edits the monitoring fields (`Parallel probes`, `Probe timeout`, `Monitor interval`, `Warning`, `Critical`, and `Alert hook`), the Recording section (`Record sessions`, `Log retention (days)`, and `Log max size (MB)`), and the AI section (`AI provider`, `AI endpoint`, `AI model`, and `AI API key`). `Ctrl+S` validates and saves, `Ctrl+R` resets the fields to defaults, and `Esc` cancels; each value is validated before writing and out-of-range values or `crit_pct <= warn_pct` are rejected, while invalid config or environment values fail with a clear error instead of being silently replaced. The AI API key field stores the key in the system keyring and leaving it blank keeps the current key; the key is never written to the config file. The same settings and key can be managed from the CLI with `hop settings set ai_*` and `hop ai key set`.

## 🩺 Doctor

```bash
hop doctor
hop doctor web                 # focus on one profile
hop doctor web --json          # machine-readable checks
```

`hop doctor` checks the bash / expect / ssh / python3 / script tools, the recorder, the keyring backend, config file, favorite and recent lists, the scripts directory and permissions, each script's target metadata, structured profile validation, auth style and key-file readability, recording status, and all settings. Any failure exits with status 1; warnings (for example legacy inline passwords, unreadable identity files, or directory mode not 700) do not fail the command. Passwords are never printed.

Given a profile name or index, checks focus on that host: script executability, profile validation and target, auth material (identity/certificate readability, agent socket, or keyring credential), `known_hosts` presence, ProxyJump hosts, saved forwards, and per-host thresholds. `--json` prints a structured report (`generated_at`, `host`, the counts `ok`, `warnings`, and `failed`, and a `checks` list of `{name, status, detail}` items), exits 0 when there are no failures, and still reports warnings separately.

## 🛠 Commands

| Command | Description |
| --- | --- |
| `create <name> <user> <host> [comment] [options]` | Create a structured connection profile; includes `--port`, `--auth`, `--identity`, `--certificate`, `--proxy-jump`, network options, forwards, `--ssh-option`, `--group`, `--tags`; passwords are never passed on argv |
| `list` / `ls` `[--filter QUERY] [--sort MODE] [--group NAME] [--tag TAG] [--json]` | List scripts with host, note, and cached status; action keys edit, test, forwards, SFTP, logs, and copy `ssh` command; `--filter` preloads or prints matching rows; `--sort name\|recent\|status`; `--json` prints profiles as JSON |
| `quick <user@host[:port]> [options]` | Connect once with profile-level options and validation without saving a script; `--history` lists recent targets; `--promote INDEX NAME` saves a target as a profile |
| `run <index\|name> [--timeout N] [--] <command...>` | Run one remote command through a profile and return its exit status unchanged |
| `key list [--json]` | List local public keys with fingerprints and profiles that use them |
| `key deploy <index\|name> [--identity PATH]` | Install a public key into the remote `authorized_keys` idempotently |
| `key check <index\|name> [--identity PATH]` | Verify public-key login with strict host-key checking |
| `trust list` / `show` / `scan` / `trust` / `forget <name>` | Inspect, scan, explicitly trust, or forget host keys for saved profiles |
| `tunnel list` / `start` / `stop` / `restart` / `status` / `logs <name> [--lines N]` | Manage background SSH tunnels for a profile's saved forwards |
| `batch <selector> [options] -- <command...>` | Run one command on an explicit host selection with dry-run, confirmation, and per-host summary |
| `bundle export <file> (--all \| <name...>) [--force]` | Export structured profiles as an encrypted AES-256 archive |
| `bundle import <file> [--force]` | Validate and import an encrypted profile bundle |
| `clone <index\|name> <new-name>` | Duplicate a profile, its forwards, thresholds, and keyring password |
| `tmux <index\|name> [--session NAME]` | Attach to or create a remote tmux session over a profile |
| `screen <index\|name> [--session NAME]` | Attach to or create a remote GNU screen session over a profile |
| `sftp <index\|name> [remote-path]` | Open interactive SFTP over a profile |
| `sftp <index\|name> ls [path]` / `get` / `put` / `mkdir` / `rmdir` / `rm` | Run strict-host-key batch SFTP file operations |
| `scp <index\|name> [-r] <src> <dst>` | Copy files over a profile; remote paths use the `:path` prefix |
| `forward <index\|name> [options]` | List, add, remove, or clear saved port forwards and regenerate the script |
| `show <index\|name> [--json]` | Show all profile fields and the generated `ssh` command, or print machine-readable JSON |
| `test <index\|name> [--timeout N]` | Test connectivity with a short non-interactive command and report classified failures |
| `edit` / `vi` / `nano` `<index\|name> [options]` | Edit profile fields (including `--user`, `--host`, `--warn-pct`, `--crit-pct`, and repeatable `--set KEY=VALUE`), open the Edit form, or use `--raw` to edit the generated script in `$EDITOR` |
| `import [config-file] [--overwrite] [--dry-run]` | Import concrete hosts from OpenSSH client config |
| `export [--output FILE] [--force] [name...]` | Export profiles as OpenSSH client config |
| `delete` / `rm` / `del` `<index\|name>` | Delete a script and its stored credential |
| `comment` / `note` `<index\|name> [text\|--clear]` | Show or set the script note displayed in pickers |
| `status [--json] [--history] [name\|index]` | Show one-shot visualized server health, machine-readable metrics, or recent persisted history |
| `monitor [--interval N] [name\|index]` | Open the live server monitor dashboard |
| `logs [list [filters] \| show <id\|index> [--grep TEXT] [--redact] [--json] \| remove <id\|index> \| export [filters] [--format text\|html\|json] [--redact] \| prune]` | Browse, content-search, inspect, export as text/HTML/JSON, redact secret patterns, size/age-prune, and remove session logs; `hop logs NAME` is shorthand for `--server NAME` |
| `web [--port N] [--no-open]` | Start the authenticated local HTML console on 127.0.0.1 |
| `doctor [index\|name] [--json]` | Check environment, recorder, keyring, scripts, settings, state, or focus on one profile |
| `settings [show \| set <key> <value> \| reset]` | Show or update persistent settings |
| `ai <create\|plan\|diagnose\|explain\|status\|key>` | Draft connections, diagnose a host's probe snapshot, explain a log or failed test, and manage the AI key/config |
| `backup` / `bak` | Back up all scripts to `~/.ssh/scripts_backup_<timestamp>` |
| `restore <backup-dir>` | Restore from a backup (only `~/.ssh/scripts_backup_*` accepted) |
| `completion <bash\|zsh\|fish>` | Print the completion script for a shell |
| `help [command]` | Show help |
| `version` | Show version |

Indexes from `list` work with `show` / `test` / `edit` / `delete`, `tmux` / `screen` / `sftp` / `scp` / `forward`, `run` / `key` / `trust` / `tunnel` / `clone` / `doctor`, and `export`, for example `hop delete 1`. Every subcommand supports `-h` / `--help`.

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

Each generated password script reads the password at run time from the `hop:<name>` service using the backend of the platform it was created on. `hop delete` removes the matching credential too, and switching a profile from password to key or agent authentication removes its old credential. Key and agent profiles have no stored credential. Legacy inline-password scripts continue to load as password profiles; they are never generated by current `hop` versions.

> [!TIP]
> Moving a generated password script to another operating system? Recreate it on the target machine so it uses that platform's keyring backend. Key and agent scripts have no keyring dependency, but account for identity file paths on the target.

## ⚙️ Environment variables

| Variable | Default | Description |
| --- | --- | --- |
| `HOP_SCRIPTS_DIR` | `~/.ssh/scripts` | Directory holding connection scripts |
| `HOP_SSH_DIR` | `~/.ssh` | Directory holding backup folders |
| `HOP_CONFIG_FILE` | `~/.config/hop/config` | Path to the persistent settings file |
| `HOP_STATE_DIR` | directory of `HOP_CONFIG_FILE` | Directory holding `favorites`, `recent`, `quick-recent`, `monitor-history`, `status-alerts`, `alerts.log`, `tunnels`, and `records` |
| `HOP_RECORDS_DIR` | `$HOP_STATE_DIR/records` | Directory holding session logs |
| `HOP_RECORD_SCRIPT_BIN` | auto-detected `script` | Path to the terminal recorder used for session recording |
| `HOP_RECORD_SESSIONS` | `on` | Override `record_sessions` for one run (`on` or `off`) |
| `HOP_LOG_RETENTION_DAYS` | `0` | Override `log_retention_days` for one run (`0` keeps logs forever) |
| `HOP_LOG_MAX_MB` | `0` | Override `log_max_mb` for one run (`0` = unbounded) |
| `HOP_ALERT_COMMAND` | empty | Override `alert_command` for one run |
| `HOP_BUNDLE_PASSWORD` | unset | Encryption password for `hop bundle export` / `import`; when unset hop prompts without echo |
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | Path to the expect binary |
| `HOP_SECURITY_BIN` | `/usr/bin/security` | Path to the macOS Keychain tool (overridable for tests) |
| `HOP_SSH_BIN` | `/usr/bin/ssh` | Path to the ssh binary embedded in generated profiles and used by status probes |
| `HOP_SFTP_BIN` | `/usr/bin/sftp` | Path to the sftp binary used by `hop sftp` |
| `HOP_SCP_BIN` | `/usr/bin/scp` | Path to the scp binary used by `hop scp` |
| `HOP_KNOWN_HOSTS_FILE` | `~/.ssh/known_hosts` | known_hosts file read and updated by `hop trust` |
| `HOP_SSH_KEYSCAN_BIN` | `ssh-keyscan` | Path to ssh-keyscan used by `hop trust scan` / `trust` |
| `HOP_REMOTE_TIMEOUT` | `8` | Seconds allowed for each status probe (`probe_timeout`) |
| `HOP_MONITOR_INTERVAL` | `5` | Default refresh interval for the monitor (`monitor_interval`) |
| `HOP_STATUS_PARALLEL` | `8` | Maximum concurrent status probes (`status_parallel`) |
| `HOP_STATUS_WARN_PCT` | `70` | Warning threshold for CPU, memory, disk, and GPU meters (`warn_pct`) |
| `HOP_STATUS_CRIT_PCT` | `85` | Critical threshold for CPU, memory, disk, and GPU meters (`crit_pct`); profile `--warn-pct` / `--crit-pct` overrides take precedence |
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
│   │   ├── connect_session.sh # Interactive connection wrapper with session recording and recorded quick commands
│   │   ├── ai_request.py   # Provider request helper for drafts and host diagnosis
│   │   ├── format.sh       # Uptime, storage, percentage, and rate formatting
│   │   ├── input.sh        # Raw key decoding, UTF-8 input, navigation keys
│   │   ├── keyring.sh      # System keyring backends (macOS Keychain, Linux secret-tool)
│   │   ├── log.sh          # log_* / die
│   │   ├── prefs.sh        # Favorites and recent connection persistence
│   │   ├── profile.sh      # Structured connection profile model, validation, ssh argv
│   │   ├── profile_cli.sh  # Shared create/edit/quick profile option parser
│   │   ├── search.sh       # Shared list/picker search text from profile metadata
│   │   ├── record.sh       # Session recording lifecycle
│   │   ├── record_log.sh   # Connection log parsing and recording metadata loading
│   │   ├── record_text.py  # Safe plain-text rendering of recorded terminal transcripts
│   │   ├── log_export.py   # Session log JSON, standalone HTML, and redaction helper
│   │   ├── remote.sh       # Read-only remote probe, diagnostics, and command execution
│   │   ├── remote_exec.exp # Non-interactive expect runner (password prompt handling)
│   │   ├── tunnel_exec.exp # Background password tunnel expect runner
│   │   ├── transfer_exec.exp # Interactive/batch sftp and scp expect runner with host-key confirmation
│   │   ├── settings.sh     # Persistent settings load, validation, and save
│   │   ├── ssh_config.py   # OpenSSH config parser for hop import
│   │   ├── status_data.sh  # Per-host state arrays and blocking probe collection
│   │   ├── status_history.sh # Probe history samples, cached levels, and alert hook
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
│   ├── web/
│   │   ├── server.py       # Local-only authenticated HTML console server
│   │   ├── api.py          # JSON API and SFTP/log/trust operations over the hop CLI
│   │   └── static/         # index.html, style.css, app.js
│   └── commands/           # create / ai / ai_diagnose / ai_explain / list / picker / multiplexer / quick / run / key / trust / tunnel / batch / bundle / clone / transfer / web / forward / show / test / edit / delete / sshconfig / form / form_render / form_flow / comment / status / monitor / record / record_view / record_list / record_browse / doctor / settings / backup / restore / completion / menu / menu_tools
└── tests/
    ├── smoke.sh            # Sandbox smoke tests
    ├── features_test.sh    # Hermetic tests for operations, logs, bundles, thresholds, and AI explain
    ├── record_pty_test.py  # PTY end-to-end session recording tests
    ├── profile_pty_test.py # PTY host-key confirmation and keyring password tests
    ├── advanced_features_test.py # Trust, key list, SFTP batch, logs HTML/JSON/redact, web console
    └── ui_pty_test.py      # PTY tests for the main menu, Connect palette, picker palette, logs search, and monitor history
```

## ✅ Tests

```bash
bash tests/smoke.sh
```

Tests run in temporary sandboxes with `HOP_SCRIPTS_DIR`, `HOP_SSH_DIR`, and `HOP_CONFIG_FILE` overridden, so they never touch real connection scripts, recorded sessions, settings, or the system keyring. `tests/smoke.sh` covers structured profiles, key/agent scripts, validation, `show`/`test`, OpenSSH import/export roundtrips, list filtering, quick connect, tmux/screen, SFTP/SCP argument handling, port-forward management, settings, and doctor. It runs `tests/features_test.sh` with fake ssh/expect binaries for profile JSON and `--set` edits, clone, quick history/promote, `run`, key deploy/check, tunnel lifecycle, batch selection/dry-run/failure handling, log `--grep` / alias / size pruning, encrypted bundles, per-host thresholds, history, alert dedupe, and AI explain (including a local mock provider). It also runs `tests/record_pty_test.py` for session recording, log filters, export, prune, retention cleanup, `tests/profile_pty_test.py` for password-profile and SFTP host-key confirmation plus keyring authentication, `tests/ui_pty_test.py` for the flat five-item main menu, empty Connect palette, Connect palette Quick flow, Add / Settings form context and hints, Ctrl+K picker palette Clone, logs content search and viewer AI explain, and monitor History through PTY tests, and `tests/advanced_features_test.py` for the host-key trust center, key list, SFTP batch operations (including the password expect path), logs HTML/JSON/redaction, and the authenticated web console APIs including SFTP upload/download.

## 🗺 Roadmap

Natural-language connection drafts, structured profiles, OpenSSH config import/export, single-host AI diagnosis, quick connect with history and promotion, tmux/screen sessions, SFTP/SCP transfers, port-forward management, background tunnels, remote command execution, key deployment and verification, batch execution, encrypted bundles, profile cloning, list filtering/sorting/JSON, filtered/content-searched/exported/size-pruned logs with HTML/JSON and redaction, host-key trust center, key listing, SFTP batch operations, a local HTML console, per-host thresholds, monitoring history and alert hooks, focused doctor checks, and AI error explanations are available. Ideas for later:

- **Parallel batch execution** — opt-in concurrency with a limit for large fleets
- **Scheduled status snapshots** — periodic probes with trend views over monitor history
- **Saved command snippets** — reusable commands attached to profiles or groups

## 📄 License

MIT — see [LICENSE](LICENSE).
