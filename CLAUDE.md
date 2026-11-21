# 夜谈 Flutter 开发约定

- 当前只开发、配置和调试 Android，不提前生成 iOS、鸿蒙、Web 或桌面工程。未来需要编译为 iOS、鸿蒙，写共享代码时注意可移植性即可；现在不铺其他端的适配、构建或验证工作。
- 共享界面与领域逻辑使用 Dart/Flutter；平台能力集中封装，避免 Android 专用 API 散入业务/UI。不要把旧归档工程当作当前实现。
- 本轮只完成 Android 调试入口和可见首屏，不自动扩展到数据库、卡解析、模型请求或完整业务。
- 开发环境使用 `E:\Program Files\flutter-sdk\flutter`、`E:\Program Files\Android\Sdk` 和 `E:\Program Files\Java\jdk-21`。不要为重建旧 Tauri 工程重新安装其 Node/Rust 依赖。
- 旧 Tauri 项目、Tavo APK 静态分析和参考项目笔记仅保存在 `E:\Project\yetan-learning-archive` 供查阅。不要复制受版权或许可限制的上游源码、角色卡或 APK 资产到新应用。
- 保留工作区现有改动；没有明确要求时不提交或推送。
- 运行 Android 设备操作前检查实际连接的设备；不要重启或清理用户正在使用的模拟器。

## 目录与分层

`lib/` 是应用源码根。按功能（feature）切块，块内按角色分层；入口固定为：

```text
lib/
├─ main.dart                         # 仅启动
├─ app/
│  ├─ app.dart                       # 根组件、主题模式、应用级导航
│  ├─ routes.dart                    # 第二个独立路由出现时创建
│  ├─ theme/                         # 主题与设计令牌
│  └─ widgets/                       # 应用级壳、场景、导航
├─ core/                             # 跨 feature 且无业务，按需创建
│  ├─ errors/
│  ├─ network/
│  ├─ storage/
│  ├─ platform/                      # 文件、权限等平台封装入口
│  └─ widgets/
└─ features/
   ├─ stories/presentation/{pages,widgets}
   ├─ library/presentation/{pages,view_models,widgets}
   ├─ settings/presentation/pages
   └─ <feature>/
      ├─ presentation/{pages,view_models,widgets}
      ├─ domain/{models,repositories,use_cases}   # 复杂业务才建
      └─ data/{repositories,services}             # 有真实数据才建
```

- 入口链：`main.dart` → `app/app.dart` → `features/*/presentation/pages/*_page.dart`；出现独立路由时统一放 `app/routes.dart`。
- 页面只做组装；页面状态放 `view_models/`（当前 `LibraryViewModel` 用 `ChangeNotifier`），可复用块放 `widgets/`。
- UI 不直接访问文件、数据库、HTTP 或 Android API；经 `domain/repositories` 接口与 `data/` 实现。
- `domain/` 不 import Flutter、`dart:io` 或 Android API；平台能力经 `core/platform/` 抽象。
- DTO、JSON、mapper 留在 `data/`，不向 `presentation/` 泄漏。
- feature 私有数据放 feature 内；两个以上 feature 共用才上移到顶层 `data/`、`domain/`。
- 空层用 `.gitkeep` 预留；第一份实现进入后删除对应 `.gitkeep`，不保留空占位。
- 文件 snake_case，类 PascalCase；入口文件 `*_page.dart`，页面状态文件 `*_view_model.dart`。
- `test/` 镜像 `lib/` 的路径；页面交互用 widget test。
