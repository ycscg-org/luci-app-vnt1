# luci-app-vnt1

在 [luci-app-vnt](https://github.com/ycscg/luci-app-vnt)（源自 lmq8267）基础上，为 OpenWrt / LEDE 路由器上的 **vnt** 异地组网插件增加了一个 **看门狗（watchdog）**，用于解决 **vnts 服务端重启后 vnt-cli 客户端不能自动重连** 的问题。

- 主程序：[vnt-dev/vnt](https://github.com/vnt-dev/vnt)
- 本插件在原插件全部功能的基础上，仅新增“看门狗自动重连”能力。
- 为避免与原 `luci-app-vnt` 冲突，本插件内部标识统一由 `vnt` 改为 `vnt1`（配置文件 `/etc/config/vnt1`、服务 `/etc/init.d/vnt1`、菜单 `VPN - VNT`），**可与原插件共存**。

## 它解决什么问题

vnt 客户端（`vnt-cli`）由 procd 托管，只有在**进程退出**时 procd 才会把它重新拉起（respawn）。

但 vnts 服务端重启后，客户端进程通常**仍然存活**，只是与服务器的连接已断开、并卡在 `Connecting` 状态，不会自动重新注册连接。由于进程没有退出，procd 的 respawn 机制不会生效，于是整个虚拟局域网一直处于“假死”状态，必须手动重启插件或重启路由器才能恢复。

本插件新增的看门狗会定时检查客户端连接健康度，发现掉线达到阈值后自动重启客户端，强制它重新连接服务器，从而在服务端重启后自动恢复组网。为避免持续异常时频繁重启和刷日志，检测间隔还支持**指数退避**：连续异常时按 2 倍递增，达到上限后封顶，连接恢复后立即复位。

## 看门狗原理

vnt 客户端内部维护一个连接状态机（见上游源码 `vnt/src/handle/mod.rs`）：

- `Connecting`：初始状态，或长时间收不到服务端数据、网关路由过期时回落到该状态；
- `Connected`：成功收到服务端数据后进入。

运行中的 `vnt-cli` 会在本地开启命令端口，`vnt-cli --info` 可以读出当前状态，其中 `Connection status` 字段即为上面两种取值之一。

看门狗据此判断：

- **连接状态检测（推荐）**：读取 `--info` 的 `Connection status`，只要不是 `Connected`（即 `Connecting`）或读不到信息，就视为掉线。
- **ping 检测**：ping 指定目标（留空则自动使用虚拟网关），全部不可达视为掉线。
- **两者兼顾**：任一异常即视为掉线。

为避免网络抖动造成误判，需**连续失败达到设定次数**才触发重启；重启后进入冷却，给重新连接留出时间。

## 指数退避（本插件新增）

检测节奏还有一层**指数退避**保护，默认启用（`wd_backoff=1`），可在“高级设置”里关闭。连续异常时，相邻两次检测的间隔按 2 倍递增，达到“退避上限”（`wd_interval_max`）后封顶：

- 基础间隔 60 秒、上限 960 秒时的等待序列：**60 → 120 → 240 → 480 → 960 → 960 → …**；
- 一旦检测恢复正常，间隔**立即复位**为基础间隔（上例即 60 秒），无需人工干预；
- 退避与“重启”相互独立：连续失败达到阈值仍会照常重启客户端（重启后按 `wd_cooldown` 冷却），退避只决定重启前后再次检测的等待时长，避免服务端长时间不可用时被高频重启、日志被刷屏；
- 上限可设为 120 / 240 / 480 / 960 / 1800 / 3600 秒，且脚本会自动保证上限不低于基础间隔（上限填小了会按基础间隔处理）。

整个过程会写入客户端日志 `/tmp/vnt1-cli.log`，可在插件的日志页面查看。

## 目录结构

```
luci-app-vnt1/
├── Makefile                              # 包定义（PKG_NAME=luci-app-vnt1）
├── README.md
├── luasrc
│   ├── controller/vnt1.lua               # 控制器（含看门狗运行状态）
│   ├── model/cbi
│   │   ├── vnt1.lua                      # 主界面（新增看门狗配置项）
│   │   ├── vnt1_log.lua                  # 客户端日志页
│   │   └── vnt1_log2.lua                 # 服务端日志页
│   └── view/vnt1/*.htm                   # 视图（状态页显示看门狗状态）
└── root
    ├── etc
    │   ├── config/vnt1                   # UCI 配置（含看门狗默认项）
    │   ├── init.d/vnt1                   # 服务脚本（新增 start_watchdog）
    │   └── uci-defaults/luci-vnt1        # 安装初始化
    └── usr/bin/vnt1-watchdog             # 看门狗脚本（新增）
```

## 编译 / 安装

### 方式一：用仓库自带的云编译工作流

在 GitHub 仓库的 Actions 页手动触发 `Build luci-app-vnt1`：它用 `openwrt/gh-action-sdk` 分别以 24.10 与 25.12 的 SDK 编译，一次产出 `luci-app-vnt1_*.ipk` 与 `luci-app-vnt1-*.apk`，并挂到同名 Release 上。把整个 `luci-app-vnt1` 目录放进你的软件源仓库（与原 `luci-app-vnt` 并列）后，你原有的 CI 也会一起编译它。

### 方式二：放进 OpenWrt 源码编译

```bash
# 把 luci-app-vnt1 目录放到源码的 package 目录下
cp -r luci-app-vnt1 <openwrt>/package/
cd <openwrt>
make menuconfig          # LuCI -> Applications -> luci-app-vnt1
make package/luci-app-vnt1/compile V=s
```

依赖与原始插件一致：`kmod-tun`、`luci-compat`（请先在“系统 - 软件包”中装好 `kmod-tun`）。

安装后进入 **VPN → VNT** 即可配置。

### 方式三：本地脚本直接打包（不用 SDK，也不用等云编译）

本插件是纯脚本包，不含需要编译的程序，所以电脑上就能直接打出安装包。仓库自带三个脚本，把源码目录与本脚本放同一层即可运行：

```bash
./make-ipk.sh     # 生成 ipk/luci-app-vnt1_1.2.16-2_all.ipk        （24.10 及更早，opkg）
./make-apk.sh     # 生成 apk/luci-app-vnt1-1.2.16-r2.apk          （25.12 及更新，apk）
./make-src.sh     # 生成 luci-app-vnt1-1.2.16-src.tar.gz           （分发的源码包）
```

包名、版本号、依赖都从 `Makefile` 读取（`PKG_NAME` / `PKG_VERSION` / `PKG_RELEASE` / `LUCI_DEPENDS`），改版本只需改 Makefile。安装：

```bash
opkg install /tmp/luci-app-vnt1_1.2.16-2_all.ipk             # 24.10 及更早
apk add --allow-untrusted /tmp/luci-app-vnt1-1.2.16-r2.apk   # 25.12 及更新
```

几点说明：

- ipk 是 OpenWrt 的包格式（一个 gzip 过的 tar，内含 `debian-binary`、`data.tar.gz`、`control.tar.gz`），不是 Debian 那种 ar 归档，用 SDK 打的包与脚本打的包内容一致；卸载与覆盖安装时按 `Makefile` 里既有的 prerm/postinst 逻辑把配置备份到 `/tmp` 再恢复。
- apk 由 apk-tools 3.x 的 `mkpkg` 子命令造出（本机没有 apk 命令时脚本会自动取 Alpine 的 `apk-tools-static`）。第三方包没有固件签名，安装必须带 `--allow-untrusted`。
- 25.12 的 apk 包里额外声明了 `luci-lua-runtime`、`luci-lib-nixio`（写在 Makefile 的 `APK_EXTRA_DEPENDS`）。该版本 LuCI 后端换成了 ucode，luci-base 不再自带 lua 运行环境，而本插件是 lua 控制器 + CBI + htm 视图，缺了这两个页面加载不出来；它们不进 `LUCI_DEPENDS`，免得影响 24.10 及更早的 opkg 固件。
- 三个脚本固定文件时间戳、gzip 均用 `-n`，同一份源码重复打包结果逐字节相同，便于核对“这次到底改了没有”。

## 推送到 GitHub

用仓库自带的 `push-to-github.sh` 把本地目录推送到 `ycscg-org/luci-app-vnt1`：

```bash
./push-to-github.sh                                     # 默认推到 ycscg-org/luci-app-vnt1 的 main
./push-to-github.sh -r git@github.com:ycscg-org/luci-app-vnt1.git    # 改走 SSH
./push-to-github.sh -m "这次改了什么"                    # 自定义提交信息
./push-to-github.sh -f                                  # 远端已有提交时覆盖推送
./push-to-github.sh -x                                  # 本次推送不含 .github/workflows
```

用 HTTPS 推送时通过环境变量传令牌：`GITHUB_TOKEN=你的令牌 ./push-to-github.sh`。
关键在令牌权限：仓库里有 `.github/workflows/`，GitHub 要求推送凭据具备 workflow 权限。
经典令牌要在 https://github.com/settings/tokens 编辑时**同时勾选 `repo` 与 `workflow`**；
细粒度令牌要把仓库权限里的 `Workflows` 设为 `Read and write`。只勾 `repo` 会被拒：

```
! [remote rejected] main -> main (refusing to allow a Personal Access Token to create
  or update workflow `.github/workflows/main.yml` without `workflow` scope)
```

这只与令牌权限有关，与仓库、分支、`-f` 覆盖都无关。三种处理办法：

- **补权限后重推（最快）**：编辑令牌勾上 `workflow`，再跑一次脚本。
- **改走 SSH**（`-r git@github.com:...`）：SSH 不受这套令牌范围校验，推工作流也不会被拒。
- **加 `-x` 让代码先上去**：脚本把 `.github/workflows` 从**本次要推送的提交**里摘出去，
  文件仍留在本地；之后可补权限再推，或用 GitHub 网页上传工作流。
  - 该改动只涉及最新一条尚未推送的提交时，改写这条提交；若它只有工作流、改完与父提交完全相同，则整条撤回。
  - 工作流已在版本库里且本次要推的提交没碰过它时，只把本次暂存的改动退出暂存，工作区文件保留。
  - 工作流散落在多条要推送的提交里、或当前提交已在远端（改写等于强推）时，脚本会明确中止，
    提示改用补权限或 SSH；探测不到远端状态时同样中止，以免改写已推送的历史。

## 使用方法

1. 在“基本设置”里填好 Token 等参数并启用客户端（与原始插件一致）。
2. 切到“高级设置”选项卡，打开 **看门狗（断线自动重连）**。
3. 按需设置检测方式、检测间隔、指数退避与退避上限、连续失败次数、重启后冷却、ping 检测目标。
4. 保存并应用后，看门狗随客户端服务一起启动；状态页的 vnt-cli 一行会显示 `[看门狗已启用]`。

## 配置项说明

| 配置项 | UCI 名称 | 默认值 | 说明 |
| --- | --- | --- | --- |
| 看门狗 | `watchdog` | `0` | 开关，`1` 为启用 |
| 检测方式 | `wd_method` | `status` | `status` 连接状态 / `ping` ping 检测 / `both` 两者兼顾 |
| 检测间隔(秒) | `wd_interval` | `60` | 基础检测间隔，最小 10 秒 |
| 连续失败次数 | `wd_threshold` | `2` | 连续失败达到该次数才重启 |
| 重启后冷却(秒) | `wd_cooldown` | `30` | 重启后等待多久再继续检测 |
| 指数退避 | `wd_backoff` | `1` | `1` 启用：连续异常时间隔按 2 倍递增，恢复后复位 |
| 退避上限(秒) | `wd_interval_max` | `960` | 指数退避的最大间隔，达到后不再增大 |
| ping 检测目标 | `wd_target` | 空 | 仅 ping/both 生效；留空自动用虚拟网关 |

> 提示：选择 `ping` 或 `both` 时，`wd_target` 必须填**确实能 ping 通**的对端地址；若填了本来就 ping 不通的地址，会造成反复重启。不确定时用默认的 `status` 方式即可。

## 日志

- 客户端日志（含看门狗记录）：`/tmp/vnt1-cli.log`，可在插件“连接信息 / 日志”页面查看。
- 看门狗典型日志（含退避过程）：

```
2026-12-16 12:12:52 vnt1-watchdog : 连接检测异常 第1/2次 [方式:status] 连接状态=Connecting
2026-12-16 12:12:52 vnt1-watchdog : 指数退避：连续异常 1 次，下次检测间隔 120s（上限 960s）
2026-12-16 12:12:52 vnt1-watchdog : 连接检测异常 第2/2次 [方式:status] 连接状态=Connecting
2026-12-16 12:12:52 vnt1-watchdog : 连续 2 次检测异常，重启 vnt-cli 客户端以恢复连接
2026-12-16 12:12:52 vnt1-watchdog : 指数退避：连续异常 2 次，下次检测间隔 240s（上限 960s）
2026-12-16 12:13:05 vnt1-watchdog : 连接已恢复正常，检测间隔重置为 60s
```

## 版本号显示（1.2.16-2 修复）

现象：状态页上“当前版本”一栏空白，只有“最新版本”能显示。原因在版本号的缓存判断：原插件用 shell 的 `[ -s /tmp/vnt1.tag ]` 判断缓存能不能用，而 `[ -s ]` 只看“文件大小不为 0”。一个只含换行符的空值文件大小是 1 字节，同样满足 `-s`；只要第一次轮询时二进制还没就绪（刚装好插件、客户端尚未启动、程序还在下载），写进去的这个空值就会被永久当成有效值，页面上的“当前版本”此后一直显示不出来。修复内容：

- 缓存改成按“内容是不是版本号”判断，空值、`？`、`未知` 一律视为无缓存；取不到值时清掉缓存，下一轮重新探测，不再被空值卡住。
- 读取方式抗格式差异：先取帮助里的 `version:` 行，再退回 `--version` / `-V`，最后兜底取输出里形如 `1.2.16` 的独立词；客户端按 `-h → --version → -V`，服务端按 `-V → --version → -h`。
- 配置里 `clibin` / `vntsbin` 路径失效时，自动改用 `/usr/bin/…`、`/tmp/…` 的常见路径。
- `root/etc/init.d/vnt1` 在客户端每次启动时把版本号写进缓存，取不到就删掉旧缓存，因此看门狗触发的重启也会顺带刷新。
- 确实查不到时页面显示“未知”，不再留一个空白格。
- 顺带修掉一个从原插件迁移过来会踩到的软链问题：`/log4rs.yaml` 原先只在“不是软链”时才重建，若原插件已把它指向 `/tmp/log4rs.yaml`，本插件不会改写指向，vnt-cli 自身的日志就会写到别的文件；现在改为核对指向后再重建。

## 相对原插件的改动

- 包名 `luci-app-vnt` → `luci-app-vnt1`；内部标识 `vnt` → `vnt1`（配置、服务、控制器、视图、日志与临时文件），可与原插件共存。
- `root/etc/init.d/vnt1` 新增 `start_watchdog()`，在 `start_service` 中经 procd 启动看门狗实例，并在停止时一并结束。
- 新增 `root/usr/bin/vnt1-watchdog` 看门狗脚本（含指数退避与重启冷却）。
- `root/etc/config/vnt1` 新增看门狗默认配置项。
- `luasrc/model/cbi/vnt1.lua` 在“高级设置”新增看门狗配置项。
- `luasrc/controller/vnt1.lua` 新增看门狗运行状态；状态页显示 `[看门狗已启用]`。
- `luasrc/controller/vnt1.lua` 重写版本号读取（见“版本号显示”一节），不再用会被空文件骗过的 `[ -s ]` 判断缓存。
- `root/etc/init.d/vnt1` 在客户端启动时刷新版本缓存，并修正 `/log4rs.yaml` 的软链指向。
- 其余功能与原插件保持一致。
