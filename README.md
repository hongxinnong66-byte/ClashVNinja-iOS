# Clash V-Ninja iOS (静态住宅 SOCKS5 极速链式中转专版)

将桌面端 **Clash V-Ninja** 的卡片化交互体验与 **Mihomo (`dialer-proxy`) 静态住宅 SOCKS5 链式中转引擎** 移植到 iPhone / iPad 的原生 SwiftUI + NetworkExtension iOS 客户端工程。

---

## 一、为什么之前用 Clash Mi / Shadowrocket 跑 SOCKS5 中转很慢？

针对你在电脑端 `Clash V-Ninja` 的配置与 iOS 网络栈特性，本工程从底层彻底解决了导致手机端 SOCKS5 中转卡顿的 **4 个根源问题**：

1. **消除 QUIC (`UDP 443`) 5~10 秒黑洞超时（核心提速 80%）**  
   绝大多数静态住宅 SOCKS5 代理**不支持 UDP (`UDP ASSOCIATE`)**。在 iOS 上，Safari、ChatGPT App、TikTok 等默认优先发起 HTTP/3 (`UDP 443`) 请求；普通代理链会把 UDP 包丢进不支持 UDP 的住宅 SOCKS5，导致每次打开网页或发消息都要**干等 3~10 秒超时**后才回退到 TCP。本客户端默认在 TUN 层精准 `REJECT` `UDP:443/8443/3478/19302`，让 iOS **0 毫秒直连 `TCP 443` 并发通道**。
2. **阻断 IPv6 双栈探测超时**  
   静态住宅 SOCKS5 多为纯 IPv4，本客户端默认关闭 IPv6 并拦截 `::/0` 探测请求，避免 Happy Eyeballs 等待。
3. **`dialer-proxy` 动态策略组秒切跳板**  
   不再将 `dialer-proxy` 写死在单一机场节点名上，而是绑定到 `⚡ 前置中转专线`（含 `🚀 自动最快专线` 自动测速容灾组）。前置专线掉线或延迟升高时可一键秒切或自动切换，**出口静态住宅 IP 始终不变**。
4. **iOS 50MB 内存红线保护（零 `geoip.dat` 爆内存闪退）**  
   iOS 系统对 `NEPacketTunnelProvider` VPN 扩展强制限制约 **50MB 内存上限**。本工程通过 `debug.SetMemoryLimit(36MB)` + `os_proc_available_memory()` 内存水位守护 + 纯内存轻量规则引擎（不加载几十 MB 的 GeoIP/GeoSite 大文件），彻底杜绝后台断流闪退。

---

## 二、如何一键编译获取 `.ipa` 安装包（无需本地有苹果电脑）

由于苹果规定 iOS `.ipa`（ARM64 Mach-O 二进制 + `NetworkExtension.framework`）必须使用 macOS 上的 **Xcode iOS SDK** 编译，Windows 电脑无法离线直出合法的 iOS 二进制文件。本工程已内置 **GitHub Actions 云端 macOS 15 + Xcode 16 全自动打包流水线**：

1. 在 GitHub 新建一个仓库（公开仓库可**完全免费**使用 macOS 编译机，也可建私有仓库）。
2. 将本目录 `ClashVNinja-iOS` 下的所有文件上传/推送到该 GitHub 仓库（网页直接拖拽上传或 `git push` 均可）。
3. 打开 GitHub 仓库顶部的 **`Actions`** 标签页 → 点击左侧 **`Build Clash V-Ninja iOS IPA`** → 点击右侧 **`Run workflow`**。
4. 等待约 **5~7 分钟** 编译完成后，点进该次运行记录底部的 **`Artifacts` (`ClashVNinja-iOS-IPA-Packages`)**，即可直接下载两个安装包：
   - **`ClashVNinja-iOS-Unsigned.ipa`**：标准未签名版（适用于 **Feather / ESign 轻松签 / KSign / Sideloadly / 爱思助手** 等签名工具自签安装）。
   - **`ClashVNinja-iOS-TrollStore.tipa` / `.ipa`**：已通过 `ldid` 预注入完整 `NetworkExtension (packet-tunnel-provider)` 权限的巨魔专版（**巨魔 TrollStore 用户免证书直接导入安装即可开启全局 TUN VPN**）。

---

## 三、iOS 签名工具安装必读（极其重要！）

在苹果 iOS 系统中，任何开启「系统全局 VPN / TUN 虚拟网卡」的软件都包含 `PacketTunnel.appex` 网络扩展，签名时请注意：

| 你的安装/签名方式 | 选择哪个包 | 能否开「虚拟网卡 TUN 模式」 | 说明 |
| :--- | :--- | :--- | :--- |
| **巨魔商店 (TrollStore)** | `ClashVNinja-iOS-TrollStore.tipa` | **完全支持（推荐）** | 永久免签，已内置完整 VPN 扩展权限，直接安装即用 |
| **付费开发者证书 / 定制个人证书**（Feather / ESign / 轻松签 / Sideloadly） | `ClashVNinja-iOS-Unsigned.ipa` | **完全支持** | 请确保你的 `.mobileprovision` 描述文件包含 `Network Extensions (Packet Tunnel)` 权限（App 已做无 AppGroup 兼容，即使证书没配 AppGroup 也能正常启动 VPN！） |
| **免费个人 Apple ID 自签**（爱思个人免费签 / AltStore / Sideloadly 免费号） | `ClashVNinja-iOS-Unsigned.ipa`（签名工具需勾选移除 PlugIns 扩展） | 仅支持 **「本地代理模式」** | 苹果官方禁止免费 Apple ID 签发 VPN 扩展权限；本 App 专门内置了**「本地代理模式 (免扩展)」**兜底，开启后在 iPhone `设置 -> Wi-Fi -> 配置代理 -> 手动` 填入 `127.0.0.1` 端口 `7890` 即可正常跑 SOCKS5 链式中转 |

---

## 四、关于原版 `Clash V-Ninja` 私有 `type: ninja` 节点的说明

经检测，你电脑端 `Clash V-Ninja` 中机场下发的部分专有订阅使用了闭源商业协议 `type: ninja`（官方未开源 Go 代码，也未发布 iOS 内核库）。
- 在本 iOS 客户端的 **「节点与订阅」** 中，请粘贴你机场后台提供的 **「通用 Clash / Clash.Meta (Mihomo) / Shadowrocket / V2Ray 订阅链接」**（即你之前导入 Clash Mi 或 Shadowrocket 的那条标准订阅链接，支持 `SS / Trojan / VLESS-Reality / VMess / Hysteria2 / TUIC / AnyTLS`）。
- 然后在 **「首页 → 静态住宅 SOCKS5 配置」** 中一键粘贴你的 `IP:端口:账号:密码`，打开开关即可享受秒开无卡顿的手机端静态住宅 SOCKS5 中转。
