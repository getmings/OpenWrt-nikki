# Nikkic（原生 Concord 版）

基于 OpenWrt-nikki 1.27.0（提交 2f47af5），移除 mihomo，直接运行 Concord。
包名为 `nikkic`、`luci-app-nikkic`，服务名、配置 `/etc/config/nikkic`、目录 `/etc/nikkic` 均与原版区分。仅支持 x86_64 / aarch64 的 musl 固件。

## 云编译（GitHub Actions）

1. 新建 GitHub 仓库，把本目录全部内容（包括隐藏的 `.github`）推到默认分支。
2. Actions -> build -> Run workflow：
   - arch：x86_64 / aarch64_cortex-a53 / a72 / a76 / generic / all
   - branch：openwrt-25.12（apk）/ openwrt-24.10（ipk）/ SNAPSHOT / all-releases
   - concord_tag：留空取最新版
   - publish：勾选则发布到 Release
3. 在运行页面的 Artifacts 下载。推送 `v*` 标签会编译全部架构的 24.10 和 25.12 并发布。

CPU 架构查看：`. /etc/openwrt_release; echo $DISTRIB_ARCH`。列表里没有的 aarch64 型号，在 `build.yml` 里加一行即可。

加速方式：

- 主要靠 `NO_DEPS=1`：不现场编译 yq（也就不用编 Go），这些依赖由路由器从官方源安装。
- 缓存 feeds、下载文件和 LuCI 主机工具，按架构、版本、SDK 镜像摘要区分。首次运行没有缓存；SDK 镜像更新后缓存自动作废。
- SDK 镜像本身每次仍要拉取。

安装（先把产物传到路由器）：

```sh
apk update && apk add --allow-untrusted ./*.apk      # 25.12 / SNAPSHOT
opkg update && opkg install ./*.ipk                  # 24.10
```

不需要的语言包先删掉。

## 本地编译

```sh
mkdir -p package/nikkic-concord
cp -r concord nikkic luci-app-nikkic package/nikkic-concord/
./scripts/feeds update -a && ./scripts/feeds install -a
make menuconfig          # 选 LuCI -> Applications -> luci-app-nikkic
make package/luci-app-nikkic/compile V=s
```

- `concord` 不编译源码：构建时查询上游最新 release，下载官方 musl 二进制，用同一 release 的 SHA256SUMS 校验。
- 固定版本：加参数 `CONCORD_TAG=v0.1.1+3`。“自动最新”指重新编译时取最新版，路由器上已装的核心不会自己升级。
- 上游新版本如果改了命令行、发布文件名或日志文字，仍可能需要适配。

## 从原版 nikki 切换

`nikkic` 是独立的插件，不会读取或覆盖原版 nikki 的配置。

1. 停止并禁用原版：`/etc/init.d/nikki stop && /etc/init.d/nikki disable`。之前装过 nikki-concord 分支旧包的，卸载旧包前先备份 `/etc/config/nikki` 和 `/etc/nikki`。
2. 安装 `concord`、`nikkic`、`luci-app-nikkic`，然后 `/etc/init.d/rpcd restart`，浏览器强制刷新。
3. 订阅、配置文件需要在新插件里重新添加。

两者默认端口、fwmark、路由表、cgroup ID 相同，**不要同时启用**。

## GitHub 下载镜像

启动时缺少 `Country.mmdb` 会自动下载。mmdb、面板、大陆 IP 列表依次尝试：运行中的核心代理、各镜像（按测速从快到慢）、直连。耗时和结果记录在插件日志里。

- 增删镜像：改 `/etc/config/nikkic` 的 `config mirror` 段。
- 手动重新下载 mmdb：`/etc/init.d/nikkic update_mmdb`，重启服务后生效。
- jsDelivr 只能加速 mmdb；面板 zip 走其他代理。
- 第三方代理可能篡改文件，只保留信得过的。

## 改了什么

- 启动：`concord run -d /etc/nikkic/run`；配置测试：`concord -t -c config.yaml`。
- Concord 在配置应用失败时不退出，而是换成“拒绝所有连接”的内置配置。启动脚本检测到后不会接管流量。
- **面板更新**：Concord 的 `/upgrade/ui` 返回 501，改为脚本下载解压（优先走核心代理，失败再直连）。首次启动面板缺失时自动下载。命令行：`/etc/init.d/nikkic update_dashboard`。
- **大陆 IP 更新**（原版没有）：代理配置 -> 绕过，可立即更新或定时更新，运行中直接刷新 nft 集合。命令行：`/etc/init.d/nikkic update_china_ip`。

## 原版失效 / 变化的功能

按 Concord v0.1.1+3 源码核对（不只看文档）：

| 原版设置 | Concord 实际情况 | 本版处理 |
|---|---|---|
| API TLS 监听/证书/私钥/ECH | 控制器只有普通 TCP 监听（`crates/controller/src/lib.rs`，依赖里没有 TLS 库）；`tls.*` 被忽略 | 移除。监听器（listeners）自身的 TLS/ECH 不受影响 |
| TUN Stack | 不支持选择，`stack` 列为无效键（`config/src/keys.rs` 的 `TUN_INERT`） | 移除 |
| GSO | **支持但不能关**：Linux 上设备支持就启用，`gso: false` 只给提示（`engine/src/views.rs`） | 移除开关 |
| GSO Max Size | 无效键 | 移除 |
| GeoIP 格式 / GeoData Loader / GeoIP(DAT) 链接 | 无效键，只读 mmdb（`TOP_INERT`、`GEOX_INERT`） | 移除 |
| GOMAXPROCS | **有对应项** `TOKIO_WORKER_THREADS`（`bins/desktop/src/main.rs`），已实测线程数随之变化 | 改为“性能配置 -> 工作线程数” |
| GOMEMLIMIT | **有类似项** `--memory-limit`，但语义不同：内存紧张时会关闭连接，不是 GC 软上限 | 改为“内存限制 (MiB)”，旧值不自动迁移 |
| Safe Paths | 不支持，路径必须在主目录内 | 移除 |
| 回环检测开关 | 检测功能存在且桌面版固定开启，没有关闭开关（`engine/src/host.rs`） | 移除 |
| quic-go GSO/ECN 开关 | 用的是 quinn，Concord 代码里没有对应开关 | 移除 |
| 跳过系统 IPv6 检查 | 主机没有任何 IPv6 地址时不给 TUN 配 IPv6，没有开关 | 移除 |

行为差异：

- 面板**内部**的“升级核心 / 面板 / Geo、重启”按钮返回 501。请用 LuCI 的按钮。面板可能误报有核心更新。
- 面板里只能热改部分设置（如 mode、log-level、mixed-port、tun），改其他端口、出口接口、嗅探会返回 400。
- `external-ui`、provider 路径必须在 `/etc/nikkic/run` 内且不能经过软链接，否则整个配置被拒绝。
- 不支持的节点会被跳过并告警：如 zerotier、sudoku、kcp、部分 SS 加密（aes-192-gcm 等）、Hysteria faketcp。
- 不支持 relay 策略组、provider 的 `override-expr`。
- Tailscale 写法改为 `mesh.tailscale`，且本包没带 tailscale 动态库，因此**不可用**。
- 核心日志没有时间戳。
- “测试配置”只检查配置本身，规则文件、Geo 数据等问题要启动时才暴露。
- 只支持 x86_64 / aarch64（上游只发布这两种）。

完整差异：https://github.com/concord-net/concord/blob/main/docs/compatibility.md

## xianren78/nikki-concord 比本版多的功能

根据它的 README、脚本和界面文字整理，没有实际运行验证。

- 新版界面（可切回经典界面）、繁体中文补充
- 分级重载：按改动范围自动热重载 / 只换防火墙 / 重建路由 / 完整重启
- 界面内检查并升级插件（带 SHA256 校验）
- 订阅管理增强：上传 YAML、识别二维码导入、流量/到期展示
- 配置告警展示、健康检查与告警静音
- 日志过滤/暂停、诊断包下载
- Tailscale 组件下载与启用
- TUN 拥塞控制选项、代理服务器 TCP 优先 IPv6
- 内置离线 zashboard
- 给核心打补丁实现 `/upgrade/ui`（面板内按钮可用；代价是必须自己编译 Rust）
- 静态 musl 核心、压缩存放以省闪存

## 测试情况

已测：配置校验、API、面板更新和大陆 IP 更新脚本（真实 Concord，busybox ash，`uci` 打桩）、线程数环境变量；
在 OpenWrt 25.12 源码树上跑通 CI 脚本的 feeds/配置阶段，以及 `concord` 的下载校验步骤；workflow 通过 actionlint。

**未测**：GitHub Actions 实际运行、SDK 镜像内编译打包、24.10 / SNAPSHOT、真机 procd 启动和透明代理劫持、LuCI 页面渲染。
第一次云编译如果报错，把日志发给我。
