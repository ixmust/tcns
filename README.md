# Tsubasa + CNS 服务端统一部署编排项目

本项目是一套纯 Shell 编排的 Linux 服务端部署与管理工具，**直接拉取官方预编译 Release 二进制，不在服务器上安装 `git` / Go 工具链或执行编译**，数秒即可完成单协议或双协议部署：

- **Tsubasa 服务端**：[`AFK-in-RL/tsubasa`](https://github.com/AFK-in-RL/tsubasa/releases) 官方预编译 `tsubasa-tun`（静态无 CGO，支持 `SHA256SUMS` 与 ELF 校验；默认开启 `-multi` 多客户端、`-streams`、`-fec`、`-control` 本地控制面，支持固定单端口 / `nftables` 持久化端口跳跃 / `udp|faketcp|auto` 传输 / `-look quic` 与 `-look-site` 主动探测回落 / 小内存自动保护 / Wire 协议跨代升级拦截）
- **CNS 服务端**：[`ixmust/cns`](https://github.com/ixmust/cns/releases)（基于 `mmmdbybyd/CNS`）预编译 `linux_amd64` / `linux_arm64`（静态裸二进制，自动 ELF 校验；支持多端口 TCP 监听、XOR 加密、`httpUDP`、HTTP DNS、TCP DNS 转 UDP DNS、TCP FastOpen 及可选 TLS / AutoCert）

导出的导入链接与 YAML 配置严格对齐 `mihomo-Alpha`、`NekoBox-Tsubasa` 与 `miaomiaowu`（喵喵屋）客户端协议字段。

## 目录

- [双协议架构与定位](#双协议架构与定位)
- [特性总览](#特性总览)
- [目录结构](#目录结构)
- [环境要求](#环境要求)
- [快速开始](#快速开始)
- [预编译下载与智能 GitHub 加速](#预编译下载与智能-github-加速)
- [客户端接入指南](#客户端接入指南)
- [完整 CLI 参数与环境变量](#完整-cli-参数与环境变量)
- [升级、防火墙持久化与文件布局](#升级防火墙持久化与文件布局)
- [性能调优与实机排障指南](#性能调优与实机排障指南)
- [运行本地测试](#运行本地测试)

## 双协议架构与定位

| 维度 | Tsubasa (`tsubasa-tun.service`) | CNS (`cns-server.service`) |
| --- | --- | --- |
| 传输协议 | **UDP**（可选 `faketcp` 或 `auto` UDP+Fake-TCP 共存；含 FEC、多路径、端口跳跃、QUIC 拟态） | **TCP**（HTTP `CONNECT` 伪装 + XOR 加密 + `httpUDP`） |
| 适用场景 | 高丢包跨境线路、抗限速与低延迟交互 | 免流 / 定向 Host 伪装、仅允许 TCP 代理的环境 |
| 预编译来源 | `AFK-in-RL/tsubasa` Release（`.tar.gz` + `SHA256SUMS`） | `ixmust/cns` Release（`linux_amd64` / `linux_arm64`） |
| 默认端口策略 | 随机空闲高位 UDP（`20000–60000`），支持 `A-B` 跳跃（`>64` 口优先 `nftables` 持久化） | 随机空闲高位 TCP（`20000–60000`），支持逗号多端口 |
| systemd 托管要点 | `CAP_NET_ADMIN` + `CAP_NET_RAW` + `/dev/net/tun` + `RuntimeDirectory=tsubasa` + `GOMEMLIMIT` | 注入 `CHILD_PORC=true` 跳过上游自派生守护循环 |
| 客户端导入格式 | `tsubasa://import/v1/<base64url>` + Yamabiko `tsubasa://...` + mihomo `type: tsubasa` | `cns://...` + mihomo `type: cns` |

## 特性总览

- **按需单装或双装**：支持同机一键部署 Tsubasa + CNS，也支持单独安装、管理、升级或卸载其中任意一个服务；仅传单侧部署参数时自动推断目标范围。
- **中文交互菜单 + 非交互 CLI**：有控制终端时进入中文部署向导或管理菜单（自动注册为 `tsubasa-cns-manage`）；传入部署参数或 `--non-interactive` 时可完全无人值守执行。
- **零编译直装 + 自动 GitHub 加速**：无需在 VPS 上安装 `git` 或 Go，内存占用极低；下载前自动检测 `github.com` 连通性，海外主机直连，受限网络自动切换公共加速镜像并支持失败回退与离线本地二进制安装。
- **一键内核 TCP/BBR 与 TFO 调优**：内置 `--tune-sysctl` 与 `--revert-sysctl`，自动适配 `cake`/`fq` 与 `bbr`，写入独立 drop-in `/etc/sysctl.d/99-tsubasa-cns-tune.conf`，零侵入且随时可回滚。
- **精准双栈防火墙与持久化端口跳跃**：按标签管理 `iptables`、`ip6tables`、`ufw`（含 `ufw route allow in on tsub0 out on <WAN_IF>` 解决 Ubuntu/Debian 转发丢包）与 `firewalld`；Tsubasa 大段端口跳跃（`>64` 口）优先生成独立 `tsubasa-porthop.service`（`nftables` 双栈 `inet` → `ip+ip6` → `ip` 自动回退），重启后自动恢复。
- **小内存 VPS 自保护与上线巡检**：对 `<=600 MiB` 内存主机自动下调 `GOMEMLIMIT=140MiB`、`GOGC=50`、`-conn-window 16M`，并按需启用封顶 `128 MiB` LZ4 `zram` 与带归属标记的 `1 GiB` `/swapfile`（卸载时仅回收本脚本创建项）；内置 `--status` 全面巡检 `tsub0`、控制面 `/v1/users` & `/v1/flows`、跳跃计数与内存状态。
- **CNS 双栈链接**　自动探测到公网 IPv6 和 IPv4 时，每个 CNS 端口额外生成一条带 `fallback_ipv4` 的链接。NekoBox `cns.2` 导入后优先尝试 IPv6，失败时自动尝试同端口 IPv4。原有单栈链接和 mihomo YAML 保持原格式。

## 目录结构

```text
tsubasa-cns-server/
├── deploy/
│   └── install.sh                         # 自包含统一部署与管理脚本（预编译直装版）
├── configs/
│   ├── 99-tsubasa-cns-tune.conf.example   # Linux 内核 TCP/BBR 缓冲区与 TFO 调优模板
│   ├── cns.json.example                   # CNS 标准配置样例（明文，兼容 mihomo / NekoBox）
│   ├── cns-tls.json.example               # CNS TLS + AutoCert 配置样例
│   ├── tsubasa-tun.env.example            # Tsubasa 环境变量样例
│   └── mihomo-proxies.yaml.example        # mihomo 双协议节点片段样例
├── systemd/
│   ├── tsubasa-tun.service                # Tsubasa systemd 单元参考
│   └── cns-server.service                 # CNS systemd 单元参考
├── tests/
│   └── test_install.sh                    # 语法、参数、JSON、URL/ELF、IPv6 与 YAML 回归测试
├── .gitattributes                         # 强制脚本与配置统一使用 LF 换行
└── README.md
```

## 环境要求

- Linux（`amd64` 或 `arm64`），由 `systemd` 管理，以 `root`（或 `sudo`）执行
- 基础命令：`curl`、`iptables`、`tar`、`base64`、`flock`、`od`（**无需 `git` 或 Go 编译器**）
- 部署 Tsubasa 时需宿主启用 `/dev/net/tun` 并具备 `ip` 命令（用于 `-gateway` 网关 NAT）

## 快速开始

### 1. 交互式中文部署 / 管理菜单（推荐）

在仓库根目录执行：

```bash
sudo bash deploy/install.sh
```

若已上传到自己的 GitHub 仓库，也可通过管道一键执行（附加 `INSTALLER_URL` 可自动注册 `tsubasa-cns-manage` 命令）：

```bash
curl -fsSL https://raw.githubusercontent.com/ixmust/tcns/main/deploy/install.sh \
  | sudo INSTALLER_URL="https://raw.githubusercontent.com/ixmust/tcns/main/deploy/install.sh" bash -s --
```

部署完成后随时运行管理命令：

```bash
# 打开中文管理菜单（状态总览、改端口/跳跃段、换密码、内核调优、查日志、卸载）
sudo tsubasa-cns-manage

# 仅刷新并打印全部导入链接与 mihomo YAML（不重新下载、不重启）
sudo tsubasa-cns-manage --show

# 全面巡检运行状态（tsub0、控制面用户/流、nftables 跳跃计数、监听套接字与内存）
sudo tsubasa-cns-manage --status

# 仅向标准输出打印合并后的 mihomo proxies YAML（便于重定向保存）
sudo tsubasa-cns-manage --export-yaml > proxies.yaml
```

### 2. 非交互一键部署示例

**同机双协议部署（推荐：开启 `--tune-sysctl` 内核调优、CNS TFO 与伪装 Host）：**

```bash
sudo bash deploy/install.sh --only all \
  --server-host your.domain.example \
  --tsubasa-range 30000-30063 \
  --cns-port 23333 \
  --cns-host m.baidu.com \
  --cns-tfo \
  --tune-sysctl
```

**仅对已部署主机应用或回滚内核调优（不影响正在运行的服务）：**

```bash
sudo tsubasa-cns-manage --tune-sysctl
sudo tsubasa-cns-manage --revert-sysctl
```

**仅部署 Tsubasa（大段跳跃 30000–50000，优先 `nftables` 持久化 REDIRECT，开启 UDP+Fake-TCP 与 QUIC 主动探测回落）：**

```bash
sudo bash deploy/install.sh --only tsubasa \
  --tsubasa-range 30000-50000 \
  --tsubasa-transport auto \
  --tsubasa-look quic \
  --tsubasa-look-site www.cloudflare.com:443
```

**仅部署 CNS（多端口 + 伪装 Host + 自定义密码与 `Proxy_key`）：**

```bash
sudo bash deploy/install.sh --only cns \
  --cns-port 23333,23334 \
  --cns-key Meng \
  --cns-host m.baidu.com \
  --cns-password 'your-strong-password'
```

**完全离线部署（使用预先下载好的本机二进制，不访问外网）：**

```bash
sudo bash deploy/install.sh --only all \
  --tsubasa-bin /opt/bin/tsubasa-tun \
  --cns-bin /opt/bin/cns-linux-amd64
```

**按需卸载：**

```bash
sudo tsubasa-cns-manage --uninstall cns      # 仅卸载 CNS 并清理对应 TCP 防火墙规则
sudo tsubasa-cns-manage --uninstall tsubasa  # 仅卸载 Tsubasa 并清理对应 UDP 防火墙规则
sudo tsubasa-cns-manage --uninstall all      # 卸载全部服务（保留 .bak-* 历史备份与日志）
```

## 预编译下载与智能 GitHub 加速

脚本默认启用 `--gh-proxy auto`，按以下策略保障海外与国内主机均可快速下载：

1. **自动连通性探测**：以 4 秒超时检测 `https://github.com`：
   - **可直连**（常见于海外 VPS）：直接从 GitHub Releases 下载，零额外中转开销。
   - **直连受限**（常见于国内主机）：依次探活内置公共加速镜像（`https://gh-proxy.com`、`https://ghfast.top`、`https://mirror.ghproxy.com`），自动选用首个可用镜像。
2. **多级容错回退**：
   - 下载某镜像失败时自动切换候选镜像重试；
   - 若在线解析 `releases/latest` 标签失败，自动回退到经验证的稳定 Release 标签（Tsubasa `v312.25` / CNS `v0.4.3`）。
3. **完整性与格式校验**：
   - Tsubasa 官方压缩包自动下载对应 `SHA256SUMS-<ver>` 校验哈希；
   - 所有下载或本地传入的二进制均通过 ELF 魔数（`7f454c46`）检查，防止镜像站返回 HTML 错误页被误安装。
4. **手动控制加速策略**：

```bash
# 指定自建/第三方加速镜像前缀
sudo bash deploy/install.sh --only all --gh-proxy https://gh-proxy.com/

# 海外主机强制直连（跳过自动探测）
sudo bash deploy/install.sh --only all --gh-proxy off
```

## 客户端接入指南

部署完成后，在服务端执行 `sudo tsubasa-cns-manage --show` 获取最新导入链接与 YAML。

### 1. NekoBox-Tsubasa（Android）

- Tsubasa 和单栈 CNS 可从 `/etc/tsubasa-cns/all-links.txt` 复制整行链接导入。使用双栈 CNS 时按下方说明选择 `-dual` 链接。
- 若启用了 Tsubasa 端口跳跃，确认导入后节点中的 `Port Range` 与 `Port Hop Seconds`（默认 `30`）已自动填入，且云安全组已放行整段 UDP 端口。
- 测延迟请使用 **URL 测试（真连接）**，不要对 Tsubasa 使用 TCPing。

#### 在 NekoBox `tsubasa.15-cns.2` 中启用 CNS 自动回退

安装完成后，在「CNS 双栈导入链接」中复制所需端口的整行 `cns://` 链接，粘贴到 NekoBox `cns.2` 并选中新节点即可。**每个端口只需导入一条双栈链接，无需再填备用地址。** 单端口节点名追加 `-dual`，多端口追加 `-端口-dual`。以下示例使用文档地址和示例密码。

```text
cns://example-pass@[2001:db8::10]:23333?key=Meng&flag=httpUDP&udp=1&fallback_ipv4=192.0.2.10#cns-dual
```

**已部署的服务器**可在新版脚本所在项目目录运行以下命令刷新链接。无需重装或重启服务。若服务器上的管理命令仍是旧版，直接运行新版脚本即可。

```bash
sudo bash deploy/install.sh --show
```

已安装新版管理命令时也可执行 `sudo tsubasa-cns-manage --show`。双栈链接单独保存在 `/etc/cns/client-link-dual.txt`（权限 `600`），可用 `sudo cat /etc/cns/client-link-dual.txt` 查看。链接包含密码，请勿公开。

| 导出条件 | 结果 |
| --- | --- |
| 自动探测到 IPv6 和 IPv4 | 额外输出双栈链接，原有 IPv6、IPv4 单栈链接仍可独立导入。 |
| 使用 `--ip-prefer v4` | 单栈链接和 YAML 优先 IPv4，双栈链接仍以 IPv6 为主。 |
| 只探测到一种地址 | 仅输出可用地址族的单栈链接。 |
| 指定 `--server-host` 或已有 `host.env` 中的有效自定义地址 | 沿用指定地址，跳过自动探测和双栈配对。 |

刷新时若不再满足双栈条件，脚本会清理旧的 `client-link-dual.txt`。公网地址探测只确认出口地址，仍需保证 IPv6 和 IPv4 入站均能访问相同的 CNS TCP 端口。启用 UDP 转发时同样使用这个 TCP 端口。

### 2. mihomo-Alpha（Windows / macOS / Linux）

- 执行 `sudo tsubasa-cns-manage --export-yaml` 复制 `proxies:` 节点片段，粘贴到 `mihomo-Alpha` 配置文件中（样例见 [mihomo-proxies.yaml.example](configs/mihomo-proxies.yaml.example)）。
- 使用 CNS 节点时，强烈建议在规则顶部增加屏蔽 QUIC 规则，避免浏览器 UDP/443 走 `httpUDP` 引发 TCP-over-TCP 卡顿：

```yaml
rules:
  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT
```

### 3. miaomiaowu（喵喵屋）与 Yamabiko

- **miaomiaowu / NekoBox**：直接粘贴 `/etc/tsubasa-cns/all-links.txt` 中的 `tsubasa://import/v1/...` 与 `cns://...` 链接。在面板内测速时，请使用基于 `mihomo` 的真连接测速，避免对纯 UDP Tsubasa 节点执行 TCPing。
- **Yamabiko 客户端**：额外在 `/etc/tsubasa/yamabiko-link.txt`（权限 `600`）导出标准 `tsubasa://<PSK>@<HOST>:<PORT>?...#<NAME>` 链接，`--show` 同步展示。

## 完整 CLI 参数与环境变量

### 通用与调优参数

| 参数 | 说明 | 默认值 |
| --- | --- | --- |
| `--only all\|tsubasa\|cns` | 指定部署或卸载范围（仅传单侧参数时自动推断） | `all` |
| `--non-interactive` | 跳过交互菜单，按参数或默认配置直接部署 | 关闭 |
| `--show` | 查看服务状态并刷新导出链接与 mihomo YAML（不重启） | 关闭 |
| `--status` | 巡检 Tsubasa/CNS 状态、`tsub0`、控制面 `/v1/users` & `/v1/flows`、跳跃计数、监听端口与内存/Swap | 关闭 |
| `--export-yaml` | 仅向 stdout 输出合并后的 `proxies:` YAML | 关闭 |
| `--tune-sysctl` | 应用高延迟 TCP/BBR 缓冲区与 TFO 内核调优（可单独运行） | 关闭 |
| `--revert-sysctl` | 移除 `/etc/sysctl.d/99-tsubasa-cns-tune.conf` 并重载 | 关闭 |
| `--uninstall [all\|tsubasa\|cns]` | 卸载指定服务并清理对应标签的防火墙规则 | `all` |
| `--server-host HOST` | 覆盖导出链接与 YAML 中的服务器 IP / 域名（持久化保存） | 优先公网 IPv6，再回退 IPv4 |
| `--ip-prefer v6\|v4` | 选择单栈链接和 YAML 的首选地址族，CNS 双栈链接固定 IPv6 优先 | `v6` |
| `--gh-proxy MODE\|URL` | GitHub 加速：`auto` \| `off` \| 自定义镜像前缀 URL | `auto` |

### Tsubasa 专属参数

| 参数 | 说明 | 默认值 |
| --- | --- | --- |
| `--tsubasa-port, --port PORT` | 入口 UDP 端口（`1–65535`） | 复用已有或随机 `20000–60000` |
| `--tsubasa-range, --range, --tsubasa-hop A-B\|none` | 跳跃端口段（`<=64` 口逐口监听，`>64` 口优先 `nftables` 持久化 REDIRECT；关闭可用 `none` 或 `--no-hop`） | 复用已有或无 |
| `--tsubasa-password PASS` | 预共享密钥（亦可传 `TSUBASA_PSK` 环境变量；强制重置用 `--tsubasa-reset-psk`） | 复用已有或 24 位随机密钥 |
| `--tsubasa-name NAME` | 导出节点显示名 | 复用已有或 `tsubasa` |
| `--tsubasa-no-obfs, --no-obfs` | 关闭 Obfs 混淆 | 开启 |
| `--tsubasa-obfs-prefix none\|tls` | 出站 Obfs 前缀（`v312.25` 服务端自动解码） | `none` |
| `--tsubasa-transport udp\|faketcp\|auto` | 底层传输协议（`auto` 同端口开启 UDP + Fake-TCP，并自动放行对应 TCP 防火墙端口） | `udp` |
| `--tsubasa-look auto\|quic` | 拟态模式（`auto` 自动识别纯流/`-obfs`/`-look quic`；`quic` 启用浏览器 QUIC 拟态） | `auto` |
| `--tsubasa-look-site HOST:PORT` | 主动探测回落站点（如 `www.cloudflare.com:443`） | 空 |
| `--tsubasa-tun-addr CIDR[,CIDR6]` | TUN 虚拟网段（支持 IPv4 或双栈如 `10.9.0.1/24,fd09::1/64`） | `10.9.0.1/24` |
| `--tsubasa-wan-if IFACE` | 公网出口网卡名（用于 `nftables` 端口跳跃与 UFW `tsub0` 转发规则） | 自动探测 |
| `--tsubasa-max-rate RATE` | 服务端流控速率上限（如 `100M`、`1G`） | 空（不限） |
| `--tsubasa-conn-window SIZE` | 单客户端流窗口上限（`<=600 MiB` 主机默认自动设为 `16M`） | 自动 |
| `--allow-protocol-upgrade` | 显式放行 Wire Protocol 跨代升级（如 v1 -> v2） | 关闭（拦截保护） |
| `--tsubasa-version TAG` | Release 版本标签（如 `v312.25`） | `latest` |
| `--tsubasa-repo OWNER/REPO` | 自定义 GitHub Release 仓库 | `AFK-in-RL/tsubasa` |
| `--tsubasa-url URL` | 从自定义 URL 下载二进制或 `.tar.gz` | 空 |
| `--tsubasa-bin PATH` | 使用本机已存在的 `tsubasa-tun` 二进制（离线） | 空 |

### CNS 专属参数

| 参数 | 说明 | 默认值 |
| --- | --- | --- |
| `--cns-port P[,P2...]` | 普通 TCP 监听端口（支持逗号分隔多端口） | 复用已有或随机 `20000–60000` |
| `--cns-password PASS` | XOR 流式加密密码（关闭加密用 `--cns-no-password`） | 复用已有或 24 位随机密钥 |
| `--cns-no-password` | 显式设置 `Encrypt_password: ""`（不加密） | 关闭 |
| `--cns-key KEY` | 目标地址请求头键名（对齐 `mihomo`/`NekoBox`） | `Meng` |
| `--cns-flag FLAG` | `httpUDP` 隧道标识字符串 | `httpUDP` |
| `--cns-host DOMAIN` | 伪装 `Host` 域名（写入 `cns://?host=` 与 `headers.Host`） | 空 |
| `--cns-name NAME` | 导出节点显示名（多端口自动追加 `-PORT` 后缀） | `cns` |
| `--cns-no-udp` | 导出链接与 YAML 时将 `udp` 设为 `false` | 开启（`true`） |
| `--cns-tcp-timeout SEC` / `--cns-udp-timeout SEC` | TCP / UDP 空闲超时秒数 | `300` / `30` |
| `--cns-no-httpdns` | 关闭 `Enable_httpDNS` | 开启 |
| `--cns-no-dns-tcp2udp` | 关闭 `Enable_dns_tcpOverUdp` | 开启 |
| `--cns-tfo` | 开启 `Enable_TFO`（建议配合 `--tune-sysctl`） | 关闭 |
| `--cns-tls-port P[,P2...]` | 开启 CNS TLS 监听端口 | 关闭 |
| `--cns-tls-hosts H[,H2...]` | TLS 自签证书域名（`AutoCertHosts`） | `m.baidu.com` |
| `--cns-tls-cert PATH` / `--cns-tls-key PATH` | 自定义 TLS PEM 证书与私钥路径（须成对提供） | 空 |
| `--cns-version TAG` | Release 版本标签（如 `v0.4.3`） | `latest` |
| `--cns-repo OWNER/REPO` | 自定义 GitHub Release 仓库 | `ixmust/cns` |
| `--cns-url URL` | 从自定义 URL 下载二进制或 `.tar.gz` | 空 |
| `--cns-bin PATH` | 使用本机已存在的 CNS 二进制（离线） | 空 |

### 可选环境变量

- `INSTALLER_URL`：通过 `curl | sudo bash` 管道安装时，用于自动下载自身注册 `/usr/local/bin/tsubasa-cns-manage`。
- `TSUBASA_PSK`：非交互部署 Tsubasa 时通过环境变量传入预共享密钥，避免密码留在进程命令行与 Shell 历史中。

## 升级、防火墙持久化与文件布局

### 1. 原地升级二进制版本

重跑部署命令即可原地替换二进制并**自动复用已有端口与密码**（同时备份旧配置为 `.bak-*`）：

```bash
# 仅升级 Tsubasa 到最新或指定版本（保留原端口与密码）
sudo tsubasa-cns-manage --only tsubasa --non-interactive --tsubasa-version v312.25

# 仅升级 CNS 到指定版本（保留原端口与密码）
sudo tsubasa-cns-manage --only cns --non-interactive --cns-version v0.4.3
```

> 原地升级 Tsubasa 时会自动继承已有的端口、跳跃段、传输模式、拟态与 TUN 网段配置（如需显式关闭端口跳跃请传入 `--no-hop` 或 `--tsubasa-range none`）。若检测到 Wire Protocol 跨代变更（如 v1 → v2），脚本会默认拦截以防旧客户端断连，确认后加 `--allow-protocol-upgrade` 放行。

### 2. 上游 `mmmdbybyd/CNS` 的 TLS 行为注意事项

在上游 `mmmdbybyd/CNS` 源码中（`cns.go` 与 `http_tunnel.go`），只要配置文件中 `Tls.Listen_addr` 非空，全局 `tlsConfig` 即生效，**连普通 `Listen_addr` 端口在回复 `HTTP/1.1 200 Connection established` 之后也会强行升级为 TLS 握手**。

- 使用 `mihomo-Alpha`、`NekoBox-Tsubasa` 或 `miaomiaowu` 标准 `cns://` 直连时，**请保持 CNS TLS 关闭（默认配置）**。
- 仅在使用支持 CNS-TLS 的客户端（如 CLNC-TLS）时，再通过 `--cns-tls-port` 开启 TLS 并配置 `AutoCertHosts` 或证书文件。

### 3. 防火墙持久化与云安全组

- **云安全组**：Tsubasa 放行对应 **UDP** 端口（跳跃模式需放行整段 UDP 与入口）；CNS 放行所有配置的 **TCP** 端口（含 TLS 端口）。
- **主机防火墙持久化**：脚本会自动写入 `iptables`（及已激活的 `ufw`）规则；若系统未安装 `netfilter-persistent`，Debian/Ubuntu 可按需安装 `iptables-persistent` 持久化规则（使用 `firewalld` 的系统请同步在 `firewall-cmd` 放行端口）。

### 4. 服务器文件与权限布局

所有含密钥的文件均以 `root:root`、`600` 权限写入，请勿对外泄露：

- 可执行程序：`/usr/local/bin/tsubasa-tun`、`/usr/local/bin/cns-server`、`/usr/local/bin/tsubasa-cns-manage`、`/usr/local/sbin/tsubasa-zram.sh`（仅小内存主机）
- systemd 单元：`/etc/systemd/system/tsubasa-tun.service`、`tsubasa-porthop.service`（大段跳跃时）、`tsubasa-zram.service`（小内存主机）、`cns-server.service`
- Tsubasa 配置：`/etc/tsubasa/tun.env`、`tun-install.firewall`、`porthop.nft`、`client-link.txt`（NekoBox）、`yamabiko-link.txt`（Yamabiko）、`mihomo-proxy.yaml`、`/run/tsubasa/control.sock`、`/usr/local/share/doc/tsubasa/`
- CNS 配置：`/etc/cns/config.json`、`meta.env`、`cns-install.firewall`、`client-link.txt`（单栈）、`client-link-dual.txt`（双栈可用时）、`mihomo-proxy.yaml`
- 双协议汇总与调优：`/etc/tsubasa-cns/all-links.txt`（首选 IPv6）、`mihomo-proxies.yaml`、`all-links-ipv4.txt`（备用 IPv4）、`mihomo-proxies-ipv4.yaml`、`host.env`、`/etc/sysctl.d/99-tsubasa-cns-tune.conf`

## 性能调优与实机排障指南

在 150–300 ms 跨境高延迟链路上，系统默认的 socket 缓冲区（常见仅 208 KB）与空闲慢启动会明显限制 CNS 单流 TCP 吞吐。下面整理了经 Debian 12 实机验证的完整调优与排障流程。

### 1. 内核 TCP / BBR 缓冲区与 TFO 调优

**一键方式（推荐）：**

```bash
# 部署时同步开启内核调优与 CNS TFO
sudo bash deploy/install.sh --only all --cns-tfo --tune-sysctl

# 对已部署主机单独执行调优或回滚
sudo tsubasa-cns-manage --tune-sysctl
sudo tsubasa-cns-manage --revert-sysctl
```

**手动步骤（便于审计或定制）：**

1. 检查现有 `sysctl` 配置，避免优先级覆盖：

```bash
ls -la /etc/sysctl.d/
grep -vE '^\s*(#|$)' /etc/sysctl.conf /etc/sysctl.d/*.conf 2>/dev/null
```

2. 复制模板到 `/etc/sysctl.d/99-tsubasa-cns-tune.conf`（字母序排在 `99-sysctl.conf` 之后）并生效：

```bash
sudo install -o root -g root -m 644 configs/99-tsubasa-cns-tune.conf.example /etc/sysctl.d/99-tsubasa-cns-tune.conf
sudo sysctl --system
```

主要调优项说明：

| 参数 | 推荐值 | 作用 |
| --- | --- | --- |
| `net.core.default_qdisc` / `net.ipv4.tcp_congestion_control` | `cake`（或 `fq`） / `bbr` | 维持 BBR 拥塞控制与公平队列调度 |
| `net.core.rmem_max` / `wmem_max` | `33554432`（32 MiB） | 解除默认 208 KB 上限，适配高 BDP 跨境链路 |
| `net.ipv4.tcp_rmem` / `tcp_wmem` | `4096 131072 33554432` / `4096 65536 33554432` | 扩大 TCP 自动调窗上限 |
| `net.ipv4.tcp_slow_start_after_idle` | `0` | 防止连接短暂空闲后拥塞窗口回落重新慢启动 |
| `net.ipv4.tcp_mtu_probing` | `1` | 自动探测 PMTU 黑洞，降低分片丢包 |
| `net.ipv4.tcp_fastopen` | `3` | 同时开启内核客户端与服务端 TCP Fast Open |
| `net.core.somaxconn` / `netdev_max_backlog` | `8192` / `16384` | 提升高并发建连与网卡收包队列余量 |

3. 验收与回滚：

```bash
# 核对参数均已生效
sysctl net.core.default_qdisc net.ipv4.tcp_congestion_control \
  net.core.rmem_max net.core.wmem_max net.ipv4.tcp_rmem net.ipv4.tcp_wmem \
  net.ipv4.tcp_fastopen net.ipv4.tcp_slow_start_after_idle net.ipv4.tcp_mtu_probing net.core.somaxconn

# 回滚：删除 drop-in 并重载
sudo rm -f /etc/sysctl.d/99-tsubasa-cns-tune.conf && sudo sysctl --system
```

### 2. 开启 CNS TCP Fast Open（`Enable_TFO`）

上游 `mmmdbybyd/CNS` 仅在 Linux 且进程有效 UID 为 `0`（root）时开启 `TCP_FASTOPEN`，且需配合内核 `net.ipv4.tcp_fastopen=3`：

- **首次部署直接开启**：传入 `--cns-tfo --tune-sysctl`（导出的 mihomo YAML 会自动带上 `tfo: true`）。
- **已部署主机无重装热开启**：先备份配置，再同步更新 `/etc/cns/config.json` 与 `/etc/cns/meta.env`：

```bash
sudo cp -a /etc/cns/config.json /etc/cns/config.json.bak-before-tfo
sudo cp -a /etc/cns/meta.env /etc/cns/meta.env.bak-before-tfo
sudo sed -i 's/"Enable_TFO": false/"Enable_TFO": true/' /etc/cns/config.json
sudo sed -i 's/^CNS_TFO="0"/CNS_TFO="1"/' /etc/cns/meta.env
sudo chmod 600 /etc/cns/config.json /etc/cns/meta.env
sudo systemctl restart cns-server
```

重启后检查状态、日志与监听队列（确认无 `Warnning: TFO cannot be opened` 或 `setsockopt` 告警）：

```bash
sudo systemctl is-active cns-server
sudo journalctl -u cns-server -n 20 --no-pager
sudo ss -tlpn | grep cns-server
```

### 3. 常见连通性与慢速排障要点

1. **对 Tsubasa 端口报 `dial tcp <IP>:<PORT>: connect: connection refused`**
   - Tsubasa 是**纯 UDP 协议**，不监听 TCP；任何 TCPing 工具都会立刻收到内核拒连（反而说明网络已达服务器）。请改用客户端的 **URLTest（真连接 / HTTP 延迟测试）**，不要对 Tsubasa 使用 TCPing。
2. **CNS 开启 UDP 后浏览网页 / 视频卡顿**
   - CNS 的 `httpUDP` 会将所有 UDP 数据包封装进单条 TCP 隧道，在丢包链路上访问 QUIC（443/UDP）容易引发 TCP-over-TCP 队头阻塞雪崩。建议在客户端规则中 `REJECT` 目标端口 `443/UDP`（强制回落 TCP），或对比测试关闭 CNS 节点的 `udp: false`。
3. **快速区分「防火墙拦截」与「链路高丢包」**
   - 用 `sudo iptables -L INPUT -n -v` 核对 `cns-server-install` / `tsubasa-tun-install` 规则的入站包计数：若计数始终为 `0`，优先排查云安全组是否放行对应 TCP/UDP 端口。
   - 若已同机部署 Tsubasa，查看 `sudo journalctl -u tsubasa-tun -n 50 --no-pager` 中的 `paths` 与 `fec` 行，可直接观测真实往返 RTT 及上下行丢包率；当跨境直连下行丢包长期高于 50% 时，单纯调优 CNS 协议无法突破物理线路限制，需结合端口排查或国内中转链路改善。
4. **日志出现 `No proxy host` 或 `udp.go:184: Is not httpUDP protocol or Decrypt failed`**
   - 公网扫描器向 CNS 端口发送普通 `GET /` 或非 HTTP 探针包时会触发这两类日志，属正常拒收；
   - 若是你自己的客户端每次连接都触发 `udp.go:184`，通常说明客户端误开了 TLS 连向明文 CNS 端口，或使用了不兼容的协议 / 密码。

## 运行本地测试

在 Linux 或 Windows Git Bash 下运行内置测试套件，校验脚本语法、LF 换行、参数互斥、预编译 URL / 加速镜像前缀、ELF 魔数、CNS JSON 配置、`sysctl` 渲染、链接编解码与 mihomo YAML 输出。双栈用例使用模拟地址和临时文件，覆盖多端口、单栈、地址覆盖和旧文件清理。

```bash
bash tests/test_install.sh
```
