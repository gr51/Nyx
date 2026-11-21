# 夜谈 Flutter 开发约定

- 当前只开发、配置和调试 Android，不提前生成 iOS、鸿蒙、Web 或桌面工程。未来需要编译为 iOS、鸿蒙，写共享代码时注意可移植性即可；现在不铺其他端的适配、构建或验证工作。
- 共享界面与领域逻辑使用 Dart/Flutter；平台能力集中封装，避免 Android 专用 API 散入业务/UI。不要把旧归档工程当作当前实现。
- 本轮只完成 Android 调试入口和可见首屏，不自动扩展到数据库、卡解析、模型请求或完整业务。
- 开发环境使用 `E:\Program Files\flutter-sdk\flutter`、`E:\Program Files\Android\Sdk` 和 `E:\Program Files\Java\jdk-21`。不要为重建旧 Tauri 工程重新安装其 Node/Rust 依赖。
- 旧 Tauri 项目、Tavo APK 静态分析和参考项目笔记仅保存在 `E:\Project\yetan-learning-archive` 供查阅。不要复制受版权或许可限制的上游源码、角色卡或 APK 资产到新应用。
- 保留工作区现有改动；没有明确要求时不提交或推送。
- 运行 Android 设备操作前检查实际连接的设备；不要重启或清理用户正在使用的模拟器。
