# Nyx Flutter 开发约定

- 当前只开发、配置和调试 Android，不提前生成 iOS、鸿蒙、Web 或桌面工程。未来需要编译为 iOS、鸿蒙，写共享代码时注意可移植性即可；现在不铺其他端的适配、构建或验证工作。
- 共享界面与领域逻辑使用 Dart/Flutter；平台能力集中封装，避免 Android 专用 API 散入业务/UI。不要把旧归档工程当作当前实现。
- 每轮按用户当前授权与已批准方案实现；当前已扩展为角色导入、模型连接、真实聊天及本地会话保存。未授权的业务不自动扩展，仍只验证 Android。
- 开发环境使用 `E:\Program Files\flutter-sdk\flutter`、`E:\Program Files\Android\Sdk` 和 `E:\Program Files\Java\jdk-21`。不要为重建旧 Tauri 工程重新安装其 Node/Rust 依赖。
- 旧 Tauri 项目、Tavo APK 静态分析和参考项目笔记仅保存在仓库外原有的学习归档目录供查阅。不要复制受版权或许可限制的上游源码、角色卡或 APK 资产到新应用。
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
- 本项目不保留自动化测试；不新增、不修改、不运行测试文件，验收由用户人工完成。
- 不生成架构图、源码图或其它自动生成文档；`docs/` 只保留人工维护的说明。
- 不新增隔离、审计、检查类门禁脚本；`tool/` 只保留生成构建产物所必需的工具。

## 功能开发与文件说明

- 每次实现功能前，先对照用户指定的 SillyTavern、TauriTavern、梨园 Liyuan、dsh-tavern 参考项目；参考源码在 `E:/Project/yetan-learning-archive/` 根目录，Tavo 截图在 `tavo-screenshots/`，酒馆兼容调研在 `tavern-compat-research/`。针对当前功能查阅对应行为与关键片段，不重新遍历整套项目；不复制受许可限制的源码或资产。
- 功能文件细分职责：领域模型、存储映射、请求/文件实现、写入调度、ViewModel、页面和组件分别落位；不将复杂功能集中塞进页面或一个大文件。
- 优先复用已有组件与逻辑。仅一个 feature 使用的能力留在该 feature；两个以上 feature 确实共用的组件或无业务功能按既有分层抽到公共层，避免重复实现和提前泛化。
- 所有自有源码文件第一行添加中文注释，明确文件的功能与作用；现有源码也统一补齐，新增和修改时继续保持。使用对应语言的注释语法，不改生成文件、第三方源码或二进制；XML 声明必须在首行时，说明紧随声明。JSON 等不允许注释的格式不插入非法注释。
- 右侧聊天栏及其模型、世界书、预设、外观、正则、插件等入口全部属于当前会话；只保存会话覆盖或资源引用，不接全局编辑动作。左侧进入工坊才管理共享配置、资源和默认外观，首次引导可建立全局模型连接。不得把入口放在聊天页就当作已实现会话作用域。
- 界面文案只保留操作必需的信息：正常自动保存静默进行，不显示“已保存到本机”“等待保存”“正在保存”等重复提示，也不留状态占位空白；会话列表本身即为反馈。仅发生需要用户处理的失败时给出简短原因与恢复入口。不要为展示已实现的功能增加解释性废话。
