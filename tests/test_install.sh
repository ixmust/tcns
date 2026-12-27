#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
INSTALL_SCRIPT="$ROOT_DIR/deploy/install.sh"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$1" >&2
}

assert_eq() {
    local actual=$1 expected=$2 label=$3
    if [[ $actual == "$expected" ]]; then
        pass "$label"
    else
        fail "$label (got: '$actual', want: '$expected')"
        return 1
    fi
}

assert_contains() {
    local haystack=$1 needle=$2 label=$3
    if [[ $haystack == *"$needle"* ]]; then
        pass "$label"
    else
        fail "$label (missing '$needle')"
        return 1
    fi
}

run_subtest() {
    local label=$1
    shift
    if ( set -euo pipefail; "$@" ); then
        pass "$label"
    else
        fail "$label"
    fi
}

assert_fails() {
    local label=$1
    shift
    if ( "$@" ) >/dev/null 2>&1; then
        fail "$label (expected failure, got exit 0)"
    else
        pass "$label"
    fi
}

# 1. 静态语法与 LF 换行符校验
if bash -n "$INSTALL_SCRIPT"; then
    pass "bash -n deploy/install.sh"
else
    fail "bash -n deploy/install.sh"
fi

if bash -n "$ROOT_DIR/tests/test_install.sh"; then
    pass "bash -n tests/test_install.sh"
else
    fail "bash -n tests/test_install.sh"
fi

crlf_found=0
for f in "$INSTALL_SCRIPT" "$ROOT_DIR"/systemd/*.service "$ROOT_DIR"/configs/*; do
    if LC_ALL=C grep -q $'\r' "$f"; then
        fail "LF line endings check failed: $f"
        crlf_found=1
    fi
done
if (( !crlf_found )); then
    pass "all scripts, units and example configs use LF line endings"
fi

# 以库模式加载 deploy/install.sh
TSUBASA_CNS_LIB_ONLY=1 source "$INSTALL_SCRIPT"

# --help 输出校验
help_out=$(bash "$INSTALL_SCRIPT" --help)
assert_contains "$help_out" "--only TARGET" "--help documents --only"
assert_contains "$help_out" "--cns-tls-port" "--help documents --cns-tls-port"
assert_contains "$help_out" "--export-yaml" "--help documents --export-yaml"
assert_contains "$help_out" "--tune-sysctl" "--help documents --tune-sysctl"
assert_contains "$help_out" "--revert-sysctl" "--help documents --revert-sysctl"
assert_contains "$help_out" "--gh-proxy" "--help documents --gh-proxy"
assert_contains "$help_out" "--tsubasa-bin" "--help documents --tsubasa-bin"
assert_contains "$help_out" "--cns-bin" "--help documents --cns-bin"
assert_contains "$help_out" "--ip-prefer" "--help documents --ip-prefer"
assert_contains "$help_out" "fallback_ipv4" "--help describes automatic CNS dual-stack links"
assert_contains "$help_out" "--status" "--help documents --status"
assert_contains "$help_out" "--tsubasa-transport" "--help documents --tsubasa-transport"
assert_contains "$help_out" "--tsubasa-look-site" "--help documents --tsubasa-look-site"
assert_contains "$help_out" "--tsubasa-tun-addr" "--help documents --tsubasa-tun-addr"
assert_contains "$help_out" "--allow-protocol-upgrade" "--help documents --allow-protocol-upgrade"

# 2. 参数推断与互斥边界测试
run_subtest "infer --only tsubasa when only tsubasa flags given" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --tsubasa-port 30000
    [[ $target_only == "tsubasa" ]]
' _ "$INSTALL_SCRIPT"

run_subtest "infer --only cns when only cns flags given" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --cns-port 23333
    [[ $target_only == "cns" ]]
' _ "$INSTALL_SCRIPT"

run_subtest "infer --only all when both flags given" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --tsubasa-port 30000 --cns-port 23333
    [[ $target_only == "all" ]]
' _ "$INSTALL_SCRIPT"

run_subtest "uninstall target cns parsed accurately" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --uninstall cns
    [[ $uninstall_mode == "1" && $target_only == "cns" ]]
' _ "$INSTALL_SCRIPT"

assert_fails "reject --show + --uninstall" parse_args --show --uninstall
assert_fails "reject --uninstall + --cns-port" parse_args --uninstall --cns-port 23333
assert_fails "reject --only tsubasa + --uninstall cns" parse_args --only tsubasa --uninstall cns
assert_fails "reject --tune-sysctl + --revert-sysctl" parse_args --tune-sysctl --revert-sysctl
assert_fails "reject --tune-sysctl + --uninstall" parse_args --tune-sysctl --uninstall
assert_fails "reject --revert-sysctl + --cns-port" parse_args --revert-sysctl --cns-port 23333
assert_fails "reject invalid --gh-proxy" parse_args --gh-proxy "ftp://bad"
assert_fails "reject invalid --ip-prefer" parse_args --ip-prefer v5
assert_fails "reject --tsubasa-bin + --tsubasa-url" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-bin /bin/sh --tsubasa-url https://example.com/a; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject --cns-bin + --cns-url" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --cns-bin /bin/sh --cns-url https://example.com/a; validate_cns_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid port 0" valid_port 0
assert_fails "reject invalid port 65536" valid_port 65536
assert_fails "reject invalid range order" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-range 30010-30000; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject small range entry port outside range" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-range 30000-30010 --tsubasa-port 31000; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject duplicate CNS plain and TLS port" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --cns-port 23333,8443 --cns-tls-port 8443; validate_cns_options' _ "$INSTALL_SCRIPT"
assert_fails "reject --cns-tls-hosts without --cns-tls-port" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --cns-tls-hosts m.baidu.com; validate_cns_options' _ "$INSTALL_SCRIPT"
assert_fails "reject --cns-tls-cert without --cns-tls-key" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; TSUBASA_CNS_SKIP_CERT_EXISTS=1; parse_args --cns-tls-port 24443 --cns-tls-cert /tmp/a.crt; validate_cns_options' _ "$INSTALL_SCRIPT"

# 大段跳跃允许入口在段外
run_subtest "large range uses iptables REDIRECT and allows outside entry port" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --tsubasa-range 30000-30200 --tsubasa-port 25000
    validate_tsubasa_options
    [[ $tsubasa_redirect == "30000:30200" && $tsubasa_client_range == "30000-30200" ]]
' _ "$INSTALL_SCRIPT"

# 3. URL 编码与 KV 读写往返（含特殊字符与空值）
assert_eq "$(url_encode 'a:b@c/d?e#f%g h')" 'a%3Ab%40c%2Fd%3Fe%23f%25g%20h' "url_encode ASCII special chars"
assert_eq "$(url_encode '香港 CNS')" '%E9%A6%99%E6%B8%AF%20CNS' "url_encode UTF-8 Chinese bytes"

tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

tricky_pw='p@ss:"w\o$r`d 123'
{
    kv_encode_line SECRET "$tricky_pw"
    kv_encode_line EMPTY ""
} > "$tmp_dir/test.env"
assert_eq "$(kv_read_value "$tmp_dir/test.env" SECRET)" "$tricky_pw" "kv round-trip with quotes, backslash, dollar, backtick"
assert_eq "$(kv_read_value "$tmp_dir/test.env" EMPTY)" "" "kv round-trip with empty string"

# 4. CNS config.json 渲染（明文多端口、TLS AutoCert、TLS 自定义证书）
plain_json=$(render_cns_config_json "23333,23334" "Meng" "httpUDP" 'pw"1\2' 300 30 1 1 0 "" "" "" "")
tls_auto_json=$(render_cns_config_json "23333" "Host" "httpUDP" "secret" 600 45 1 0 1 "24443" "m.baidu.com,example.com" "" "")
tls_cert_json=$(render_cns_config_json "23333" "Meng" "httpUDP" "" 300 30 0 1 0 "24443" "" "/etc/ssl/cert.pem" "/etc/ssl/key.pem")

assert_contains "$plain_json" '"Listen_addr": [":23333", ":23334"]' "CNS JSON multi-port Listen_addr"
assert_contains "$plain_json" '"Proxy_key": "Meng"' "CNS JSON Proxy_key Meng"
assert_contains "$plain_json" '"Encrypt_password": "pw\"1\\2"' "CNS JSON escaped password"
assert_contains "$tls_auto_json" '"AutoCertHosts": ["m.baidu.com", "example.com"]' "CNS JSON TLS AutoCertHosts"
assert_contains "$tls_cert_json" '"CertFile": "/etc/ssl/cert.pem"' "CNS JSON TLS custom CertFile"

# 使用 python3 或 node 做严格 JSON 解析校验（含 configs/*.json.example）
if command -v python3 >/dev/null 2>&1; then
    python3 - "$plain_json" "$tls_auto_json" "$tls_cert_json" \
        "$ROOT_DIR/configs/cns.json.example" "$ROOT_DIR/configs/cns-tls.json.example" <<'PYEOF'
import json, sys

plain = json.loads(sys.argv[1])
assert plain["Listen_addr"] == [":23333", ":23334"]
assert plain["Proxy_key"] == "Meng"
assert plain["Udp_flag"] == "httpUDP"
assert plain["Encrypt_password"] == 'pw"1\\2'
assert plain["Enable_httpDNS"] is True
assert plain["Enable_dns_tcpOverUdp"] is True
assert plain["Enable_TFO"] is False
assert plain["Tls"]["Listen_addr"] == []

tls_auto = json.loads(sys.argv[2])
assert tls_auto["Tls"]["Listen_addr"] == [":24443"]
assert tls_auto["Tls"]["AutoCertHosts"] == ["m.baidu.com", "example.com"]
assert tls_auto["Enable_TFO"] is True
assert tls_auto["Enable_dns_tcpOverUdp"] is False

tls_cert = json.loads(sys.argv[3])
assert tls_cert["Encrypt_password"] == ""
assert tls_cert["Tls"]["CertFile"] == "/etc/ssl/cert.pem"
assert tls_cert["Tls"]["KeyFile"] == "/etc/ssl/key.pem"
assert tls_cert["Tls"]["AutoCertHosts"] == []

with open(sys.argv[4], "r", encoding="utf-8") as fh:
    ex_plain = json.load(fh)
assert ex_plain["Proxy_key"] == "Meng" and ex_plain["Tls"]["Listen_addr"] == []

with open(sys.argv[5], "r", encoding="utf-8") as fh:
    ex_tls = json.load(fh)
assert ex_tls["Tls"]["Listen_addr"] == [":24443"] and ex_tls["Tls"]["AutoCertHosts"] == ["m.baidu.com"]
PYEOF
    pass "python3 strict JSON schema validation for generated and example CNS configs"
elif command -v node >/dev/null 2>&1; then
    node -e '
const plain = JSON.parse(process.argv[1]);
const tlsAuto = JSON.parse(process.argv[2]);
const tlsCert = JSON.parse(process.argv[3]);
if (plain.Listen_addr.length !== 2 || plain.Tls.Listen_addr.length !== 0) process.exit(1);
if (tlsAuto.Tls.AutoCertHosts[1] !== "example.com") process.exit(1);
if (tlsCert.Tls.CertFile !== "/etc/ssl/cert.pem") process.exit(1);
' "$plain_json" "$tls_auto_json" "$tls_cert_json"
    pass "node strict JSON schema validation for all 3 CNS config modes"
fi

# 5. tsubasa://import/v1 与 cns:// 链接编码及解码验证
t_link=$(build_tsubasa_link "203.0.113.10" "30000" "香港 Tsubasa" "pass123" 1 "30000-30063" 30)
assert_contains "$t_link" "tsubasa://import/v1/" "tsubasa import/v1 prefix"

# 解码校验 JSON 内容
b64=${t_link#tsubasa://import/v1/}
b64=${b64//-/+}
b64=${b64//_/\/}
while (( ${#b64} % 4 != 0 )); do b64+="="; done
t_decoded=$(printf '%s' "$b64" | base64 -d)
assert_eq "$t_decoded" '{"v":1,"name":"香港 Tsubasa","servers":["203.0.113.10:30000"],"password":"pass123","fec":true,"obfs":true,"paths":4,"portRange":"30000-30063","portHopSeconds":30}' \
    "tsubasa://import/v1 decoded JSON exact match"

# IPv6 地址方括号包裹校验
t_v6_link=$(build_tsubasa_link "2001:db8::1" "15300" "v6" "pw" 0 "" 0)
b64_v6=${t_v6_link#tsubasa://import/v1/}
b64_v6=${b64_v6//-/+}
b64_v6=${b64_v6//_/\/}
while (( ${#b64_v6} % 4 != 0 )); do b64_v6+="="; done
t_v6_decoded=$(printf '%s' "$b64_v6" | base64 -d)
assert_contains "$t_v6_decoded" '"servers":["[2001:db8::1]:15300"]' "tsubasa IPv6 bracket formatting"

c_link=$(build_cns_link "203.0.113.10" "23333" "香港 CNS" "pa:ss@1" "Meng" "httpUDP" 1 "m.baidu.com")
assert_eq "$c_link" 'cns://pa%3Ass%401@203.0.113.10:23333?key=Meng&flag=httpUDP&udp=1&host=m.baidu.com#%E9%A6%99%E6%B8%AF%20CNS' \
    "cns:// link encoding with colon/at password, camouflage host and Chinese fragment"

c_nopw=$(build_cns_link "2001:db8::2" "8080" "plain" "" "Host" "httpUDP" 0 "")
assert_eq "$c_nopw" 'cns://[2001:db8::2]:8080?key=Host&flag=httpUDP&udp=0#plain' \
    "cns:// link without password and IPv6 host"

c_dual=$(build_cns_link "2001:db8::2" 23333 "香港 CNS" 'pa:ss@1' "X-Key" "httpUDP" 1 "m.baidu.com" "203.0.113.10")
assert_eq "$c_dual" 'cns://pa%3Ass%401@[2001:db8::2]:23333?key=X-Key&flag=httpUDP&udp=1&host=m.baidu.com&fallback_ipv4=203.0.113.10#%E9%A6%99%E6%B8%AF%20CNS' \
    "CNS dual-stack link preserves credential, host and UTF-8 fragment encoding"
assert_eq "$(build_cns_link '[2001:db8::2]' 8080 plain '' Host httpUDP 0 '' 192.0.2.10)" \
    'cns://[2001:db8::2]:8080?key=Host&flag=httpUDP&udp=0&fallback_ipv4=192.0.2.10#plain' \
    "CNS dual-stack link with bracketed host, UDP off and no password"
assert_fails "domain cannot carry fallback_ipv4" build_cns_link example.org 443 n '' Meng httpUDP 1 '' 192.0.2.10
assert_fails "IPv4 primary cannot carry fallback_ipv4" build_cns_link 192.0.2.1 443 n '' Meng httpUDP 1 '' 192.0.2.10
for bad_fallback in '192.0.2.1:80' 0.0.0.0 192.0.2.001 192.0.2.256 ::1; do
    assert_fails "reject invalid fallback $bad_fallback" build_cns_link 2001:db8::1 443 n '' Meng httpUDP 1 '' "$bad_fallback"
done

# 6. mihomo YAML 输出校验
t_yaml=$(render_tsubasa_yaml_entry "203.0.113.10" "30000" "tsubasa-1" "pw1" 1 "30000-30063" 30)
assert_contains "$t_yaml" '    type: tsubasa' "tsubasa YAML type"
assert_contains "$t_yaml" '    port-range: "30000-30063"' "tsubasa YAML port-range"
assert_contains "$t_yaml" '    port-hop: 30' "tsubasa YAML port-hop"

c_yaml=$(render_cns_yaml_entry "203.0.113.10" "23333" "cns-1" "pw2" "Meng" "httpUDP" 1 "m.baidu.com" 1)
assert_contains "$c_yaml" '    type: cns' "cns YAML type"
assert_contains "$c_yaml" '    key: "Meng"' "cns YAML key"
assert_contains "$c_yaml" '    tfo: true' "cns YAML tfo enabled"
assert_contains "$c_yaml" '    headers:' "cns YAML headers block"
assert_contains "$c_yaml" '      Host: "m.baidu.com"' "cns YAML camouflage Host"

# 6.5 预编译 Release URL、GitHub 加速前缀、ELF 魔数与 sysctl 调优模板校验
assert_eq "$(tsubasa_release_archive_url 'AFK-in-RL/tsubasa' 'v312.25' 'amd64' '')" \
    'https://github.com/AFK-in-RL/tsubasa/releases/download/v312.25/tsubasa-312.25-linux-amd64.tar.gz' \
    "tsubasa direct release archive URL"
assert_eq "$(tsubasa_release_archive_url 'AFK-in-RL/tsubasa' 'v312.25' 'arm64' 'https://gh-proxy.com/')" \
    'https://gh-proxy.com/https://github.com/AFK-in-RL/tsubasa/releases/download/v312.25/tsubasa-312.25-linux-arm64.tar.gz' \
    "tsubasa proxied release archive URL trims trailing slash"
assert_eq "$(tsubasa_release_sums_url 'AFK-in-RL/tsubasa' 'v312.25' '')" \
    'https://github.com/AFK-in-RL/tsubasa/releases/download/v312.25/SHA256SUMS-312.25' \
    "tsubasa SHA256SUMS URL"
assert_eq "$(cns_release_binary_url 'mmmdbybyd/CNS' 'v0.4.3' 'amd64' '')" \
    'https://github.com/mmmdbybyd/CNS/releases/download/v0.4.3/linux_amd64' \
    "CNS direct release binary URL"
assert_eq "$(cns_release_binary_url 'mmmdbybyd/CNS' 'v0.4.3' 'arm64' 'https://ghfast.top')" \
    'https://ghfast.top/https://github.com/mmmdbybyd/CNS/releases/download/v0.4.3/linux_arm64' \
    "CNS proxied release binary URL"

printf '\x7fELF\x02\x01\x01\x00' > "$tmp_dir/good.elf"
printf '<html>not elf</html>' > "$tmp_dir/bad.html"
if verify_elf_binary "$tmp_dir/good.elf"; then
    pass "verify_elf_binary accepts ELF header"
else
    fail "verify_elf_binary accepts ELF header"
fi
assert_fails "verify_elf_binary rejects HTML error page" verify_elf_binary "$tmp_dir/bad.html"

sysctl_out=$(render_sysctl_tune_conf "cake" "bbr")
assert_contains "$sysctl_out" "net.core.default_qdisc = cake" "sysctl render qdisc"
assert_contains "$sysctl_out" "net.ipv4.tcp_congestion_control = bbr" "sysctl render bbr"
assert_contains "$sysctl_out" "net.core.rmem_max = 33554432" "sysctl render 32MiB rmem_max"
assert_contains "$sysctl_out" "net.ipv4.tcp_fastopen = 3" "sysctl render tcp_fastopen=3"
assert_contains "$sysctl_out" "net.ipv4.tcp_slow_start_after_idle = 0" "sysctl render slow_start_after_idle=0"
assert_contains "$sysctl_out" "net.ipv4.tcp_mtu_probing = 1" "sysctl render mtu_probing=1"

run_subtest "parse --tune-sysctl + --only all + --gh-proxy off" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --only all --tune-sysctl --cns-tfo --gh-proxy off
    [[ $tune_sysctl_mode == "1" && $cns_tfo == "1" && $gh_proxy == "off" && $target_only == "all" ]]
' _ "$INSTALL_SCRIPT"

run_subtest "parse standalone --tune-sysctl without install_option" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --tune-sysctl
    [[ $tune_sysctl_mode == "1" && $install_option == "0" ]]
' _ "$INSTALL_SCRIPT"

# 6.6 IPv6 校验与首要/备用地址选择测试
if is_public_ipv6 "2001:db8::1"; then
    pass "is_public_ipv6 accepts global unicast IPv6"
else
    fail "is_public_ipv6 accepts global unicast IPv6"
fi
assert_fails "is_public_ipv6 rejects loopback ::1" is_public_ipv6 "::1"
assert_fails "is_public_ipv6 rejects link-local fe80::1" is_public_ipv6 "fe80::1"
assert_fails "is_public_ipv6 rejects ULA fd09::1" is_public_ipv6 "fd09::1"
assert_fails "is_public_ipv6 rejects invalid triple colon" is_public_ipv6 "2001:::1"
assert_fails "is_public_ipv6 rejects double ::" is_public_ipv6 "2001::db8::1"
assert_fails "reject incomplete IPv6" valid_ipv6 "2001:db8:1"
assert_fails "reject oversized IPv6 group" valid_ipv6 "2001:12345::1"
assert_fails "reject redundant IPv6 compression" valid_ipv6 "2001:db8:1:2:3:4:5::6"
run_subtest "accept eight IPv6 groups" valid_ipv6 "2001:db8:1:2:3:4:5:6"

assert_eq "$(select_primary_and_backup_hosts v6 '2001:db8::1' '203.0.113.10')" \
    '2001:db8::1|IPv6|203.0.113.10|IPv4' "IPv6 preferred as primary with IPv4 backup"
assert_eq "$(select_primary_and_backup_hosts v6 '' '203.0.113.10')" \
    '203.0.113.10|IPv4||' "fallback to IPv4 when no public IPv6 exists"
assert_eq "$(select_primary_and_backup_hosts v4 '2001:db8::1' '203.0.113.10')" \
    '203.0.113.10|IPv4|2001:db8::1|IPv6' "--ip-prefer v4 puts IPv4 primary and IPv6 backup"

# 6.7 模拟安装后的配置刷新，全程使用临时文件和模拟的公网探测结果。
test_cns_exports() (
    # 子 shell 内的各项断言合并计作一项集成测试。
    pass() { :; }
    local dir="$tmp_dir/exports" detected_v6="2001:db8::5" detected_v4="192.0.2.5"
    local output dual first second yaml
    mkdir -p "$dir"
    TSUBASA_ENV_FILE="$dir/tun.env"
    TSUBASA_LINK_FILE="$dir/tu-link.txt"
    TSUBASA_YAML_FILE="$dir/tu.yaml"
    CNS_META_FILE="$dir/meta.env"
    CNS_JSON_FILE="$dir/config.json"
    CNS_LINK_FILE="$dir/client-link.txt"
    CNS_DUAL_LINK_FILE="$dir/client-link-dual.txt"
    CNS_YAML_FILE="$dir/mihomo-proxy.yaml"
    BUNDLE_HOST_FILE="$dir/host.env"
    BUNDLE_LINKS_FILE="$dir/all-links.txt"
    BUNDLE_LINKS_V4_FILE="$dir/all-links-ipv4.txt"
    BUNDLE_YAML_FILE="$dir/mihomo-proxies.yaml"
    BUNDLE_YAML_V4_FILE="$dir/mihomo-proxies-ipv4.yaml"
    SYSCTL_TUNE_FILE="$dir/sysctl.conf"
    chown() { :; }
    systemctl() { printf 'active'; }
    curl() {
        case $1 in
            -6) printf '%s' "$detected_v6" ;;
            -4) printf '%s' "$detected_v4" ;;
            *) return 1 ;;
        esac
    }
    cns_ports=23333,24444
    cns_name=edge
    cns_password='a@b'
    cns_host=example.org
    write_cns_meta_file "$CNS_META_FILE"
    printf '{}\n' > "$CNS_JSON_FILE"

    output=$(refresh_and_print_exports 0)
    first='cns://a%40b@[2001:db8::5]:23333?key=Meng&flag=httpUDP&udp=1&host=example.org&fallback_ipv4=192.0.2.5#edge-23333-dual'
    second=${first//23333/24444}
    dual="$first"$'\n'"$second"
    assert_eq "$(<"$CNS_DUAL_LINK_FILE")" "$dual" "dual-stack file has one link per port"
    assert_contains "$output" "$dual" "show prints both dual-stack links"
    assert_contains "$output" "$(<"$CNS_LINK_FILE")" "show keeps IPv6 links"
    assert_contains "$output" "$(<"$BUNDLE_LINKS_V4_FILE")" "show keeps IPv4 links"
    assert_eq "$(<"$CNS_LINK_FILE")" "$(<"$BUNDLE_LINKS_FILE")" "CNS-only primary file unchanged"
    assert_contains "$(<"$CNS_LINK_FILE")" '[2001:db8::5]:23333?' "primary remains IPv6"
    assert_contains "$(<"$BUNDLE_LINKS_V4_FILE")" '@192.0.2.5:24444?' "backup remains IPv4"
    ! grep -q 'fallback_ipv4' "$CNS_LINK_FILE" "$BUNDLE_LINKS_FILE" "$BUNDLE_LINKS_V4_FILE" || return 1
    if [[ $(uname -s) == Linux ]]; then
        assert_eq "$(stat -c %a "$CNS_DUAL_LINK_FILE")" 600 "dual-stack file permissions"
    fi
    ip_prefer=v4
    output=$(refresh_and_print_exports 0)
    assert_contains "$output" "$dual" "ip-prefer v4 retains IPv6-first dual-stack links"
    assert_contains "$(<"$CNS_LINK_FILE")" '@192.0.2.5:23333?' "ip-prefer v4 changes single-stack primary"
    yaml=$(refresh_and_print_exports 1)
    assert_eq "$yaml" "$(<"$BUNDLE_YAML_FILE")" "export-yaml stdout contains only YAML"
    [[ $yaml != *fallback_ipv4* && $yaml != *cns://* ]]

    detected_v6=""
    output=$(refresh_and_print_exports 0)
    [[ $output != *fallback_ipv4* && ! -e $CNS_DUAL_LINK_FILE ]]
    assert_contains "$output" '@192.0.2.5:23333?' "IPv4-only refresh removes stale dual file"
    detected_v6="2001:db8::5"
    detected_v4=""
    output=$(refresh_and_print_exports 0)
    [[ $output != *fallback_ipv4* && ! -e $CNS_DUAL_LINK_FILE ]]
    assert_contains "$output" '[2001:db8::5]:24444?' "IPv6-only refresh keeps IPv6 links"
    detected_v4="192.0.2.5"
    server_host_given=1
    server_host="custom.example"
    output=$(refresh_and_print_exports 0)
    [[ $output != *fallback_ipv4* && ! -e $CNS_DUAL_LINK_FILE ]]
    assert_contains "$output" '@custom.example:23333?' "explicit host overrides auto-detection"
    server_host_given=0
    kv_encode_line SERVER_HOST "saved.example" > "$BUNDLE_HOST_FILE"
    output=$(refresh_and_print_exports 0)
    [[ $output != *fallback_ipv4* && ! -e $CNS_DUAL_LINK_FILE ]]
    assert_contains "$output" '@saved.example:23333?' "saved host overrides auto-detection"

    rm -f -- "$BUNDLE_HOST_FILE"
    read_tsubasa_config() {
        tsubasa_client_port=15300
        tsubasa_client_range=""
        tsubasa_password=test
        tsubasa_obfs=1
    }
    : > "$TSUBASA_ENV_FILE"
    cns_ports=23333
    write_cns_meta_file "$CNS_META_FILE"
    output=$(refresh_and_print_exports 0)
    assert_eq "$(<"$CNS_DUAL_LINK_FILE")" "${first%#*}#edge-dual" "single CNS port has no redundant port suffix"
    assert_contains "$(<"$BUNDLE_LINKS_FILE")" 'tsubasa://import/v1/' "mixed export retains Tsubasa"
    assert_contains "$(<"$BUNDLE_LINKS_FILE")" "$(<"$CNS_LINK_FILE")" "mixed export retains single-stack CNS"
    detected_v6=""
    detected_v4=""
    output=$(refresh_and_print_exports 0 2>/dev/null)
    [[ $output != *cns://* && ! -e $CNS_DUAL_LINK_FILE ]]

    rm -f -- "$CNS_META_FILE"
    detected_v6="2001:db8::5"
    detected_v4="192.0.2.5"
    output=$(refresh_and_print_exports 0)
    [[ $output != *cns://* && ! -e $CNS_DUAL_LINK_FILE ]]
    assert_contains "$output" 'tsubasa://import/v1/' "Tsubasa-only export still works"
)
test_cns_exports
pass "CNS automatic dual-stack export lifecycle"

# 7. Tsubasa 已有配置端口与 Obfs 复用测试
TSUBASA_ENV_FILE="$tmp_dir/tun.env"
cat > "$TSUBASA_ENV_FILE" <<'EOF'
TSUBASA_PASSWORD="saved-secret"
TSUBASA_FLAGS=-mode server -listen :30000-30007 -tun-addr 10.9.0.1/24 -gateway -fec -obfs=false -streams -v
EOF
old_tsubasa_input="30000:30007"
old_tsubasa_redirect="-"
old_tsubasa_port="30003"
reuse_tsubasa_port_from_env
assert_eq "$tsubasa_port" "30003" "reuse existing entry port inside small hopping range"
assert_eq "$tsubasa_saved_range" "30000-30007" "reuse existing hopping range"
assert_eq "$tsubasa_saved_obfs" "0" "reuse existing -obfs=false state"

# 8. 新增 Tsubasa 高级部署能力单元测试（yamabiko-slugger / v312.25 对齐）
assert_fails "reject --status + --show" parse_args --status --show
assert_fails "reject --status + --tsubasa-port" parse_args --status --tsubasa-port 30000
assert_fails "reject --status + --tune-sysctl" parse_args --status --tune-sysctl
assert_fails "reject invalid --tsubasa-transport" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-transport quic; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-look" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-look tls; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-obfs-prefix" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-obfs-prefix quic; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-look-site without port" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-look-site www.cloudflare.com; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-tun-addr" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-tun-addr 10.9.0.1; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-wan-if" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-wan-if "eth0;rm"; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-max-rate" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-max-rate 0M; validate_tsubasa_options' _ "$INSTALL_SCRIPT"
assert_fails "reject invalid --tsubasa-conn-window" bash -c 'TSUBASA_CNS_LIB_ONLY=1 source "$1"; parse_args --tsubasa-conn-window bad; validate_tsubasa_options' _ "$INSTALL_SCRIPT"

run_subtest "parse and validate advanced tsubasa options" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --tsubasa-hop 30000-35000 --tsubasa-port 28000 --tsubasa-transport auto \
        --tsubasa-look quic --tsubasa-look-site www.cloudflare.com:443 \
        --tsubasa-tun-addr 10.9.0.1/24,fd09::1/64 --tsubasa-wan-if eth0 \
        --tsubasa-max-rate 200M --tsubasa-conn-window 16M --tsubasa-reset-psk --allow-protocol-upgrade
    validate_tsubasa_options
    [[ $target_only == "tsubasa" && $tsubasa_transport == "auto" && $tsubasa_look == "quic" &&
       $tsubasa_look_site == "www.cloudflare.com:443" && $tsubasa_tun_addr == "10.9.0.1/24,fd09::1/64" &&
       $tsubasa_wan_if == "eth0" && $tsubasa_max_rate == "200M" && $tsubasa_conn_window == "16M" &&
       $tsubasa_reset_psk == "1" && $tsubasa_allow_proto_upgrade == "1" && $tsubasa_redirect == "30000:35000" ]]
' _ "$INSTALL_SCRIPT"

run_subtest "parse --no-hop disables port hopping explicitly" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --no-hop
    validate_tsubasa_options
    [[ $tsubasa_range_given == "1" && $tsubasa_range_arg == "none" && -z $tsubasa_client_range ]]
' _ "$INSTALL_SCRIPT"

# Yamabiko tsubasa:// 链接渲染校验
y_udp=$(build_yamabiko_link "203.0.113.10" "30000" "香港 节点" "p@ss:1" 1 "30000-35000" "auto" "" "udp" "none")
assert_eq "$y_udp" 'tsubasa://p%40ss%3A1@203.0.113.10:30000?obfs=tls&hop=30000-35000#%E9%A6%99%E6%B8%AF%20%E8%8A%82%E7%82%B9' \
    "yamabiko link UDP obfs + hop"

y_quic=$(build_yamabiko_link "2001:db8::1" "443" "v6-quic" "secret" 1 "" "quic" "www.cloudflare.com:443" "auto" "none")
assert_eq "$y_quic" 'tsubasa://secret@[2001:db8::1]:443?transport=faketcp-auto&look=quic&sni=www.cloudflare.com&hop=off#v6-quic' \
    "yamabiko link IPv6 + auto transport + quic look-site"

y_ft=$(build_yamabiko_link "203.0.113.10" "15300" "ft" "pw" 1 "" "auto" "" "faketcp" "tls")
assert_eq "$y_ft" 'tsubasa://pw@203.0.113.10:15300?transport=faketcp&obfs=tls#ft' \
    "yamabiko link faketcp omits hop"

# 小内存分档策略校验
assert_eq "$(tsubasa_ram_tuning_profile 512)" "140MiB|50|16M|1" "low-RAM 512MiB profile"
assert_eq "$(tsubasa_ram_tuning_profile 1024)" "400MiB|100||0" "mid-RAM 1024MiB profile"
assert_eq "$(tsubasa_ram_tuning_profile 2048)" "768MiB|100||0" "high-RAM 2048MiB profile"

# nftables 端口跳跃模板渲染校验
nft_inet=$(render_tsubasa_porthop_nft inet eth0 30000-50000 15300)
assert_contains "$nft_inet" "table inet tsubasa_hop" "nft inet table header"
assert_contains "$nft_inet" 'iifname "eth0" udp dport 30000-50000 counter redirect to :15300' "nft inet redirect rule"
nft_dual=$(render_tsubasa_porthop_nft dual ens3 30000-50000 15300)
assert_contains "$nft_dual" "table ip tsubasa_hop" "nft dual ip table"
assert_contains "$nft_dual" "table ip6 tsubasa_hop" "nft dual ip6 table"

# Wire Protocol 跨代升级探测与拦截守卫校验
assert_eq "$(detect_tsubasa_wire_protocol 'tsubasa-tun 312.25 (wire protocol 2)')" "2" "detect wire protocol 2"
assert_eq "$(detect_tsubasa_wire_protocol 'tsubasa-tun 300.1 (wire protocol 1)')" "1" "detect wire protocol 1"
assert_eq "$(detect_tsubasa_wire_protocol 'unknown version')" "" "detect unknown wire protocol"

cat > "$tmp_dir/old_v1.sh" <<'EOF'
#!/usr/bin/env bash
echo "tsubasa-tun 300.0 (wire protocol 1)"
EOF
cat > "$tmp_dir/new_v2.sh" <<'EOF'
#!/usr/bin/env bash
echo "tsubasa-tun 312.25 (wire protocol 2)"
EOF
chmod +x "$tmp_dir/old_v1.sh" "$tmp_dir/new_v2.sh"
assert_fails "block wire protocol v1 -> v2 upgrade without flag" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    check_tsubasa_protocol_upgrade_guard "$2" "$3"
' _ "$INSTALL_SCRIPT" "$tmp_dir/old_v1.sh" "$tmp_dir/new_v2.sh"
run_subtest "allow wire protocol v1 -> v2 upgrade with --allow-protocol-upgrade" bash -c '
    TSUBASA_CNS_LIB_ONLY=1 source "$1"
    parse_args --allow-protocol-upgrade
    check_tsubasa_protocol_upgrade_guard "$2" "$3"
' _ "$INSTALL_SCRIPT" "$tmp_dir/old_v1.sh" "$tmp_dir/new_v2.sh"

# 防火墙状态文件（旧 3 字段与新 5 字段）与 Tsubasa 元数据往返读取校验
TSUBASA_FW_FILE="$tmp_dir/tsubasa-3col.fw"
printf '30000 30000:50000 30000\n' > "$TSUBASA_FW_FILE"
load_tsubasa_firewall
assert_eq "$old_tsubasa_input|$old_tsubasa_redirect|$old_tsubasa_port|$old_tsubasa_tcp|$old_tsubasa_wan_if" \
    "30000|30000:50000|30000||" "load legacy 3-column firewall state file"

TSUBASA_FW_FILE="$tmp_dir/tsubasa-5col.fw"
printf '30000 30000:50000 30000 30000 eth0\n' > "$TSUBASA_FW_FILE"
load_tsubasa_firewall
assert_eq "$old_tsubasa_input|$old_tsubasa_redirect|$old_tsubasa_port|$old_tsubasa_tcp|$old_tsubasa_wan_if" \
    "30000|30000:50000|30000|30000|eth0" "load extended 5-column firewall state file"

TSUBASA_ENV_FILE="$tmp_dir/tun-rich.env"
TSUBASA_UNIT="$tmp_dir/nonexistent.service"
cat > "$TSUBASA_ENV_FILE" <<'EOF'
TSUBASA_PASSWORD="rich-secret"
GOMEMLIMIT=140MiB
GOGC=50
TSUBASA_FLAGS=-mode server -listen :30000 -tun-addr 10.9.0.1/24,fd09::1/64 -gateway -fec -multi -look quic -look-site www.cloudflare.com:443 -transport auto -streams -control unix:/run/tsubasa/control.sock -conn-window 16M -v
TSUBASA_NAME="东京节点"
TSUBASA_PORT="30000"
TSUBASA_HOP="30000-50000"
TSUBASA_TRANSPORT="auto"
TSUBASA_LOOK="quic"
TSUBASA_LOOK_SITE="www.cloudflare.com:443"
TSUBASA_OBFS_PREFIX="none"
TSUBASA_TUN_ADDR="10.9.0.1/24,fd09::1/64"
TSUBASA_WAN_IF="eth0"
TSUBASA_MAX_RATE="200M"
TSUBASA_CONN_WINDOW="16M"
EOF
read_tsubasa_config
assert_eq "$tsubasa_name|$tsubasa_client_port|$tsubasa_client_range|$tsubasa_transport|$tsubasa_look|$tsubasa_look_site|$tsubasa_tun_addr|$tsubasa_wan_if" \
    "东京节点|30000|30000-50000|auto|quic|www.cloudflare.com:443|10.9.0.1/24,fd09::1/64|eth0" \
    "read_tsubasa_config restores rich metadata and dual-stack TUN"

printf '\n测试完成：通过 %d 项，失败 %d 项\n' "$PASS_COUNT" "$FAIL_COUNT"
(( FAIL_COUNT == 0 ))
