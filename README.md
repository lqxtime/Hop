# hop

[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Platform: macOS](https://img.shields.io/badge/platform-macOS-lightgrey.svg)](#环境要求)

```
 _
| |__   ___  _ __
| '_ \ / _ \| '_ \
| | | | (_) | |_) |
|_| |_|\___/| .__/  新一代 AI SSH 管理器
            |_|
```

hop 的定位是**新一代 AI SSH 管理器**。它管理 `~/.ssh/scripts/ssh-<名称>` 这类 expect 连接脚本，登录密码保存在 macOS 系统钥匙串里，脚本文件本身不落明文，连接时由系统钥匙串取出密码自动填写。

AI 能力是 hop 的下一步方向（见[路线](#路线)）：在现有连接管理之上，用 AI 帮你创建连接、诊断连接问题、理解会话与密钥风险。当前版本先把脚本管理、钥匙串安全和终端体验做扎实。

## 特性

- 一键创建自动填密码的 SSH 连接脚本，密码由系统钥匙串交互输入
- 脚本内只保存服务名 `hop:<名称>`，密码不进脚本、不进命令历史
- 完整的管理命令：列表、查看（默认脱敏）、编辑、删除、备份、恢复
- 兼容旧版内嵌明文密码的 `ssh-*` 脚本：可查看（默认脱敏）、编辑、删除清理
- 支持 bash / zsh / fish 命令补全
- 终端配色遵循 `NO_COLOR`、`TERM=dumb` 和「输出不是终端」三条规则
- 仅依赖 macOS 自带的 bash 3.2 与 `expect`

## 环境要求

- macOS
- `expect`（`brew install expect`）

## 安装

```bash
git clone https://github.com/lqxtime/hop.git ~/Desktop/Program/hop
cd ~/Desktop/Program/hop
./install.sh
```

`install.sh` 会把 `hop` 软链接到 `~/.local/bin/hop`；如果该目录不在 `PATH` 里，脚本会提示如何加入 `~/.zshrc`。也可以不安装，直接运行 `./hop`。

### 启用命令补全

```bash
# zsh（放在 compinit 之后）
echo 'eval "$(hop completion zsh)"' >> ~/.zshrc

# bash
echo 'eval "$(hop completion bash)"' >> ~/.bashrc

# fish
hop completion fish > ~/.config/fish/completions/hop.fish
```

## 快速开始

直接在终端运行 `hop`，会进入交互式主菜单：

```text
██╗  ██╗ ██████╗ ██████╗
██║  ██║██╔═══██╗██╔══██╗
███████║██║   ██║██████╔╝  github.com/lqxtime/hop
██╔══██║██║   ██║██╔═══╝   新一代 AI SSH 管理器
██║  ██║╚██████╔╝██║
╚═╝  ╚═╝ ╚═════╝ ╚═╝

➤ 1. Create      创建 SSH 连接脚本
  2. List        列出所有脚本
  3. Show        查看脚本内容
  4. Edit        编辑脚本
  5. Delete      删除脚本及钥匙串凭据

↑↓  |  Enter  |  M More  |  V Version  |  Q Quit
```

`↑↓` / `j` / `k` 移动，`Enter` 确认，数字键直接执行对应项，`M` 查看完整帮助，`V` 查看版本，`Q` 退出。Show / Edit / Delete 会先进入脚本选择列表；非终端环境（管道、脚本）下无参数运行会直接打印帮助。

也可以直接用子命令：

```bash
hop create myserver user 192.168.1.100   # 创建脚本，按提示输入密码
hop list                                 # 列出所有脚本
~/.ssh/scripts/ssh-myserver              # 直接连接
```

把 `~/.ssh/scripts` 加入 `PATH` 后，也可以直接敲 `ssh-myserver`。

```text
$ hop list

SSH Scripts (2)

  ➤ 1. ssh-A100
  ➤ 2. ssh-x60

  • 共 2 个脚本
```

## 命令

| 命令 | 说明 |
| --- | --- |
| `create <名称> <用户名> <地址>` | 创建连接脚本，密码由系统钥匙串交互输入 |
| `list` / `ls` | 列出所有脚本 |
| `show` / `cat` `<序号\|名称> [--reveal]` | 显示脚本内容，默认脱敏 |
| `edit` / `vi` / `nano` `<序号\|名称>` | 用 `$EDITOR`（默认 nano）编辑脚本 |
| `delete` / `rm` / `del` `<序号\|名称>` | 删除脚本及钥匙串凭据 |
| `backup` / `bak` | 备份所有脚本到 `~/.ssh/scripts_backup_<时间戳>` |
| `restore <备份目录>` | 从备份恢复（仅接受 `~/.ssh/scripts_backup_*`） |
| `completion <bash\|zsh\|fish>` | 输出对应 shell 的补全脚本 |
| `help [命令]` | 显示帮助 |
| `version` | 显示版本 |

`list` 输出的序号可以直接传给 `show` / `edit` / `delete`，例如 `hop delete 1`。每个子命令都支持 `-h` / `--help`。

## 钥匙串条目

- 服务名：`hop:<名称>`
- 账户：当前登录用户（`$USER`）
- 查看：在「钥匙串访问」里搜索 `hop:`
- 手动删除：`security delete-generic-password -a "$USER" -s "hop:<名称>"`

`hop delete` 会一并清理对应条目；查找返回「条目不存在」时视为旧版脚本，不报错。

## 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `HOP_SCRIPTS_DIR` | `~/.ssh/scripts` | 连接脚本所在目录 |
| `HOP_SSH_DIR` | `~/.ssh` | 备份目录所在目录 |
| `HOP_EXPECT_BIN` | `/usr/bin/expect` | expect 可执行文件路径 |
| `NO_COLOR` | 未设置 | 非空时关闭彩色输出 |

## 目录结构

```
hop/
├── hop                     # 入口，只做路径解析和命令分发
├── install.sh              # 安装（软链接到 ~/.local/bin）
├── lib/
│   ├── core/
│   │   ├── base.sh         # 常量、配色、图标、校验与脚本发现
│   │   ├── common.sh       # 统一加载入口
│   │   ├── log.sh          # log_* / die
│   │   └── ui.sh           # banner、帮助、版本
│   └── commands/           # create / list / show / edit / delete / backup / restore / completion / menu
└── tests/
    └── smoke.sh            # 沙箱冒烟测试
```

## 测试

```bash
bash tests/smoke.sh
```

测试在临时目录里运行，通过 `HOP_SCRIPTS_DIR` / `HOP_SSH_DIR` 指向沙箱，不会读写真实的连接脚本和钥匙串。

## 路线

hop 是新一代 AI SSH 管理器，当前先把连接脚本管理和钥匙串安全做扎实，接下来围绕 AI 展开：

- 自然语言创建连接：说清楚服务器、用户和用途，生成并校验连接脚本
- 连接失败诊断：对超时、认证失败、主机密钥变化给出原因和修复步骤
- 会话与密钥洞察：找出过期连接、明文密码脚本、可迁移到钥匙串的条目
- 运维助手：批量检查服务器状态并给出可执行建议

## 许可

MIT，见 [LICENSE](LICENSE)。
