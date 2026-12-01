# 静态依赖与接口集成记录（2026-11-30）

## 依赖与 SDK

当前 `pubspec.yaml` 的 15 个直接依赖在 `pubspec.lock` 中均有实际条目，main/dev 分类正确；13 个 hosted 包的锁定版本均满足声明。以下为当前新增集成依赖：

| 包 | 声明 | 锁定版本 | 位置 |
| --- | --- | --- | --- |
| drift | ^2.32.0 | 2.35.4 | pubspec.lock:148–155 |
| flutter_riverpod | ^3.5.0 | 3.5.0 | pubspec.lock:278–285 |
| sqlite3 | ^3.9.2 | 3.9.2 | pubspec.lock:685–692 |
| pigeon | 30.0.4 | 30.0.4（direct dev） | pubspec.lock:576–583 |

`riverpod 3.5.0` 也已有传递锁条目（pubspec.lock:624–631）。这些 hosted 条目均包含来源和 SHA-256 字段；本次只读取现有 lock，未手填版本、校验和或生成来源。

- Dart：`pubspec.yaml:7` 的 `^3.14.0` 与 `pubspec.lock:822` 的 `>=3.14.0 <4.0.0` 一致。
- Flutter：lock 另要求 `>=3.47.0`（pubspec.lock:823）；manifest 未单独声明 Flutter 版本范围，因此没有相反约束。实际安装的 Dart/Flutter 版本不在本次授权读取文件内，交付环境须满足这两个范围。

## 明确阻塞与交付项

1. **Pigeon 四份双端产物已生成并接入。** `web_host.dart` 与 `local_documents.dart` 的锁定 Pigeon 30.0.4 Dart/Kotlin 输出均在工作区，并由 Compatibility 与 Local Documents 的适配器、Android host 注册和解绑实际消费。Compatibility 控制命令与事件走实例级 Pigeon API；Local Documents 走默认后缀 Pigeon API，复用既有 SAF 操作分发和 pending owner。两条路径均已移除旧 Flutter MethodChannel 监听。插件和 kernel 仍保留各自业务协议；kernel 尚无覆盖双向 RPC 和 session lease 的 Pigeon schema。生成产物当前未纳入 Git 索引，干净检出仍需恢复或生成这四个文件后才能编译相关消费者。P0 执行记录及阶段迁移记录分别见 [P0 执行记录](p0-validation-2026-12-01.md) 与 [第三阶段通道迁移](phase-three-channel-migration.md)。
2. **Android Kotlin 插件配置缺口已闭合。** 已复核 `android/app/build.gradle.kts:4` 显式应用 `org.jetbrains.kotlin.android`，并在 Android/Kotlin 插件之后应用 Flutter 插件；与 `android/settings.gradle.kts:24` 声明的外部 Kotlin 插件 2.4.20、`android/gradle.properties` 的 `android.builtInKotlin=false` / `android.newDsl=false` 配置衔接。原先缺少应用 Kotlin 插件的问题已解除；本项结论来自静态配置核对，未执行 Gradle。
3. **Android 配置基线。** AGP 9.3.1、Gradle wrapper 9.5.0；Java 与 Kotlin 编译目标均为 17。compile/min/target SDK 和 NDK 版本全部委托 Flutter，授权配置中没有其具体数值，交付环境须另行核对实际 Flutter SDK 提供的值。

## 当前 tokenizer 路由状态

模型执行计划与路由规划器支持精确 tokenizer binding。生产调用链为 `NyxApp.tokenizerProvider` → `AppDependencies.tokenizerProvider` → `ChatPage` → `ChatViewModel` → `ChatRouteAllocation.prepare` → `ModelRoutePlanner.resolve`；常规发送、重试、提示预览、插件生成和记忆摘要（由 `ChatViewModel` 创建 `ChatMemorySummary` 并显式传入 provider）路由均使用注入的 provider。`ChatMemorySummary.generate` 和直接创建的 `ChatViewModel` 仍保留 `UnsupportedChatWorldbookTokenizerProvider` 默认值，供脱离应用装配的调用保持明确未支持。当前 pubspec/lock 中没有 tokenizer 引擎依赖，生产源码也没有真实算法或词表实现；应用未注册 binding，因此世界书 `token_budget` 不应用，界面将 Token 数标为未知，不以字符估算代替。

生产扩展边界为宿主提供 `ChatWorldbookTokenizerProvider`，按配置返回 `RegisteredChatWorldbookTokenizerProvider` 注册的 `ModelWorldbookTokenizerBinding`。宿主必须使用本地真实引擎和匹配的词表版本创建 binding，并以完整 `ModelReference`、`ModelConnection` 与 tokenizer ID 绑定；路由器会对每个候选连接重新核验完整连接快照，匹配唯一 binding 才向该候选传入计数器。未匹配或歧义仍保持 unsupported。当前仓库没有可供生产注册的真实 tokenizer 实现，因此默认生产行为仍是预算不应用。

## 接口交接清单

`pigeons/local_documents.dart` 保留 `NyxLocalDocumentsHostApi.saveDocument`，并声明 `pickDocument`、`exportDocument`、`exportPrivateDocument` 和 `importBackup`。这些方法使用 `@asyncCallback`、普通 Platform Channels（`useJni: false`），Kotlin 包名为 `app.nyx.nyx.documents`、错误类为 `LocalDocumentsPigeonError`。小型保存请求仍只含 `suggestedName`、`mimeType`、`Uint8List bytes`，结果为 `saved/cancelled`，正文非空且不超过 8 MiB；新传输入口以 `LocalDocumentRequestScope` 关联操作，并返回 `completed/cancelled/failed`，失败使用固定枚举及可选 `reviewDestination` 恢复提示。系统 URI、授权信息和原始提供方错误不进入领域结果；私有导出路径仅在可信平台适配层之间使用。生成 API 由 Android `LocalDocumentSavePlugin` 注册，`DocumentsPigeonHostApi` 转接既有 SAF dispatcher；Dart `AndroidLocalDocumentAdapter` 消费生成的 host API。生成产物当前未纳入 Git 索引，干净检出需恢复或生成产物后编译消费者。执行记录见 `docs/p0-validation-2026-12-01.md`。

## 当前生产链路对账

- 用量账本：`LocalUsageStatsRepository` 默认经 `DriftDatabaseDriver.openDocumentStore()` 写入 SQLite `usage_stats` 命名空间；旧 `nyx-usage-v1.json` 只作为幂等迁移源。写入/裁剪提交后发布 `UsageStatsChanges`，ViewModel 订阅后重读当前窗口。应用退出排空生产者与账本的记录见 `docs/phase-three-channel-migration.md`。
- 恢复 journal：`RestoreJournal` 持久化 `publishing`、`committed`、`rolledBack` 决议；`LocalBackupRepository` 在恢复发布前创建 journal，并在启动恢复中扫描和重放，未完成恢复保持隔离。该路径已有生产消费者。
- 候选身份：`ChatCandidateIdentity` 为旧记录迁移位置身份、后续新增身份随机且不复用旧下标；`ChatMessageStream` 与 ST 候选窗口通过稳定 `candidateIds` 维护选中候选及对应 variables/`swipe_info`。仍有部分旧 `turns` 操作和兼容脚本使用位置身份，不能据此宣称全仓双轨退场。
- Compatibility 资源：`CompatibilitySurfaceFactory.start` 构造 `CompatibilityResources(startSnapshot, nextMount)` 时注入基于当前 owner、session、epoch、generation 与 mount 的 `isScopeCurrent`；资源 router 在请求时调用 `resourceSessionAdmitted()`，同时要求非关闭状态和已建立原生传输。外网资源仍受显式开关、URL resolver、重定向与缓存策略约束，不再是默认闭包永久返回 `false` 的未接线状态。

## 首行注释与执行记录

初次集成审查快照中，44 个新增自有 Dart/Kotlin 源码文件首行均为中文说明注释，第三方 vendor 资源未按自有源码检查；该计数不是后续全部变更文件的重新扫描结果。初次审查只新增本记录，未修改生产文件、测试、manifest 或 lock，也未运行检查命令。

后续生产收尾已编辑 Dart、Kotlin 与迁移文档，不能再用上述“只新增本记录”概括整轮交付。当前阶段不再运行测试、脚本、分析、格式化、构建、编译和生成；此前 P0 执行记录中的 Node 与部分 Flutter 回归结果保持原样，未改写为通过。未触发手动工作流，未提交或推送。完整边界记录见 [P0 执行记录](p0-validation-2026-12-01.md) 与 [第三阶段通道迁移](phase-three-channel-migration.md)。
