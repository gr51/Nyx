# Nyx

本机优先的 AI 角色扮演聊天应用，Flutter 实现，目前只做 Android。兼容 SillyTavern 生态的角色卡、预设、世界书和正则，自带原生插件体系。

功能范围和架构以仓库外的《Nyx 架构蓝图 v2》为准。本文件只说明怎么构建和代码放在哪里。

## 环境

- Flutter 3.50.1 / Dart 3.14.0：`E:\Program Files\flutter-sdk\flutter`
- Android SDK：`E:\Program Files\Android\Sdk`
- JDK 21：`E:\Program Files\Java\jdk-21`

Material 组件来自官方拆分包 `material_ui`，不要用 `package:flutter/material.dart`，它已被弃用。

## 调试与测试

```powershell
. .\scripts\flutter-env.ps1
Set-NyxFlutterEnvironment          # 校验工具链，补齐 NO_PROXY
flutter analyze
.\scripts\test.ps1                 # 分析 + 测试，可选 APK 检查
.\scripts\dev.ps1 -DeviceId emulator-5590
```

本机测试前必须清空代理变量，否则测试会因 WebSocket upgrade 失败无法加载。`Set-NyxFlutterEnvironment` 和 `scripts/test.ps1` 已经处理了这一点。

Pigeon 生成物只用锁定的 `pigeon 30.0.4` 从 `pigeons/` 生成，不要手改。

## 代码组织

```text
lib/
  main.dart        # 仅启动
  app/             # 应用装配、依赖注入、路由、主题、应用级壳
  core/            # 无业务的跨 feature 能力：平台端口、存储、网络、公共 widget
  domain/ data/    # 两个以上 feature 共用的领域模型与数据实现
  features/<name>/ # 按功能切块，块内分 presentation / domain / data
android/           # 唯一平台工程
plugins/bundled/   # 八项预装 ESM 插件源码、manifest 与可信目录
assets/plugins/   # JS SDK 与预装插件 TPG 工件
pigeons/           # 平台通道定义
test/              # 镜像 lib/ 的路径
```

分层规则、命名和注释约定见 [CLAUDE.md](CLAUDE.md)。本体与插件的职责、装配入口及调用迁移见 [docs/architecture.md](docs/architecture.md)。角色卡导出细节见 [docs/character-card-export.md](docs/character-card-export.md)。

Dart 包名 `nyx`，Android 应用 ID `app.nyx.nyx`。
