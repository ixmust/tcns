#!/usr/bin/env bash
# Tsubasa + CNS (CuteBi Network Server) 统一部署与管理脚本（预编译二进制版）
# 直接拉取官方预编译 Release（AFK-in-RL/tsubasa 与 mmmdbybyd/CNS），不在服务器编译；
# 集成 --tune-sysctl 一键高延迟 TCP/BBR 缓冲区与 TFO 内核调优。
set +x
set -euo pipefail
umask 077
export LC_ALL=C

# ===== 默认发布仓库与路径常量 =====
DEFAULT_TSUBASA_RELEASE_REPO="AFK-in-RL/tsubasa"
DEFAULT_TSUBASA_VERSION="latest"
FALLBACK_TSUBASA_VERSION="v312.25"
DEFAULT_CNS_RELEASE_REPO="ixmust/cns"
DEFAULT_CNS_VERSION="latest"
FALLBACK_CNS_VERSION="v0.4.3"
DEFAULT_GH_PROXY_CANDIDATES=(
    "https://gh-proxy.com"
    "https://ghfast.top"
    "https://mirror.ghproxy.com"
)

TSUBASA_SERVICE="tsubasa-tun.service"
TSUBASA_UNIT="/etc/systemd/system/$TSUBASA_SERVICE"
TSUBASA_CONF="/etc/tsubasa"
TSUBASA_ENV_FILE="$TSUBASA_CONF/tun.env"
TSUBASA_FW_FILE="$TSUBASA_CONF/tun-install.firewall"
TSUBASA_BIN="/usr/local/bin/tsubasa-tun"
TSUBASA_TAG="tsubasa-tun-install"
TSUBASA_LINK_FILE="$TSUBASA_CONF/client-link.txt"
TSUBASA_YAMABIKO_LINK_FILE="$TSUBASA_CONF/yamabiko-link.txt"
TSUBASA_YAML_FILE="$TSUBASA_CONF/mihomo-proxy.yaml"
TSUBASA_CONTROL_SOCK="/run/tsubasa/control.sock"
TSUBASA_HOP_SERVICE="tsubasa-porthop.service"
TSUBASA_HOP_UNIT="/etc/systemd/system/$TSUBASA_HOP_SERVICE"
TSUBASA_HOP_NFT_FILE="$TSUBASA_CONF/porthop.nft"
TSUBASA_ZRAM_SERVICE="tsubasa-zram.service"
TSUBASA_ZRAM_UNIT="/etc/systemd/system/$TSUBASA_ZRAM_SERVICE"
TSUBASA_ZRAM_SCRIPT="/usr/local/sbin/tsubasa-zram.sh"
TSUBASA_SWAP_MARKER="$TSUBASA_CONF/created-swapfile"
TSUBASA_DOC_DIR="/usr/local/share/doc/tsubasa"

CNS_SERVICE="cns-server.service"
CNS_UNIT="/etc/systemd/system/$CNS_SERVICE"
CNS_CONF="/etc/cns"
CNS_JSON_FILE="$CNS_CONF/config.json"
CNS_META_FILE="$CNS_CONF/meta.env"
CNS_FW_FILE="$CNS_CONF/cns-install.firewall"
CNS_BIN="/usr/local/bin/cns-server"
CNS_TAG="cns-server-install"
CNS_LINK_FILE="$CNS_CONF/client-link.txt"
CNS_DUAL_LINK_FILE="$CNS_CONF/client-link-dual.txt"
CNS_YAML_FILE="$CNS_CONF/mihomo-proxy.yaml"

BUNDLE_CONF="/etc/tsubasa-cns"
BUNDLE_HOST_FILE="$BUNDLE_CONF/host.env"
BUNDLE_LINKS_FILE="$BUNDLE_CONF/all-links.txt"
BUNDLE_YAML_FILE="$BUNDLE_CONF/mihomo-proxies.yaml"
BUNDLE_LINKS_V4_FILE="$BUNDLE_CONF/all-links-ipv4.txt"
BUNDLE_YAML_V4_FILE="$BUNDLE_CONF/mihomo-proxies-ipv4.yaml"
SYSCTL_TUNE_FILE="/etc/sysctl.d/99-tsubasa-cns-tune.conf"
MANAGER_BIN="/usr/local/bin/tsubasa-cns-manage"
LOCK_FILE="/run/lock/tsubasa-cns-install.lock"

SCRIPT_FILE=""
if [[ -n ${BASH_SOURCE[0]-} && -f ${BASH_SOURCE[0]} ]]; then
    case ${BASH_SOURCE[0]} in
        /*) SCRIPT_FILE=${BASH_SOURCE[0]} ;;
        */*) SCRIPT_FILE=$PWD/${BASH_SOURCE[0]} ;;
        *) SCRIPT_FILE=$PWD/${BASH_SOURCE[0]} ;;
    esac
fi

# ===== 运行时状态变量 =====
target_only=""
non_interactive=0
show_mode=0
status_mode=0
export_yaml_mode=0
uninstall_mode=0
uninstall_target=""
tune_sysctl_mode=0
revert_sysctl_mode=0
install_option=0
tsubasa_option_seen=0
cns_option_seen=0

server_host=""
server_host_given=0
ip_prefer="v6"
gh_proxy="auto"
gh_proxy_resolved=""
gh_proxy_checked=0

# Tsubasa 参数
tsubasa_release_repo="$DEFAULT_TSUBASA_RELEASE_REPO"
tsubasa_version="$DEFAULT_TSUBASA_VERSION"
tsubasa_url=""
tsubasa_bin_local=""
tsubasa_port=""
tsubasa_port_given=0
tsubasa_range_arg=""
tsubasa_range_given=0
tsubasa_name="tsubasa"
tsubasa_name_given=0
tsubasa_password=""
tsubasa_password_given=0
tsubasa_reset_psk=0
tsubasa_obfs=1
tsubasa_obfs_given=0
tsubasa_obfs_prefix="none"
tsubasa_obfs_prefix_given=0
tsubasa_transport="udp"
tsubasa_transport_given=0
tsubasa_look="auto"
tsubasa_look_given=0
tsubasa_look_site=""
tsubasa_look_site_given=0
tsubasa_tun_addr="10.9.0.1/24"
tsubasa_tun_addr_given=0
tsubasa_wan_if=""
tsubasa_wan_if_given=0
tsubasa_max_rate=""
tsubasa_max_rate_given=0
tsubasa_conn_window=""
tsubasa_conn_window_given=0
tsubasa_allow_proto_upgrade=0
tsubasa_redirect="-"
tsubasa_client_port=""
tsubasa_client_range=""
tsubasa_saved_range=""
tsubasa_saved_obfs=0
tsubasa_saved_obfs_prefix=""
tsubasa_saved_transport=""
tsubasa_saved_look=""
tsubasa_saved_look_site=""
tsubasa_saved_tun_addr=""
tsubasa_saved_max_rate=""
tsubasa_saved_conn_window=""
tsubasa_first=0
tsubasa_last=0

# CNS 参数
cns_release_repo="$DEFAULT_CNS_RELEASE_REPO"
cns_version="$DEFAULT_CNS_VERSION"
cns_url=""
cns_bin_local=""
cns_ports=""
cns_ports_given=0
cns_name="cns"
cns_key="Meng"
cns_flag="httpUDP"
cns_password=""
cns_password_given=0
cns_no_password=0
cns_host=""
cns_udp=1
cns_tcp_timeout=300
cns_udp_timeout=30
cns_httpdns=1
cns_dns_tcp2udp=1
cns_tfo=0
cns_tls_ports=""
cns_tls_hosts=""
cns_tls_cert=""
cns_tls_key=""

# 防火墙与临时目录状态
old_tsubasa_input=""
old_tsubasa_redirect="-"
old_tsubasa_port=""
old_tsubasa_tcp=""
old_tsubasa_wan_if=""
old_cns_ports=""
work=""
host_arch=""

# ===== 基础工具函数 =====
die() { printf '错误：%s\n' "$*" >&2; exit 1; }
warn() { printf '提示：%s\n' "$*" >&2; }
info() { printf '%s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || die "缺少命令：$1"; }

cleanup() {
    if [[ -n ${work:-} && -d ${work:-} ]]; then
        rm -rf -- "$work"
    fi
}

usage() {
    cat <<'EOF'
用法：sudo bash deploy/install.sh [选项]

通用选项：
  无参数                     有终端时进入交互式部署/管理菜单；无终端时按默认配置部署双协议
  --only TARGET              操作范围：all（默认）| tsubasa | cns
  --non-interactive          跳过交互菜单，按参数或默认配置直接部署
  --show                     查看已安装服务状态，刷新并打印导入链接与 mihomo YAML
  --status                   全面巡检服务状态、监听端口、tsub0、控制面用户/流、跳跃计数与内存/Swap
  --export-yaml              仅向标准输出打印合并后的 mihomo proxies YAML 片段
  --tune-sysctl              应用高延迟 TCP/BBR 缓冲区与 TFO 内核调优（可单独执行或随部署一起执行）
  --revert-sysctl            移除本脚本写入的内核调优文件并重载 sysctl
  --uninstall [TARGET]       卸载服务并清理本脚本添加的防火墙规则（TARGET: all|tsubasa|cns）
  --server-host HOST         指定导出链接/YAML 使用的公网 IP 或域名（默认优先自动探测公网 IPv6，再回退 IPv4）
  --ip-prefer v6|v4          单栈链接和 YAML 的首选地址族（默认 v6），不改变 CNS 双栈链接的 IPv6 优先顺序
  --gh-proxy MODE|URL        GitHub 加速模式：auto（默认，自动探测直连/镜像）| off（强制直连）| 自定义镜像前缀 URL
  -h, --help                 显示本帮助

Tsubasa 选项（直接下载预编译 Release，不在服务器编译）：
  --tsubasa-port, --port P   指定入口 UDP 端口（1–65535）；默认复用已有或随机选取空闲端口
  --tsubasa-range, --range R 启用端口跳跃（A-B）或关闭跳跃（none）；<=64 口逐口监听，>64 口优先 nftables 持久化 REDIRECT
  --tsubasa-hop A-B / --no-hop  --tsubasa-range 的便捷别名
  --tsubasa-password PASS    指定 Tsubasa 密码（亦可传环境变量 TSUBASA_PSK 避免暴露命令行）；默认复用已有或随机生成
  --tsubasa-reset-psk        重新生成随机 Tsubasa 密码（覆盖已有密码）
  --tsubasa-name NAME        节点名称，默认 tsubasa
  --tsubasa-no-obfs,--no-obfs 关闭 Obfs 混淆（默认开启；v312.25 服务端可自动识别客户端伪装）
  --tsubasa-obfs-prefix MODE 出站 Obfs 前缀：none（默认）| tls
  --tsubasa-transport MODE   底层传输：udp（默认）| faketcp | auto（UDP + Fake-TCP 同端口共存）
  --tsubasa-look MODE        拟态模式：auto（默认，v312.25 自动识别）| quic（浏览器 QUIC 拟态）
  --tsubasa-look-site H:P    主动探测回落目标（host:port，例如 www.cloudflare.com:443）
  --tsubasa-tun-addr CIDR    TUN 虚拟网段（默认 10.9.0.1/24，支持双栈如 10.9.0.1/24,fd09::1/64）
  --tsubasa-wan-if IFACE     指定公网出口网卡名（用于 nftables 端口跳跃与 UFW tsub0 转发规则）
  --tsubasa-max-rate RATE    服务端流控速率上限（如 100M、1G）
  --tsubasa-conn-window SIZE 单客户端流窗口上限（如 16M、32M；<=600 MiB 小内存主机默认自动设 16M）
  --allow-protocol-upgrade   允许 Tsubasa Wire Protocol 跨代升级（如 v1 -> v2）
  --tsubasa-version TAG      指定 Release 版本标签（默认 latest，例如 v312.25）
  --tsubasa-repo OWNER/REPO  自定义 Release 仓库（默认 AFK-in-RL/tsubasa）
  --tsubasa-url URL          直接从指定 URL 下载预编译二进制或 .tar.gz 压缩包
  --tsubasa-bin PATH         直接使用本机已有预编译 tsubasa-tun 二进制（离线部署）

CNS 选项（直接下载预编译 Release，不在服务器编译）：
  自动探测到 IPv6 和 IPv4 时，每个 CNS 端口另生成一条含 fallback_ipv4 的双栈链接，保留原单栈链接。
  --cns-port P[,P2...]       指定一个或多个 TCP 监听端口；默认复用已有或随机选取空闲端口
  --cns-password PASS        指定 CNS 异或加密密码；默认复用已有或随机生成 24 位密钥
  --cns-no-password          显式关闭 CNS 异或加密（Encrypt_password 留空）
  --cns-key KEY              代理目标请求头键名（默认 Meng，兼容 mihomo/NekoBox/喵喵屋）
  --cns-flag FLAG            httpUDP 标识字符串（默认 httpUDP）
  --cns-host DOMAIN          伪装 Host 域名（写入 cns://?host= 与 mihomo headers.Host）
  --cns-name NAME            节点名称，默认 cns
  --cns-no-udp               在导出链接/YAML 中将 udp 设为 false（默认 true）
  --cns-tcp-timeout SEC      TCP 空闲超时秒数（默认 300）
  --cns-udp-timeout SEC      UDP 空闲超时秒数（默认 30）
  --cns-no-httpdns           关闭 Enable_httpDNS（默认开启）
  --cns-no-dns-tcp2udp       关闭 Enable_dns_tcpOverUdp（默认开启）
  --cns-tfo                  开启 TCP FastOpen（Enable_TFO，建议配合 --tune-sysctl）
  --cns-tls-port P[,P2...]   启用 CNS TLS 监听端口（注意：上游启用 TLS 后普通端口也会升级 TLS）
  --cns-tls-hosts H[,H2...]  TLS 自签证书域名列表（AutoCertHosts，未传证书时默认 m.baidu.com）
  --cns-tls-cert PATH        自定义 TLS 证书 PEM 文件路径
  --cns-tls-key PATH         自定义 TLS 私钥 PEM 文件路径
  --cns-version TAG          指定 Release 版本标签（默认 latest，例如 v0.4.3）
  --cns-repo OWNER/REPO      自定义 Release 仓库（默认 mmmdbybyd/CNS）
  --cns-url URL              直接从指定 URL 下载预编译二进制或 .tar.gz 压缩包
  --cns-bin PATH             直接使用本机已有预编译 cns 二进制（离线部署）
EOF
}

# ===== 校验与转义工具（纯函数，支持直接单元测试） =====
valid_port() {
    [[ ${1-} =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

has_ascii_ctrl() {
    [[ ${1-} == *[$'\x01'-$'\x1f'$'\x7f']* ]]
}

valid_positive_int() {
    [[ ${1-} =~ ^[0-9]{1,7}$ ]] && (( 10#$1 >= 1 ))
}

valid_ipv4() {
    local octet
    [[ ${1-} =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    for octet in "${BASH_REMATCH[@]:1}"; do
        # Go netip.ParseAddr 不接受带前导零的 IPv4 分段。
        [[ $octet != 0?* ]] || return 1
        (( 10#$octet <= 255 )) || return 1
    done
    return 0
}

valid_ipv6() {
    local ip=${1-} group count=0
    local -a groups=()
    if [[ $ip == \[*\] ]]; then
        ip=${ip:1:-1}
    fi
    [[ $ip =~ ^[0-9a-fA-F:]+$ && $ip == *:*:* && $ip != *:::* ]] || return 1
    [[ $ip != :[!:]* && $ip != *[!:]: && $ip != *::*::* ]] || return 1
    IFS=: read -r -a groups <<< "$ip"
    for group in "${groups[@]}"; do
        [[ -n $group ]] || continue
        (( ${#group} <= 4 )) || return 1
        count=$((count + 1))
    done
    if [[ $ip == *::* ]]; then
        (( count < 8 ))
    else
        (( count == 8 ))
    fi
}

is_public_ipv6() {
    local ip=${1-} lower
    valid_ipv6 "$ip" || return 1
    ip=${ip#[}
    ip=${ip%]}
    lower=${ip,,}
    case "$lower" in
        ::|::1|fe80:*|fe8?:*|fe9?:*|fea?:*|feb?:*|fc??:*|fd??:*|ff??:*) return 1 ;;
    esac
    return 0
}

valid_server_host() {
    local h=${1-}
    [[ -n $h && ! $h =~ [[:space:][:cntrl:]] ]] || return 1
    [[ $h != *'/'* && $h != *'?'* && $h != *'#'* && $h != *'@'* ]] || return 1
    return 0
}

valid_github_repo() {
    [[ ${1-} =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]
}

valid_iface_name() {
    [[ ${1-} =~ ^[A-Za-z0-9._:@-]{1,32}$ ]]
}

valid_host_port() {
    local val=${1-} host="" port=""
    [[ -n $val && ! $val =~ [[:space:][:cntrl:]] ]] || return 1
    if [[ $val =~ ^\[([0-9a-fA-F:]+)\]:([0-9]{1,5})$ ]]; then
        host=${BASH_REMATCH[1]}
        port=${BASH_REMATCH[2]}
        valid_ipv6 "$host" && valid_port "$port"
        return $?
    elif [[ $val =~ ^([^:]+):([0-9]{1,5})$ ]]; then
        host=${BASH_REMATCH[1]}
        port=${BASH_REMATCH[2]}
        valid_server_host "$host" && valid_port "$port"
        return $?
    fi
    return 1
}

valid_rate_or_size() {
    local val=${1-}
    [[ $val =~ ^([0-9]+)([kKmMgG]?)$ ]] || return 1
    (( 10#${BASH_REMATCH[1]} >= 1 ))
}

valid_cidr_item() {
    local item=${1-} addr="" prefix=""
    [[ $item == */* ]] || return 1
    addr=${item%/*}
    prefix=${item#*/}
    [[ $prefix =~ ^[0-9]{1,3}$ ]] || return 1
    if valid_ipv4 "$addr"; then
        (( 10#$prefix >= 1 && 10#$prefix <= 32 ))
        return $?
    elif valid_ipv6 "$addr"; then
        (( 10#$prefix >= 1 && 10#$prefix <= 128 ))
        return $?
    fi
    return 1
}

valid_tun_addr_spec() {
    local raw=${1-} item
    local -a items=()
    [[ -n $raw && ! $raw =~ [[:space:][:cntrl:]] ]] || return 1
    IFS=',' read -r -a items <<< "$raw"
    (( ${#items[@]} >= 1 && ${#items[@]} <= 2 )) || return 1
    for item in "${items[@]}"; do
        valid_cidr_item "$item" || return 1
    done
    return 0
}

detect_tsubasa_wire_protocol() {
    local ver_out=${1-}
    if [[ $ver_out =~ [Ww]ire[[:space:]]+[Pp]rotocol[[:space:]]*:?[[:space:]]*([0-9]+) ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
        return 0
    fi
    if [[ $ver_out =~ [Pp]rotocol[[:space:]]*:?[[:space:]]*v?([0-9]+) ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
        return 0
    fi
    if [[ $ver_out =~ [Ww]ire[[:space:]]+v?([0-9]+) ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
        return 0
    fi
    printf ''
}

tsubasa_ram_tuning_profile() {
    local ram_mb=${1:-0}
    if [[ $ram_mb =~ ^[0-9]+$ ]] && (( ram_mb > 0 && ram_mb <= 600 )); then
        printf '140MiB|50|16M|1'
    elif [[ $ram_mb =~ ^[0-9]+$ ]] && (( ram_mb > 0 && ram_mb <= 1200 )); then
        printf '400MiB|100||0'
    else
        printf '768MiB|100||0'
    fi
}

render_tsubasa_porthop_nft() {
    local family=$1 wan_if=$2 hop_range=$3 target_port=$4
    local if_match=""
    if [[ -n $wan_if ]]; then
        if_match="iifname \"$wan_if\" "
    fi
    case "$family" in
        inet)
            cat <<EOF
table inet tsubasa_hop {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ${if_match}udp dport ${hop_range} counter redirect to :${target_port}
    }
}
EOF
            ;;
        dual)
            cat <<EOF
table ip tsubasa_hop {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ${if_match}udp dport ${hop_range} counter redirect to :${target_port}
    }
}
table ip6 tsubasa_hop {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ${if_match}udp dport ${hop_range} counter redirect to :${target_port}
    }
}
EOF
            ;;
        ip)
            cat <<EOF
table ip tsubasa_hop {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        ${if_match}udp dport ${hop_range} counter redirect to :${target_port}
    }
}
EOF
            ;;
        *)
            return 1 ;;
    esac
}

apply_gh_proxy() {
    local url=$1 prefix=${2-}
    if [[ -z $prefix ]]; then
        printf '%s' "$url"
        return 0
    fi
    prefix=${prefix%/}
    printf '%s/%s' "$prefix" "$url"
}

tsubasa_release_archive_name() {
    local tag=$1 arch=$2
    local ver=${tag#v}
    printf 'tsubasa-%s-linux-%s.tar.gz' "$ver" "$arch"
}

tsubasa_release_archive_url() {
    local repo=$1 tag=$2 arch=$3 proxy=${4-}
    local file url
    file=$(tsubasa_release_archive_name "$tag" "$arch")
    url="https://github.com/$repo/releases/download/$tag/$file"
    apply_gh_proxy "$url" "$proxy"
}

tsubasa_release_sums_url() {
    local repo=$1 tag=$2 proxy=${3-}
    local ver=${tag#v} url
    url="https://github.com/$repo/releases/download/$tag/SHA256SUMS-$ver"
    apply_gh_proxy "$url" "$proxy"
}

cns_release_binary_url() {
    local repo=$1 tag=$2 arch=$3 proxy=${4-}
    local url="https://github.com/$repo/releases/download/$tag/linux_$arch"
    apply_gh_proxy "$url" "$proxy"
}

verify_elf_binary() {
    local path=$1 magic
    [[ -f $path && -s $path ]] || return 1
    magic=$(od -An -N4 -tx1 "$path" | tr -d '[:space:]') || return 1
    [[ $magic == "7f454c46" ]]
}

format_host_for_uri() {
    local h=$1
    if [[ $h == *:* && $h != \[*\] ]]; then
        printf '[%s]' "$h"
    else
        printf '%s' "$h"
    fi
}

json_escape() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}
    s=${s//$'\r'/\\r}
    s=${s//$'\n'/\\n}
    printf '%s' "$s"
}

yaml_quote() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

url_encode() {
    local raw=$1 i len ch hex
    len=${#raw}
    for ((i = 0; i < len; i = i + 1)); do
        ch=${raw:i:1}
        case "$ch" in
            [A-Za-z0-9._~-]) printf '%s' "$ch" ;;
            *)
                printf -v hex '%02X' "'$ch"
                printf '%%%s' "$hex"
                ;;
        esac
    done
}

base64url_encode() {
    local encoded
    encoded=$(printf '%s' "$1" | base64 | tr -d '\r\n') || return 1
    encoded=${encoded//+/-}
    encoded=${encoded//\//_}
    printf '%s' "${encoded%%=*}"
}

kv_encode_line() {
    local key=$1 val=$2
    val=${val//\\/\\\\}
    val=${val//\"/\\\"}
    printf '%s="%s"\n' "$key" "$val"
}

kv_read_value() {
    local file=$1 target_key=$2
    local line raw="" body="" c n i seen=0 out=""
    [[ -f $file ]] || return 1
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^[[:blank:]]*${target_key}[[:blank:]]*=(.*)$ ]]; then
            raw=${BASH_REMATCH[1]}
            seen=1
        fi
    done < "$file"
    (( seen )) || return 1

    raw=${raw#"${raw%%[![:blank:]]*}"}
    raw=${raw%"${raw##*[![:blank:]]}"}
    if [[ $raw == \"*\" && ${#raw} -ge 2 ]]; then
        body=${raw:1:${#raw}-2}
        for ((i = 0; i < ${#body}; i = i + 1)); do
            c=${body:i:1}
            if [[ $c == '\' ]]; then
                n=${body:i+1:1}
                case "$n" in
                    '\'|'"'|'$'|'`') c=$n; i=$((i + 1)) ;;
                    '') return 2 ;;
                esac
            elif [[ $c == '"' ]]; then
                return 2
            fi
            out+=$c
        done
    elif [[ $raw == \'*\' && ${#raw} -ge 2 ]]; then
        out=${raw:1:${#raw}-2}
        [[ $out != *"'"* ]] || return 2
    elif [[ $raw != *[[:space:]\"\'\\]* ]]; then
        out=$raw
    else
        return 2
    fi
    ! has_ascii_ctrl "$out" || return 2
    printf '%s' "$out"
    return 0
}

normalize_port_list() {
    local raw=$1
    local -a items=()
    local -A seen=()
    local p out=""
    IFS=',' read -r -a items <<< "$raw"
    for p in "${items[@]}"; do
        p=${p#"${p%%[![:blank:]]*}"}
        p=${p%"${p##*[![:blank:]]}"}
        [[ -n $p ]] || return 1
        valid_port "$p" || return 1
        p=$((10#$p))
        if [[ -z ${seen[$p]+x} ]]; then
            seen[$p]=1
            if [[ -n $out ]]; then out+=","; fi
            out+=$p
        fi
    done
    [[ -n $out ]] || return 1
    printf '%s' "$out"
}

normalize_csv_strings() {
    local raw=$1
    local -a items=()
    local -A seen=()
    local item out=""
    IFS=',' read -r -a items <<< "$raw"
    for item in "${items[@]}"; do
        item=${item#"${item%%[![:blank:]]*}"}
        item=${item%"${item##*[![:blank:]]}"}
        [[ -n $item && ! $item =~ [[:cntrl:]] ]] || return 1
        if [[ -z ${seen[$item]+x} ]]; then
            seen[$item]=1
            if [[ -n $out ]]; then out+=","; fi
            out+=$item
        fi
    done
    [[ -n $out ]] || return 1
    printf '%s' "$out"
}

json_port_array() {
    local csv=$1
    local -a items=()
    local p first=1
    printf '['
    if [[ -n $csv ]]; then
        IFS=',' read -r -a items <<< "$csv"
        for p in "${items[@]}"; do
            if (( !first )); then printf ', '; fi
            printf '":%s"' "$p"
            first=0
        done
    fi
    printf ']'
}

json_string_array() {
    local csv=$1
    local -a items=()
    local item first=1
    printf '['
    if [[ -n $csv ]]; then
        IFS=',' read -r -a items <<< "$csv"
        for item in "${items[@]}"; do
            if (( !first )); then printf ', '; fi
            printf '"%s"' "$(json_escape "$item")"
            first=0
        done
    fi
    printf ']'
}

bool_json() {
    if (( $1 )); then printf 'true'; else printf 'false'; fi
}

# ===== 渲染与链接编码函数 =====
render_sysctl_tune_conf() {
    local qdisc=${1:-fq} cc=${2:-bbr}
    cat <<EOF
# Tsubasa + CNS high-RTT TCP/BBR & TFO tuning (managed by tsubasa-cns-manage)
net.core.default_qdisc = $qdisc
net.ipv4.tcp_congestion_control = $cc

# Socket & TCP/UDP buffer sizes (32 MiB ceiling for high-BDP overseas paths)
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.ipv4.tcp_rmem = 4096 131072 33554432
net.ipv4.tcp_wmem = 4096 65536 33554432
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384

# Avoid cwnd collapse after idle, handle PMTU blackholes, enable client+server TFO
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_fastopen = 3

# Queue & listen backlog headroom
net.core.netdev_max_backlog = 16384
net.core.somaxconn = 8192
EOF
}

render_cns_config_json() {
    local listen_ports=$1 key=$2 flag=$3 pw=$4 tcp_to=$5 udp_to=$6
    local httpdns=$7 dns_t2u=$8 tfo=$9 tls_ports=${10} tls_hosts=${11} tls_cert=${12} tls_key=${13}

    printf '{\n'
    printf '  "Listen_addr": %s,\n' "$(json_port_array "$listen_ports")"
    printf '  "Proxy_key": "%s",\n' "$(json_escape "$key")"
    printf '  "Udp_flag": "%s",\n' "$(json_escape "$flag")"
    printf '  "Encrypt_password": "%s",\n' "$(json_escape "$pw")"
    printf '  "Tcp_timeout": %s,\n' "$tcp_to"
    printf '  "Udp_timeout": %s,\n' "$udp_to"
    printf '  "Enable_dns_tcpOverUdp": %s,\n' "$(bool_json "$dns_t2u")"
    printf '  "Enable_httpDNS": %s,\n' "$(bool_json "$httpdns")"
    printf '  "Enable_TFO": %s,\n' "$(bool_json "$tfo")"
    if [[ -n $tls_ports ]]; then
        printf '  "Tls": {\n'
        printf '    "Listen_addr": %s,\n' "$(json_port_array "$tls_ports")"
        if [[ -n $tls_cert && -n $tls_key ]]; then
            printf '    "AutoCertHosts": [],\n'
            printf '    "CertFile": "%s",\n' "$(json_escape "$tls_cert")"
            printf '    "KeyFile": "%s"\n' "$(json_escape "$tls_key")"
        else
            local hosts_csv=${tls_hosts:-m.baidu.com}
            printf '    "AutoCertHosts": %s,\n' "$(json_string_array "$hosts_csv")"
            printf '    "CertFile": "",\n'
            printf '    "KeyFile": ""\n'
        fi
        printf '  }\n'
    else
        printf '  "Tls": {\n'
        printf '    "Listen_addr": []\n'
        printf '  }\n'
    fi
    printf '}\n'
}

build_tsubasa_link() {
    local host=$1 port=$2 name=$3 pw=$4 obfs=$5 range=$6 hop=$7
    local uri_host ob_json raw_json encoded
    uri_host=$(format_host_for_uri "$host")
    ob_json=$(bool_json "$obfs")
    raw_json=$(printf '{"v":1,"name":"%s","servers":["%s:%s"],"password":"%s","fec":true,"obfs":%s,"paths":4,"portRange":"%s","portHopSeconds":%s}' \
        "$(json_escape "$name")" "$(json_escape "$uri_host")" "$port" "$(json_escape "$pw")" \
        "$ob_json" "$(json_escape "$range")" "$hop")
    encoded=$(base64url_encode "$raw_json") || return 1
    printf 'tsubasa://import/v1/%s' "$encoded"
}

build_yamabiko_link() {
    local host=$1 port=$2 name=$3 pw=$4 obfs=${5:-1} range=${6-} look=${7:-auto} look_site=${8-} transport=${9:-udp} obfs_prefix=${10:-none}
    local uri_host query="" sni_host=""
    uri_host=$(format_host_for_uri "$host")

    if [[ $transport == "faketcp" ]]; then
        query="transport=faketcp"
    elif [[ $transport == "auto" ]]; then
        query="transport=faketcp-auto"
    fi

    if [[ $look == "quic" ]]; then
        sni_host=${look_site%:*}
        sni_host=${sni_host#[}
        sni_host=${sni_host%]}
        sni_host=${sni_host:-www.cloudflare.com}
        if [[ -n $query ]]; then query+="&"; fi
        query+="look=quic&sni=$(url_encode "$sni_host")"
    elif (( obfs )); then
        local pref="tls"
        if [[ $obfs_prefix == "none" || $obfs_prefix == "tls" ]]; then
            pref="tls"
        else
            pref=$obfs_prefix
        fi
        if [[ -n $query ]]; then query+="&"; fi
        query+="obfs=$(url_encode "$pref")"
    fi

    if [[ $transport != "faketcp" ]]; then
        if [[ -n $query ]]; then query+="&"; fi
        if [[ -n $range ]]; then
            query+="hop=$(url_encode "$range")"
        else
            query+="hop=off"
        fi
    fi

    printf 'tsubasa://%s@%s:%s?%s#%s' \
        "$(url_encode "$pw")" "$uri_host" "$port" "$query" "$(url_encode "$name")"
}

render_tsubasa_yaml_entry() {
    local host=$1 port=$2 name=$3 pw=$4 obfs=$5 range=$6 hop=$7
    local ob_yaml
    ob_yaml=$(bool_json "$obfs")
    printf '  - name: %s\n' "$(yaml_quote "$name")"
    printf '    type: tsubasa\n'
    printf '    server: %s\n' "$(yaml_quote "$host")"
    printf '    port: %s\n' "$port"
    printf '    password: %s\n' "$(yaml_quote "$pw")"
    printf '    udp: true\n'
    printf '    fec: true\n'
    printf '    obfs: %s\n' "$ob_yaml"
    printf '    paths: 4\n'
    if [[ -n $range ]]; then
        printf '    port-range: %s\n' "$(yaml_quote "$range")"
        if (( hop > 0 )); then
            printf '    port-hop: %s\n' "$hop"
        fi
    fi
}

build_cns_link() {
    local host=$1 port=$2 name=$3 pw=$4 key=$5 flag=$6 udp=$7 camou_host=$8
    local fallback_ipv4=${9-}
    local uri_host user_part="" query="" udp_val="0"
    uri_host=$(format_host_for_uri "$host")
    if [[ -n $pw ]]; then
        user_part="$(url_encode "$pw")@"
    fi
    if (( udp )); then udp_val="1"; fi
    query="key=$(url_encode "$key")&flag=$(url_encode "$flag")&udp=$udp_val"
    if [[ -n $camou_host ]]; then
        query+="&host=$(url_encode "$camou_host")"
    fi
    if [[ -n $fallback_ipv4 ]]; then
        valid_ipv6 "$host" && valid_ipv4 "$fallback_ipv4" && [[ $fallback_ipv4 != 0.0.0.0 ]] || return 1
        query+="&fallback_ipv4=$fallback_ipv4"
    fi
    printf 'cns://%s%s:%s?%s#%s' \
        "$user_part" "$uri_host" "$port" "$query" "$(url_encode "$name")"
}

render_cns_yaml_entry() {
    local host=$1 port=$2 name=$3 pw=$4 key=$5 flag=$6 udp=$7 camou_host=$8 tfo=${9:-0}
    local udp_yaml
    udp_yaml=$(bool_json "$udp")
    printf '  - name: %s\n' "$(yaml_quote "$name")"
    printf '    type: cns\n'
    printf '    server: %s\n' "$(yaml_quote "$host")"
    printf '    port: %s\n' "$port"
    printf '    key: %s\n' "$(yaml_quote "$key")"
    if [[ -n $pw ]]; then
        printf '    password: %s\n' "$(yaml_quote "$pw")"
    fi
    printf '    flag: %s\n' "$(yaml_quote "$flag")"
    printf '    udp: %s\n' "$udp_yaml"
    if (( tfo )); then
        printf '    tfo: true\n'
    fi
    if [[ -n $camou_host ]]; then
        printf '    headers:\n'
        printf '      Host: %s\n' "$(yaml_quote "$camou_host")"
    fi
}

# ===== 参数解析与校验 =====
parse_args() {
    while (( $# )); do
        case "$1" in
            --only)
                (( $# >= 2 )) || die "--only 缺少参数"
                case "$2" in
                    all|tsubasa|cns) target_only=$2 ;;
                    *) die "--only 仅支持 all、tsubasa 或 cns" ;;
                esac
                shift 2 ;;
            --non-interactive)
                non_interactive=1
                shift ;;
            --show)
                show_mode=1
                shift ;;
            --status)
                status_mode=1
                shift ;;
            --export-yaml)
                export_yaml_mode=1
                shift ;;
            --tune-sysctl)
                tune_sysctl_mode=1
                shift ;;
            --revert-sysctl)
                revert_sysctl_mode=1
                shift ;;
            --uninstall)
                uninstall_mode=1
                if (( $# >= 2 )) && [[ $2 == all || $2 == tsubasa || $2 == cns ]]; then
                    uninstall_target=$2
                    shift 2
                else
                    shift
                fi ;;
            --server-host)
                (( $# >= 2 )) || die "--server-host 缺少参数"
                server_host=$2
                server_host_given=1
                shift 2 ;;
            --ip-prefer)
                (( $# >= 2 )) || die "--ip-prefer 缺少参数"
                case "$2" in
                    v6|ipv6|6) ip_prefer="v6" ;;
                    v4|ipv4|4) ip_prefer="v4" ;;
                    *) die "--ip-prefer 仅支持 v6 或 v4" ;;
                esac
                shift 2 ;;
            --gh-proxy)
                (( $# >= 2 )) || die "--gh-proxy 缺少参数"
                gh_proxy=$2
                shift 2 ;;
            --tsubasa-port|--port)
                (( $# >= 2 )) || die "$1 缺少参数"
                tsubasa_port=$2
                tsubasa_port_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-range|--range|--tsubasa-hop)
                (( $# >= 2 )) || die "$1 缺少参数"
                [[ -n $2 ]] || die "$1 不能为空"
                tsubasa_range_arg=$2
                tsubasa_range_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --no-hop)
                tsubasa_range_arg="none"
                tsubasa_range_given=1
                install_option=1
                tsubasa_option_seen=1
                shift ;;
            --tsubasa-password)
                (( $# >= 2 )) || die "--tsubasa-password 缺少参数"
                tsubasa_password=$2
                tsubasa_password_given=1
                tsubasa_reset_psk=0
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-reset-psk)
                tsubasa_reset_psk=1
                tsubasa_password=""
                tsubasa_password_given=0
                install_option=1
                tsubasa_option_seen=1
                shift ;;
            --tsubasa-name)
                (( $# >= 2 )) || die "--tsubasa-name 缺少参数"
                tsubasa_name=$2
                tsubasa_name_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-no-obfs|--no-obfs)
                tsubasa_obfs=0
                tsubasa_obfs_given=1
                install_option=1
                tsubasa_option_seen=1
                shift ;;
            --tsubasa-obfs-prefix)
                (( $# >= 2 )) || die "--tsubasa-obfs-prefix 缺少参数"
                tsubasa_obfs_prefix=$2
                tsubasa_obfs_prefix_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-transport)
                (( $# >= 2 )) || die "--tsubasa-transport 缺少参数"
                tsubasa_transport=$2
                tsubasa_transport_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-look)
                (( $# >= 2 )) || die "--tsubasa-look 缺少参数"
                tsubasa_look=$2
                tsubasa_look_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-look-site)
                (( $# >= 2 )) || die "--tsubasa-look-site 缺少参数"
                tsubasa_look_site=$2
                tsubasa_look_site_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-tun-addr)
                (( $# >= 2 )) || die "--tsubasa-tun-addr 缺少参数"
                tsubasa_tun_addr=$2
                tsubasa_tun_addr_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-wan-if)
                (( $# >= 2 )) || die "--tsubasa-wan-if 缺少参数"
                tsubasa_wan_if=$2
                tsubasa_wan_if_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-max-rate)
                (( $# >= 2 )) || die "--tsubasa-max-rate 缺少参数"
                tsubasa_max_rate=$2
                tsubasa_max_rate_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-conn-window)
                (( $# >= 2 )) || die "--tsubasa-conn-window 缺少参数"
                tsubasa_conn_window=$2
                tsubasa_conn_window_given=1
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --allow-protocol-upgrade)
                tsubasa_allow_proto_upgrade=1
                shift ;;
            --tsubasa-version)
                (( $# >= 2 )) || die "--tsubasa-version 缺少参数"
                tsubasa_version=$2
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-repo)
                (( $# >= 2 )) || die "--tsubasa-repo 缺少参数"
                tsubasa_release_repo=$2
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-url)
                (( $# >= 2 )) || die "--tsubasa-url 缺少参数"
                tsubasa_url=$2
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --tsubasa-bin)
                (( $# >= 2 )) || die "--tsubasa-bin 缺少参数"
                tsubasa_bin_local=$2
                install_option=1
                tsubasa_option_seen=1
                shift 2 ;;
            --cns-port)
                (( $# >= 2 )) || die "--cns-port 缺少参数"
                cns_ports=$2
                cns_ports_given=1
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-password)
                (( $# >= 2 )) || die "--cns-password 缺少参数"
                cns_password=$2
                cns_password_given=1
                cns_no_password=0
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-no-password)
                cns_password=""
                cns_password_given=1
                cns_no_password=1
                install_option=1
                cns_option_seen=1
                shift ;;
            --cns-key)
                (( $# >= 2 )) || die "--cns-key 缺少参数"
                cns_key=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-flag)
                (( $# >= 2 )) || die "--cns-flag 缺少参数"
                cns_flag=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-host)
                (( $# >= 2 )) || die "--cns-host 缺少参数"
                cns_host=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-name)
                (( $# >= 2 )) || die "--cns-name 缺少参数"
                cns_name=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-no-udp)
                cns_udp=0
                install_option=1
                cns_option_seen=1
                shift ;;
            --cns-tcp-timeout)
                (( $# >= 2 )) || die "--cns-tcp-timeout 缺少参数"
                cns_tcp_timeout=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-udp-timeout)
                (( $# >= 2 )) || die "--cns-udp-timeout 缺少参数"
                cns_udp_timeout=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-no-httpdns)
                cns_httpdns=0
                install_option=1
                cns_option_seen=1
                shift ;;
            --cns-no-dns-tcp2udp)
                cns_dns_tcp2udp=0
                install_option=1
                cns_option_seen=1
                shift ;;
            --cns-tfo)
                cns_tfo=1
                install_option=1
                cns_option_seen=1
                shift ;;
            --cns-tls-port)
                (( $# >= 2 )) || die "--cns-tls-port 缺少参数"
                cns_tls_ports=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-tls-hosts)
                (( $# >= 2 )) || die "--cns-tls-hosts 缺少参数"
                cns_tls_hosts=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-tls-cert)
                (( $# >= 2 )) || die "--cns-tls-cert 缺少参数"
                cns_tls_cert=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-tls-key)
                (( $# >= 2 )) || die "--cns-tls-key 缺少参数"
                cns_tls_key=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-version)
                (( $# >= 2 )) || die "--cns-version 缺少参数"
                cns_version=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-repo)
                (( $# >= 2 )) || die "--cns-repo 缺少参数"
                cns_release_repo=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-url)
                (( $# >= 2 )) || die "--cns-url 缺少参数"
                cns_url=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            --cns-bin)
                (( $# >= 2 )) || die "--cns-bin 缺少参数"
                cns_bin_local=$2
                install_option=1
                cns_option_seen=1
                shift 2 ;;
            -h|--help)
                usage
                exit 0 ;;
            *)
                die "未知参数：$1（使用 --help 查看说明）" ;;
        esac
    done

    local mode_count=0
    if (( uninstall_mode )); then mode_count=$((mode_count + 1)); fi
    if (( show_mode )); then mode_count=$((mode_count + 1)); fi
    if (( status_mode )); then mode_count=$((mode_count + 1)); fi
    if (( export_yaml_mode )); then mode_count=$((mode_count + 1)); fi
    if (( revert_sysctl_mode )); then mode_count=$((mode_count + 1)); fi
    (( mode_count <= 1 )) || die "--show、--status、--export-yaml、--revert-sysctl 与 --uninstall 不能同时使用"
    if (( tune_sysctl_mode && (revert_sysctl_mode || uninstall_mode || show_mode || status_mode || export_yaml_mode) )); then
        die "--tune-sysctl 不能与 --revert-sysctl / --uninstall / --show / --status / --export-yaml 同时使用"
    fi
    if (( uninstall_mode && install_option )); then
        die "--uninstall 不能与部署选项混用"
    fi
    if (( (show_mode || status_mode || export_yaml_mode || revert_sysctl_mode) && (install_option || non_interactive) )); then
        die "--show / --status / --export-yaml / --revert-sysctl 不能与部署选项或 --non-interactive 混用"
    fi
    if (( server_host_given )); then
        valid_server_host "$server_host" || die "--server-host 无效：$server_host"
    fi
    if [[ -n $gh_proxy && $gh_proxy != "auto" && $gh_proxy != "off" && $gh_proxy != "none" && $gh_proxy != "direct" ]]; then
        [[ $gh_proxy =~ ^https?://[^[:space:][:cntrl:]]+$ ]] || \
            die "--gh-proxy 必须是 auto、off 或有效的 http(s):// URL 前缀"
    fi

    if [[ -z $target_only ]]; then
        if (( uninstall_mode )); then
            target_only=${uninstall_target:-all}
        elif (( tsubasa_option_seen && !cns_option_seen )); then
            target_only="tsubasa"
        elif (( cns_option_seen && !tsubasa_option_seen )); then
            target_only="cns"
        else
            target_only="all"
        fi
    elif (( uninstall_mode )) && [[ -n $uninstall_target && $uninstall_target != "$target_only" ]]; then
        die "--only $target_only 与 --uninstall $uninstall_target 冲突"
    fi
}

validate_tsubasa_options() {
    tsubasa_redirect="-"
    tsubasa_client_range=""
    tsubasa_first=0
    tsubasa_last=0

    if (( tsubasa_port_given )); then
        valid_port "$tsubasa_port" || die "--tsubasa-port 必须是 1–65535 的整数"
        tsubasa_port=$((10#$tsubasa_port))
    fi
    if [[ -n $tsubasa_range_arg && $tsubasa_range_arg != "none" ]]; then
        [[ $tsubasa_range_arg =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]] || die "--tsubasa-range 必须是 A-B 或 none"
        tsubasa_first=${BASH_REMATCH[1]}
        tsubasa_last=${BASH_REMATCH[2]}
        valid_port "$tsubasa_first" && valid_port "$tsubasa_last" || die "端口段端点必须在 1–65535"
        tsubasa_first=$((10#$tsubasa_first))
        tsubasa_last=$((10#$tsubasa_last))
        (( tsubasa_first < tsubasa_last )) || die "端口段起点必须小于终点"

        if [[ -z $tsubasa_port ]]; then
            tsubasa_port=$tsubasa_first
        fi
        tsubasa_client_range="$tsubasa_first-$tsubasa_last"
        if (( tsubasa_last - tsubasa_first + 1 <= 64 )); then
            (( tsubasa_port >= tsubasa_first && tsubasa_port <= tsubasa_last )) || \
                die "最多 64 口逐口监听时，--tsubasa-port 必须在端口段内"
        else
            tsubasa_redirect="$tsubasa_first:$tsubasa_last"
        fi
    fi
    [[ -n $tsubasa_name ]] && ! has_ascii_ctrl "$tsubasa_name" || die "Tsubasa 节点名不能为空或含控制字符"
    if (( tsubasa_password_given )); then
        [[ -n $tsubasa_password && ! $tsubasa_password =~ [[:cntrl:]] ]] || die "Tsubasa 密码不能为空或含控制字符"
    fi
    case "$tsubasa_transport" in
        udp|faketcp|auto) ;;
        *) die "--tsubasa-transport 仅支持 udp、faketcp 或 auto：$tsubasa_transport" ;;
    esac
    case "$tsubasa_look" in
        auto|quic) ;;
        *) die "--tsubasa-look 仅支持 auto 或 quic：$tsubasa_look" ;;
    esac
    case "$tsubasa_obfs_prefix" in
        none|tls) ;;
        *) die "--tsubasa-obfs-prefix 仅支持 none 或 tls：$tsubasa_obfs_prefix" ;;
    esac
    if [[ -n $tsubasa_look_site ]]; then
        valid_host_port "$tsubasa_look_site" || die "--tsubasa-look-site 须为 host:port 格式（例如 www.cloudflare.com:443）：$tsubasa_look_site"
    fi
    valid_tun_addr_spec "$tsubasa_tun_addr" || die "--tsubasa-tun-addr 须为有效 CIDR（如 10.9.0.1/24 或 10.9.0.1/24,fd09::1/64）：$tsubasa_tun_addr"
    if [[ -n $tsubasa_wan_if ]]; then
        valid_iface_name "$tsubasa_wan_if" || die "--tsubasa-wan-if 网卡名无效：$tsubasa_wan_if"
    fi
    if [[ -n $tsubasa_max_rate ]]; then
        valid_rate_or_size "$tsubasa_max_rate" || die "--tsubasa-max-rate 格式无效（例如 100M、1G）：$tsubasa_max_rate"
    fi
    if [[ -n $tsubasa_conn_window ]]; then
        valid_rate_or_size "$tsubasa_conn_window" || die "--tsubasa-conn-window 格式无效（例如 16M、32M）：$tsubasa_conn_window"
    fi
    if [[ -n $tsubasa_bin_local && -n $tsubasa_url ]]; then
        die "--tsubasa-bin 与 --tsubasa-url 不能同时指定"
    fi
    if [[ -n $tsubasa_bin_local ]]; then
        [[ -r $tsubasa_bin_local ]] || die "无法读取本地 Tsubasa 二进制：$tsubasa_bin_local"
    elif [[ -z $tsubasa_url ]]; then
        valid_github_repo "$tsubasa_release_repo" || die "--tsubasa-repo 格式须为 OWNER/REPO：$tsubasa_release_repo"
        [[ -n $tsubasa_version && ! $tsubasa_version =~ [[:space:][:cntrl:]] ]] || die "--tsubasa-version 无效"
    fi
}

validate_cns_options() {
    if (( cns_ports_given )); then
        cns_ports=$(normalize_port_list "$cns_ports") || die "--cns-port 必须是 1–65535 的逗号分隔端口列表"
    fi
    if [[ -n $cns_tls_ports ]]; then
        cns_tls_ports=$(normalize_port_list "$cns_tls_ports") || die "--cns-tls-port 必须是 1–65535 的逗号分隔端口列表"
    fi
    if [[ -n $cns_ports && -n $cns_tls_ports ]]; then
        local -a p1=() p2=()
        local a b
        IFS=',' read -r -a p1 <<< "$cns_ports"
        IFS=',' read -r -a p2 <<< "$cns_tls_ports"
        for a in "${p1[@]}"; do
            for b in "${p2[@]}"; do
                (( a != b )) || die "CNS 普通监听端口与 TLS 监听端口不能重复：$a"
            done
        done
    fi
    if [[ -n $cns_tls_hosts || -n $cns_tls_cert || -n $cns_tls_key ]]; then
        [[ -n $cns_tls_ports ]] || die "指定 --cns-tls-hosts / --cns-tls-cert / --cns-tls-key 时必须同时指定 --cns-tls-port"
    fi
    if [[ -n $cns_tls_hosts ]]; then
        cns_tls_hosts=$(normalize_csv_strings "$cns_tls_hosts") || die "--cns-tls-hosts 格式无效"
    fi
    if [[ -n $cns_tls_cert || -n $cns_tls_key ]]; then
        [[ -n $cns_tls_cert && -n $cns_tls_key ]] || die "--cns-tls-cert 与 --cns-tls-key 必须成对指定"
        [[ ! $cns_tls_cert =~ [[:cntrl:]] && ! $cns_tls_key =~ [[:cntrl:]] ]] || die "TLS 证书或私钥路径不能含控制字符"
        if [[ ${TSUBASA_CNS_SKIP_CERT_EXISTS:-0} != 1 ]]; then
            [[ -r $cns_tls_cert ]] || die "无法读取 TLS 证书文件：$cns_tls_cert"
            [[ -r $cns_tls_key ]] || die "无法读取 TLS 私钥文件：$cns_tls_key"
        fi
    fi

    [[ -n $cns_name ]] && ! has_ascii_ctrl "$cns_name" || die "CNS 节点名不能为空或含控制字符"
    [[ -n $cns_key && ! $cns_key =~ [[:cntrl:]] && $cns_key != *:* ]] || die "CNS Proxy_key 无效（不能为空、不能含冒号或控制字符）"
    [[ -n $cns_flag && ! $cns_flag =~ [[:cntrl:]] ]] || die "CNS Udp_flag 不能为空或含控制字符"
    if [[ -n $cns_host ]]; then
        [[ ! $cns_host =~ [[:space:][:cntrl:]] ]] || die "CNS 伪装 Host 不能含空白或控制字符"
    fi
    if (( cns_password_given && !cns_no_password )); then
        [[ -n $cns_password && ! $cns_password =~ [[:cntrl:]] ]] || die "CNS 密码不能含控制字符（留空请用 --cns-no-password）"
    fi
    valid_positive_int "$cns_tcp_timeout" || die "--cns-tcp-timeout 必须是正整数"
    valid_positive_int "$cns_udp_timeout" || die "--cns-udp-timeout 必须是正整数"
    cns_tcp_timeout=$((10#$cns_tcp_timeout))
    cns_udp_timeout=$((10#$cns_udp_timeout))
    if [[ -n $cns_bin_local && -n $cns_url ]]; then
        die "--cns-bin 与 --cns-url 不能同时指定"
    fi
    if [[ -n $cns_bin_local ]]; then
        [[ -r $cns_bin_local ]] || die "无法读取本地 CNS 二进制：$cns_bin_local"
    elif [[ -z $cns_url ]]; then
        valid_github_repo "$cns_release_repo" || die "--cns-repo 格式须为 OWNER/REPO：$cns_release_repo"
        [[ -n $cns_version && ! $cns_version =~ [[:space:][:cntrl:]] ]] || die "--cns-version 无效"
    fi
}

# ===== 系统锁、端口抽取与密码生成 =====
lock_files() {
    need flock
    mkdir -p /run/lock
    exec 9>"$LOCK_FILE"
    flock -n 9 || die "另一个部署或卸载进程正在运行（$LOCK_FILE）"
}

lock_deployment() {
    (( EUID == 0 )) || die "请以 root 运行（例如使用 sudo）"
    [[ $(uname -s) == Linux && -d /run/systemd/system ]] || die "需要由 systemd 管理的 Linux 主机"
    need systemctl
    systemctl show --property=Version --value >/dev/null 2>&1 || die "无法连接 systemd 系统管理器"
    lock_files
}

ensure_work_dir() {
    if [[ -z $work || ! -d $work ]]; then
        work=$(mktemp -d)
    fi
    if [[ -z $host_arch ]]; then
        case "$(uname -m)" in
            x86_64) host_arch=amd64 ;;
            aarch64|arm64) host_arch=arm64 ;;
            *) die "仅支持 Linux amd64 和 arm64" ;;
        esac
    fi
}

generate_random_password() {
    local pw
    need od
    need tr
    pw=$(od -An -N12 -tx1 /dev/urandom | tr -d '[:space:]')
    [[ ${#pw} == 24 ]] || die "随机密码生成失败"
    printf '%s' "$pw"
}

pick_random_port_proto() {
    local proto=$1
    local first_port=20000 last_port=60000 count seed limit snapshot hex candidate offset i
    local -a tables=()
    local -A occupied=()

    need od
    if [[ $proto == udp ]]; then
        tables=(/proc/net/udp)
        if [[ -e /proc/net/udp6 ]]; then tables+=(/proc/net/udp6); fi
    else
        tables=(/proc/net/tcp)
        if [[ -e /proc/net/tcp6 ]]; then tables+=(/proc/net/tcp6); fi
    fi

    snapshot=$(awk 'FNR > 1 && split($2, addr, ":") == 2 { print toupper(addr[2]) }' "${tables[@]}") || \
        die "无法读取本机 ${proto^^} 端口占用情况，请手动指定端口"
    while IFS= read -r hex; do
        if [[ $hex =~ ^[0-9A-F]{4}$ ]]; then occupied[$hex]=1; fi
    done <<< "$snapshot"

    count=$((last_port - first_port + 1))
    limit=$((4294967296 - 4294967296 % count))
    while :; do
        seed=$(od -An -N4 -tu4 /dev/urandom) || die "随机端口生成失败"
        read -r seed <<< "$seed"
        [[ $seed =~ ^[0-9]{1,10}$ ]] || die "随机端口生成失败"
        if (( 10#$seed < limit )); then
            offset=$((10#$seed % count))
            break
        fi
    done

    for ((i = 0; i < count; i = i + 1)); do
        candidate=$((first_port + (offset + i) % count))
        printf -v hex '%04X' "$candidate"
        if [[ ! ${occupied[$hex]+x} ]]; then
            printf '%s' "$candidate"
            return 0
        fi
    done
    die "${proto^^} $first_port–$last_port 内没有空闲端口，请手动指定端口"
}

# ===== 内核 TCP/BBR 与 TFO 一键调优 =====
detect_best_qdisc() {
    local cur=""
    cur=$(sysctl -n net.core.default_qdisc 2>/dev/null) || cur=""
    if [[ $cur == "cake" ]]; then
        printf 'cake'
        return 0
    fi
    if command -v modprobe >/dev/null 2>&1 && modprobe sch_cake 2>/dev/null; then
        printf 'cake'
        return 0
    fi
    printf 'fq'
}

detect_best_cc() {
    local avail=""
    avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null) || avail=""
    if [[ " $avail " != *" bbr "* ]] && command -v modprobe >/dev/null 2>&1; then
        modprobe tcp_bbr 2>/dev/null || true
        avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null) || avail=""
    fi
    if [[ " $avail " == *" bbr "* ]]; then
        printf 'bbr'
    else
        warn "当前内核不支持 bbr，保留 cubic 拥塞控制（其余缓冲区与 TFO 参数仍生效）"
        printf 'cubic'
    fi
}

apply_sysctl_tune() {
    local locked=${1:-0} qdisc cc tmp
    if (( !locked )); then
        (( EUID == 0 )) || die "内核调优需要 root"
        lock_files
    fi
    need sysctl
    ensure_work_dir

    qdisc=$(detect_best_qdisc)
    cc=$(detect_best_cc)
    tmp="$work/99-tsubasa-cns-tune.conf"
    render_sysctl_tune_conf "$qdisc" "$cc" > "$tmp"
    install -o root -g root -m 644 "$tmp" "$SYSCTL_TUNE_FILE"
    sysctl --system >/dev/null || die "应用 $SYSCTL_TUNE_FILE 失败"
    info "内核 TCP/BBR 与 TFO 调优已生效：$SYSCTL_TUNE_FILE（qdisc=$qdisc, cc=$cc, rmem/wmem=32MiB, tcp_fastopen=3, slow_start_after_idle=0, mtu_probing=1）"
}

revert_sysctl_tune() {
    local locked=${1:-0}
    if (( !locked )); then
        (( EUID == 0 )) || die "回滚内核调优需要 root"
        lock_files
    fi
    need sysctl
    if [[ -f $SYSCTL_TUNE_FILE ]]; then
        rm -f -- "$SYSCTL_TUNE_FILE"
        sysctl --system >/dev/null || warn "重载 sysctl 时出现提示，请手工核对"
        info "已移除 $SYSCTL_TUNE_FILE 并重载 sysctl（部分运行中参数可能需重启后恢复默认）。"
    else
        info "未检测到 $SYSCTL_TUNE_FILE，无需回滚。"
    fi
}

# ===== 预编译 Release 下载、自动 GitHub 加速与校验 =====
detect_github_proxy() {
    if (( gh_proxy_checked )); then
        return 0
    fi
    gh_proxy_checked=1

    case "${gh_proxy:-auto}" in
        off|none|direct)
            gh_proxy_resolved=""
            info "GitHub 下载策略：强制直连（--gh-proxy off）"
            return 0 ;;
        auto)
            if curl -fsSLI --connect-timeout 4 --max-time 6 "https://github.com" >/dev/null 2>&1; then
                gh_proxy_resolved=""
                info "GitHub 连通性检测：可直连，无需加速镜像。"
                return 0
            fi
            warn "检测到当前网络直连 GitHub 受限，正在自动探测可用加速镜像…"
            local cand probe_url
            for cand in "${DEFAULT_GH_PROXY_CANDIDATES[@]}"; do
                probe_url=$(apply_gh_proxy "https://raw.githubusercontent.com/$DEFAULT_CNS_RELEASE_REPO/master/go.mod" "$cand")
                if curl -fsSL --connect-timeout 4 --max-time 8 "$probe_url" >/dev/null 2>&1; then
                    gh_proxy_resolved=$cand
                    info "已自动启用 GitHub 加速镜像：$gh_proxy_resolved"
                    return 0
                fi
            done
            warn "未能自动探测到可用公共加速镜像，将尝试直连；如失败请使用 --gh-proxy <自建镜像URL> 或 --tsubasa-bin / --cns-bin 离线安装。"
            gh_proxy_resolved=""
            return 0 ;;
        *)
            gh_proxy_resolved=${gh_proxy%/}
            info "GitHub 下载策略：使用指定加速镜像 $gh_proxy_resolved"
            return 0 ;;
    esac
}

resolve_github_latest_tag() {
    local repo=$1 fallback_tag=${2-}
    local url effective tag api_json

    # 1. 优先尝试直连 GitHub releases/latest 重定向（无 API 速率限制）
    if [[ -z $gh_proxy_resolved ]]; then
        effective=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 6 --max-time 15 \
            "https://github.com/$repo/releases/latest" 2>/dev/null) || effective=""
        tag=${effective##*/tag/}
        tag=${tag%%[?#]*}
        if [[ -n $tag && $tag != "$effective" && $tag != *"/"* ]]; then
            printf '%s' "$tag"
            return 0
        fi
    fi

    # 2. 尝试通过 GitHub API（直连或经镜像）读取 tag_name
    url=$(apply_gh_proxy "https://api.github.com/repos/$repo/releases/latest" "$gh_proxy_resolved")
    api_json=$(curl -fsSL -H "User-Agent: tsubasa-cns-installer" --connect-timeout 6 --max-time 15 "$url" 2>/dev/null) || api_json=""
    if [[ $api_json =~ \"tag_name\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
        printf '%s' "${BASH_REMATCH[1]}"
        return 0
    fi

    # 3. 经镜像读取 releases/latest 重定向作为补充
    if [[ -n $gh_proxy_resolved ]]; then
        url=$(apply_gh_proxy "https://github.com/$repo/releases/latest" "$gh_proxy_resolved")
        effective=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 6 --max-time 15 "$url" 2>/dev/null) || effective=""
        tag=${effective##*/tag/}
        tag=${tag%%[?#]*}
        if [[ -n $tag && $tag != "$effective" && $tag != *"/"* ]]; then
            printf '%s' "$tag"
            return 0
        fi
    fi

    # 4. 受限网络下回退到经验证的稳定 Release 版本，避免因标签探测失败阻断安装
    if [[ -n $fallback_tag ]]; then
        warn "无法在线解析 $repo 最新 Release 标签，自动回退到已验证版本 $fallback_tag"
        printf '%s' "$fallback_tag"
        return 0
    fi
    return 1
}

download_github_file() {
    local raw_url=$1 dst=$2
    local target_url cand
    target_url=$(apply_gh_proxy "$raw_url" "$gh_proxy_resolved")
    if curl -fsSL --retry 2 --connect-timeout 10 --max-time 180 "$target_url" -o "$dst"; then
        return 0
    fi
    if [[ ${gh_proxy:-auto} == "auto" ]]; then
        for cand in "${DEFAULT_GH_PROXY_CANDIDATES[@]}"; do
            if [[ $cand == "$gh_proxy_resolved" ]]; then continue; fi
            warn "下载失败，自动切换加速镜像重试：$cand"
            target_url=$(apply_gh_proxy "$raw_url" "$cand")
            if curl -fsSL --retry 1 --connect-timeout 8 --max-time 180 "$target_url" -o "$dst"; then
                gh_proxy_resolved=$cand
                return 0
            fi
        done
    fi
    die "下载失败：$raw_url（可指定 --gh-proxy <镜像前缀> 或改用 --tsubasa-bin / --cns-bin 离线安装）"
}

download_file() {
    local url=$1 dst=$2
    curl -fsSL --retry 2 --connect-timeout 10 --max-time 180 "$url" -o "$dst" || \
        die "下载失败：$url"
}

fetch_tsubasa_binary() {
    local dst=$1
    ensure_work_dir
    need od

    if [[ -n $tsubasa_bin_local ]]; then
        info "使用本地预编译 Tsubasa 二进制：$tsubasa_bin_local"
        cp -- "$tsubasa_bin_local" "$dst" || die "复制本地 Tsubasa 二进制失败"
        verify_elf_binary "$dst" || die "本地文件不是有效的 Linux ELF 二进制：$tsubasa_bin_local"
        return 0
    fi

    need curl
    local raw_url="" raw_sums_url="" archive_name="" tag="$tsubasa_version" use_gh_download=0
    if [[ -n $tsubasa_url ]]; then
        raw_url=$tsubasa_url
        info "正在下载自定义 Tsubasa 预编译包：$raw_url"
    else
        detect_github_proxy
        use_gh_download=1
        if [[ $tag == "latest" ]]; then
            local fb=""
            if [[ $tsubasa_release_repo == "$DEFAULT_TSUBASA_RELEASE_REPO" ]]; then
                fb=$FALLBACK_TSUBASA_VERSION
            fi
            tag=$(resolve_github_latest_tag "$tsubasa_release_repo" "$fb") || \
                die "无法解析 $tsubasa_release_repo 最新 Release 标签（请用 --tsubasa-version 或 --gh-proxy 指定）"
        fi
        archive_name=$(tsubasa_release_archive_name "$tag" "$host_arch")
        raw_url=$(tsubasa_release_archive_url "$tsubasa_release_repo" "$tag" "$host_arch" "")
        raw_sums_url=$(tsubasa_release_sums_url "$tsubasa_release_repo" "$tag" "")
        info "正在下载 Tsubasa 预编译 Release（$tsubasa_release_repo $tag / linux-$host_arch）…"
    fi

    if [[ $raw_url == *.tar.gz || $raw_url == *.tgz ]]; then
        need tar
        local pkg="$work/tsubasa.tar.gz" extract_dir="$work/tsubasa-extract" found=""
        if (( use_gh_download )); then
            download_github_file "$raw_url" "$pkg"
        else
            download_file "$raw_url" "$pkg"
        fi
        if [[ -n $raw_sums_url ]] && command -v sha256sum >/dev/null 2>&1; then
            local sums_file="$work/tsubasa.sha256" sums_target expected actual
            sums_target=$(apply_gh_proxy "$raw_sums_url" "$gh_proxy_resolved")
            if curl -fsSL --retry 2 --connect-timeout 8 --max-time 30 "$sums_target" -o "$sums_file" 2>/dev/null; then
                expected=$(awk -v f="$archive_name" '$2 == f || $2 == ("*" f) { print tolower($1); exit }' "$sums_file")
                if [[ -n $expected ]]; then
                    actual=$(sha256sum "$pkg" | awk '{ print tolower($1) }')
                    [[ $actual == "$expected" ]] || die "Tsubasa 压缩包 SHA-256 校验失败（期望 $expected，实际 $actual）"
                    info "Tsubasa 压缩包 SHA-256 校验通过。"
                fi
            fi
        fi
        mkdir -p "$extract_dir"
        tar -xzf "$pkg" -C "$extract_dir" || die "解压 Tsubasa 预编译包失败"
        found=$(find "$extract_dir" -type f -name 'tsubasa-tun' | head -n 1)
        [[ -n $found ]] || die "预编译压缩包中未找到 tsubasa-tun 二进制"
        cp -- "$found" "$dst"
        mkdir -p "$work/tsubasa-docs"
        local doc_file
        while IFS= read -r doc_file; do
            [[ -n $doc_file ]] && cp -- "$doc_file" "$work/tsubasa-docs/" 2>/dev/null || true
        done < <(find "$extract_dir" -maxdepth 3 -type f \( -iname 'LICENSE*' -o -iname 'NOTICE*' \))
    else
        if (( use_gh_download )); then
            download_github_file "$raw_url" "$dst"
        else
            download_file "$raw_url" "$dst"
        fi
    fi

    verify_elf_binary "$dst" || die "下载的 Tsubasa 文件不是有效的 Linux ELF 二进制"
}

fetch_cns_binary() {
    local dst=$1
    ensure_work_dir
    need od

    if [[ -n $cns_bin_local ]]; then
        info "使用本地预编译 CNS 二进制：$cns_bin_local"
        cp -- "$cns_bin_local" "$dst" || die "复制本地 CNS 二进制失败"
        verify_elf_binary "$dst" || die "本地文件不是有效的 Linux ELF 二进制：$cns_bin_local"
        return 0
    fi

    need curl
    local raw_url="" tag="$cns_version" use_gh_download=0
    if [[ -n $cns_url ]]; then
        raw_url=$cns_url
        info "正在下载自定义 CNS 预编译文件：$raw_url"
    else
        detect_github_proxy
        use_gh_download=1
        if [[ $tag == "latest" ]]; then
            local fb=""
            if [[ $cns_release_repo == "$DEFAULT_CNS_RELEASE_REPO" ]]; then
                fb=$FALLBACK_CNS_VERSION
            fi
            tag=$(resolve_github_latest_tag "$cns_release_repo" "$fb") || \
                die "无法解析 $cns_release_repo 最新 Release 标签（请用 --cns-version 或 --gh-proxy 指定）"
        fi
        raw_url=$(cns_release_binary_url "$cns_release_repo" "$tag" "$host_arch" "")
        info "正在下载 CNS 预编译 Release（$cns_release_repo $tag / linux_$host_arch）…"
    fi

    if [[ $raw_url == *.tar.gz || $raw_url == *.tgz ]]; then
        need tar
        local pkg="$work/cns.tar.gz" extract_dir="$work/cns-extract" found=""
        if (( use_gh_download )); then
            download_github_file "$raw_url" "$pkg"
        else
            download_file "$raw_url" "$pkg"
        fi
        mkdir -p "$extract_dir"
        tar -xzf "$pkg" -C "$extract_dir" || die "解压 CNS 预编译包失败"
        found=$(find "$extract_dir" -type f \( -name 'cns' -o -name 'cns-server' -o -name "linux_$host_arch" \) | head -n 1)
        [[ -n $found ]] || die "预编译压缩包中未找到 CNS 二进制"
        cp -- "$found" "$dst"
    else
        if (( use_gh_download )); then
            download_github_file "$raw_url" "$dst"
        else
            download_file "$raw_url" "$dst"
        fi
    fi

    verify_elf_binary "$dst" || die "下载的 CNS 文件不是有效的 Linux ELF 二进制"
}

# ===== 防火墙管理（精准按标签增删，支持 IPv4 iptables + IPv6 ip6tables + ufw） =====
ipt() { iptables -w 5 "$@"; }
ip6t() { ip6tables -w 5 "$@"; }

change_ipt_rule_cmd() {
    local bin=$1 action=$2 table=$3 chain=$4 rc
    shift 4
    if "$bin" -w 5 -t "$table" -C "$chain" "$@" 2>/dev/null; then
        if [[ $action == delete ]]; then
            "$bin" -w 5 -t "$table" -D "$chain" "$@" || return 1
        fi
    else
        rc=$?
        (( rc == 1 )) || return 1
        if [[ $action == add ]]; then
            "$bin" -w 5 -t "$table" -I "$chain" 1 "$@" || return 1
        fi
    fi
    return 0
}

change_ipt_rule() {
    local action=$1 table=$2 chain=$3
    shift 3
    change_ipt_rule_cmd iptables "$action" "$table" "$chain" "$@" || \
        die "无法操作 IPv4 $table/$chain 防火墙规则"
}

change_ip6t_rule_best_effort() {
    local action=$1 table=$2 chain=$3
    shift 3
    if ! command -v ip6tables >/dev/null 2>&1; then return 0; fi
    ip6t -t "$table" -S "$chain" >/dev/null 2>&1 || return 0
    change_ipt_rule_cmd ip6tables "$action" "$table" "$chain" "$@" || \
        warn "IPv6 ip6tables $table/$chain 规则同步失败（若主机未启用 IPv6 可忽略）"
}

ufw_proto_rule() {
    local action=$1 proto=$2 spec=$3 tag=$4
    local rules status line base present=0 owned=0
    if ! command -v ufw >/dev/null 2>&1; then return 0; fi
    if [[ $action == add ]]; then
        status=$(ufw status) || die "无法读取 ufw 状态"
        [[ $status == 'Status: active'* ]] || return 0
    fi
    rules=$(ufw show added) || die "无法查询 ufw 已配置规则"
    while IFS= read -r line; do
        base=${line%% comment *}
        case "$base" in
            "ufw allow $spec/$proto"|"ufw allow in $spec/$proto"|\
            "ufw allow proto $proto from any to any port $spec"|\
            "ufw allow in proto $proto from any to any port $spec")
                present=1
                case "${line#"$base"}" in
                    " comment '$tag'"|" comment \"$tag\""|" comment $tag") owned=1 ;;
                esac
                ;;
        esac
    done <<< "$rules"
    if [[ $action == add && $present == 0 ]]; then
        ufw allow "$spec/$proto" comment "$tag" || die "无法同步 ufw ${proto^^} $spec 规则"
    elif [[ $action == delete && $owned == 1 ]]; then
        ufw --force delete allow "$spec/$proto" || die "无法删除 ufw ${proto^^} $spec 规则"
    fi
}

ufw_route_rule() {
    local action=$1 in_if=$2 out_if=$3 tag=$4
    local rules status line base present=0 owned=0
    [[ -n $in_if && -n $out_if && $out_if != "-" ]] || return 0
    if ! command -v ufw >/dev/null 2>&1; then return 0; fi
    if [[ $action == add ]]; then
        status=$(ufw status) || die "无法读取 ufw 状态"
        [[ $status == 'Status: active'* ]] || return 0
    fi
    rules=$(ufw show added) || die "无法查询 ufw 已配置规则"
    while IFS= read -r line; do
        base=${line%% comment *}
        case "$base" in
            "ufw route allow in on $in_if out on $out_if"|\
            "ufw route allow in on $in_if out on $out_if from any to any")
                present=1
                case "${line#"$base"}" in
                    " comment '$tag'"|" comment \"$tag\""|" comment $tag") owned=1 ;;
                esac
                ;;
        esac
    done <<< "$rules"
    if [[ $action == add && $present == 0 ]]; then
        ufw route allow in on "$in_if" out on "$out_if" comment "$tag" || \
            warn "无法添加 ufw 转发规则（$in_if -> $out_if），请手工确认 UFW FORWARD 策略"
    elif [[ $action == delete && $owned == 1 ]]; then
        ufw --force route delete allow in on "$in_if" out on "$out_if" || \
            warn "无法删除 ufw 转发规则（$in_if -> $out_if）"
    fi
}

firewalld_proto_rule() {
    local action=$1 proto=$2 spec=$3
    local fw_spec=${spec//:/-}
    if ! command -v firewall-cmd >/dev/null 2>&1; then return 0; fi
    systemctl is-active --quiet firewalld 2>/dev/null || return 0
    if [[ $action == add ]]; then
        firewall-cmd --permanent --add-port="${fw_spec}/${proto}" >/dev/null 2>&1 || \
            warn "firewalld 放行 ${fw_spec}/${proto} 失败，请手工确认"
    elif [[ $action == delete ]]; then
        firewall-cmd --permanent --remove-port="${fw_spec}/${proto}" >/dev/null 2>&1 || true
    fi
}

reload_firewalld_if_active() {
    if command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
        firewall-cmd --reload >/dev/null 2>&1 || warn "firewalld 重载失败，请手工执行 firewall-cmd --reload"
    fi
}

detect_wan_if() {
    local iface=""
    if command -v ip >/dev/null 2>&1; then
        iface=$(ip -4 route show default 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
        if [[ -z $iface || $iface == tsub* || $iface == lo ]]; then
            iface=$(ip -6 route show default 2>/dev/null | awk '/default/ {for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
        fi
    fi
    if [[ -n $iface && $iface != tsub* && $iface != lo ]] && valid_iface_name "$iface"; then
        printf '%s' "$iface"
    fi
}

get_host_ram_mb() {
    local kb=""
    if [[ -r /proc/meminfo ]]; then
        kb=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo 2>/dev/null) || kb=""
    fi
    if [[ $kb =~ ^[0-9]+$ ]] && (( kb > 0 )); then
        printf '%s' $(( kb / 1024 ))
    else
        printf '0'
    fi
}

configure_low_ram_swap() {
    local ram_mb=$1
    local swap_mb=0
    if [[ -r /proc/meminfo ]]; then
        swap_mb=$(awk '/^SwapTotal:/ { printf "%d", $2 / 1024; exit }' /proc/meminfo 2>/dev/null) || swap_mb=0
    fi
    if (( swap_mb < 512 )) && [[ ! -f /swapfile ]]; then
        info "检测到低内存 VPS（${ram_mb} MiB RAM，Swap ${swap_mb} MiB），创建 1 GiB /swapfile 防止高并发 OOM…"
        if { fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none; } &&
           chmod 600 /swapfile && mkswap /swapfile >/dev/null 2>&1 && swapon /swapfile 2>/dev/null; then
            mkdir -p "$TSUBASA_CONF"
            printf 'created-by=%s\n' "$TSUBASA_TAG" > "$TSUBASA_SWAP_MARKER"
            chmod 600 "$TSUBASA_SWAP_MARKER"
            if [[ -w /etc/fstab ]] && ! grep -q '^/swapfile[[:space:]]' /etc/fstab 2>/dev/null; then
                printf '/swapfile none swap sw 0 0\n' >> /etc/fstab
            fi
            info "已启用 1 GiB /swapfile（卸载 Tsubasa 时将自动回收本脚本创建的 swapfile）。"
        else
            rm -f -- /swapfile 2>/dev/null || true
            warn "未能创建 /swapfile（可能是受限容器环境），继续使用 GOMEMLIMIT 限流。"
        fi
    fi

    if [[ -e /dev/zram0 ]] || (command -v modprobe >/dev/null 2>&1 && modprobe zram 2>/dev/null); then
        mkdir -p "$(dirname "$TSUBASA_ZRAM_SCRIPT")"
        cat > "$TSUBASA_ZRAM_SCRIPT" <<'ZEOF'
#!/usr/bin/env bash
set -euo pipefail
modprobe zram 2>/dev/null || true
[[ -b /dev/zram0 ]] || exit 0
if swapon --show --noheadings 2>/dev/null | grep -q '/dev/zram0'; then
    echo 96M > /sys/block/zram0/mem_limit 2>/dev/null || true
    exit 0
fi
echo 1 > /sys/block/zram0/reset 2>/dev/null || true
if grep -qw lz4 /sys/block/zram0/comp_algorithm 2>/dev/null; then
    echo lz4 > /sys/block/zram0/comp_algorithm 2>/dev/null || true
fi
echo 128M > /sys/block/zram0/disksize
echo 96M > /sys/block/zram0/mem_limit 2>/dev/null || true
mkswap /dev/zram0 >/dev/null 2>&1
swapon -p 100 /dev/zram0
ZEOF
        chmod 755 "$TSUBASA_ZRAM_SCRIPT"
        cat > "$TSUBASA_ZRAM_UNIT" <<EOF
[Unit]
Description=LZ4 ZRAM compressed RAM swap for Tsubasa
DefaultDependencies=no
Before=swap.target
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$TSUBASA_ZRAM_SCRIPT

[Install]
WantedBy=swap.target
EOF
        chmod 644 "$TSUBASA_ZRAM_UNIT"
        systemctl daemon-reload 2>/dev/null || true
        systemctl enable "$TSUBASA_ZRAM_SERVICE" >/dev/null 2>&1 || true
        if "$TSUBASA_ZRAM_SCRIPT" >/dev/null 2>&1; then
            info "已为低内存主机启用 128 MiB LZ4 zram（物理上限 96 MiB，pri=100）。"
        fi
    fi
}

remove_tsubasa_porthop_nft() {
    if [[ -f $TSUBASA_HOP_UNIT ]] || systemctl list-unit-files "$TSUBASA_HOP_SERVICE" >/dev/null 2>&1; then
        systemctl disable --now "$TSUBASA_HOP_SERVICE" 2>/dev/null || true
    fi
    rm -f -- "$TSUBASA_HOP_UNIT" "$TSUBASA_HOP_NFT_FILE"
    if command -v nft >/dev/null 2>&1; then
        nft delete table inet tsubasa_hop 2>/dev/null || true
        nft delete table ip tsubasa_hop 2>/dev/null || true
        nft delete table ip6 tsubasa_hop 2>/dev/null || true
    fi
}

configure_tsubasa_porthop_nft() {
    local wan_if=$1 hop_range=$2 target_port=$3
    local nft_bin family=""
    command -v nft >/dev/null 2>&1 || return 1
    nft_bin=$(command -v nft)
    mkdir -p "$TSUBASA_CONF"

    local cand
    for cand in inet dual ip; do
        render_tsubasa_porthop_nft "$cand" "$wan_if" "$hop_range" "$target_port" > "$TSUBASA_HOP_NFT_FILE"
        if "$nft_bin" -c -f "$TSUBASA_HOP_NFT_FILE" >/dev/null 2>&1; then
            family=$cand
            break
        fi
    done
    if [[ -z $family ]]; then
        rm -f -- "$TSUBASA_HOP_NFT_FILE"
        return 1
    fi
    chmod 600 "$TSUBASA_HOP_NFT_FILE"

    cat > "$TSUBASA_HOP_UNIT" <<EOF
[Unit]
Description=Tsubasa UDP Port Hopping ($hop_range -> $target_port)
After=network-online.target $TSUBASA_SERVICE
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=-$nft_bin delete table inet tsubasa_hop
ExecStart=-$nft_bin delete table ip tsubasa_hop
ExecStart=-$nft_bin delete table ip6 tsubasa_hop
ExecStart=$nft_bin -f $TSUBASA_HOP_NFT_FILE
ExecStop=-$nft_bin delete table inet tsubasa_hop
ExecStop=-$nft_bin delete table ip tsubasa_hop
ExecStop=-$nft_bin delete table ip6 tsubasa_hop

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "$TSUBASA_HOP_UNIT"
    systemctl daemon-reload || return 1
    systemctl enable "$TSUBASA_HOP_SERVICE" >/dev/null 2>&1 || return 1
    systemctl restart "$TSUBASA_HOP_SERVICE" || return 1
    info "已启用持久化 nftables 端口跳跃（$TSUBASA_HOP_SERVICE，模式：$family，UDP $hop_range -> :$target_port）"
    return 0
}

persist_firewall() {
    reload_firewalld_if_active
    if command -v netfilter-persistent >/dev/null 2>&1 &&
       [[ -x /usr/share/netfilter-persistent/plugins.d/15-ip4tables ]]; then
        netfilter-persistent save || warn "防火墙持久化失败，请检查 netfilter-persistent 配置"
    elif ! systemctl is-active --quiet firewalld 2>/dev/null &&
         ! (command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'); then
        warn "iptables 规则尚未持久化。请使用 iptables-persistent/netfilter-persistent 或系统防火墙同步，以免重启后规则丢失。"
    fi
}

load_tsubasa_firewall() {
    old_tsubasa_input=""
    old_tsubasa_redirect="-"
    old_tsubasa_port=""
    old_tsubasa_tcp=""
    old_tsubasa_wan_if=""
    local tok_tcp="" tok_wan="" extra=""
    if [[ -f $TSUBASA_FW_FILE ]]; then
        read -r old_tsubasa_input old_tsubasa_redirect old_tsubasa_port tok_tcp tok_wan extra < "$TSUBASA_FW_FILE" || \
            die "无法读取 $TSUBASA_FW_FILE"
        [[ $old_tsubasa_input =~ ^[0-9]{1,5}(:[0-9]{1,5})?$ &&
           $old_tsubasa_redirect =~ ^(-|[0-9]{1,5}:[0-9]{1,5})$ &&
           -z $extra ]] && valid_port "$old_tsubasa_port" || \
            die "Tsubasa 防火墙状态文件无效：$TSUBASA_FW_FILE"
        if [[ -n $tok_tcp && $tok_tcp != "-" ]]; then
            [[ $tok_tcp =~ ^[0-9]{1,5}(:[0-9]{1,5})?$ ]] || die "Tsubasa 防火墙状态 TCP 字段无效：$TSUBASA_FW_FILE"
            old_tsubasa_tcp=$tok_tcp
        fi
        if [[ -n $tok_wan && $tok_wan != "-" ]]; then
            valid_iface_name "$tok_wan" || die "Tsubasa 防火墙状态网卡字段无效：$TSUBASA_FW_FILE"
            old_tsubasa_wan_if=$tok_wan
        fi
    fi
}

tsubasa_firewall() {
    local action=$1 accept=$2 redir=$3 target=$4 tcp_spec=${5-} wan_if=${6-} use_nft_hop=${7:-0}
    need iptables
    ipt -t filter -S INPUT >/dev/null || die "无法访问 iptables INPUT 链"
    if [[ $redir != "-" && $use_nft_hop == 0 ]]; then
        ipt -t nat -S PREROUTING >/dev/null || die "无法访问 iptables nat PREROUTING 链"
    fi
    if [[ $action == delete && $redir != "-" ]]; then
        change_ipt_rule delete nat PREROUTING -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" \
            -j REDIRECT --to-ports "$target"
        change_ip6t_rule_best_effort delete nat PREROUTING -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" \
            -j REDIRECT --to-ports "$target"
    fi
    ufw_proto_rule "$action" udp "$accept" "$TSUBASA_TAG"
    firewalld_proto_rule "$action" udp "$accept"
    change_ipt_rule "$action" filter INPUT -p udp --dport "$accept" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
    change_ip6t_rule_best_effort "$action" filter INPUT -p udp --dport "$accept" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
    if [[ $redir != "-" && $redir != "$accept" ]]; then
        ufw_proto_rule "$action" udp "$redir" "$TSUBASA_TAG"
        firewalld_proto_rule "$action" udp "$redir"
        change_ipt_rule "$action" filter INPUT -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
        change_ip6t_rule_best_effort "$action" filter INPUT -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
    fi
    if [[ -n $tcp_spec && $tcp_spec != "-" ]]; then
        ufw_proto_rule "$action" tcp "$tcp_spec" "$TSUBASA_TAG"
        firewalld_proto_rule "$action" tcp "$tcp_spec"
        change_ipt_rule "$action" filter INPUT -p tcp --dport "$tcp_spec" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
        change_ip6t_rule_best_effort "$action" filter INPUT -p tcp --dport "$tcp_spec" -m comment --comment "$TSUBASA_TAG" -j ACCEPT
    fi
    if [[ -n $wan_if && $wan_if != "-" ]]; then
        ufw_route_rule "$action" tsub0 "$wan_if" "$TSUBASA_TAG"
    fi
    if [[ $action == add && $redir != "-" && $use_nft_hop == 0 ]]; then
        change_ipt_rule add nat PREROUTING -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" \
            -j REDIRECT --to-ports "$target"
        change_ip6t_rule_best_effort add nat PREROUTING -p udp --dport "$redir" -m comment --comment "$TSUBASA_TAG" \
            -j REDIRECT --to-ports "$target"
    fi
}

load_cns_firewall() {
    old_cns_ports=""
    local line=""
    if [[ -f $CNS_FW_FILE ]]; then
        IFS= read -r line < "$CNS_FW_FILE" || die "无法读取 $CNS_FW_FILE"
        if [[ -n $line ]]; then
            old_cns_ports=$(normalize_port_list "$line") || die "CNS 防火墙状态文件无效：$CNS_FW_FILE"
        fi
    fi
}

cns_firewall() {
    local action=$1 ports_csv=$2
    local -a ports=()
    local p
    [[ -n $ports_csv ]] || return 0
    need iptables
    ipt -t filter -S INPUT >/dev/null || die "无法访问 iptables INPUT 链"
    IFS=',' read -r -a ports <<< "$ports_csv"
    for p in "${ports[@]}"; do
        ufw_proto_rule "$action" tcp "$p" "$CNS_TAG"
        firewalld_proto_rule "$action" tcp "$p"
        change_ipt_rule "$action" filter INPUT -p tcp --dport "$p" -m comment --comment "$CNS_TAG" -j ACCEPT
        change_ip6t_rule_best_effort "$action" filter INPUT -p tcp --dport "$p" -m comment --comment "$CNS_TAG" -j ACCEPT
    done
}

# ===== 已有配置读取 =====
is_tsubasa_installed() { [[ -f $TSUBASA_ENV_FILE ]]; }
is_cns_installed() { [[ -f $CNS_META_FILE && -f $CNS_JSON_FILE ]]; }

reuse_tsubasa_port_from_env() {
    local line raw="" saved="" start end i seen=0
    tsubasa_saved_range=""
    tsubasa_saved_obfs=0
    tsubasa_saved_obfs_prefix=""
    tsubasa_saved_transport=""
    tsubasa_saved_look=""
    tsubasa_saved_look_site=""
    tsubasa_saved_tun_addr=""
    tsubasa_saved_max_rate=""
    tsubasa_saved_conn_window=""
    local invalid="旧 Tsubasa 配置的监听端口无法识别，请用 --tsubasa-port 明确指定"
    local -a words=()

    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^[[:blank:]]*TSUBASA_FLAGS[[:blank:]]*=(.*)$ ]]; then
            raw=${BASH_REMATCH[1]}
            seen=1
        fi
    done < "$TSUBASA_ENV_FILE"
    (( seen )) || return 0

    raw=${raw#"${raw%%[![:blank:]]*}"}
    raw=${raw%"${raw##*[![:blank:]]}"}
    if [[ $raw == \"*\" || $raw == \'*\' ]]; then
        raw=${raw:1:${#raw}-2}
    fi
    IFS=$' \t' read -r -a words <<< "$raw"
    for ((i = 0; i < ${#words[@]}; i = i + 1)); do
        case "${words[i]}" in
            -listen)
                i=$((i + 1))
                saved=${words[i]-}
                ;;
            -listen=*) saved=${words[i]#-listen=} ;;
            -obfs|-obfs=true) tsubasa_saved_obfs=1 ;;
            -obfs=false) tsubasa_saved_obfs=0 ;;
            -obfs-prefix)
                i=$((i + 1))
                tsubasa_saved_obfs_prefix=${words[i]-} ;;
            -obfs-prefix=*) tsubasa_saved_obfs_prefix=${words[i]#-obfs-prefix=} ;;
            -transport)
                i=$((i + 1))
                tsubasa_saved_transport=${words[i]-} ;;
            -transport=*) tsubasa_saved_transport=${words[i]#-transport=} ;;
            -look)
                i=$((i + 1))
                tsubasa_saved_look=${words[i]-} ;;
            -look=*) tsubasa_saved_look=${words[i]#-look=} ;;
            -look-site)
                i=$((i + 1))
                tsubasa_saved_look_site=${words[i]-} ;;
            -look-site=*) tsubasa_saved_look_site=${words[i]#-look-site=} ;;
            -tun-addr)
                i=$((i + 1))
                tsubasa_saved_tun_addr=${words[i]-} ;;
            -tun-addr=*) tsubasa_saved_tun_addr=${words[i]#-tun-addr=} ;;
            -max-rate)
                i=$((i + 1))
                tsubasa_saved_max_rate=${words[i]-} ;;
            -max-rate=*) tsubasa_saved_max_rate=${words[i]#-max-rate=} ;;
            -conn-window)
                i=$((i + 1))
                tsubasa_saved_conn_window=${words[i]-} ;;
            -conn-window=*) tsubasa_saved_conn_window=${words[i]#-conn-window=} ;;
        esac
    done

    if [[ $saved =~ ^:([0-9]{1,5})-([0-9]{1,5})$ ]]; then
        start=${BASH_REMATCH[1]}
        end=${BASH_REMATCH[2]}
        valid_port "$start" && valid_port "$end" || die "$invalid"
        start=$((10#$start))
        end=$((10#$end))
        (( start < end )) || die "$invalid"
        tsubasa_saved_range="$start-$end"
        tsubasa_port=$start
        if [[ $old_tsubasa_input == "$start:$end" && $old_tsubasa_redirect == "-" && -n $old_tsubasa_port ]] &&
           (( 10#$old_tsubasa_port >= start && 10#$old_tsubasa_port <= end )); then
            tsubasa_port=$((10#$old_tsubasa_port))
        fi
    elif [[ $saved == :* ]] && valid_port "${saved#:}"; then
        tsubasa_port=$((10#${saved#:}))
    else
        die "$invalid"
    fi

    if [[ $tsubasa_saved_look == "quic" ]]; then
        tsubasa_saved_obfs=1
    fi
    if [[ -z $tsubasa_saved_range ]]; then
        local meta_hop=""
        meta_hop=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_HOP 2>/dev/null || printf '')
        if [[ $meta_hop =~ ^[0-9]{1,5}-[0-9]{1,5}$ ]]; then
            tsubasa_saved_range=$meta_hop
        fi
    fi
}

read_tsubasa_config() {
    local line prefix='Description=tsubasa TUN VPN (' candidate lo hi val=""
    [[ -f $TSUBASA_ENV_FILE ]] || die "未找到 Tsubasa 配置（$TSUBASA_ENV_FILE）"

    tsubasa_port=""
    tsubasa_password=""
    tsubasa_saved_range=""
    tsubasa_saved_obfs=0
    tsubasa_name="tsubasa"
    tsubasa_transport="udp"
    tsubasa_look="auto"
    tsubasa_look_site=""
    tsubasa_obfs_prefix="none"
    tsubasa_tun_addr="10.9.0.1/24"
    tsubasa_wan_if=""
    tsubasa_max_rate=""
    tsubasa_conn_window=""

    load_tsubasa_firewall
    tsubasa_password=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_PASSWORD) || die "无法读取 Tsubasa 密码，请检查 $TSUBASA_ENV_FILE"
    [[ -n $tsubasa_password ]] || die "已有 Tsubasa 配置缺少密码"

    reuse_tsubasa_port_from_env
    [[ -n $tsubasa_port ]] || die "已有 Tsubasa 配置缺少监听端口"

    tsubasa_client_port=$tsubasa_port
    tsubasa_client_range=$tsubasa_saved_range
    tsubasa_obfs=$tsubasa_saved_obfs
    if [[ -n $tsubasa_saved_transport ]]; then tsubasa_transport=$tsubasa_saved_transport; fi
    if [[ -n $tsubasa_saved_look ]]; then tsubasa_look=$tsubasa_saved_look; fi
    if [[ -n $tsubasa_saved_look_site ]]; then tsubasa_look_site=$tsubasa_saved_look_site; fi
    if [[ -n $tsubasa_saved_obfs_prefix ]]; then tsubasa_obfs_prefix=$tsubasa_saved_obfs_prefix; fi
    if [[ -n $tsubasa_saved_tun_addr ]]; then tsubasa_tun_addr=$tsubasa_saved_tun_addr; fi
    if [[ -n $tsubasa_saved_max_rate ]]; then tsubasa_max_rate=$tsubasa_saved_max_rate; fi
    if [[ -n $tsubasa_saved_conn_window ]]; then tsubasa_conn_window=$tsubasa_saved_conn_window; fi

    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_NAME 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_name=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_TRANSPORT 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_transport=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_LOOK 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_look=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_LOOK_SITE 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_look_site=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_OBFS_PREFIX 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_obfs_prefix=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_TUN_ADDR 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_tun_addr=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_WAN_IF 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_wan_if=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_MAX_RATE 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_max_rate=$val; fi
    val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_CONN_WINDOW 2>/dev/null || printf '')
    if [[ -n $val ]]; then tsubasa_conn_window=$val; fi
    if [[ $tsubasa_look == "quic" ]]; then tsubasa_obfs=1; fi

    if [[ $old_tsubasa_redirect != "-" ]]; then
        lo=${old_tsubasa_redirect%:*}
        hi=${old_tsubasa_redirect#*:}
        valid_port "$lo" && valid_port "$hi" && (( 10#$lo < 10#$hi )) || \
            die "Tsubasa 防火墙跳跃段无效：$TSUBASA_FW_FILE"
        [[ -z $tsubasa_saved_range || $tsubasa_saved_range == "$lo-$hi" ]] && (( 10#$old_tsubasa_port == tsubasa_port )) || \
            die "Tsubasa 防火墙转发目标与监听配置不一致"
        lo=$((10#$lo))
        hi=$((10#$hi))
        tsubasa_client_range="$lo-$hi"
        if (( tsubasa_port < lo || tsubasa_port > hi )); then
            tsubasa_client_port=$lo
        fi
    fi

    if [[ $tsubasa_name == "tsubasa" && -r $TSUBASA_UNIT ]]; then
        while IFS= read -r line || [[ -n $line ]]; do
            if [[ $line == "$prefix"*')' ]]; then
                candidate=${line#"$prefix"}
                candidate=${candidate%')'}
                if [[ -n $candidate && ! $candidate =~ [[:cntrl:]] ]]; then
                    tsubasa_name=${candidate//%%/%}
                fi
                break
            fi
        done < "$TSUBASA_UNIT"
    fi
}

write_cns_meta_file() {
    local dst=$1
    {
        kv_encode_line CNS_NAME "$cns_name"
        kv_encode_line CNS_PORTS "$cns_ports"
        kv_encode_line CNS_KEY "$cns_key"
        kv_encode_line CNS_FLAG "$cns_flag"
        kv_encode_line CNS_PASSWORD "$cns_password"
        kv_encode_line CNS_HOST "$cns_host"
        kv_encode_line CNS_UDP "$cns_udp"
        kv_encode_line CNS_TCP_TIMEOUT "$cns_tcp_timeout"
        kv_encode_line CNS_UDP_TIMEOUT "$cns_udp_timeout"
        kv_encode_line CNS_HTTPDNS "$cns_httpdns"
        kv_encode_line CNS_DNS_TCP2UDP "$cns_dns_tcp2udp"
        kv_encode_line CNS_TFO "$cns_tfo"
        kv_encode_line CNS_TLS_PORTS "$cns_tls_ports"
        kv_encode_line CNS_TLS_HOSTS "$cns_tls_hosts"
        kv_encode_line CNS_TLS_CERT "$cns_tls_cert"
        kv_encode_line CNS_TLS_KEY "$cns_tls_key"
    } > "$dst"
}

read_cns_config() {
    [[ -f $CNS_META_FILE ]] || die "未找到 CNS 配置元数据（$CNS_META_FILE）"
    cns_name=$(kv_read_value "$CNS_META_FILE" CNS_NAME || printf 'cns')
    cns_ports=$(kv_read_value "$CNS_META_FILE" CNS_PORTS) || die "无法读取 CNS 监听端口"
    cns_key=$(kv_read_value "$CNS_META_FILE" CNS_KEY || printf 'Meng')
    cns_flag=$(kv_read_value "$CNS_META_FILE" CNS_FLAG || printf 'httpUDP')
    cns_password=$(kv_read_value "$CNS_META_FILE" CNS_PASSWORD || printf '')
    cns_host=$(kv_read_value "$CNS_META_FILE" CNS_HOST || printf '')
    cns_udp=$(kv_read_value "$CNS_META_FILE" CNS_UDP || printf '1')
    cns_tcp_timeout=$(kv_read_value "$CNS_META_FILE" CNS_TCP_TIMEOUT || printf '300')
    cns_udp_timeout=$(kv_read_value "$CNS_META_FILE" CNS_UDP_TIMEOUT || printf '30')
    cns_httpdns=$(kv_read_value "$CNS_META_FILE" CNS_HTTPDNS || printf '1')
    cns_dns_tcp2udp=$(kv_read_value "$CNS_META_FILE" CNS_DNS_TCP2UDP || printf '1')
    cns_tfo=$(kv_read_value "$CNS_META_FILE" CNS_TFO || printf '0')
    cns_tls_ports=$(kv_read_value "$CNS_META_FILE" CNS_TLS_PORTS || printf '')
    cns_tls_hosts=$(kv_read_value "$CNS_META_FILE" CNS_TLS_HOSTS || printf '')
    cns_tls_cert=$(kv_read_value "$CNS_META_FILE" CNS_TLS_CERT || printf '')
    cns_tls_key=$(kv_read_value "$CNS_META_FILE" CNS_TLS_KEY || printf '')
}

# ===== 公网地址探测（IPv6 优先，IPv4 备用）与持久化 =====
detect_public_ipv6() {
    if ! command -v curl >/dev/null 2>&1; then return 0; fi
    local ip="" endpoint
    for endpoint in "https://api6.ipify.org" "https://ipv6.icanhazip.com" "https://ifconfig.me/ip"; do
        ip=$(curl -6 -fsS --connect-timeout 3 --max-time 6 "$endpoint" 2>/dev/null | tr -d '[:space:]') || ip=""
        if is_public_ipv6 "$ip"; then
            printf '%s' "$ip"
            return 0
        fi
    done
    printf ''
}

detect_public_ipv4() {
    if ! command -v curl >/dev/null 2>&1; then return 0; fi
    local ip="" endpoint
    for endpoint in "https://ifconfig.me/ip" "https://api.ipify.org" "https://ipv4.icanhazip.com"; do
        ip=$(curl -4 -fsS --connect-timeout 3 --max-time 6 "$endpoint" 2>/dev/null | tr -d '[:space:]') || ip=""
        if valid_ipv4 "$ip" && [[ $ip != 0.0.0.0 ]]; then
            printf '%s' "$ip"
            return 0
        fi
    done
    printf ''
}

select_primary_and_backup_hosts() {
    local prefer=$1 v6=$2 v4=$3
    local primary="" backup="" primary_family="" backup_family=""
    if [[ $prefer == "v4" ]]; then
        if [[ -n $v4 ]]; then
            primary=$v4; primary_family="IPv4"
            if [[ -n $v6 ]]; then backup=$v6; backup_family="IPv6"; fi
        elif [[ -n $v6 ]]; then
            primary=$v6; primary_family="IPv6"
        fi
    else
        if [[ -n $v6 ]]; then
            primary=$v6; primary_family="IPv6"
            if [[ -n $v4 ]]; then backup=$v4; backup_family="IPv4"; fi
        elif [[ -n $v4 ]]; then
            primary=$v4; primary_family="IPv4"
        fi
    fi
    printf '%s|%s|%s|%s' "$primary" "$primary_family" "$backup" "$backup_family"
}

resolve_server_host() {
    if (( server_host_given )) && [[ -n $server_host ]]; then
        printf '%s' "$server_host"
        return 0
    fi
    if [[ -f $BUNDLE_HOST_FILE ]]; then
        local saved=""
        saved=$(kv_read_value "$BUNDLE_HOST_FILE" SERVER_HOST 2>/dev/null) || saved=""
        if [[ -n $saved ]] && valid_server_host "$saved"; then
            printf '%s' "$saved"
            return 0
        fi
    fi
    local v6="" v4="" sel=""
    v6=$(detect_public_ipv6)
    v4=$(detect_public_ipv4)
    sel=$(select_primary_and_backup_hosts "$ip_prefer" "$v6" "$v4")
    printf '%s' "${sel%%|*}"
}

save_server_host_if_given() {
    if (( server_host_given )) && [[ -n $server_host ]]; then
        mkdir -p "$BUNDLE_CONF"
        local tmp
        tmp=$(mktemp "$BUNDLE_HOST_FILE.tmp.XXXXXX") || return 0
        kv_encode_line SERVER_HOST "$server_host" > "$tmp"
        chown root:root "$tmp"
        chmod 600 "$tmp"
        mv -fT -- "$tmp" "$BUNDLE_HOST_FILE"
    fi
}

atomic_write_secret_file() {
    local dst=$1 content=$2
    local dir tmp
    dir=$(dirname "$dst")
    mkdir -p "$dir"
    tmp=$(mktemp "$dst.tmp.XXXXXX") || { warn "无法写入 $dst"; return 1; }
    if printf '%s' "$content" > "$tmp" && chown root:root "$tmp" && chmod 600 "$tmp" && mv -fT -- "$tmp" "$dst"; then
        return 0
    fi
    rm -f -- "$tmp"
    warn "未能刷新 $dst，请勿使用旧文件"
    return 1
}

# ===== 客户端配置、链接与 mihomo YAML 输出（首要输出 IPv6，附带 IPv4 备用） =====
build_exports_for_host() {
    local target_host=$1 has_tsubasa=$2 has_cns=$3
    local links="" yaml="proxies:"$'\n'
    local hop=0
    if (( has_tsubasa )); then
        if [[ -n $tsubasa_client_range ]]; then hop=30; fi
        local t_link t_yaml
        t_link=$(build_tsubasa_link "$target_host" "$tsubasa_client_port" "$tsubasa_name" \
            "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$hop")
        t_yaml=$(render_tsubasa_yaml_entry "$target_host" "$tsubasa_client_port" "$tsubasa_name" \
            "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$hop")
        links+="$t_link"$'\n'
        yaml+="$t_yaml"$'\n'
    fi
    if (( has_cns )); then
        local -a ports_arr=()
        local p node_label c_link c_yaml
        IFS=',' read -r -a ports_arr <<< "$cns_ports"
        for p in "${ports_arr[@]}"; do
            node_label=$cns_name
            if (( ${#ports_arr[@]} > 1 )); then
                node_label="${cns_name}-${p}"
            fi
            c_link=$(build_cns_link "$target_host" "$p" "$node_label" "$cns_password" \
                "$cns_key" "$cns_flag" "$cns_udp" "$cns_host")
            c_yaml=$(render_cns_yaml_entry "$target_host" "$p" "$node_label" "$cns_password" \
                "$cns_key" "$cns_flag" "$cns_udp" "$cns_host" "$cns_tfo")
            links+="$c_link"$'\n'
            yaml+="$c_yaml"$'\n'
        done
    fi
    printf '%s\037%s' "$links" "$yaml"
}

refresh_and_print_exports() {
    local quiet_yaml_only=${1:-0}
    local host="" primary_family="" backup_host="" backup_family=""
    local v6="" v4="" sel=""
    local has_tsubasa=0 has_cns=0
    local all_links="" all_yaml=""
    local backup_links="" backup_yaml=""
    local tsubasa_link="" tsubasa_yaml="" tsubasa_yamabiko_link="" tsubasa_yamabiko_backup=""
    local yamabiko_link_file="$TSUBASA_YAMABIKO_LINK_FILE"
    if [[ $TSUBASA_LINK_FILE != "$TSUBASA_CONF/client-link.txt" && $TSUBASA_YAMABIKO_LINK_FILE == "$TSUBASA_CONF/yamabiko-link.txt" ]]; then
        yamabiko_link_file="$(dirname "$TSUBASA_LINK_FILE")/yamabiko-link.txt"
    fi
    local cns_links="" cns_yaml="" cns_dual_links="" dual_saved=0

    if is_tsubasa_installed; then
        read_tsubasa_config
        has_tsubasa=1
    fi
    if is_cns_installed; then
        read_cns_config
        has_cns=1
    fi
    if (( !has_tsubasa && !has_cns )); then
        die "尚未安装 Tsubasa 或 CNS，请先部署"
    fi

    if (( server_host_given )) && [[ -n $server_host ]]; then
        host=$server_host
        primary_family="自定义"
    elif [[ -f $BUNDLE_HOST_FILE ]]; then
        local saved=""
        saved=$(kv_read_value "$BUNDLE_HOST_FILE" SERVER_HOST 2>/dev/null) || saved=""
        if [[ -n $saved ]] && valid_server_host "$saved"; then
            host=$saved
            primary_family="自定义"
        fi
    fi

    if [[ -z $host ]]; then
        v6=$(detect_public_ipv6)
        v4=$(detect_public_ipv4)
        sel=$(select_primary_and_backup_hosts "$ip_prefer" "$v6" "$v4")
        IFS='|' read -r host primary_family backup_host backup_family <<< "$sel"
    fi

    if (( has_tsubasa )); then
        local hop=0 ob_text="关"
        if [[ -n $tsubasa_client_range ]]; then hop=30; fi
        if (( tsubasa_obfs )); then ob_text="开"; fi

        if (( !quiet_yaml_only )); then
            local t_state
            t_state=$(systemctl is-active "$TSUBASA_SERVICE" 2>/dev/null) || t_state="inactive"
            printf '\n=== Tsubasa 服务端（%s: %s）===\n' "$TSUBASA_SERVICE" "$t_state"
            printf '  节点名：%s\n' "$tsubasa_name"
            printf '  首选地址（%s）：%s\n' "${primary_family:-未探测}" "${host:-探测失败，请用 --server-host 指定或手填公网 IP/域名}"
            if [[ -n $backup_host ]]; then
                printf '  备用地址（%s）：%s\n' "$backup_family" "$backup_host"
            fi
            printf '  入口端口（%s）：%s\n' "$( [[ $tsubasa_transport == udp ]] && printf 'UDP' || printf '%s' "${tsubasa_transport^^}" )" "$tsubasa_client_port"
            if [[ -n $tsubasa_client_range ]]; then
                printf '  Port Range：%s（Port Hop Seconds：%s）\n' "$tsubasa_client_range" "$hop"
            fi
            printf '  传输：%s | 拟态：%s%s | TUN：%s\n' \
                "$tsubasa_transport" "$tsubasa_look" "${tsubasa_look_site:+ (回落 $tsubasa_look_site)}" "$tsubasa_tun_addr"
            printf '  FEC：开 | Obfs：%s | 多客户端(-multi)：开 | Paths：4\n' "$ob_text"
            printf '  密码：%s\n' "$tsubasa_password"
        fi

        if [[ -n $host ]]; then
            tsubasa_link=$(build_tsubasa_link "$host" "$tsubasa_client_port" "$tsubasa_name" \
                "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$hop")
            tsubasa_yamabiko_link=$(build_yamabiko_link "$host" "$tsubasa_client_port" "$tsubasa_name" \
                "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$tsubasa_look" \
                "$tsubasa_look_site" "$tsubasa_transport" "$tsubasa_obfs_prefix")
            if [[ -n $backup_host ]]; then
                tsubasa_yamabiko_backup=$(build_yamabiko_link "$backup_host" "$tsubasa_client_port" "$tsubasa_name" \
                    "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$tsubasa_look" \
                    "$tsubasa_look_site" "$tsubasa_transport" "$tsubasa_obfs_prefix")
            fi
            tsubasa_yaml=$(render_tsubasa_yaml_entry "$host" "$tsubasa_client_port" "$tsubasa_name" \
                "$tsubasa_password" "$tsubasa_obfs" "$tsubasa_client_range" "$hop")
            atomic_write_secret_file "$TSUBASA_LINK_FILE" "$tsubasa_link"$'\n' || true
            atomic_write_secret_file "$yamabiko_link_file" "$tsubasa_yamabiko_link"$'\n' || true
            atomic_write_secret_file "$TSUBASA_YAML_FILE" $'proxies:\n'"$tsubasa_yaml" || true
        fi
    fi

    if (( has_cns )); then
        local -a ports_arr=()
        local p node_label link_item yaml_item
        IFS=',' read -r -a ports_arr <<< "$cns_ports"

        if (( !quiet_yaml_only )); then
            local c_state
            c_state=$(systemctl is-active "$CNS_SERVICE" 2>/dev/null) || c_state="inactive"
            printf '\n=== CNS 服务端（%s: %s）===\n' "$CNS_SERVICE" "$c_state"
            printf '  节点名：%s\n' "$cns_name"
            printf '  首选地址（%s）：%s\n' "${primary_family:-未探测}" "${host:-探测失败，请用 --server-host 指定或手填公网 IP/域名}"
            if [[ -n $backup_host ]]; then
                printf '  备用地址（%s）：%s\n' "$backup_family" "$backup_host"
            fi
            printf '  TCP 监听端口：%s\n' "$cns_ports"
            printf '  Proxy_key：%s | Udp_flag：%s | UDP：%s\n' "$cns_key" "$cns_flag" "$( (( cns_udp )) && printf '开' || printf '关' )"
            printf '  密码：%s\n' "${cns_password:-（未加密 / 空）}"
            if [[ -n $cns_host ]]; then
                printf '  伪装 Host：%s\n' "$cns_host"
            fi
            printf '  HTTP DNS：%s | TCP-DNS-over-UDP：%s | TFO：%s\n' \
                "$( (( cns_httpdns )) && printf '开' || printf '关' )" \
                "$( (( cns_dns_tcp2udp )) && printf '开' || printf '关' )" \
                "$( (( cns_tfo )) && printf '开' || printf '关' )"
            if [[ -n $cns_tls_ports ]]; then
                printf '  TLS 监听端口：%s\n' "$cns_tls_ports"
                if [[ -n $cns_tls_cert && -n $cns_tls_key ]]; then
                    printf '  TLS 证书：%s / %s\n' "$cns_tls_cert" "$cns_tls_key"
                else
                    printf '  TLS AutoCertHosts：%s\n' "${cns_tls_hosts:-m.baidu.com}"
                fi
                warn "已启用上游 mmmdbybyd/CNS TLS：普通 Listen_addr 端口在 200 响应后同样会切入 TLS 握手，仅适用于支持 CNS-TLS 的客户端（如 CLNC-TLS）；普通 mihomo/NekoBox 直连请关闭 TLS。"
            fi
        fi

        if [[ -n $host ]]; then
            for p in "${ports_arr[@]}"; do
                node_label=$cns_name
                if (( ${#ports_arr[@]} > 1 )); then
                    node_label="${cns_name}-${p}"
                fi
                link_item=$(build_cns_link "$host" "$p" "$node_label" "$cns_password" \
                    "$cns_key" "$cns_flag" "$cns_udp" "$cns_host")
                yaml_item=$(render_cns_yaml_entry "$host" "$p" "$node_label" "$cns_password" \
                    "$cns_key" "$cns_flag" "$cns_udp" "$cns_host" "$cns_tfo")
                cns_links+="$link_item"$'\n'
                cns_yaml+="$yaml_item"$'\n'
                # 双栈链接始终以 IPv6 为主，单栈偏好和自定义地址不参与配对。
                if [[ -n $v6 && -n $v4 ]]; then
                    link_item=$(build_cns_link "$v6" "$p" "${node_label}-dual" "$cns_password" \
                        "$cns_key" "$cns_flag" "$cns_udp" "$cns_host" "$v4")
                    cns_dual_links+="$link_item"$'\n'
                fi
            done
            atomic_write_secret_file "$CNS_LINK_FILE" "$cns_links" || true
            atomic_write_secret_file "$CNS_YAML_FILE" $'proxies:\n'"$cns_yaml" || true
        fi
        if [[ -n $cns_dual_links ]]; then
            if atomic_write_secret_file "$CNS_DUAL_LINK_FILE" "$cns_dual_links"; then
                dual_saved=1
            fi
        else
            rm -f -- "$CNS_DUAL_LINK_FILE" || warn "无法清理旧双栈链接文件 $CNS_DUAL_LINK_FILE"
        fi
    fi

    if [[ -z $host ]]; then
        if (( quiet_yaml_only )); then
            die "无法自动探测公网 IPv6 / IPv4，请传入 --server-host <IP或域名> 后重试"
        fi
        warn "公网 IPv6 与 IPv4 探测均失败，未生成导入链接与 YAML。请重新运行并传入 --server-host <IP或域名>。"
        return 0
    fi

    local packed
    packed=$(build_exports_for_host "$host" "$has_tsubasa" "$has_cns")
    all_links=${packed%%$'\037'*}
    all_yaml=${packed#*$'\037'}

    atomic_write_secret_file "$BUNDLE_LINKS_FILE" "$all_links" || true
    atomic_write_secret_file "$BUNDLE_YAML_FILE" "$all_yaml" || true

    if [[ -n $backup_host ]]; then
        packed=$(build_exports_for_host "$backup_host" "$has_tsubasa" "$has_cns")
        backup_links=${packed%%$'\037'*}
        backup_yaml=${packed#*$'\037'}
        if [[ $backup_family == "IPv4" ]]; then
            atomic_write_secret_file "$BUNDLE_LINKS_V4_FILE" "$backup_links" || true
            atomic_write_secret_file "$BUNDLE_YAML_V4_FILE" "$backup_yaml" || true
        fi
    fi

    if (( quiet_yaml_only )); then
        printf '%s' "$all_yaml"
        return 0
    fi

    if [[ $ip_prefer == "v6" && $primary_family == "IPv4" ]]; then
        warn "未检测到可用公网 IPv6，已自动回退输出公网 IPv4 配置链接。"
    fi

    if [[ -n $cns_dual_links ]]; then
        printf '\n=== CNS 双栈导入链接（NekoBox cns.2，IPv6 优先，同端口 IPv4 自动回退，含密码请勿外发）===\n%s' "$cns_dual_links"
        if (( dual_saved )); then
            printf 'CNS 双栈链接文件：%s（权限 600）\n' "$CNS_DUAL_LINK_FILE"
        fi
    fi
    printf '\n=== 首要导入链接（%s，NekoBox-Tsubasa / 喵喵屋 通用，含密码请勿外发）===\n%s' "$primary_family" "$all_links"
    if [[ -n $tsubasa_yamabiko_link ]]; then
        printf '\n=== Tsubasa Yamabiko 导入链接（%s，已保存到 %s，含密码请勿外发）===\n%s\n' \
            "$primary_family" "$yamabiko_link_file" "$tsubasa_yamabiko_link"
        if [[ -n $tsubasa_yamabiko_backup ]]; then
            printf '备用 Yamabiko 链接（%s）：%s\n' "$backup_family" "$tsubasa_yamabiko_backup"
        fi
    fi
    printf '\n=== 首要 mihomo (Clash) YAML 节点片段（%s，已保存到 %s）===\n%s' "$primary_family" "$BUNDLE_YAML_FILE" "$all_yaml"
    if [[ -n $backup_host ]]; then
        printf '\n=== 备用导入链接（%s）===\n%s' "$backup_family" "$backup_links"
        if [[ $backup_family == "IPv4" ]]; then
            printf '备用 IPv4 文件：%s / %s（权限 600）\n' "$BUNDLE_LINKS_V4_FILE" "$BUNDLE_YAML_V4_FILE"
        fi
    fi
    printf '\n首要链接汇总文件：%s（权限 600）\n' "$BUNDLE_LINKS_FILE"
    if [[ -f $SYSCTL_TUNE_FILE ]]; then
        printf '内核调优状态：已启用（%s）\n' "$SYSCTL_TUNE_FILE"
    fi
}

# ===== Tsubasa 部署、巡检与卸载 =====
check_tsubasa_protocol_upgrade_guard() {
    local old_bin=$1 new_bin=$2
    [[ -x $old_bin && -x $new_bin ]] || return 0
    local old_ver new_ver old_proto new_proto
    old_ver=$("$old_bin" -version 2>&1 || true)
    new_ver=$("$new_bin" -version 2>&1 || true)
    old_proto=$(detect_tsubasa_wire_protocol "$old_ver")
    new_proto=$(detect_tsubasa_wire_protocol "$new_ver")
    if [[ -n $old_proto && -n $new_proto && $old_proto != "$new_proto" ]] && (( !tsubasa_allow_proto_upgrade )); then
        die "检测到 Tsubasa Wire Protocol 跨代变更（v${old_proto} -> v${new_proto}），旧版客户端将无法连接。确认全部客户端可同步升级后，请附带 --allow-protocol-upgrade 重试。"
    fi
}

verify_tsubasa_deployment() {
    local listen=$1 use_nft_hop=$2
    local i tun_up=0 tun_addrs=""
    for ((i = 0; i < 8; i = i + 1)); do
        if ! systemctl is-active --quiet "$TSUBASA_SERVICE"; then
            journalctl -u "$TSUBASA_SERVICE" -n 50 --no-pager >&2 || true
            die "$TSUBASA_SERVICE 启动失败，请检查上方日志"
        fi
        tun_addrs=$(ip -o addr show dev tsub0 2>/dev/null | awk '{print $4}' | tr '\n' ' ' | sed 's/ $//') || tun_addrs=""
        if [[ -n $tun_addrs ]]; then
            tun_up=1
            break
        fi
        sleep 1
    done
    if ! systemctl is-active --quiet "$TSUBASA_SERVICE"; then
        journalctl -u "$TSUBASA_SERVICE" -n 50 --no-pager >&2 || true
        die "$TSUBASA_SERVICE 启动失败，请检查上方日志"
    fi
    if (( tun_up )); then
        info "验收通过：tsub0 已就绪（$tun_addrs）"
    else
        warn "tsubasa-tun 服务已启动，但 8 秒内未检测到 tsub0 地址，请运行 --status 排查日志。"
    fi
    if [[ -S $TSUBASA_CONTROL_SOCK ]]; then
        info "验收通过：控制面 Unix Socket 已就绪（$TSUBASA_CONTROL_SOCK）"
    fi
    if (( use_nft_hop )); then
        if systemctl is-active --quiet "$TSUBASA_HOP_SERVICE"; then
            info "验收通过：$TSUBASA_HOP_SERVICE（nftables 持久化端口跳跃）运行正常"
        else
            warn "$TSUBASA_HOP_SERVICE 未处于 active 状态，请运行 --status 检查 nft 规则。"
        fi
    fi
    if command -v ss >/dev/null 2>&1; then
        if ! ss -ulnp 2>/dev/null | grep -q 'tsubasa-tun' && ! ss -tlnp 2>/dev/null | grep -q 'tsubasa-tun'; then
            warn "ss 未检出 tsubasa-tun 监听套接字（$listen），请结合 journalctl 检查。"
        fi
    fi
}

show_status() {
    local t_state c_state s_state ver_str tun_addrs gomem_val
    printf '\n=== Tsubasa + CNS 服务端运行状态巡检 ===\n'

    if is_tsubasa_installed; then
        read_tsubasa_config
        t_state=$(systemctl is-active "$TSUBASA_SERVICE" 2>/dev/null || printf 'inactive')
        ver_str="unknown"
        if [[ -x $TSUBASA_BIN ]]; then
            ver_str=$("$TSUBASA_BIN" -version 2>&1 | head -n 1 || printf 'unknown')
        fi
        gomem_val=$(kv_read_value "$TSUBASA_ENV_FILE" GOMEMLIMIT 2>/dev/null || printf '默认')
        printf '\n[Tsubasa]\n'
        printf '  服务状态   ：%s（%s）\n' "$t_state" "$TSUBASA_SERVICE"
        printf '  二进制版本 ：%s\n' "$ver_str"
        printf '  入口 / 跳跃：%s / %s（传输：%s，拟态：%s%s）\n' \
            "$tsubasa_client_port" "${tsubasa_client_range:-关闭}" "$tsubasa_transport" "$tsubasa_look" \
            "${tsubasa_look_site:+ -> $tsubasa_look_site}"
        printf '  TUN / 网卡 ：%s / %s | GOMEMLIMIT：%s\n' \
            "$tsubasa_tun_addr" "${tsubasa_wan_if:-auto}" "$gomem_val"
        if command -v ip >/dev/null 2>&1; then
            tun_addrs=$(ip -br addr show dev tsub0 2>/dev/null || printf '未创建')
            printf '  tsub0 网卡 ：%s\n' "$tun_addrs"
        fi
        if [[ -S $TSUBASA_CONTROL_SOCK ]] && command -v curl >/dev/null 2>&1; then
            local users_out flows_out
            users_out=$(curl -fsS --max-time 2 --unix-socket "$TSUBASA_CONTROL_SOCK" http://localhost/v1/users 2>/dev/null || printf '')
            flows_out=$(curl -fsS --max-time 2 --unix-socket "$TSUBASA_CONTROL_SOCK" http://localhost/v1/flows 2>/dev/null || printf '')
            if [[ -n $users_out ]]; then
                printf '  控制面用户 ：%s\n' "$(printf '%s' "$users_out" | tr '\n' ' ')"
            fi
            if [[ -n $flows_out ]]; then
                printf '  活动流数量 ：%s 行\n' "$(printf '%s\n' "$flows_out" | grep -c . || printf '0')"
            fi
        fi
        if [[ -f $TSUBASA_HOP_UNIT ]] || systemctl is-active --quiet "$TSUBASA_HOP_SERVICE" 2>/dev/null; then
            local hop_state
            hop_state=$(systemctl is-active "$TSUBASA_HOP_SERVICE" 2>/dev/null || printf 'inactive')
            printf '  端口跳跃服务：%s（%s）\n' "$hop_state" "$TSUBASA_HOP_SERVICE"
            if command -v nft >/dev/null 2>&1; then
                local fam nft_out
                for fam in inet ip ip6; do
                    nft_out=$(nft list table "$fam" tsubasa_hop 2>/dev/null || true)
                    if [[ -n $nft_out ]]; then
                        printf '  nft (%s tsubasa_hop)：\n%s\n' "$fam" "$nft_out"
                    fi
                done
            fi
        fi
    else
        printf '\n[Tsubasa] 未安装\n'
    fi

    if is_cns_installed; then
        read_cns_config
        c_state=$(systemctl is-active "$CNS_SERVICE" 2>/dev/null || printf 'inactive')
        printf '\n[CNS]\n'
        printf '  服务状态   ：%s（%s）\n' "$c_state" "$CNS_SERVICE"
        printf '  TCP 端口   ：%s%s\n' "$cns_ports" "${cns_tls_ports:+ | TLS: $cns_tls_ports}"
    else
        printf '\n[CNS] 未安装\n'
    fi

    if command -v ss >/dev/null 2>&1; then
        printf '\n[监听套接字]\n'
        ss -tulnp 2>/dev/null | grep -E 'tsubasa-tun|cns-server' || printf '  （未检出监听套接字）\n'
    fi

    printf '\n[系统资源与调优]\n'
    if [[ -f $SYSCTL_TUNE_FILE ]]; then
        s_state="已启用（$SYSCTL_TUNE_FILE）"
    else
        s_state="未启用"
    fi
    printf '  内核调优   ：%s\n' "$s_state"
    if command -v free >/dev/null 2>&1; then
        free -h 2>/dev/null | sed 's/^/  /'
    fi
    if command -v swapon >/dev/null 2>&1; then
        local sw
        sw=$(swapon --show 2>/dev/null || true)
        if [[ -n $sw ]]; then
            printf '  Swap / ZRAM：\n'
            printf '%s\n' "$sw" | sed 's/^/  /'
        fi
    fi

    if is_tsubasa_installed && command -v journalctl >/dev/null 2>&1; then
        printf '\n[Tsubasa 最近 15 行日志]\n'
        journalctl -u "$TSUBASA_SERVICE" -n 15 --no-pager 2>/dev/null | sed 's/^/  /' || true
    fi
}

deploy_tsubasa() {
    if (( !tsubasa_password_given && !tsubasa_reset_psk )) && [[ -n ${TSUBASA_PSK:-} ]]; then
        tsubasa_password=$TSUBASA_PSK
        tsubasa_password_given=1
    fi

    load_tsubasa_firewall

    # 已有部署原地升级/重配时，未显式覆盖的参数默认继承旧配置
    if [[ -f $TSUBASA_ENV_FILE ]]; then
        local cur_val=""
        if [[ -z $tsubasa_port ]]; then
            reuse_tsubasa_port_from_env
        else
            local keep_port=$tsubasa_port
            reuse_tsubasa_port_from_env
            tsubasa_port=$keep_port
        fi
        if (( !tsubasa_range_given )); then
            if [[ -n $tsubasa_saved_range ]]; then
                tsubasa_range_arg=$tsubasa_saved_range
            elif [[ $old_tsubasa_redirect != "-" ]]; then
                tsubasa_range_arg=${old_tsubasa_redirect/:/-}
            fi
        fi
        if (( !tsubasa_obfs_given )); then
            tsubasa_obfs=$tsubasa_saved_obfs
        fi
        if (( !tsubasa_name_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_NAME 2>/dev/null || printf '')
            if [[ -n $cur_val ]]; then tsubasa_name=$cur_val; fi
        fi
        if (( !tsubasa_transport_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_TRANSPORT 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_transport}
            if [[ -n $cur_val ]]; then tsubasa_transport=$cur_val; fi
        fi
        if (( !tsubasa_look_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_LOOK 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_look}
            if [[ -n $cur_val ]]; then tsubasa_look=$cur_val; fi
        fi
        if (( !tsubasa_look_site_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_LOOK_SITE 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_look_site}
            if [[ -n $cur_val ]]; then tsubasa_look_site=$cur_val; fi
        fi
        if (( !tsubasa_obfs_prefix_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_OBFS_PREFIX 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_obfs_prefix}
            if [[ -n $cur_val ]]; then tsubasa_obfs_prefix=$cur_val; fi
        fi
        if (( !tsubasa_tun_addr_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_TUN_ADDR 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_tun_addr}
            if [[ -n $cur_val ]]; then tsubasa_tun_addr=$cur_val; fi
        fi
        if (( !tsubasa_wan_if_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_WAN_IF 2>/dev/null || printf '')
            if [[ -n $cur_val ]]; then tsubasa_wan_if=$cur_val; fi
        fi
        if (( !tsubasa_max_rate_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_MAX_RATE 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_max_rate}
            if [[ -n $cur_val ]]; then tsubasa_max_rate=$cur_val; fi
        fi
        if (( !tsubasa_conn_window_given )); then
            cur_val=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_CONN_WINDOW 2>/dev/null || printf '')
            cur_val=${cur_val:-$tsubasa_saved_conn_window}
            if [[ -n $cur_val ]]; then tsubasa_conn_window=$cur_val; fi
        fi
    fi

    validate_tsubasa_options

    for cmd in ip iptables mktemp install journalctl base64 od; do need "$cmd"; done
    [[ -c /dev/net/tun ]] || die "缺少 /dev/net/tun；请在系统或容器面板启用 TUN"

    if (( !tsubasa_password_given )); then
        if (( !tsubasa_reset_psk )) && [[ -f $TSUBASA_ENV_FILE ]]; then
            tsubasa_password=$(kv_read_value "$TSUBASA_ENV_FILE" TSUBASA_PASSWORD || printf '')
        fi
        if [[ -z $tsubasa_password ]]; then
            tsubasa_password=$(generate_random_password)
        fi
    fi

    ensure_work_dir
    fetch_tsubasa_binary "$work/tsubasa-tun"
    chmod 755 "$work/tsubasa-tun"
    check_tsubasa_protocol_upgrade_guard "$TSUBASA_BIN" "$work/tsubasa-tun"

    if [[ -z $tsubasa_port ]]; then
        tsubasa_port=$(pick_random_port_proto udp)
    fi
    if [[ -z $tsubasa_wan_if ]]; then
        tsubasa_wan_if=$(detect_wan_if)
    fi

    tsubasa_client_port=$tsubasa_port
    local listen=$tsubasa_port input=$tsubasa_port
    if [[ -n $tsubasa_client_range ]]; then
        if [[ $tsubasa_redirect == "-" ]]; then
            listen=$tsubasa_client_range
            input="$tsubasa_first:$tsubasa_last"
        elif (( tsubasa_port < tsubasa_first || tsubasa_port > tsubasa_last )); then
            tsubasa_client_port=$tsubasa_first
        fi
    fi

    local tcp_spec="-"
    if [[ $tsubasa_transport == "faketcp" || $tsubasa_transport == "auto" ]]; then
        tcp_spec=$input
    fi

    local bin_help=""
    bin_help=$("$work/tsubasa-tun" -h 2>&1 || true)

    local -a flag_args=(-mode server -listen ":$listen" -tun-addr "$tsubasa_tun_addr" -gateway -fec)
    if printf '%s' "$bin_help" | grep -q -- '-multi'; then
        flag_args+=(-multi)
    fi
    if [[ $tsubasa_look == "quic" ]]; then
        printf '%s' "$bin_help" | grep -q -- '-look' || die "当前 tsubasa-tun 二进制不支持 -look quic，请升级至 v312.25+"
        flag_args+=(-look quic)
        if [[ -n $tsubasa_look_site ]]; then
            printf '%s' "$bin_help" | grep -q -- '-look-site' || die "当前 tsubasa-tun 二进制不支持 -look-site"
            flag_args+=(-look-site "$tsubasa_look_site")
        fi
        tsubasa_obfs=1
    else
        if (( tsubasa_obfs )); then
            flag_args+=(-obfs)
            if [[ $tsubasa_obfs_prefix != "none" ]] && printf '%s' "$bin_help" | grep -q -- '-obfs-prefix'; then
                flag_args+=(-obfs-prefix "$tsubasa_obfs_prefix")
            fi
        else
            flag_args+=(-obfs=false)
        fi
        if [[ -n $tsubasa_look_site ]]; then
            printf '%s' "$bin_help" | grep -q -- '-look-site' || die "当前 tsubasa-tun 二进制不支持 -look-site"
            flag_args+=(-look-site "$tsubasa_look_site")
        fi
    fi
    if [[ $tsubasa_transport != "udp" ]]; then
        printf '%s' "$bin_help" | grep -q -- '-transport' || die "当前 tsubasa-tun 二进制不支持 -transport $tsubasa_transport"
        flag_args+=(-transport "$tsubasa_transport")
    fi
    flag_args+=(-streams)
    if printf '%s' "$bin_help" | grep -q -- '-control'; then
        flag_args+=(-control "unix:$TSUBASA_CONTROL_SOCK")
    fi
    if [[ -n $tsubasa_max_rate ]]; then
        printf '%s' "$bin_help" | grep -q -- '-max-rate' || die "当前 tsubasa-tun 二进制不支持 -max-rate"
        flag_args+=(-max-rate "$tsubasa_max_rate")
    fi

    local ram_mb ram_profile gomem gogc auto_cw low_ram eff_conn_window
    ram_mb=$(get_host_ram_mb)
    ram_profile=$(tsubasa_ram_tuning_profile "$ram_mb")
    IFS='|' read -r gomem gogc auto_cw low_ram <<< "$ram_profile"
    eff_conn_window=${tsubasa_conn_window:-$auto_cw}
    if [[ -n $eff_conn_window ]]; then
        if printf '%s' "$bin_help" | grep -q -- '-conn-window'; then
            flag_args+=(-conn-window "$eff_conn_window")
            if [[ -z $tsubasa_conn_window ]]; then
                info "检测到小内存 VPS（${ram_mb} MiB RAM），自动启用 GOMEMLIMIT=${gomem}、GOGC=${gogc}、-conn-window ${eff_conn_window}"
            fi
        elif [[ -n $tsubasa_conn_window ]]; then
            die "当前 tsubasa-tun 二进制不支持 -conn-window"
        fi
    fi
    if (( low_ram )); then
        configure_low_ram_swap "$ram_mb"
    fi
    flag_args+=(-v)

    local flags="${flag_args[*]}"
    local hop_meta="${tsubasa_client_range:-none}"
    {
        kv_encode_line TSUBASA_PASSWORD "$tsubasa_password"
        printf 'GOMEMLIMIT=%s\n' "$gomem"
        printf 'GOGC=%s\n' "$gogc"
        printf 'TSUBASA_FLAGS=%s\n' "$flags"
        kv_encode_line TSUBASA_NAME "$tsubasa_name"
        kv_encode_line TSUBASA_PORT "$tsubasa_port"
        kv_encode_line TSUBASA_HOP "$hop_meta"
        kv_encode_line TSUBASA_TRANSPORT "$tsubasa_transport"
        kv_encode_line TSUBASA_LOOK "$tsubasa_look"
        kv_encode_line TSUBASA_LOOK_SITE "$tsubasa_look_site"
        kv_encode_line TSUBASA_OBFS_PREFIX "$tsubasa_obfs_prefix"
        kv_encode_line TSUBASA_TUN_ADDR "$tsubasa_tun_addr"
        kv_encode_line TSUBASA_WAN_IF "$tsubasa_wan_if"
        kv_encode_line TSUBASA_MAX_RATE "$tsubasa_max_rate"
        kv_encode_line TSUBASA_CONN_WINDOW "$tsubasa_conn_window"
    } > "$work/tun.env"

    local caps="CAP_NET_ADMIN CAP_NET_RAW"
    if (( tsubasa_port < 1024 )) || [[ -n $tsubasa_client_range && $tsubasa_redirect == "-" && ${listen%-*} -lt 1024 ]]; then
        caps+=" CAP_NET_BIND_SERVICE"
    fi
    {
        printf '[Unit]\nDescription=tsubasa TUN VPN (%s)\n' "${tsubasa_name//%/%%}"
        cat <<'EOF'
Documentation=https://github.com/AFK-in-RL/tsubasa
After=network-online.target
Wants=network-online.target

[Service]
Type=exec
EnvironmentFile=/etc/tsubasa/tun.env
RuntimeDirectory=tsubasa
RuntimeDirectoryMode=0750
ExecStart=/usr/local/bin/tsubasa-tun $TSUBASA_FLAGS
ExecReload=/bin/kill -HUP $MAINPID
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=20s
LimitNOFILE=1048576
EOF
        printf 'AmbientCapabilities=%s\nCapabilityBoundingSet=%s\n' "$caps" "$caps"
        cat <<'EOF'
DeviceAllow=/dev/net/tun rw
NoNewPrivileges=yes
ProtectHome=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
    } > "$work/$TSUBASA_SERVICE"

    mkdir -p "$TSUBASA_CONF"
    if [[ -f $TSUBASA_ENV_FILE ]]; then
        local backup
        backup=$(mktemp "$TSUBASA_ENV_FILE.bak-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
        install -o root -g root -m 600 "$TSUBASA_ENV_FILE" "$backup"
        info "已备份旧 Tsubasa 配置：$backup"
    fi
    if [[ -f $TSUBASA_UNIT ]] || systemctl is-active --quiet "$TSUBASA_SERVICE"; then
        systemctl stop "$TSUBASA_SERVICE" || die "无法停止旧服务 $TSUBASA_SERVICE"
    fi
    if [[ -n $old_tsubasa_input && ( $old_tsubasa_input != "$input" || $old_tsubasa_redirect != "$tsubasa_redirect" || $old_tsubasa_port != "$tsubasa_port" || ${old_tsubasa_tcp:-} != "${tcp_spec#-}" || ${old_tsubasa_wan_if:-} != "${tsubasa_wan_if:-}" ) ]]; then
        tsubasa_firewall delete "$old_tsubasa_input" "$old_tsubasa_redirect" "$old_tsubasa_port" "$old_tsubasa_tcp" "$old_tsubasa_wan_if" 0
    fi

    install -o root -g root -m 755 "$work/tsubasa-tun" "$TSUBASA_BIN"
    if [[ -d $work/tsubasa-docs ]] && ls -A "$work/tsubasa-docs" >/dev/null 2>&1; then
        mkdir -p "$TSUBASA_DOC_DIR"
        local df
        for df in "$work"/tsubasa-docs/*; do
            [[ -f $df ]] && install -o root -g root -m 644 "$df" "$TSUBASA_DOC_DIR/$(basename "$df")"
        done
    fi
    install -o root -g root -m 600 "$work/tun.env" "$TSUBASA_ENV_FILE"
    install -o root -g root -m 644 "$work/$TSUBASA_SERVICE" "$TSUBASA_UNIT"

    local use_nft_hop=0
    if [[ $tsubasa_redirect != "-" ]]; then
        if configure_tsubasa_porthop_nft "$tsubasa_wan_if" "$tsubasa_client_range" "$tsubasa_port"; then
            use_nft_hop=1
            # 清理可能残留的旧版 iptables REDIRECT 规则，避免与 nftables 重复
            change_ipt_rule delete nat PREROUTING -p udp --dport "$tsubasa_redirect" -m comment --comment "$TSUBASA_TAG" \
                -j REDIRECT --to-ports "$tsubasa_port" 2>/dev/null || true
            change_ip6t_rule_best_effort delete nat PREROUTING -p udp --dport "$tsubasa_redirect" -m comment --comment "$TSUBASA_TAG" \
                -j REDIRECT --to-ports "$tsubasa_port" 2>/dev/null || true
        else
            warn "未能启用 nftables 端口跳跃，自动回退到 iptables/ip6tables NAT REDIRECT。"
        fi
    else
        remove_tsubasa_porthop_nft
    fi

    printf '%s %s %s %s %s\n' "$input" "$tsubasa_redirect" "$tsubasa_port" "$tcp_spec" "${tsubasa_wan_if:--}" > "$work/tsubasa.firewall"
    install -o root -g root -m 600 "$work/tsubasa.firewall" "$TSUBASA_FW_FILE"
    tsubasa_firewall add "$input" "$tsubasa_redirect" "$tsubasa_port" "$tcp_spec" "$tsubasa_wan_if" "$use_nft_hop"
    persist_firewall

    systemctl daemon-reload || die "systemd daemon-reload 失败"
    systemctl enable --now "$TSUBASA_SERVICE" || {
        journalctl -u "$TSUBASA_SERVICE" -n 50 --no-pager >&2 || true
        die "$TSUBASA_SERVICE 启动失败，请检查上方日志"
    }
    verify_tsubasa_deployment "$listen" "$use_nft_hop"
    info "Tsubasa 部署完成：$TSUBASA_SERVICE（active），实际监听 ${tsubasa_transport^^} $listen"
    if [[ $tsubasa_redirect != "-" ]]; then
        info "Tsubasa 对外跳跃段：UDP $tsubasa_client_range -> $tsubasa_port（$( (( use_nft_hop )) && printf 'nftables 持久化' || printf 'iptables REDIRECT' )）"
    fi
}

uninstall_tsubasa() {
    load_tsubasa_firewall
    if [[ -f $TSUBASA_UNIT ]]; then
        systemctl disable --now "$TSUBASA_SERVICE" || die "无法停用 $TSUBASA_SERVICE"
    elif systemctl is-active --quiet "$TSUBASA_SERVICE"; then
        systemctl stop "$TSUBASA_SERVICE" || die "无法停止 $TSUBASA_SERVICE"
    fi
    remove_tsubasa_porthop_nft
    if [[ -f $TSUBASA_ZRAM_UNIT ]] || systemctl list-unit-files "$TSUBASA_ZRAM_SERVICE" >/dev/null 2>&1; then
        systemctl disable --now "$TSUBASA_ZRAM_SERVICE" 2>/dev/null || true
    fi
    if swapon --show --noheadings 2>/dev/null | grep -q '/dev/zram0' && [[ -f $TSUBASA_ZRAM_SCRIPT ]]; then
        swapoff /dev/zram0 2>/dev/null || true
    fi
    rm -f -- "$TSUBASA_ZRAM_UNIT" "$TSUBASA_ZRAM_SCRIPT"
    if [[ -f $TSUBASA_SWAP_MARKER ]]; then
        swapoff /swapfile 2>/dev/null || true
        rm -f -- /swapfile "$TSUBASA_SWAP_MARKER"
        if [[ -w /etc/fstab ]]; then
            sed -i '\|^/swapfile[[:space:]]|d' /etc/fstab 2>/dev/null || true
        fi
    fi
    if [[ -n $old_tsubasa_input ]]; then
        tsubasa_firewall delete "$old_tsubasa_input" "$old_tsubasa_redirect" "$old_tsubasa_port" "$old_tsubasa_tcp" "$old_tsubasa_wan_if" 0
        persist_firewall
    fi
    rm -rf -- "$TSUBASA_DOC_DIR"
    rm -f -- "$TSUBASA_UNIT" "$TSUBASA_ENV_FILE" "$TSUBASA_BIN" "$TSUBASA_FW_FILE" \
        "$TSUBASA_LINK_FILE" "$TSUBASA_YAMABIKO_LINK_FILE" "$TSUBASA_YAML_FILE" "$TSUBASA_CONTROL_SOCK"
    systemctl daemon-reload
    systemctl reset-failed "$TSUBASA_SERVICE" "$TSUBASA_HOP_SERVICE" "$TSUBASA_ZRAM_SERVICE" 2>/dev/null || true
    info "Tsubasa 已卸载（已保留 $TSUBASA_CONF 下的历史 .bak-* 备份和日志）。"
}

# ===== CNS 部署与卸载 =====
deploy_cns() {
    validate_cns_options
    load_cns_firewall

    for cmd in iptables mktemp install journalctl od; do need "$cmd"; done

    if (( !cns_ports_given )) && [[ -f $CNS_META_FILE ]]; then
        cns_ports=$(kv_read_value "$CNS_META_FILE" CNS_PORTS || printf '')
    fi
    if (( !cns_password_given )); then
        if [[ -f $CNS_META_FILE ]]; then
            cns_password=$(kv_read_value "$CNS_META_FILE" CNS_PASSWORD || printf '')
        else
            cns_password=$(generate_random_password)
        fi
    fi

    ensure_work_dir
    fetch_cns_binary "$work/cns-server"

    if [[ -z $cns_ports ]]; then
        cns_ports=$(pick_random_port_proto tcp)
    else
        cns_ports=$(normalize_port_list "$cns_ports") || die "CNS 端口列表无效：$cns_ports"
    fi

    local all_tcp_ports="$cns_ports"
    if [[ -n $cns_tls_ports ]]; then
        all_tcp_ports=$(normalize_port_list "$cns_ports,$cns_tls_ports")
    fi

    render_cns_config_json "$cns_ports" "$cns_key" "$cns_flag" "$cns_password" \
        "$cns_tcp_timeout" "$cns_udp_timeout" "$cns_httpdns" "$cns_dns_tcp2udp" \
        "$cns_tfo" "$cns_tls_ports" "$cns_tls_hosts" "$cns_tls_cert" "$cns_tls_key" \
        > "$work/cns-config.json"
    write_cns_meta_file "$work/cns-meta.env"

    {
        printf '[Unit]\nDescription=CuteBi Network Server (%s)\n' "${cns_name//%/%%}"
        cat <<'EOF'
Documentation=https://github.com/mmmdbybyd/CNS
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=CHILD_PORC=true
ExecStart=/usr/local/bin/cns-server -json /etc/cns/config.json
Restart=on-failure
RestartSec=5s
KillSignal=SIGTERM
TimeoutStopSec=15s
LimitNOFILE=1048576
NoNewPrivileges=yes
ProtectHome=yes
ProtectControlGroups=yes
RestrictNamespaces=yes
LockPersonality=yes

[Install]
WantedBy=multi-user.target
EOF
    } > "$work/$CNS_SERVICE"

    mkdir -p "$CNS_CONF"
    if [[ -f $CNS_JSON_FILE ]]; then
        local backup
        backup=$(mktemp "$CNS_JSON_FILE.bak-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
        install -o root -g root -m 600 "$CNS_JSON_FILE" "$backup"
        info "已备份旧 CNS 配置：$backup"
    fi
    if [[ -f $CNS_UNIT ]] || systemctl is-active --quiet "$CNS_SERVICE"; then
        systemctl stop "$CNS_SERVICE" || die "无法停止旧服务 $CNS_SERVICE"
    fi
    if [[ -n $old_cns_ports && $old_cns_ports != "$all_tcp_ports" ]]; then
        cns_firewall delete "$old_cns_ports"
    fi

    install -o root -g root -m 755 "$work/cns-server" "$CNS_BIN"
    install -o root -g root -m 600 "$work/cns-config.json" "$CNS_JSON_FILE"
    install -o root -g root -m 600 "$work/cns-meta.env" "$CNS_META_FILE"
    install -o root -g root -m 644 "$work/$CNS_SERVICE" "$CNS_UNIT"
    printf '%s\n' "$all_tcp_ports" > "$work/cns.firewall"
    install -o root -g root -m 600 "$work/cns.firewall" "$CNS_FW_FILE"
    cns_firewall add "$all_tcp_ports"
    persist_firewall

    systemctl daemon-reload || die "systemd daemon-reload 失败"
    if ! { systemctl enable --now "$CNS_SERVICE" && sleep 2 && systemctl is-active --quiet "$CNS_SERVICE"; }; then
        journalctl -u "$CNS_SERVICE" -n 50 --no-pager >&2 || true
        die "$CNS_SERVICE 启动失败，请检查上方日志"
    fi
    info "CNS 部署完成：$CNS_SERVICE（active），TCP 监听端口：$all_tcp_ports"
}

uninstall_cns() {
    load_cns_firewall
    if [[ -f $CNS_UNIT ]]; then
        systemctl disable --now "$CNS_SERVICE" || die "无法停用 $CNS_SERVICE"
    elif systemctl is-active --quiet "$CNS_SERVICE"; then
        systemctl stop "$CNS_SERVICE" || die "无法停止 $CNS_SERVICE"
    fi
    if [[ -n $old_cns_ports ]]; then
        cns_firewall delete "$old_cns_ports"
        persist_firewall
    fi
    rm -f -- "$CNS_UNIT" "$CNS_JSON_FILE" "$CNS_META_FILE" "$CNS_BIN" "$CNS_FW_FILE" \
        "$CNS_LINK_FILE" "$CNS_DUAL_LINK_FILE" "$CNS_YAML_FILE"
    systemctl daemon-reload
    systemctl reset-failed "$CNS_SERVICE" 2>/dev/null || true
    info "CNS 已卸载（已保留 $CNS_CONF 下的历史 .bak-* 备份和日志）。"
}

install_manager_cmd() {
    local tmp
    tmp=$(mktemp "$MANAGER_BIN.tmp.XXXXXX") || { warn "无法创建管理命令临时文件"; return 0; }
    if { if [[ -n $SCRIPT_FILE && -r $SCRIPT_FILE ]]; then
             cp -- "$SCRIPT_FILE" "$tmp"
         elif [[ -n ${INSTALLER_URL:-} ]]; then
             curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 "$INSTALLER_URL" -o "$tmp"
         else
             false
         fi; } && [[ -s $tmp ]] && bash -n "$tmp" &&
       chown root:root "$tmp" && chmod 755 "$tmp" && mv -fT -- "$tmp" "$MANAGER_BIN"; then
        info "管理菜单：sudo tsubasa-cns-manage"
        info "查看链接：sudo tsubasa-cns-manage --show"
        info "运行巡检：sudo tsubasa-cns-manage --status"
        info "导出 YAML：sudo tsubasa-cns-manage --export-yaml"
    else
        rm -f -- "$tmp"
        warn "管理命令未安装（若通过管道执行，可设置 INSTALLER_URL 或将脚本保存到本机后执行以注册 tsubasa-cns-manage）"
    fi
}

cleanup_bundle_if_empty() {
    if ! is_tsubasa_installed && ! is_cns_installed; then
        rm -f -- "$BUNDLE_LINKS_FILE" "$BUNDLE_YAML_FILE" "$BUNDLE_LINKS_V4_FILE" "$BUNDLE_YAML_V4_FILE" "$BUNDLE_HOST_FILE" "$MANAGER_BIN"
    fi
}

run_deploy_target() {
    local locked=${1:-0}
    if (( !locked )); then
        lock_deployment
    fi
    if (( tune_sysctl_mode )); then
        apply_sysctl_tune 1
    fi
    save_server_host_if_given
    case "$target_only" in
        all)
            deploy_tsubasa
            deploy_cns
            ;;
        tsubasa)
            deploy_tsubasa
            ;;
        cns)
            deploy_cns
            ;;
    esac
    install_manager_cmd
    refresh_and_print_exports 0
}

run_uninstall_target() {
    local scope=$1 locked=${2:-0}
    if (( !locked )); then
        lock_deployment
    fi
    case "$scope" in
        all)
            uninstall_tsubasa
            uninstall_cns
            ;;
        tsubasa)
            uninstall_tsubasa
            ;;
        cns)
            uninstall_cns
            ;;
    esac
    cleanup_bundle_if_empty
}

# ===== 交互式中文菜单 =====
menu_read() {
    printf '%s' "$1" >&8
    if [[ ${2-} == secret ]]; then
        IFS= read -r -s -u 8 answer || { printf '\n' >&8; die "输入中断，未做改动"; }
        printf '\n' >&8
    else
        IFS= read -r -u 8 answer || die "输入中断，未做改动"
    fi
}

prompt_tsubasa_config() {
    local answer mode port_text pw_text obfs_text lo hi
    printf '\n--- 配置 Tsubasa 服务端 ---\n' >&8
    printf '%s\n' '请选择 Tsubasa 端口模式：' \
        '  1) 随机固定单端口（默认，已有配置则复用）' \
        '  2) 指定固定 UDP 端口' \
        '  3) 端口跳跃范围（A-B）' >&8
    while :; do
        menu_read '选择 [1/2/3，回车=1]：'
        case ${answer:-1} in
            1)
                tsubasa_port=""
                tsubasa_port_given=0
                tsubasa_range_arg=""
                tsubasa_range_given=0
                mode="随机固定单端口"
                port_text="复用已有或自动随机"
                break ;;
            2)
                while :; do
                    menu_read '入口 UDP 端口（1–65535）：'
                    if valid_port "$answer"; then
                        tsubasa_port=$((10#$answer))
                        tsubasa_port_given=1
                        tsubasa_range_arg="none"
                        tsubasa_range_given=1
                        mode="指定固定端口"
                        port_text="$tsubasa_port"
                        break
                    fi
                    printf '请输入 1–65535 的整数。\n' >&8
                done
                break ;;
            3)
                while :; do
                    menu_read '端口段（A-B，例如 30000-30063）：'
                    if [[ $answer =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]]; then
                        lo=$((10#${BASH_REMATCH[1]}))
                        hi=$((10#${BASH_REMATCH[2]}))
                        if (( lo >= 1 && lo < hi && hi <= 65535 )); then break; fi
                    fi
                    printf '请输入 A-B，需满足 1 <= A < B <= 65535。\n' >&8
                done
                tsubasa_range_arg="$lo-$hi"
                tsubasa_range_given=1
                while :; do
                    menu_read "入口 UDP 端口（回车=$lo）："
                    answer=${answer:-$lo}
                    if ! valid_port "$answer"; then
                        printf '请输入 1–65535 的整数。\n' >&8
                        continue
                    fi
                    tsubasa_port=$((10#$answer))
                    if (( hi - lo + 1 <= 64 && (tsubasa_port < lo || tsubasa_port > hi) )); then
                        printf '最多 64 口逐口监听，入口必须在 %s 内。\n' "$tsubasa_range_arg" >&8
                        continue
                    fi
                    tsubasa_port_given=1
                    break
                done
                mode="端口跳跃"
                port_text="$tsubasa_range_arg（入口 $tsubasa_port）"
                break ;;
            *) printf '请选择 1、2 或 3。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read 'Tsubasa 节点名称（回车=tsubasa）：'
        tsubasa_name=${answer:-tsubasa}
        tsubasa_name_given=1
        [[ ! $tsubasa_name =~ [[:cntrl:]] ]] && break
        printf '节点名称不能含控制字符。\n' >&8
    done

    while :; do
        menu_read 'Tsubasa 密码（不回显；回车=复用已有或随机生成）：' secret
        if [[ -z $answer ]]; then
            tsubasa_password=""
            tsubasa_password_given=0
            pw_text="复用已有或随机生成"
            break
        elif [[ ! $answer =~ [[:cntrl:]] ]]; then
            tsubasa_password=$answer
            tsubasa_password_given=1
            pw_text="自定义"
            break
        fi
        printf '密码不能含控制字符。\n' >&8
    done

    while :; do
        menu_read '开启 Tsubasa Obfs？[Y/n]：'
        case $answer in
            ''|[yY]) tsubasa_obfs=1; tsubasa_obfs_given=1; obfs_text="开"; break ;;
            [nN]) tsubasa_obfs=0; tsubasa_obfs_given=1; obfs_text="关"; break ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read '底层传输模式 [1=udp(默认) / 2=auto(UDP+FakeTCP共存) / 3=faketcp，回车=1]：'
        case ${answer:-1} in
            1) tsubasa_transport="udp"; tsubasa_transport_given=1; break ;;
            2) tsubasa_transport="auto"; tsubasa_transport_given=1; break ;;
            3) tsubasa_transport="faketcp"; tsubasa_transport_given=1; break ;;
            *) printf '请选择 1、2 或 3。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read '拟态模式 [1=auto(v312.25自动识别，默认) / 2=quic(浏览器QUIC拟态)，回车=1]：'
        case ${answer:-1} in
            1) tsubasa_look="auto"; tsubasa_look_given=1; break ;;
            2) tsubasa_look="quic"; tsubasa_look_given=1; break ;;
            *) printf '请选择 1 或 2。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read '主动探测回落站点 host:port（可选，如 www.cloudflare.com:443；回车留空）：'
        if [[ -z $answer ]]; then
            tsubasa_look_site=""
            tsubasa_look_site_given=1
            break
        elif valid_host_port "$answer"; then
            tsubasa_look_site=$answer
            tsubasa_look_site_given=1
            break
        fi
        printf '请输入有效的 host:port 格式（例如 www.cloudflare.com:443）。\n' >&8
    done

    printf '  [Tsubasa 摘要] 模式：%s | 端口：%s | 传输：%s | 拟态：%s%s | 名称：%s | Obfs：%s | 密码：%s\n' \
        "$mode" "$port_text" "$tsubasa_transport" "$tsubasa_look" "${tsubasa_look_site:+ ($tsubasa_look_site)}" \
        "$tsubasa_name" "$obfs_text" "$pw_text" >&8
}

prompt_cns_config() {
    local answer port_text pw_text tls_text="关"
    printf '\n--- 配置 CNS 服务端（mmmdbybyd/CNS）---\n' >&8
    while :; do
        menu_read 'CNS TCP 监听端口（支持逗号多口，如 23333 或 23333,23334；回车=复用或随机）：'
        if [[ -z $answer ]]; then
            cns_ports=""
            cns_ports_given=0
            port_text="复用已有或自动随机"
            break
        elif port_text=$(normalize_port_list "$answer"); then
            cns_ports=$port_text
            cns_ports_given=1
            break
        fi
        printf '请输入 1–65535 的端口或逗号分隔列表。\n' >&8
    done

    while :; do
        menu_read 'CNS 节点名称（回车=cns）：'
        cns_name=${answer:-cns}
        [[ ! $cns_name =~ [[:cntrl:]] ]] && break
        printf '节点名称不能含控制字符。\n' >&8
    done

    while :; do
        menu_read 'Proxy_key 请求头键名（回车=Meng，适配 mihomo/NekoBox）：'
        cns_key=${answer:-Meng}
        [[ -n $cns_key && ! $cns_key =~ [[:cntrl:]] && $cns_key != *:* ]] && break
        printf 'Proxy_key 不能为空且不能含冒号或控制字符。\n' >&8
    done

    while :; do
        menu_read 'Udp_flag 标识（回车=httpUDP）：'
        cns_flag=${answer:-httpUDP}
        [[ -n $cns_flag && ! $cns_flag =~ [[:cntrl:]] ]] && break
        printf 'Udp_flag 不能为空或含控制字符。\n' >&8
    done

    while :; do
        menu_read 'CNS 密码（不回显；回车=复用/随机；输入 NONE 表示不加密）：' secret
        if [[ -z $answer ]]; then
            cns_password=""
            cns_password_given=0
            cns_no_password=0
            pw_text="复用已有或随机生成"
            break
        elif [[ $answer == "NONE" ]]; then
            cns_password=""
            cns_password_given=1
            cns_no_password=1
            pw_text="不加密（空）"
            break
        elif [[ ! $answer =~ [[:cntrl:]] ]]; then
            cns_password=$answer
            cns_password_given=1
            cns_no_password=0
            pw_text="自定义"
            break
        fi
        printf '密码不能含控制字符。\n' >&8
    done

    while :; do
        menu_read '伪装 Host 域名（可选，如 m.baidu.com；回车留空）：'
        cns_host=$answer
        [[ ! $cns_host =~ [[:space:][:cntrl:]] ]] && break
        printf '伪装 Host 不能含空白或控制字符。\n' >&8
    done

    while :; do
        menu_read '开启 HTTP DNS 与 TCP-DNS-over-UDP？[Y/n]：'
        case $answer in
            ''|[yY]) cns_httpdns=1; cns_dns_tcp2udp=1; break ;;
            [nN]) cns_httpdns=0; cns_dns_tcp2udp=0; break ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read '开启 CNS TCP FastOpen（Enable_TFO）？[Y/n]：'
        case $answer in
            ''|[yY]) cns_tfo=1; break ;;
            [nN]) cns_tfo=0; break ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done

    while :; do
        menu_read '启用 CNS TLS 监听？[y/N]（注：普通 mihomo/NekoBox 直连请选 N）：'
        case $answer in
            ''|[nN])
                cns_tls_ports=""
                cns_tls_hosts=""
                cns_tls_cert=""
                cns_tls_key=""
                tls_text="关"
                break ;;
            [yY])
                while :; do
                    menu_read 'TLS 监听端口（支持逗号多口，例如 24443）：'
                    if cns_tls_ports=$(normalize_port_list "$answer"); then
                        break
                    fi
                    printf '请输入有效的端口或逗号分隔列表。\n' >&8
                done
                menu_read 'TLS 自签证书域名 AutoCertHosts（逗号分隔，回车=m.baidu.com；若用本地证书请留空后填写路径）：'
                cns_tls_hosts=$answer
                if [[ -z $cns_tls_hosts ]]; then
                    menu_read '本地证书 CertFile 路径（回车则仍使用默认自签 m.baidu.com）：'
                    cns_tls_cert=$answer
                    if [[ -n $cns_tls_cert ]]; then
                        menu_read '本地私钥 KeyFile 路径：'
                        cns_tls_key=$answer
                        tls_text="开（端口 $cns_tls_ports，自定义证书）"
                    else
                        cns_tls_hosts="m.baidu.com"
                        tls_text="开（端口 $cns_tls_ports，AutoCert: $cns_tls_hosts）"
                    fi
                else
                    cns_tls_cert=""
                    cns_tls_key=""
                    tls_text="开（端口 $cns_tls_ports，AutoCert: $cns_tls_hosts）"
                fi
                break ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done

    printf '  [CNS 摘要] 端口：%s | 名称：%s | Key：%s | Flag：%s | 伪装 Host：%s | TFO：%s | TLS：%s | 密码：%s\n' \
        "$port_text" "$cns_name" "$cns_key" "$cns_flag" "${cns_host:-无}" "$( (( cns_tfo )) && printf '开' || printf '关' )" "$tls_text" "$pw_text" >&8
}

deployment_wizard() {
    local answer
    printf '\n=== Tsubasa + CNS 服务端部署向导（预编译直装版）===\n' >&8
    printf '%s\n' '请选择部署内容：' \
        '  1) 同时部署 Tsubasa + CNS（推荐）' \
        '  2) 仅部署 Tsubasa' \
        '  3) 仅部署 CNS' >&8
    while :; do
        menu_read '选择 [1/2/3，回车=1]：'
        case ${answer:-1} in
            1) target_only="all"; break ;;
            2) target_only="tsubasa"; break ;;
            3) target_only="cns"; break ;;
            *) printf '请选择 1、2 或 3。\n' >&8 ;;
        esac
    done

    menu_read '对外访问域名或公网 IP（回车=优先自动探测公网 IPv6，再回退 IPv4）：'
    if [[ -n $answer ]]; then
        valid_server_host "$answer" || die "无效的服务器地址：$answer"
        server_host=$answer
        server_host_given=1
    fi

    while :; do
        menu_read '应用高延迟 TCP/BBR 缓冲区与 TFO 内核调优（--tune-sysctl）？[Y/n]：'
        case $answer in
            ''|[yY]) tune_sysctl_mode=1; break ;;
            [nN]) tune_sysctl_mode=0; break ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done

    if [[ $target_only == all || $target_only == tsubasa ]]; then
        prompt_tsubasa_config
    fi
    if [[ $target_only == all || $target_only == cns ]]; then
        prompt_cns_config
    fi

    while :; do
        menu_read $'\n确认开始部署？[Y/n]：'
        case $answer in
            ''|[yY]) return 0 ;;
            [nN]) printf '已取消，未做改动。\n' >&8; exit 0 ;;
            *) printf '请输入 y 或 n。\n' >&8 ;;
        esac
    done
}

rotate_tsubasa_password() {
    local answer backup
    lock_deployment
    read_tsubasa_config
    menu_read '新 Tsubasa 密码（不回显；回车随机生成）：' secret
    [[ ! $answer =~ [[:cntrl:]] ]] || die "密码不能含控制字符"
    tsubasa_password=$answer
    if [[ -z $tsubasa_password ]]; then
        tsubasa_password=$(generate_random_password)
    fi
    menu_read '确认更换 Tsubasa 密码并重启？[y/N]：'
    [[ $answer == [yY] ]] || return 0

    ensure_work_dir
    backup=$(mktemp "$TSUBASA_ENV_FILE.bak-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
    install -o root -g root -m 600 "$TSUBASA_ENV_FILE" "$backup"
    install -o root -g root -m 600 "$backup" "$work/old.env"
    {
        kv_encode_line TSUBASA_PASSWORD "$tsubasa_password"
        sed '/^[[:blank:]]*TSUBASA_PASSWORD[[:blank:]]*=/d' "$backup"
    } > "$work/new.env"
    install -o root -g root -m 600 "$work/new.env" "$TSUBASA_ENV_FILE"
    if ! { systemctl restart "$TSUBASA_SERVICE" && sleep 2 && systemctl is-active --quiet "$TSUBASA_SERVICE"; }; then
        install -o root -g root -m 600 "$work/old.env" "$TSUBASA_ENV_FILE" || die "回滚失败；备份：$backup"
        systemctl restart "$TSUBASA_SERVICE" || true
        die "换密码重启失败，已自动恢复旧配置"
    fi
    info "Tsubasa 密码已更新（旧配置备份：$backup）"
    refresh_and_print_exports 0
}

rotate_cns_password() {
    local answer backup_json backup_meta
    lock_deployment
    read_cns_config
    menu_read '新 CNS 密码（不回显；回车随机生成；输入 NONE 关闭加密）：' secret
    [[ ! $answer =~ [[:cntrl:]] ]] || die "密码不能含控制字符"
    if [[ -z $answer ]]; then
        cns_password=$(generate_random_password)
    elif [[ $answer == "NONE" ]]; then
        cns_password=""
    else
        cns_password=$answer
    fi
    menu_read '确认更换 CNS 密码并重启？[y/N]：'
    [[ $answer == [yY] ]] || return 0

    ensure_work_dir
    backup_json=$(mktemp "$CNS_JSON_FILE.bak-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
    backup_meta=$(mktemp "$CNS_META_FILE.bak-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
    install -o root -g root -m 600 "$CNS_JSON_FILE" "$backup_json"
    install -o root -g root -m 600 "$CNS_META_FILE" "$backup_meta"

    render_cns_config_json "$cns_ports" "$cns_key" "$cns_flag" "$cns_password" \
        "$cns_tcp_timeout" "$cns_udp_timeout" "$cns_httpdns" "$cns_dns_tcp2udp" \
        "$cns_tfo" "$cns_tls_ports" "$cns_tls_hosts" "$cns_tls_cert" "$cns_tls_key" \
        > "$work/cns-config.json"
    write_cns_meta_file "$work/cns-meta.env"
    install -o root -g root -m 600 "$work/cns-config.json" "$CNS_JSON_FILE"
    install -o root -g root -m 600 "$work/cns-meta.env" "$CNS_META_FILE"

    if ! { systemctl restart "$CNS_SERVICE" && sleep 2 && systemctl is-active --quiet "$CNS_SERVICE"; }; then
        install -o root -g root -m 600 "$backup_json" "$CNS_JSON_FILE" || true
        install -o root -g root -m 600 "$backup_meta" "$CNS_META_FILE" || true
        systemctl restart "$CNS_SERVICE" || true
        die "换密码重启失败，已自动恢复旧配置"
    fi
    info "CNS 密码已更新（旧配置备份：$backup_json）"
    refresh_and_print_exports 0
}

tsubasa_submenu() {
    local answer
    printf '\n--- Tsubasa 子菜单 ---\n' >&8
    printf '%s\n' '  1) 部署 / 修改配置（含端口、跳跃段、传输与拟态）' '  2) 仅更换密码' \
        '  3) 重启 Tsubasa' '  4) 查看运行状态巡检（tsub0/控制面/跳跃计数）' '  5) 查看最近 100 行日志' '  6) 单独卸载 Tsubasa' '  0) 返回' >&8
    menu_read '选择 [0–6]：'
    case $answer in
        1) target_only="tsubasa"; prompt_tsubasa_config; run_deploy_target 0 ;;
        2) rotate_tsubasa_password ;;
        3)
            lock_deployment
            systemctl restart "$TSUBASA_SERVICE"
            systemctl --no-pager status "$TSUBASA_SERVICE" ;;
        4) show_status ;;
        5) journalctl -u "$TSUBASA_SERVICE" -n 100 --no-pager ;;
        6)
            menu_read '确认卸载 Tsubasa？输入 UNINSTALL 执行：'
            [[ $answer == "UNINSTALL" ]] || return 0
            run_uninstall_target tsubasa 0 ;;
        0|'') return 0 ;;
        *) warn "无效选项" ;;
    esac
}

cns_submenu() {
    local answer
    printf '\n--- CNS 子菜单 ---\n' >&8
    printf '%s\n' '  1) 部署 / 修改配置（含端口、伪装 Host、TFO 与 TLS）' '  2) 仅更换密码' \
        '  3) 重启 CNS' '  4) 查看最近 100 行日志' '  5) 单独卸载 CNS' '  0) 返回' >&8
    menu_read '选择 [0–5]：'
    case $answer in
        1) target_only="cns"; prompt_cns_config; run_deploy_target 0 ;;
        2) rotate_cns_password ;;
        3)
            lock_deployment
            systemctl restart "$CNS_SERVICE"
            systemctl --no-pager status "$CNS_SERVICE" ;;
        4) journalctl -u "$CNS_SERVICE" -n 100 --no-pager ;;
        5)
            menu_read '确认卸载 CNS？输入 UNINSTALL 执行：'
            [[ $answer == "UNINSTALL" ]] || return 0
            run_uninstall_target cns 0 ;;
        0|'') return 0 ;;
        *) warn "无效选项" ;;
    esac
}

sysctl_submenu() {
    local answer
    printf '\n--- 内核 TCP/BBR 缓冲区与 TFO 调优 ---\n' >&8
    printf '%s\n' '  1) 应用调优（写入 99-tsubasa-cns-tune.conf 并立即生效）' \
        '  2) 回滚调优（删除 99-tsubasa-cns-tune.conf 并重载）' '  0) 返回' >&8
    menu_read '选择 [0–2]：'
    case $answer in
        1) apply_sysctl_tune 0 ;;
        2) revert_sysctl_tune 0 ;;
        0|'') return 0 ;;
        *) warn "无效选项" ;;
    esac
}

management_menu() {
    local answer rc t_stat c_stat s_stat
    (( EUID == 0 )) || die "管理服务需要 root"
    while :; do
        t_stat="未安装"
        c_stat="未安装"
        s_stat="未启用"
        if is_tsubasa_installed; then
            t_stat=$(systemctl is-active "$TSUBASA_SERVICE" 2>/dev/null || printf 'inactive')
        fi
        if is_cns_installed; then
            c_stat=$(systemctl is-active "$CNS_SERVICE" 2>/dev/null || printf 'inactive')
        fi
        if [[ -f $SYSCTL_TUNE_FILE ]]; then
            s_stat="已启用"
        fi
        printf '\n=== Tsubasa + CNS 统一管理菜单 ===\n' >&8
        printf '状态：Tsubasa [%s] | CNS [%s] | 内核调优 [%s]\n' "$t_stat" "$c_stat" "$s_stat" >&8
        printf '%s\n' \
            '  1) 查看配置、导入链接与 mihomo YAML' \
            '  2) Tsubasa 管理（安装/改端口/换密码/日志/卸载）' \
            '  3) CNS 管理（安装/改端口与TLS/换密码/日志/卸载）' \
            '  4) 重新部署双协议（Tsubasa + CNS）' \
            '  5) 内核 TCP/BBR 缓冲区与 TFO 调优' \
            '  6) 重启全部已安装服务' \
            '  7) 卸载全部服务' \
            '  0) 退出' >&8
        menu_read '选择 [0–7，回车=1]：'
        answer=${answer:-1}
        case $answer in
            0) return 0 ;;
            [1-7]) ;;
            *) warn "请选择 0–7"; continue ;;
        esac
        set +e
        (
            set -e
            trap cleanup EXIT
            case $answer in
                1) lock_files; refresh_and_print_exports 0 ;;
                2) tsubasa_submenu ;;
                3) cns_submenu ;;
                4) target_only="all"; prompt_tsubasa_config; prompt_cns_config; run_deploy_target 0 ;;
                5) sysctl_submenu ;;
                6)
                    lock_deployment
                    if is_tsubasa_installed; then systemctl restart "$TSUBASA_SERVICE"; fi
                    if is_cns_installed; then systemctl restart "$CNS_SERVICE"; fi
                    info "已重启全部已安装服务。" ;;
                7)
                    menu_read '确认卸载全部服务？输入 UNINSTALL 执行：'
                    [[ $answer == "UNINSTALL" ]] || exit 0
                    run_uninstall_target all 0
                    exit 80 ;;
            esac
        )
        rc=$?
        set -e
        if [[ $answer == 7 && $rc == 80 ]]; then return 0; fi
        if (( rc )); then warn "操作未成功（退出码 $rc）"; fi
    done
}

# ===== 主入口 =====
main() {
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    parse_args "$@"

    if (( uninstall_mode )); then
        run_uninstall_target "$target_only" 0
        exit 0
    fi
    if (( revert_sysctl_mode )); then
        revert_sysctl_tune 0
        exit 0
    fi
    if (( tune_sysctl_mode && !install_option && !non_interactive && !server_host_given )); then
        apply_sysctl_tune 0
        exit 0
    fi
    if (( show_mode )); then
        (( EUID == 0 )) || die "查看配置需要 root"
        lock_files
        refresh_and_print_exports 0
        exit 0
    fi
    if (( status_mode )); then
        (( EUID == 0 )) || die "查看运行状态需要 root"
        show_status
        exit 0
    fi
    if (( export_yaml_mode )); then
        (( EUID == 0 )) || die "导出配置需要 root"
        lock_files
        refresh_and_print_exports 1
        exit 0
    fi

    if (( !install_option && !non_interactive )); then
        if { exec 8<>/dev/tty; } 2>/dev/null; then
            if [[ -t 8 ]]; then
                if is_tsubasa_installed || is_cns_installed; then
                    management_menu
                    exit 0
                fi
                deployment_wizard
            else
                warn "无可用控制终端，按非交互默认配置部署"
            fi
            exec 8>&-
        else
            warn "无可用控制终端，按非交互默认配置部署"
        fi
    fi

    run_deploy_target 0
}

if [[ ${TSUBASA_CNS_LIB_ONLY:-0} != 1 ]]; then
    main "$@"
fi
