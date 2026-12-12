#!/bin/sh
# socks5-installer-managed-command-v1
# Independent service installer. Protocol implementation: go-gost/gost.
set -eu
LC_ALL=C
export LC_ALL

GOST_VERSION=3.3.3
ACCOUNT=socks5-gost
CONFIG_BASE=/etc/socks5-gost
BIN_BASE=/usr/local/bin/socks5-gost
COMMAND_PATH=/usr/local/bin/socks5
BACKUP_ROOT=/var/backups
SERVICE=socks5-gost
BIN=/usr/local/bin/socks5-gost
CONFIG_DIR=/etc/socks5-gost
CONFIG=/etc/socks5-gost/config.json
STATE=/etc/socks5-gost/install.meta
UNIT=/etc/systemd/system/socks5-gost.service
INIT=/etc/init.d/socks5-gost
WORK_DIR=
TTY_STATE=

die() { printf '错误：%s\n' "$*" >&2; exit 1; }
say() { printf '%s\n' "$*"; }

set_instance() {
    case "$1" in
        default) SERVICE=socks5-gost; CONFIG_DIR=$CONFIG_BASE; BIN=$BIN_BASE ;;
        *) validate_port "$1" || die '实例端口无效。'
            SERVICE="socks5-gost-$1"; CONFIG_DIR="$CONFIG_BASE-$1"; BIN="$BIN_BASE-$1" ;;
    esac
    CONFIG="$CONFIG_DIR/config.json"; STATE="$CONFIG_DIR/install.meta"
    UNIT="/etc/systemd/system/$SERVICE.service"; INIT="/etc/init.d/$SERVICE"
}

registered_instances() (
    for directory in "$CONFIG_BASE" "$CONFIG_BASE"-[0-9]*; do
        if [ ! -d "$directory" ] || [ -L "$directory" ] || [ ! -f "$directory/install.meta" ]; then continue; fi
        grep -qx 'format=1' "$directory/install.meta" || continue
        recorded_port=$(awk -F = '$1=="port" {print $2}' "$directory/install.meta")
        validate_port "$recorded_port" || continue
        if [ "$directory" = "$CONFIG_BASE" ]; then say default
        else
            suffix=${directory#"$CONFIG_BASE"-}
            [ "$suffix" = "$recorded_port" ] || continue
            say "$suffix"
        fi
    done
)

select_existing_instance() {
    require_platform
    wanted_port=${1:-}
    if [ -n "$wanted_port" ]; then validate_port "$wanted_port" || die '实例端口无效。'; fi
    # These identifiers are emitted as validated numbers or the word default.
    # shellcheck disable=SC2046
    set -- $(registered_instances)
    [ "$#" -gt 0 ] || die '尚未添加 SOCKS5，请从菜单选择添加。'
    if [ -z "$wanted_port" ]; then
        if [ "$#" -eq 1 ]; then set_instance "$1"; return 0; fi
        [ -t 0 ] || die '存在多个 SOCKS5，请使用 --port 指定监听端口。'
        list_proxies
        printf '请选择要操作的监听端口: '; IFS= read -r wanted_port
        validate_port "$wanted_port" || die '实例端口无效。'
    fi
    for instance in "$@"; do
        set_instance "$instance"
        if [ "$(awk -F = '$1=="port" {print $2}' "$STATE")" = "$wanted_port" ]; then return 0; fi
    done
    die "找不到监听端口 $wanted_port 的 SOCKS5。"
}

parse_instance_args() {
    SELECT_PORT=
    case "$#" in
        0) ;;
        2) [ "$1" = --port ] || die '用法：命令 [--port 监听端口]'; SELECT_PORT=$2 ;;
        *) die '用法：命令 [--port 监听端口]' ;;
    esac
}

assert_unused_port() (
    for instance in $(registered_instances); do
        set_instance "$instance"
        [ "$(awk -F = '$1=="port" {print $2}' "$STATE")" != "$1" ] || die "监听端口 $1 已有 SOCKS5。"
    done
)

reusable_binary() (
    for instance in $(registered_instances); do
        set_instance "$instance"
        if grep -qx "version=$GOST_VERSION" "$STATE" && [ -f "$BIN" ] && [ ! -L "$BIN" ] && [ -x "$BIN" ]; then
            printf '%s\n' "$BIN"
            return 0
        fi
    done
)

install_manager() {
    require_root
    manager_source=${1:-$0}
    if [ ! -f "$manager_source" ]; then
        manager_source=$(command -v "$manager_source") || die '找不到管理脚本，请下载为文件后运行。'
    fi
    [ -f "$manager_source" ] || die '请将完整脚本下载为文件后运行。'
    grep -qx '# socks5-installer-managed-command-v1' "$manager_source" || die '管理脚本标识不匹配。'
    sh -n "$manager_source" || die '管理脚本语法检查失败。'
    [ ! -L "$COMMAND_PATH" ] || die 'socks5 同名路径是符号链接，请先检查。'
    if [ -e "$COMMAND_PATH" ]; then
        [ -f "$COMMAND_PATH" ] || die 'socks5 同名路径不是普通文件。'
        grep -qx '# socks5-installer-managed-command-v1' "$COMMAND_PATH" || die '已有其他软件的 socks5 同名命令，请先检查。'
        manager_hash=$(sha256sum "$COMMAND_PATH" | awk '{print $1}')
        if [ "$manager_hash" = "$(sha256sum "$manager_source" | awk '{print $1}')" ]; then return 0; fi
        ensure_backup_parent "$BACKUP_ROOT"
        command_backup=$(mktemp -d "$BACKUP_ROOT/socks5-command.XXXXXXXX")
        chmod 0700 "$command_backup"
        cp -p "$COMMAND_PATH" "$command_backup/manager.sh"
        verify_archive "$command_backup/manager.sh" "$manager_hash" || die '旧管理命令备份校验失败。'
    fi
    mkdir -p "$(dirname "$COMMAND_PATH")"
    manager_stage=$(mktemp "$(dirname "$COMMAND_PATH")/.socks5-command.XXXXXXXX")
    install -m 0755 "$manager_source" "$manager_stage"
    chown root:root "$manager_stage"
    mv -f "$manager_stage" "$COMMAND_PATH"
    say '管理命令已就绪，重新登录 SSH 后输入 socks5 即可打开菜单。'
}

validate_port() {
    validate_public_port "$1" && [ "$1" -ge 1024 ]
}

validate_public_port() {
    case "${1:-}" in ''|0*|*[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 5 ] && [ "$1" -le 65535 ]
}

validate_user() {
    case "${1:-}" in ''|*[!a-zA-Z0-9_.-]*) return 1 ;; esac
    [ "${#1}" -le 32 ]
}

validate_password() {
    # Printable ASCII except whitespace, quote and backslash; safe for JSON.
    [ "${#1}" -ge 12 ] && [ "${#1}" -le 128 ] || return 1
    case "$1" in *[!\!-\~]*|*\"*|*\\*) return 1 ;; esac
}

validate_bind() {
    case "${1:-}" in ''|*[!0-9a-fA-F:.]*) return 1 ;; esac
    printf '%s\n' "${1:-}" | awk '
    function groups(s, a, n,i) {
        if (s == "") return 0
        n=split(s,a,":")
        for(i=1;i<=n;i++) if(a[i] !~ /^[0-9a-fA-F]+$/ || length(a[i])>4) return -100
        return n
    }
    /:/ {
        s=$0; p=index(s,"::")
        if(p) {
            l=substr(s,1,p-1); r=substr(s,p+2)
            if(index(r,"::")) exit 1
            x=groups(l); y=groups(r)
            exit !(x>=0 && y>=0 && x+y<8)
        }
        exit !(groups(s)==8)
    }
    {
        n=split($0,a,"."); if(n!=4) exit 1
        for(i=1;i<=4;i++) {
            if(a[i] !~ /^[0-9]+$/ || length(a[i])>3 || a[i]+0>255) exit 1
            if(length(a[i])>1 && substr(a[i],1,1)=="0") exit 1
        }
        exit 0
    }'
}

map_arch() {
    case "$1" in
        x86_64|amd64) say amd64 ;;
        aarch64|arm64) say arm64 ;;
        armv7l|armv7) say armv7 ;;
        i386|i686|386) say 386 ;;
        *) return 1 ;;
    esac
}

validate_host() {
    case "${1:-}" in
        ''|*[!a-zA-Z0-9.:-]*) return 1 ;;
        *:*) validate_bind "$1"; return $? ;;
        *[!0-9.]*) ;;
        *) validate_bind "$1"; return $? ;;
    esac
    [ "${#1}" -le 253 ] || return 1
    printf '%s\n' "$1" | awk -F . '{
        for(i=1;i<=NF;i++)
            if(length($i)<1 || length($i)>63 || $i ~ /^-/ || $i ~ /-$/) exit 1
    }'
}

uri_encode() {
    # Read credentials through stdin, keeping them out of process arguments.
    printf '%s' "$1" | od -An -v -tu1 | awk '{
        for(i=1;i<=NF;i++) {
            c=sprintf("%c",$i)
            if(c ~ /^[a-zA-Z0-9._~-]$/) printf "%s",c
            else printf "%%%02X",$i
        }
    }'
}

render_link() (
    validate_host "$1" && validate_public_port "$2" && validate_user "$3" && validate_password "$4" || return 1
    case "$1" in *:*) host="[$1]" ;; *) host=$1 ;; esac
    printf 'socks5://%s:%s@%s:%s\n' "$3" "$(uri_encode "$4")" "$host" "$2"
)

connection_host() (
    case "$1" in
        0.0.0.0) family=-4; lookup=https://api.ipify.org ;;
        *[!0:]*) printf '%s\n' "$1"; return 0 ;;
        *) family=-6; lookup=https://api6.ipify.org ;;
    esac
    address=$(curl --proto '=https' -fsS "$family" --connect-timeout 3 --max-time 5 \
        --max-filesize 64 "$lookup" 2>/dev/null) || return 1
    validate_bind "$address" || return 1
    case "$address" in
        0.0.0.0) return 1 ;;
        *:*) [ "$family" = -6 ] || return 1
            case "$address" in *[!0:]*) ;; *) return 1 ;; esac ;;
        *) [ "$family" = -4 ] || return 1 ;;
    esac
    printf '%s\n' "$address"
)

show_connection_link() (
    # URLs contain the password; display only on the controlling terminal.
    if ! ( : >/dev/tty ) 2>/dev/null; then
        say '连接链接含密码；请在交互终端运行 sh /root/socks5-install.sh link 查看。'
        return 0
    fi
    host=${1:-}; public_port=${2:-$PORT}
    if [ -z "$host" ]; then
        printf '正在获取连接地址（公网 IP 查询最多等待 5 秒）…\n' >/dev/tty
        if ! host=$(connection_host "$BIND"); then
            host=your-server.example
            printf '未能获取公网 IP；请将下方 your-server.example 替换为服务器公网 IP 或域名。\n' >/dev/tty
        fi
    fi
    printf 'SOCKS5 连接链接：\n' >/dev/tty
    render_link "$host" "$public_port" "$USERNAME" "$PASSWORD" >/dev/tty
    printf 'NAT 小鸡请使用服务商提供的公网地址和映射端口，可运行 link --host 公网地址 --public-port 公网端口。\n' >/dev/tty
)

load_link_config() {
    BIND=$(awk -F = '$1=="bind" {print $2}' "$STATE")
    PORT=$(awk -F = '$1=="port" {print $2}' "$STATE")
    # The installer writes this single-line auth object; quotes and backslashes
    # are excluded from credentials, so field boundaries are unambiguous.
    USERNAME=$(awk -F '"' '$2=="auth" && $4=="username" && $8=="password" {print $6}' "$CONFIG")
    PASSWORD=$(awk -F '"' '$2=="auth" && $4=="username" && $8=="password" {print $10}' "$CONFIG")
    if ! validate_bind "$BIND" || ! validate_port "$PORT" || ! validate_user "$USERNAME" || ! validate_password "$PASSWORD"; then
        die '无法读取连接信息，请检查本安装器生成的配置和安装记录。'
    fi
}

link_proxy() {
    public_host=; public_port=; selected_port=
    while [ "$#" -gt 0 ]; do
        [ "$#" -ge 2 ] || die "参数缺少值：$1"
        case "$1" in
            --port) selected_port=$2 ;;
            --host) public_host=$2; validate_host "$public_host" || die '公网地址需为 IP（不加方括号）或域名。' ;;
            --public-port) public_port=$2; validate_public_port "$public_port" || die '公网端口需为 1–65535，不能有前导零。' ;;
            *) die "未知参数：$1；参见 help。" ;;
        esac
        shift 2
    done
    select_existing_instance "$selected_port"
    require_install
    load_link_config
    show_connection_link "$public_host" "$public_port"
    unset PASSWORD
}

asset_hash() {
    case "$1" in
        amd64) say f4c1255dc892a7014c0ad6e5f1c3573108f7bea4403f04f21873406ab58aa666 ;;
        arm64) say 4c704c92df6eeea8a3b08d0de4fd3c44343095a20136b3b6cf334f98d2f174ab ;;
        armv7) say 721343061accae0003c380eec61188dda75f5d324ce9ffdd733c4251cb9d2210 ;;
        386) say e7f6c18813cf6a1be78e563affa5e481622f1bd8d5916f3c15c54fed6b857813 ;;
        *) return 1 ;;
    esac
}

render_config() {
    validate_bind "$1" && validate_port "$2" && validate_user "$3" && validate_password "$4" || return 1
    case "$1" in *:*) endpoint="[$1]:$2" ;; *) endpoint="$1:$2" ;; esac
    cat <<EOF
{
  "services": [{
    "name": "socks5",
    "addr": "$endpoint",
    "handler": {
      "type": "socks5",
      "auth": {"username": "$3", "password": "$4"},
      "metadata": {"udp": false, "bind": false}
    },
    "listener": {"type": "tcp"}
  }]
}
EOF
}

verify_archive() {
    [ -f "$1" ] || return 1
    actual_hash=$(sha256sum "$1" | awk '{print $1}') || return 1
    [ "$actual_hash" = "$2" ]
}

cleanup() {
    if [ -n "$TTY_STATE" ]; then stty "$TTY_STATE" </dev/tty || true; fi
    # Staging files may include credentials; the directory is root-only.
    if [ -n "$WORK_DIR" ]; then say "安装工作目录（仅 root 可读，可能包含配置）：$WORK_DIR" >&2; fi
}

require_root() { [ "$(id -u)" -eq 0 ] || die '请使用 root 或 sudo sh 运行。'; }

require_platform() {
    require_root
    [ "$(uname -s)" = Linux ] || die '仅支持 Linux。'
    [ -r /etc/os-release ] || die '找不到 /etc/os-release。'
    # Source the OS metadata in a subshell so its variables cannot overwrite
    # installer settings (Ubuntu defines VERSION, among other names).
    platform_id=$(
        # shellcheck disable=SC1091
        . /etc/os-release
        printf '%s' "$ID"
    )
    case "$platform_id" in
        alpine)
            if ! command -v rc-service >/dev/null || ! command -v rc-update >/dev/null; then
                die '需要 OpenRC。'
            fi
            MANAGER=openrc
            ;;
        debian|ubuntu)
            if ! command -v systemctl >/dev/null || [ ! -d /run/systemd/system ]; then
                die '需要正在运行的 systemd。'
            fi
            MANAGER=systemd
            ;;
        *) die '支持 Debian/Ubuntu（systemd）和 Alpine（OpenRC）。' ;;
    esac
}

install_dependencies() {
    say '[2/4] 正在检查并安装依赖，下面显示软件源和包管理器进度…'
    if [ "$MANAGER" = openrc ]; then
        apk add --no-cache curl ca-certificates tar iproute2 || die '安装依赖失败，请查看上方 apk 错误信息。'
    else
        say '正在更新软件包索引；软件源连接超时 30 秒，失败最多重试 2 次。'
        apt-get -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 \
            -o Acquire::Retries=2 -o DPkg::Lock::Timeout=60 \
            -o APT::Update::Error-Mode=any update || die '更新软件包索引失败，请查看上方的软件源、网络或锁错误。'
        say '正在安装依赖；若其他程序正在管理软件包，最多等待锁 60 秒。'
        DEBIAN_FRONTEND=noninteractive apt-get -o Acquire::http::Timeout=30 \
            -o Acquire::https::Timeout=30 -o Acquire::Retries=2 \
            -o DPkg::Lock::Timeout=60 install -y curl ca-certificates tar iproute2 \
            || die '安装依赖失败，请查看上方 apt/dpkg 错误信息。'
    fi
    for tool in curl tar sha256sum ss install; do
        command -v "$tool" >/dev/null || die "缺少依赖：$tool"
    done
}

assert_clean_install() {
    for target in "$BIN" "$CONFIG_DIR" "$UNIT" "$INIT"; do
        if [ -e "$target" ] || [ -L "$target" ]; then
            die "目标已经存在：$target；请先查看状态或备份卸载。"
        fi
    done
    if id "$ACCOUNT" >/dev/null 2>&1; then
        home_dir=$(getent passwd "$ACCOUNT" | cut -d: -f6)
        [ "$home_dir" = /nonexistent ] || die '同名系统账户已存在，拒绝复用。'
    fi
}

download_binary() {
    WORK_DIR=$(mktemp -d /tmp/socks5-gost-download.XXXXXXXX)
    chmod 0700 "$WORK_DIR"
    if [ -n "${REUSE_BINARY:-}" ]; then
        say "[3/4] 复用已安装的 gost v$GOST_VERSION 程序…"
        return 0
    fi
    filename="gost_${GOST_VERSION}_linux_${ARCH}.tar.gz"
    say "[3/4] 下载并校验 gost v$GOST_VERSION ($ARCH)…"
    curl --proto '=https' --proto-redir '=https' -fL --retry 3 --connect-timeout 15 --max-time 300 \
        "https://github.com/go-gost/gost/releases/download/v${GOST_VERSION}/${filename}" -o "$WORK_DIR/archive.tar.gz"
    verify_archive "$WORK_DIR/archive.tar.gz" "$(asset_hash "$ARCH")" || die 'SHA-256 校验失败，未安装程序。'
    tar -xzf "$WORK_DIR/archive.tar.gz" -C "$WORK_DIR" gost
    if [ ! -f "$WORK_DIR/gost" ] || [ -L "$WORK_DIR/gost" ]; then
        die '归档中没有普通 gost 文件。'
    fi
    chmod 0755 "$WORK_DIR/gost"
    "$WORK_DIR/gost" -V
}

create_account() {
    if ! id "$ACCOUNT" >/dev/null 2>&1; then
        if [ "$MANAGER" = openrc ]; then
            addgroup -S "$ACCOUNT"
            adduser -S -D -H -h /nonexistent -s /sbin/nologin -G "$ACCOUNT" "$ACCOUNT"
        else
            useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$ACCOUNT"
        fi
    fi
    id "$ACCOUNT" >/dev/null || die '无法创建服务账户。'
}

write_systemd() {
    cat <<EOF
[Unit]
Description=Authenticated SOCKS5 proxy (gost)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=$ACCOUNT
Group=$ACCOUNT
ExecStart=$BIN -C $CONFIG
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
CapabilityBoundingSet=
UMask=0077
LimitNOFILE=16384

[Install]
WantedBy=multi-user.target
EOF
}

write_openrc() {
    cat <<EOF
#!/sbin/openrc-run
name="$SERVICE"
description="Authenticated SOCKS5 proxy (gost)"
command="$BIN"
command_args="-C $CONFIG"
command_user="$ACCOUNT:$ACCOUNT"
supervisor="supervise-daemon"
respawn_delay=3
respawn_max=0
output_log="/var/log/$SERVICE.log"
error_log="/var/log/$SERVICE.err"
depend() {
    need net
    after firewall
}
start_pre() {
    checkpath -f -m 0640 -o $ACCOUNT:$ACCOUNT /var/log/$SERVICE.log
    checkpath -f -m 0640 -o $ACCOUNT:$ACCOUNT /var/log/$SERVICE.err
}
EOF
}

service_running() {
    if [ "$MANAGER" = systemd ]; then systemctl is-active --quiet "$SERVICE";
    else rc-service "$SERVICE" status >/dev/null 2>&1; fi
}

openrc_service_enabled() {
    rc-update show default | awk -v service="$SERVICE" '$1==service {found=1} END {exit !found}'
}

start_service() {
    if [ "$MANAGER" = systemd ]; then
        write_systemd > "$UNIT"
        chmod 0644 "$UNIT"
        systemctl daemon-reload
        systemctl enable --now "$SERVICE"
    else
        write_openrc > "$INIT"
        chmod 0755 "$INIT"
        rc-update add "$SERVICE" default
        rc-service "$SERVICE" start
    fi
    attempts=0
    while [ "$attempts" -lt 10 ]; do
        if service_running && ss -H -lnt "sport = :$PORT" | grep -q .; then return 0; fi
        attempts=$((attempts + 1))
        sleep 1
    done
    die '服务未通过启动检查；运行 logs 查看原因，修复后 restart。'
}

generate_password() {
    random_bytes=$(od -An -N16 -tx1 /dev/urandom) || die '无法读取系统随机源。'
    random_password=$(printf '%s' "$random_bytes" | tr -d ' \n')
    [ "${#random_password}" -eq 32 ] || die '随机密码生成失败。'
    case "$random_password" in *[!0-9a-f]*) die '随机密码格式异常。' ;; esac
    printf '%s\n' "$random_password"
}

read_password() {
    [ -r /dev/tty ] || die '没有交互终端；请传 --password-file。'
    printf '密码（回车随机生成，或输入 12–128 位密码，不回显）: ' >/dev/tty
    TTY_STATE=$(stty -g </dev/tty)
    stty -echo </dev/tty
    IFS= read -r PASSWORD </dev/tty || die '读取密码失败。'
    stty "$TTY_STATE" </dev/tty
    TTY_STATE=
    printf '\n' >/dev/tty
    if [ -z "$PASSWORD" ]; then
        PASSWORD=$(generate_password)
        GENERATED_PASSWORD=1
        say '随机密码已生成，将在安装成功后显示。'
    fi
}

publish_install() {
    # Publish the recovery record and configuration together using one rename.
    # Failures before this point leave the installation paths untouched.
    stage_dir="$WORK_DIR/config-stage"
    mkdir -m 0700 "$stage_dir"
    printf 'format=1\nmanager=%s\nbind=%s\nport=%s\nuser=%s\nversion=%s\n' \
        "$MANAGER" "$BIND" "$PORT" "$USERNAME" "$GOST_VERSION" > "$stage_dir/install.meta"
    render_config "$BIND" "$PORT" "$USERNAME" "$PASSWORD" > "$stage_dir/config.json"
    chown root:"$ACCOUNT" "$stage_dir" "$stage_dir/config.json"
    chmod 0750 "$stage_dir"
    chmod 0640 "$stage_dir/config.json"
    chmod 0600 "$stage_dir/install.meta"
    # /tmp may be on a different filesystem. Stage on the destination volume
    # before the final atomic rename, so even a power loss preserves a marker.
    publish_dir=$(mktemp -d "$(dirname "$CONFIG_DIR")/.socks5-gost-stage.XXXXXXXX")
    cp -p "$stage_dir/install.meta" "$publish_dir/install.meta"
    cp -p "$stage_dir/config.json" "$publish_dir/config.json"
    chown root:"$ACCOUNT" "$publish_dir"
    chmod 0750 "$publish_dir"
    mv -T "$publish_dir" "$CONFIG_DIR"
    if [ -n "${REUSE_BINARY:-}" ]; then ln "$REUSE_BINARY" "$BIN"
    else install -m 0755 -o root -g root "$WORK_DIR/gost" "$BIN"; fi
}

ensure_backup_parent() {
    backup_parent=$1
    [ ! -L "$backup_parent" ] || die '备份父目录不能是符号链接。'
    if [ ! -e "$backup_parent" ]; then mkdir -m 0755 "$backup_parent"; fi
    [ -d "$backup_parent" ] || die '备份父路径不是目录。'
    [ "$(stat -c %u "$backup_parent")" = "$(id -u)" ] || die '备份父目录的所有者不正确。'
    parent_mode=$(stat -c %a "$backup_parent")
    case "$parent_mode" in *[2367][0-7]|*[0-7][2367]) die '备份父目录不能允许组或其他用户写入。' ;; esac
}

install_proxy() {
    BIND=0.0.0.0; PORT=1080; USERNAME=; PASSWORD=; PASSWORD_FILE=; GENERATED_PASSWORD=0
    port_explicit=0; REUSE_BINARY=
    while [ "$#" -gt 0 ]; do
        [ "$#" -ge 2 ] || die "参数缺少值：$1"
        case "$1" in
            --bind) BIND=$2 ;;
            --port) PORT=$2; port_explicit=1 ;;
            --user) USERNAME=$2 ;;
            --password-file) PASSWORD_FILE=$2 ;;
            *) die "未知参数：$1；参见 help。" ;;
        esac
        shift 2
    done
    if [ "${INSTALL_MODE:-install}" = add ] && [ "$port_explicit" -eq 0 ] && [ -t 0 ]; then
        printf '监听端口（默认 1080，已有代理请使用其他端口）: '; IFS= read -r PORT
        PORT=${PORT:-1080}
    fi
    validate_port "$PORT" || die '端口范围为 1024–65535，不能有前导零。'
    validate_bind "$BIND" || die '监听地址必须为数字 IPv4 或 IPv6 地址（不加方括号）。'
    if [ -z "$USERNAME" ] && [ -t 0 ]; then
        printf '用户名（默认 admin，回车使用）: '; IFS= read -r USERNAME
    fi
    USERNAME=${USERNAME:-admin}
    validate_user "$USERNAME" || die '用户名需为 1–32 位字母、数字、点、下划线或短横线。'
    if [ -n "$PASSWORD_FILE" ]; then
        if [ ! -f "$PASSWORD_FILE" ] || [ ! -r "$PASSWORD_FILE" ]; then die '密码文件不可读。'; fi
        [ "$(wc -c < "$PASSWORD_FILE")" -le 129 ] || die '密码文件过长。'
        PASSWORD=$(cat "$PASSWORD_FILE")
    else read_password; fi
    validate_password "$PASSWORD" || die '密码需 12–128 位 ASCII 可见字符，不含空格、双引号或反斜杠。'
    say '[1/4] 账号设置已确认，正在检查安装环境…'
    require_platform
    install_manager "$0"
    assert_unused_port "$PORT"
    if [ "${INSTALL_MODE:-install}" = add ]; then
        if [ -n "$(registered_instances)" ]; then set_instance "$PORT"; else set_instance default; fi
    else set_instance default; fi
    ARCH=$(map_arch "$(uname -m)") || die '支持 x86_64、aarch64、armv7l、i386/i686。'
    assert_clean_install
    REUSE_BINARY=$(reusable_binary)
    if [ -n "$REUSE_BINARY" ]; then
        say '[2/4] 检查已有安装依赖…'
        for tool in curl tar sha256sum ss install; do
            command -v "$tool" >/dev/null || die "缺少依赖：$tool"
        done
    else install_dependencies; fi
    [ -z "$(ss -H -lntu "sport = :$PORT")" ] || die "端口 $PORT 已被占用。"
    download_binary
    say '[4/4] 正在创建服务账户、保存配置并启动 SOCKS5…'
    create_account
    umask 077
    publish_install
    start_service
    say "SOCKS5 已启动并启用开机自启：$BIND:$PORT；用户名：$USERNAME"
    if [ "$GENERATED_PASSWORD" -eq 1 ]; then
        printf '随机密码：%s\n请保存此密码，用于客户端连接。\n' "$PASSWORD" >/dev/tty
    fi
    show_connection_link
    unset PASSWORD
    say "请在安全组/防火墙允许 TCP $PORT；NAT 小鸡还需将公网 TCP 端口映射到此端口。"
}

add_proxy() (
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    INSTALL_MODE=add
    install_proxy "$@"
)

require_install() {
    require_platform
    if [ ! -f "$STATE" ] || [ -L "$CONFIG_DIR" ]; then die '未检测到本安装器的安装记录。'; fi
    grep -qx 'format=1' "$STATE" || die '安装记录格式不匹配。'
    grep -qx "manager=$MANAGER" "$STATE" || die '安装记录与当前服务管理器不匹配。'
}

list_proxies() (
    require_platform
    instances=$(registered_instances)
    if [ -z "$instances" ]; then say '尚未添加 SOCKS5。'; return 1; fi
    say '监听端口  监听地址  用户名  状态'
    for instance in $instances; do
        set_instance "$instance"
        require_install
        display_port=$(awk -F = '$1=="port" {print $2}' "$STATE")
        display_bind=$(awk -F = '$1=="bind" {print $2}' "$STATE")
        display_user=$(awk -F = '$1=="user" {print $2}' "$STATE")
        if service_running; then display_status=运行中; else display_status=已停止; fi
        printf '%s  %s  %s  %s\n' "$display_port" "$display_bind" "$display_user" "$display_status"
    done
)

status_proxy() {
    parse_instance_args "$@"
    if [ -z "$SELECT_PORT" ]; then list_proxies; return; fi
    select_existing_instance "$SELECT_PORT"
    require_install
    cat "$STATE"
    if service_running; then say '状态：运行中'; else say '状态：已停止'; return 1; fi
}

restart_proxy() {
    parse_instance_args "$@"
    select_existing_instance "$SELECT_PORT"
    require_install
    if [ "$MANAGER" = systemd ]; then systemctl restart "$SERVICE";
    else rc-service "$SERVICE" restart; fi
    sleep 1
    service_running || die '重启失败，请查看 logs。'
    say '服务已重启。'
}

logs_proxy() {
    parse_instance_args "$@"
    select_existing_instance "$SELECT_PORT"
    require_install
    if [ "$MANAGER" = systemd ]; then journalctl -u "$SERVICE" -n 50 --no-pager;
    else tail -n 50 "/var/log/$SERVICE.log" "/var/log/$SERVICE.err"; fi
}

uninstall_proxy() {
    selected_port=; confirmed=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --yes) confirmed=1; shift ;;
            --port) [ "$#" -ge 2 ] || die '--port 缺少值。'; selected_port=$2; shift 2 ;;
            *) die '用法：remove [--port 监听端口] [--yes]' ;;
        esac
    done
    select_existing_instance "$selected_port"
    require_install
    if [ "$confirmed" -eq 0 ]; then
            [ -t 0 ] || die '非交互卸载请使用 uninstall --yes。'
            printf '备份后删除监听端口 %s 的 SOCKS5？输入 yes: ' "$(awk -F = '$1=="port" {print $2}' "$STATE")"
            IFS= read -r confirmation
            [ "$confirmation" = yes ] || return 0
    fi
    umask 077
    ensure_backup_parent /var/backups
    backup_dir=$(mktemp -d /var/backups/socks5-gost.XXXXXXXX)
    chmod 0700 "$backup_dir"
    if [ "$MANAGER" = systemd ]; then service_file=$UNIT; else service_file=$INIT; fi
    # Only these fixed, installer-owned paths are archived and removed.
    for target in "$CONFIG_DIR" "$CONFIG" "$STATE" "$BIN" "$service_file"; do
        [ ! -L "$target" ] || die "拒绝处理符号链接：$target"
    done
    [ -z "$(find "$CONFIG_DIR" -mindepth 1 ! -path "$CONFIG" ! -path "$STATE" -print)" ] || die '配置目录含额外文件，请先检查。'
    set -- "${CONFIG_DIR#/}"
    for target in "$BIN" "$service_file"; do
        if [ -e "$target" ]; then
            [ -f "$target" ] || die "目标不是普通文件：$target"
            set -- "$@" "${target#/}"
        fi
    done
    tar -czf "$backup_dir/restore.tar.gz" -C / "$@"
    tar -tzf "$backup_dir/restore.tar.gz" >/dev/null
    # Byte-compare every archived file with the original before removing it.
    for target in "$CONFIG" "$STATE" "$BIN" "$service_file"; do
        [ -e "$target" ] || continue
        [ -f "$target" ] || die "目标不是普通文件：$target"
        original_hash=$(sha256sum "$target" | awk '{print $1}')
        archived_hash=$(tar -xOzf "$backup_dir/restore.tar.gz" "${target#/}" | sha256sum | awk '{print $1}')
        [ "$original_hash" = "$archived_hash" ] || die '备份校验失败，已停止卸载。'
    done
    if [ -e "$service_file" ]; then
        if [ "$MANAGER" = systemd ]; then systemctl disable --now "$SERVICE";
        else
            if service_running; then rc-service "$SERVICE" stop; fi
            if openrc_service_enabled; then rc-update del "$SERVICE" default; fi
        fi
    fi
    rm -f "$CONFIG" "$STATE" "$BIN" "$service_file"
    rmdir "$CONFIG_DIR"
    if [ "$MANAGER" = systemd ]; then systemctl daemon-reload; fi
    say "SOCKS5 已卸载。已校验的恢复备份：$backup_dir/restore.tar.gz（包含密码，权限仅 root）。"
    say '输入 socks5 可继续添加和管理其他代理。'
}

usage() {
    cat <<'EOF'
SOCKS5 管理器（gost v3）
  socks5                         打开管理菜单
  socks5 add [--bind 0.0.0.0] [--port 1080] [--user 用户名] [--password-file 文件]
  socks5 status [--port 监听端口]
  socks5 link [--port 监听端口] [--host 公网IP或域名] [--public-port 公网端口]
  socks5 restart [--port 监听端口]
  socks5 logs [--port 监听端口]
  socks5 remove [--port 监听端口] [--yes]
  socks5 version | help
  sh install.sh setup            安装/更新 socks5 管理命令，接管已有代理
原 install/uninstall 命令仍可使用；sh install.sh 后可接上述子命令。
用户名默认 admin；交互输入密码时回车可随机生成，安装成功后显示。
安装成功后在终端显示 SOCKS5 链接；已安装的机器运行 link 查看。
直接运行进入菜单。Debian/Ubuntu 使用 systemd；Alpine 使用 OpenRC。
EOF
}

menu_action() {
    case "$1" in
        1) add_proxy ;; 2) status_proxy ;; 3) restart_proxy ;;
        4) logs_proxy ;; 5) uninstall_proxy ;; 6) link_proxy ;;
        *) die '无效选择。' ;;
    esac
}

manage_menu() {
    [ -t 0 ] || die '请在终端交互运行，或指定 add/status 等子命令。'
    install_manager "$0"
    while :; do
        say ''
        say 'SOCKS5 管理菜单'
        say '1) 添加 SOCKS5  2) 查看代理/状态  3) 重启代理'
        say '4) 查看日志     5) 删除 SOCKS5    6) 连接链接  0) 退出'
        printf '请选择: '; IFS= read -r choice || return 0
        [ "$choice" != 0 ] || return 0
        # Run each action with errexit enabled, outside an if/|| condition.
        # A failed action returns to the menu without disabling its safeguards.
        set +e
        ( set -e; trap cleanup EXIT; menu_action "$choice" )
        result=$?
        set -e
        if [ "$result" -ne 0 ]; then say '本次操作未完成，请查看上方提示。'; fi
    done
}

main() {
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    command=${1:-menu}
    [ "$#" -eq 0 ] || shift
    case "$command" in
        install) install_proxy "$@" ;;
        add) add_proxy "$@" ;;
        link) link_proxy "$@" ;;
        uninstall|remove) uninstall_proxy "$@" ;;
        status|list) status_proxy "$@" ;;
        restart) restart_proxy "$@" ;;
        logs) logs_proxy "$@" ;;
        setup|version|help|--help|menu)
            [ "$#" -eq 0 ] || die '此命令不接受额外参数。'
            case "$command" in
                setup) install_manager "$0" ;;
                version) say "socks5-installer / gost $GOST_VERSION" ;;
                help|--help) usage ;;
                menu) manage_menu ;;
            esac
            ;;
        *) usage >&2; return 1 ;;
    esac
}

if [ "${SOCKS5_SOURCE_ONLY:-0}" != 1 ]; then main "$@"; fi
