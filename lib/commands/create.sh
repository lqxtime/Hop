#!/bin/bash
# Hopper - create command
# Generates an expect wrapper that reads the password from the system keychain.

set -euo pipefail

show_create_help() {
    cat << 'EOF'
用法: hop create <名称> <用户名> <服务器地址>

创建新的 SSH 连接脚本，密码通过系统钥匙串交互输入并保存。
钥匙串条目: 服务 hop:<名称>，账户为当前登录用户。

选项:
  -h, --help       显示帮助信息
EOF
}

# Write the expect wrapper to the target file.
# The password is not stored here: at run time the wrapper asks security
# for the service hop:<name>.
write_script() {
    local target=$1
    local name=$2
    local user=$3
    local server=$4

    cat > "$target" <<EOF
#!/usr/bin/expect -f
# 自动生成的 SSH 连接脚本: ssh-${name}
# 由 hop create 生成；密码不保存在本文件，运行时从系统钥匙串读取。
# 钥匙串条目: 服务 ${KEYCHAIN_SERVICE_PREFIX}${name}，账户为当前登录用户（\$env(USER)）
set timeout 30
set service "${KEYCHAIN_SERVICE_PREFIX}${name}"
if {[catch {exec ${SECURITY_BIN} find-generic-password -a \$env(USER) -s \$service -w} output]} {
    puts stderr "ssh-${name}: 读取钥匙串凭据失败（服务 \$service）: \$output"
    exit 1
}
set password [string trimright \$output "\r\n"]
if {\$password eq ""} {
    puts stderr "ssh-${name}: 钥匙串凭据为空（服务 \$service），请用 hop create 重新生成"
    exit 1
}
spawn /usr/bin/ssh ${user}@${server}
expect {
    "*Host key verification failed*" {
        puts stderr "ssh-${name}: 主机密钥校验失败（known_hosts 记录与当前服务器不匹配）"
        exit 1
    }
    "*yes/no*" {
        send "yes\r"
        expect {
            "*assword:" {
                send "\$password\r"
            }
            timeout {
                puts stderr "ssh-${name}: 确认主机后等待密码提示超时"
                exit 1
            }
            eof {
                puts stderr "ssh-${name}: 确认主机后连接被关闭"
                exit 1
            }
        }
    }
    "*assword:" {
        send "\$password\r"
    }
    timeout {
        puts stderr "ssh-${name}: 等待登录提示超时"
        exit 1
    }
    eof {
        puts stderr "ssh-${name}: 连接在认证前被关闭"
        exit 1
    }
}
interact
set result [wait]
set code [lindex \$result 3]
if {![string is integer -strict \$code]} {
    set code 1
}
exit \$code
EOF
}

create_script() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_create_help
        return 0
    fi
    if [ $# -ne 3 ]; then
        die "用法: hop create <名称> <用户名> <服务器地址>（执行后由系统钥匙串交互输入密码）"
    fi

    local name=$1
    local user=$2
    local server=$3

    is_valid_name "$name" || die "非法脚本名: ${name}（仅允许字母数字开头，可含 . _ -）"
    is_valid_user "$user" || die "非法用户名: ${user}（仅允许字母数字 . _ -）"
    is_valid_host "$server" || die "非法服务器地址: ${server}（仅支持主机名或 IPv4，不能以 - 开头）"
    [ -n "${USER:-}" ] || die "环境变量 USER 未设置，无法确定钥匙串账户"

    if [ ! -x "$SECURITY_BIN" ]; then
        die "未找到 ${SECURITY_BIN}：新版 create 依赖 macOS 钥匙串保存密码"
    fi
    if [ ! -x "$EXPECT_BIN" ]; then
        die "未找到 ${EXPECT_BIN}：请先安装 expect（例如 brew install expect）"
    fi

    ensure_scripts_dir

    local script_file="${SCRIPTS_DIR}/ssh-${name}"
    if [ -f "$script_file" ]; then
        log_warning "脚本 ssh-${name} 已存在"
        local confirm=''
        read -r -p "是否覆盖? (y/N): " confirm || confirm=''
        if [ "$confirm" != "y" ] && [ "$confirm" != "Y" ]; then
            echo "已取消"
            return 0
        fi
    fi

    # Write to a temp file and atomically replace only after the keychain
    # entry is stored, so a failure never leaves a half-made script behind.
    local tmp_file=''
    if ! tmp_file=$(mktemp "${SCRIPTS_DIR}/.ssh-${name}.tmp.XXXXXX"); then
        die "无法创建临时文件（目录: ${SCRIPTS_DIR}）"
    fi
    HOP_TEMP_FILES+=("$tmp_file")

    if ! write_script "$tmp_file" "$name" "$user" "$server"; then
        rm -f -- "$tmp_file"
        die "写入临时脚本失败: ${tmp_file}"
    fi

    echo "请输入 ssh-${name} 的登录密码（由系统钥匙串提示并保存，输入不回显）:"
    if ! "$SECURITY_BIN" add-generic-password -U -a "$USER" -s "${KEYCHAIN_SERVICE_PREFIX}${name}" -w; then
        rm -f -- "$tmp_file"
        die "写入系统钥匙串失败，未创建脚本 ssh-${name}"
    fi

    if ! chmod 700 "$tmp_file"; then
        rm -f -- "$tmp_file"
        if ! "$SECURITY_BIN" delete-generic-password -a "$USER" -s "${KEYCHAIN_SERVICE_PREFIX}${name}" > /dev/null 2>&1; then
            log_warning "警告: 回滚钥匙串条目失败，请手动删除服务 ${KEYCHAIN_SERVICE_PREFIX}${name}"
        fi
        die "设置脚本权限失败，未创建脚本 ssh-${name}"
    fi

    if ! mv -f -- "$tmp_file" "$script_file"; then
        rm -f -- "$tmp_file"
        if ! "$SECURITY_BIN" delete-generic-password -a "$USER" -s "${KEYCHAIN_SERVICE_PREFIX}${name}" > /dev/null 2>&1; then
            log_warning "警告: 回滚钥匙串条目失败，请手动删除服务 ${KEYCHAIN_SERVICE_PREFIX}${name}"
        fi
        die "安装脚本失败: ${script_file}"
    fi

    log_success "已创建脚本: ${script_file}"
    echo "  使用方法: ssh-${name}（密码已保存到系统钥匙串，服务名 ${KEYCHAIN_SERVICE_PREFIX}${name}）"
}
