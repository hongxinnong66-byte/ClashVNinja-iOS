# Clash V-Ninja iOS 1.1.0

SwiftUI 客户端，内置 Mihomo。最低系统 iOS 16。请从 [1.1.0 发布页](../../releases/tag/v1.1.0) 选择版本。

- LiveContainer 版只提供本地代理。启动后，当前 Wi-Fi 可设置 HTTP 代理 127.0.0.1，端口 7890，停用时请同步关闭手动代理。它不能接管蜂窝数据或不遵守系统代理的应用。
- FullVPN 是含 PacketTunnel.appex 的未签名包。需独立安装，主应用和扩展的标识、签名和描述文件必须匹配并获准使用 packet-tunnel-provider。不要移除扩展。不能通过 LiveContainer 注册。
- 未验证 iOS 27.3 真机兼容性。Windows 系统服务与私有 ninja 协议未移植。

## 配置

断开代理，打开「规则 → 导入或编写 YAML」。从文件、剪贴板或 HTTPS 加载，或手写。选择「仅替换规则」保留现有节点，使用 rules、rule-providers、sub-rules，不附加默认规则。选择「完整配置」使用自己的节点、策略组、DNS 与规则。两者均需非空规则列表。保存后可切回默认，左滑可复制或删除非活动配置。语法检查不代替启动时内核检查。配置保存在设备上，请勿分享含凭据的配置。

iOS 接管入站、控制端口、工作模式和 TUN，不能直接沿用 Windows 本地文件路径或进程匹配。自定义配置应提供可用的 DNS。代理页可选择策略组与节点、测速、管理订阅。连接页左滑断开，更多页提供实时日志、网站测试、IP 检查和加速选项。

## 编译

GitHub Actions 在 macOS 上构建 Go 框架、检查 YAML 配置切换、生成 Xcode 工程、构建 ARM64 应用并检查扩展入口。修改发布版本时同步更新两个 Info.plist、project.yml 与工作流版本。
