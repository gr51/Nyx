# 第三阶段当前状态

更新时间：2026-12-01。以下状态依据当前生产源码、调用点和工作区文件静态对账；历史执行结果见 [`p0-validation-2026-12-01.md`](p0-validation-2026-12-01.md)，通道合同见 [`phase-three-channel-migration.md`](phase-three-channel-migration.md)。

## 已接通的生产路径

| 能力 | 当前状态与生产消费者 |
| --- | --- |
| WebView 统一 owner 与 Profile 租约 | Compatibility、Plugin、Kernel 均从 `NyxWebHostView` 创建/释放视图，并按各自会话绑定 Profile。Compatibility 的 `CompatibilitySurfaceFactory.start` 调用 `NyxWebHostView.create(context, profileLease, configure)`；Kernel 和 Plugin 也消费对应 owner。Profile 删除失败会保留 `PROFILE_RELEASE_FAILED_RETAINED` 与租约记录。 |
| 现代消息桥与资源路由 | Plugin 和 Kernel 接入 `NyxWebMessageBridge.install(..., isSessionCurrent, onRequest)`；Compatibility 在现代桥支持时使用同一桥，明确 `UNSUPPORTED` 才用受控 prompt 传输。Compatibility 资源由 `CompatibilitySurfaceFactory` 注入真实 scope 闭包，经 `CompatibilityResources.resourceSessionAdmitted()` 逐请求校验当前 owner、session/epoch/generation、mount、关闭状态及 transport。外网仍受显式开关、URL resolver、请求校验与共享缓存预算约束。 |
| Pigeon WebHost | `AndroidCompatibilityWebHost` 使用 `NyxWebHostControlApi(messageChannelSuffix: '$viewId')` 和 `events(instanceName: _bindingName)`；Android `CompatibilityPigeonHost` 注册同后缀 API，并转交 `dispatchCommand`、请求回执/取消及事件流。Compatibility 已移除旧 Flutter MethodChannel 监听。 |
| Pigeon Local Documents | `AndroidLocalDocumentAdapter` 使用 `NyxLocalDocumentsHostApi`；Android `LocalDocumentSavePlugin` 注册 host，`DocumentsPigeonHostApi` 转接既有 SAF dispatcher 和 pending owner。旧 `app.nyx/local_documents` MethodChannel 监听已移除。 |
| 用量账本 | 默认 `LocalUsageStatsRepository` 使用 `DriftDatabaseDriver.openDocumentStore()`，将请求记录写入 SQLite `usage_stats` 命名空间；旧 `nyx-usage-v1.json` 是幂等迁移源。写入/裁剪后通过 `UsageStatsChanges` 通知真实 ViewModel 刷新。 |
| 恢复 journal | `LocalBackupRepository` 的恢复与启动恢复路径调用 `RestoreJournal.begin/scan`；journal 持久记录发布、提交或回滚方向，worker 重放该决议，未完成恢复继续阻止写入者解冻。 |
| 候选稳定身份 | `ChatCandidateIdentity` 为旧候选首次物化身份并为新增候选分配不复用位置下标的身份；`ChatMessageStream`、候选窗口和 ST mapper 消费 `candidateIds`，同步维护候选、variables 与 `swipe_info` 的映射。 |
| 插件生成授权与配额 | 原生普通/raw 生成及 Web 插件生成接入当前会话策略 evaluator 与真实配额结算；新会话及旧存档缺字段均为逐次确认，未知档位禁用。授权撤销和会话策略更新会使旧授权失效。 |

## 产物状态与明确阻塞

- Pigeon 30.0.4 的四份 Dart/Kotlin 文件目前都在工作区，且有实际 Dart/Android 消费者：
  - `lib/core/platform/generated/web_host.g.dart`
  - `lib/core/platform/generated/local_documents.g.dart`
  - `android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt`
  - `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt`
- 四份生成文件均未被 Git 跟踪（`git status` 为 `??`）；工作树已有产物，干净检出缺少生成基线。当前 CI 未配置比较前生成基线，手动 Pigeon job 在依赖解析前即检查产物存在性；因此代码接线已完成，产物可复现交付仍阻塞。需将正确生成产物纳入版本控制，或同步调整为可复现的生成与校验流程。禁止手写替代生成文件。
- Kernel 继续由 `KernelHostPlatform` 与 `KernelHostView` 使用独立双向 RPC 通道。当前 Pigeon schema 没有覆盖 `start/send/close/receive/closed`、完整 scope 与 session lease 的等价合同；迁移前须先补齐并接线该合同。`KernelSessionMount` 仅找到组件声明，尚无生产 widget tree 挂载点，产品入口仍待决策。
- tokenizer provider 由 `NyxApp` 经 `AppDependencies`、`ChatPage` 与 `ChatViewModel` 注入生产聊天路由；发送、重试、提示预览、插件生成和记忆摘要（由生产 `ChatViewModel` 创建 `ChatMemorySummary` 并显式传入 provider）共用模型候选精确匹配。`ChatMemorySummary.generate` 与直接创建的 `ChatViewModel` 默认仍使用 `UnsupportedChatWorldbookTokenizerProvider`。仓库依赖和源码没有真实 tokenizer 引擎/词表，故世界书 Token 预算不应用、Token 数按未知显示；生产扩展需由宿主使用本地引擎构造 binding 并注入 `RegisteredChatWorldbookTokenizerProvider`，完整边界见 [集成记录](integrations-2026-11-30.md#当前-tokenizer-路由状态)。
- Compatibility、Plugin、Kernel 共用 WebView 底座，但业务协议仍分立。Plugin 的可选 suspend/resume 没有原生操作映射，按 unsupported 返回 `false`；接口声明不代表该能力可用。
- `turns` 仍供部分聊天操作与历史 UI 使用；兼容脚本也保留位置化 swipe 身份，规范流尚未成为所有消费端唯一接口。
- `LocalPluginViewFactory` 仍是独立宿主工厂。原始 CHARX ZIP 不作为回收站档案保留，恢复范围是已托管封面与已接纳离线素材。

## 关键消费者契约

Pigeon WebHost 与 Local Documents 的生成 API、当前 Dart/Android 消费者以 `phase-three-channel-migration.md` 的“Pigeon 控制与事件”及源码为准。共享能力保持现有精确签名：

```dart
void setLifecycleHandler(WebHostInstance instance, WebHostLifecycleHandler? handler);
Future<bool> suspend(WebHostInstance instance);
Future<bool> resume(WebHostInstance instance);
Future<void> disposeInstance(WebHostInstance instance);
Future<bool> updateViewport(WebHostInstance instance, WebHostViewport viewport);
void setMessageHandler(WebHostInstance instance, WebHostMessageHandler? handler);
Future<bool> dispatchMessage(WebHostMessage message);
```

兼容原生消息桥的请求消费者为 `(Request, Reply) -> Unit`；业务读取 `Request.params` 完整负载，通过 `Reply.success(resultJson)` 或 `Reply.fail(error)` 回执。Compatibility 资源 owner 已消费的闭包签名为 `(String, Long, Long) -> Boolean`，校验 session、epoch、generation 当前性。

所有宿主继续核验精确 origin、主帧身份、外网开关、会话 epoch/generation、文档与请求租约、授权和配额；默认可信策略不提升任意 iframe 的桥权限。

## 验证记录

下表汇总 [`p0-validation-2026-12-01.md`](p0-validation-2026-12-01.md) 已记录的本地执行结果，保留其时间与范围。后续移除旧通道监听等静态修改尚无新增运行结果。

| 项目 | 最近记录的结果 | 状态判定 |
| --- | --- | --- |
| 全量 `flutter analyze --no-pub` | 退出码 1；0 errors、0 warnings、7 infos | 编译错误已清零，分析命令未通过 |
| ports 与 Pigeon 字节门禁 | 均退出码 0；纯 Dart 端口 11 文件、四份生成产物逐字节一致 | P0 本地通过；不解决产物未跟踪的交付阻塞 |
| Kotlin JVM 与 Kotlin 生产编译 | `:app:runKotlinJvmChecks` 五个既有 main 通过；`:app:compileDebugKotlin` 退出码 0 | P0 本地通过；未构建 APK |
| 本地文档 Flutter 回归 | 两份现有测试文件合计 42 项通过 | 该范围 P0 本地通过 |
| Node 回归 | 9 文件中 3 通过、6 失败；162 项中 113 通过、49 失败 | 未通过 |
| Plugins / Core / Compatibility Flutter 回归 | 分别出现注入预期不符、`PathExistsException`、旧 MethodChannel mock 等失败；Compatibility 27 项失败 | 未通过；本次未重跑 |
| Stories Flutter 回归 | 超过 10 分钟后停止；停止前 837 项通过、115 项失败 | 已有失败且执行未完成 |
| 其余 125 个 Flutter 测试 | 执行超时，无最终退出码；后续只对代码卫生定向复查，9 项通过 | 批次无最终通过结果，卫生检查单项通过 |
| 远端 CI | `ci.yml` 已配置 Flutter、Node、Kotlin、Android APK、Pigeon 五个 job；手动工作流独立存在 | 未取得执行结果；配置存在不等于已通过 |
| APK、设备与性能验收 | P0 未构建 APK；强杀恢复、SAF 中断、renderer、TalkBack、外接键盘、暗色对比及 D2D 等未完成设备验收 | 待用户执行 |

本次仅进行源码、消费者、产物存在性、Git 跟踪状态及文档差异的静态对账。未运行测试、分析器、格式化、构建、编译或代码生成。历史失败、超时和中止均保持原状态；阶段未达到全量验证通过。
