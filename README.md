# luci-app-asterisk

OpenWrt LuCI 管理界面，用于管理路由器上的 Asterisk PBX。基于 AMI 获取实时状态，通过 UCI 配置生成 `pjsip.conf` / `sip.conf` / `extensions.conf` 的托管块，不会覆盖手写配置。

当前版本：**1.0.11**

## 功能

| 页面 | 内容 |
|---|---|
| 状态与通话 | AMI 连接状态、活跃通道、分机在线/离线与 RTT、5 秒自动轮询、挂断 / 转移 / 发起呼叫、一键热重载 |
| 分机管理 | SIP 分机增删改（号码、密码、显示名、context、编解码、最大注册数、DTMF） |
| 中继与拨号计划 | SIP 中继（注册/静态、认证、qualify、PJSIP/chan_sip）+ 呼入/呼出/内部路由（拨号模式、优先级、前缀/去位、目标） |
| 通话记录与统计 | 接通率 / 总时长 / 平均时长、近 7 日柱状趋势、CDR 详单筛选与 CSV 导出 |
| 运营商 / IMS | `sip.conf [general]` 全套参数、IMS 注册行、`[authentication]`、中继高级字段（`insecure`/`canreinvite`/`sendrpid`/`trustrpid`/`yvhu` 等），一键套用电信 IMS 模板 |
| 系统设置 | 原生 CBI 表单：AMI 连接、配置目录、SIP 栈、context，以及「修复 manager.conf」 |
| 配置预览 | 查看即将写入的 `pjsip.conf` / `sip.conf` / `extensions.conf` |

## 前置依赖

在 OpenWrt 上先安装 Asterisk 及必要模块，例如：

```sh
opkg update
opkg install asterisk asterisk-pjsip asterisk-res-pjproject asterisk-res-sorcery \
  asterisk-bridge-simple asterisk-res-rtp-asterisk \
  asterisk-codec-ulaw asterisk-codec-alaw asterisk-cdr-csv \
  asterisk-app-verbose asterisk-sounds luasocket luci-compat
```

常用音频编码（可选）：`asterisk-codec-g722`、`asterisk-codec-g729`、`asterisk-codec-g726`、`asterisk-codec-gsm`、`asterisk-codec-ilbc`、`asterisk-codec-speex`、`asterisk-codec-opus-open-source`、`asterisk-codec-resample`。

视频通话（直通，不做转码）：`asterisk-format-h264`、`asterisk-format-h263`、`asterisk-res-format-attr-h264`、`asterisk-res-format-attr-h263`、`asterisk-res-format-attr-vp8`、`asterisk-res-remb-modifier`、`asterisk-bridge-native-rtp`。

## 安装

### 方式一：opkg 安装 .ipk

从 Releases 下载 `luci-app-asterisk_1.0.11-1_all-gzip-tar.ipk`（若固件支持标准 ar 归档，也可用 `luci-app-asterisk_1.0.11-1_all.ipk`）：

```sh
scp luci-app-asterisk_1.0.11-1_all-gzip-tar.ipk root@192.168.1.1:/tmp/
ssh root@192.168.1.1 "opkg install /tmp/luci-app-asterisk_1.0.11-1_all-gzip-tar.ipk"
```

安装后进入 LuCI → **服务 → Asterisk PBX**，或直接访问：

```
http://<路由器IP>/cgi-bin/luci/admin/services/asterisk/status
```

若侧边栏未刷新，退出重新登录 LuCI 或强制刷新浏览器缓存。

### 方式二：编进固件

将本目录放入 OpenWrt 的 `feeds/luci/applications/`，执行：

```sh
./scripts/feeds update luci && ./scripts/feeds install -a -p luci
make menuconfig   # 勾选 LuCI -> Applications -> luci-app-asterisk
make -j$(nproc)
```

### 方式三：手工拷贝

```sh
cp luasrc/controller/asterisk.lua        /usr/lib/lua/luci/controller/
cp -r luasrc/model/cbi/asterisk          /usr/lib/lua/luci/model/cbi/
cp -r luasrc/view/asterisk               /usr/lib/lua/luci/view/
cp -r htdocs/luci-static/resources/asterisk /www/luci-static/resources/
cp -r root/usr/lib/lua/asterisk          /usr/lib/lua/
cp root/etc/config/asterisk_ui           /etc/config/
chmod +x root/etc/uci-defaults/40-luci-app-asterisk
cp root/etc/uci-defaults/40-luci-app-asterisk /etc/uci-defaults/
/etc/uci-defaults/40-luci-app-asterisk && /etc/init.d/uhttpd restart
```

## 工作机制与安全

- **AMI**：首次安装自动生成随机 AMI 密码并修复 `/etc/asterisk/manager.conf`，仅允许 `127.0.0.1` 访问 `5038`；可在「系统设置」中一键修复。
- **托管块**：生成配置时只替换 `; ==== BEGIN/END luci-app-asterisk managed block ====` 之间的内容，首次写入前自动备份 `.luci-bak`，不破坏手写配置。
- **AOR 命名**：PJSIP 的 AOR 对象名与分机号同名（如 `[1001]` + `aors = 1001`），保证标准 SIP REGISTER 能被接受。
- **Context**：默认使用独立 context `luci-internal` / `luci-trunk`，避免与已有 `from-internal` 冲突；默认 SIP 栈为 `pjsip`。
- **保活与媒体**：AOR 启用 `qualify_frequency = 30`，endpoint 启用 `direct_media = no`、`rtp_symmetric = yes`、`rewrite_contact = yes`，并配置会话定时器。
- **编解码**：默认 `ulaw,alaw,g722,g729`，PJSIP endpoint 额外放行 `h264,h263` 视频直通；可在每个分机/中继单独调整。
- **UCI 配置**：`/etc/config/asterisk_ui`（已列入 conffiles，升级与 sysupgrade 保留）。
- **CDR**：默认读取 `/var/log/asterisk/cdr-csv/Master.csv`，挂断原因会写入 Asterisk 日志 `LUCI-CALL-END` 便于排查。

## 目录结构

```
├── Makefile                            # OpenWrt buildroot 包定义
├── luasrc/controller/asterisk.lua      # LuCI 菜单与 JSON API
├── luasrc/model/cbi/asterisk/settings.lua  # 系统设置 CBI
├── luasrc/view/asterisk/index.htm      # 主视图模板
├── htdocs/luci-static/resources/asterisk/  # 前端 CSS / JS
└── root/
    ├── etc/config/asterisk_ui          # 默认 UCI 配置
    ├── etc/uci-defaults/40-luci-app-asterisk  # 首次安装初始化
    └── usr/lib/lua/asterisk/           # ami.lua / config.lua / cdr.lua / util.lua
```

## 运营商 / IMS 配置（电信光猫 sip.conf 模板）

「运营商 / IMS」页按常见电信 IMS / 光猫 `sip.conf` 建模，支持：

- `[general]`：`context`、`bindport`、`bindaddr`、`udpbindaddr`、`transport`、`allowguest`、`nat`、`minexpiry`、`maxexpiry`、`registertimeout`、`usereqphone`、`useragent`、`realm`、`srvlookup`、`dtmfmode`、`tcpenable`、`tcpbindaddr`、`allowoverlap`、`localnet`，以及附加原始行
- 注册行：`register => 用户名:密码:认证用户名@Outbound服务器:端口`（可留空由已启用的注册中继自动生成）
- `[authentication]` 原始段
- 中继高级字段：`auth_user`、`register_host`、`insecure`、`dtmf_mode`、`canreinvite`、`trustrpid`、`sendrpid`、`yvhu`、附加 peer 参数

两种输出模式：
- **PJSIP（默认）**：自动映射为 `[global]`（`default_realm`、`user_agent`、`keep_alive_interval`）、transport（`bind`、`local_net` 自动转 CIDR）、endpoint（`dtmf_mode`、`allow_overlap`、`send_rpid`、`direct_media`）、AOR `default_expiration` 与 registration（`server_uri`、`client_uri` 自动附加 `;user=phone`、`expiration`、`fatal_retry_interval`）。
- **chan_sip**：按字段原样输出 `[general]` / `register =>` / `[authentication]` / `[peer]`。需先 `opkg install asterisk-chan-sip` 并在「系统设置」切换 SIP 栈。

修改监听端口或绑定地址后，PJSIP transport 不支持热重载，需重启 Asterisk。IMS 页默认是关闭状态，避免影响已有配置；点击「套用电信 IMS 模板」后替换 `+86XXXXXXXXXX`、`yourpassword`、`gd.ctcims.cn`、`bac03.gz.gd.ctcims.cn` 等占位值再保存。

## 注意

- 不要在 WAN 口开放 UDP 5060；如需远程注册，建议通过 VPN 访问。
- 视频为直通模式，两端客户端需协商到相同的视频编码（H.264 优先）。
- 修改分机密码后请同步更新 SIP 客户端，并重新注册。
