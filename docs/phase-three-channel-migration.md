# 第三阶段通道迁移与手动源码门禁

最终对账：2026-12-01。本文保留分阶段合同与交付过程；当前完成项、交付阻塞及验证汇总见 [`phase-three-status.md`](phase-three-status.md)。本次只核对源码、工作树与文档；P0 的已执行结果与后续仅静态修改分别记录。

## 通道切换条件

迁移顺序为：纯 Dart 端口 → Android 适配器 → Pigeon 标准 Platform Channels → Android 宿主。Pigeon DTO 不进入 feature 或领域接口。当前契约固定 `useJni: false`，仅配置 Dart 与 Android Kotlin 输出。

两个 schema 的四份生成产物必须成对存在，并由锁定的 Pigeon 30.0.4 生成：

| 契约输入 | Dart 输出 | Kotlin 输出 |
| --- | --- | --- |
| `pigeons/web_host.dart` | `lib/core/platform/generated/web_host.g.dart` | `android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt` |
| `pigeons/local_documents.dart` | `lib/core/platform/generated/local_documents.g.dart` | `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt` |

四份产物已由锁定的 Pigeon 30.0.4 生成，目前均存在于工作树，且有对应的 Dart 调用、Android 注册/解绑、事件回执和错误映射；四份文件均未被 Git 跟踪。当前 CI 未配置比较前生成基线，手动 Pigeon job 还会先检查产物存在性；干净检出无法取得这些生成文件，产物纳入版本控制或可复现交付步骤仍待完成。具体接线与历史执行结果见 `docs/p0-validation-2026-12-01.md`。Compatibility 与 Local Documents 不再注册旧 Flutter MethodChannel 监听；插件和 kernel 仍使用各自业务协议。

现有路径包括：

- 卡片：`AndroidCompatibilityWebHost` 实现 `WebHostPort`，调用实例级 Pigeon 控制与事件 API；Android `CompatibilityPigeonHost` 将命令转交同一视图内部业务分发器，并以 MethodChannel.Result 作为内部回调容器，不注册 Flutter MethodChannel。
- 插件：`LocalPluginRuntime.attach(int viewId)` 使用实例级业务 MethodChannel，承载插件自己的启动、存储、生成和事件协议。
- 文档：`AndroidLocalDocumentAdapter implements LocalDocumentPort, LocalPrivateDocumentPort` 使用默认后缀 Pigeon API；Android Pigeon host 复用一个 SAF pending owner，旧 `app.nyx/local_documents` 监听已移除。
- kernel：`KernelHostPlatform` 与 `KernelHostView` 通过 `app.nyx/kernel_host/<viewId>` MethodChannel 承载 `start/send/close/receive/closed` 双向 RPC、scope 和 session lease。现有 Pigeon schema 没有等价合同，迁移需先新增覆盖这些语义的 schema 并接通双端；源码中未找到 `KernelSessionMount` 的生产挂载调用，当前实现链仍保留。

## 手动门禁入口

`.github/workflows/phase-three-manual.yml` 仅声明 `workflow_dispatch`，该文件不增加 push、PR、定时或联动触发器。后续静态集成已另行扩展 `ci.yml` 为 Flutter、Node、Kotlin、Android APK 与 Pigeon 五个 job；不能再将整个 CI 描述为“保持原样”。手动工作流进入远端默认分支后，维护者可在 Actions 中选择 **Phase three manual source gates** 和待检查版本手动运行。

工作流使用只读仓库权限，不持久保存 checkout 凭据，不上传 artifact，不缓存工程、生成目录或依赖。只读取选中版本的仓库源码和依赖元数据，不接触设备、应用私有文档、模型连接或会话数据。手动执行会下载 Flutter SDK；Pigeon job 通过 `flutter pub get --enforce-lockfile` 解析锁定依赖，不接受锁文件更新。两个 job 均不运行测试、分析器、格式化命令或 Android 构建。

本地入口供维护者在允许执行对应门禁后使用：

```sh
dart --disable-dart-dev tool/phase_three_source_inventory.dart inventory
dart --disable-dart-dev tool/phase_three_source_inventory.dart ports
dart --disable-dart-dev tool/phase_three_source_inventory.dart pigeon
```

脚本从自身所在目录定位工程根，不依赖调用方的当前目录。退出码 `0` 表示该命令完成，`1` 表示检查失败，`64` 表示参数无效。输出只包含固定状态码、源码相对路径和计数，不输出源码正文、原始异常或生成器进程日志。

### `inventory`：源码位置盘点

递归列出 `lib/` 与 Android Kotlin 源文件数量、Dart 平台消息符号所在文件及四份产物是否存在。不执行依赖解析、生成或门禁。产物显示 `missing` 是盘点结果，命令不因此失败；迁移验收必须使用下述两个门禁。

### `ports`：源码级边界检查

从四个入口递归检查所有本地 `import`、`export`、`part` 和条件 URI：

- `lib/core/platform/web_host_port.dart`
- `lib/core/platform/web_host_lifecycle.dart`
- `lib/core/platform/local_document_port.dart`
- `lib/core/storage/database_driver_port.dart`

端口依赖闭包仅允许列明的纯 Dart SDK 库及当前使用的 `package:crypto/crypto.dart`。Flutter、`dart:io`、`dart:ui`、其他未经审查的第三方包和生成 DTO 都会失败。端口闭包出现消息通道符号也会失败。

检查全部 `lib/`：`MethodChannel`、`EventChannel`、`BasicMessageChannel`、`PlatformViewsService`、`BinaryMessenger`、`StandardMessageCodec` 只允许出现在 `lib/core/platform/`；生成 DTO 导入也只允许留在该适配层。新增依赖必须先审查并更新脚本允许项。源码符号检查基于词法盘点，排除注释及字符串正文；它检查传输边界，不替代类型分析、消费者注册核对或运行行为验证。

源码树中的符号链接、缺少的端口依赖及无法读取的源码按失败处理。边界 job 独立于 Pigeon job，缺产物不会跳过端口检查。

### `pigeon`：双端原始字节检查

1. 首先要求两份输入和四份现有产物均为非空普通文件；缺产物直接失败。远端 job 在安装 SDK、解析依赖前也执行该预检。
2. 核对 `pubspec.lock` 与本机已解析 Pigeon 包的版本均为 `30.0.4`，缺少 `.dart_tool/package_config.json` 或未解析 Pigeon 都失败。
3. 将两份 schema、pubspec 和锁文件复制到全新系统临时目录，复制 package config 并将包根 URI 固定为绝对 URI。使用已解析 Pigeon 的 `bin/pigeon.dart` 直接调用 Dart，不通过 `dart run` 隐式解析依赖。
4. 仅在临时目录生成 schema 指定的四份产物，逐字节比较工作区基线；不统一换行、不格式化、不忽略生成头。任何端缺失、生成失败或字节漂移都返回失败。
5. `finally` 删除临时目录。工作区产物不被覆盖，进程输出不写入日志或 artifact。

脚本拒绝额外语言输出、重定向输出、版权头路径及 JNI/FFI 生成配置；当前门禁只覆盖表中的 Dart/Kotlin 标准通道。需要扩展 schema 输出时同步审查这项限制。

## 接线消费者契约

### Dart 端口

卡片启动保留 `WebHostPort.start(WebHostScope scope, {...})`。可选共享能力按类型检查发现，消费者不另建第二套启动抽象：

```dart
void setLifecycleHandler(WebHostInstance instance, WebHostLifecycleHandler? handler);
Future<bool> suspend(WebHostInstance instance);
Future<bool> resume(WebHostInstance instance);
Future<void> disposeInstance(WebHostInstance instance);
Future<bool> updateViewport(WebHostInstance instance, WebHostViewport viewport);
void setMessageHandler(WebHostInstance instance, WebHostMessageHandler? handler);
Future<bool> dispatchMessage(WebHostMessage message);
```

业务消息处理器为 `Future<Object?> Function(WebHostMessage message, WebHostMessageLease? lease)`。接收、异步完成和最终提交均核对完整 scope、文档及请求租约；插件将原 `sessionEpoch/run` 映射为 `epoch/generation`，实例标识由可信宿主分配。

文档适配器保留现有端口的 `pickFile({required List<String> extensions, required int maxBytes})`、`saveDocument({required String suggestedName, required String mimeType, required Uint8List bytes})`、`saveBackup({required String sourcePath, required String suggestedName})`、`pickBackup({required String destinationPath})`。系统 URI 和授权信息停留在适配层，取消与失败分别映射到端口结果和类型化异常。

### Pigeon 控制与事件

以 `pigeons/web_host.dart` 为签名权威：

- `NyxWebHostControlApi`：`getCapabilities()`、`start(WebHostStartRequest)`、`stop(WebHostScopeMessage)`、`syncProjection(WebHostProjectionRequest)`、`syncScriptState(WebHostScopeMessage, String, String)`、`setBackgroundScriptsActive(WebHostScopeMessage, bool)`、`dispatchScriptEvent(WebHostScopeMessage, WebHostScriptDeliveryMessage)`、`rebuildFrame(WebHostScopeMessage, String)`、`destroyFrame(WebHostScopeMessage, String)`、`setViewportHeight(WebHostScopeMessage, double)`、`measureFrame(WebHostScopeMessage, String)`、`completeScriptRequest(WebHostScriptReplyMessage)`、`cancelScriptRequest(WebHostScriptCancellationRequest)`。
- `NyxWebHostEventChannelApi.events()`：事件流绑定名与控制 API 的 `messageChannelSuffix` 对应同一个原始实例名，通过生成器提供的 `instanceName` 传入。
- `NyxLocalDocumentsHostApi`：`saveDocument(LocalDocumentSaveRequest)`、`pickDocument(LocalDocumentRequestScope, LocalDocumentPickRequest)`、`exportDocument(LocalDocumentRequestScope, LocalDocumentSaveRequest)`、`exportPrivateDocument(LocalDocumentRequestScope, LocalDocumentPrivateExportRequest)`、`importBackup(LocalDocumentRequestScope, LocalDocumentBackupImportRequest)`。文档 API 在同一引擎使用默认空后缀。

Kotlin 实现与 Dart 调用的实际生成签名须以同批生成结果为准。后台 TaskQueue 只负责入口预检；WebView、Profile、事件 sink 与租约状态回到主线程处理，再次校验身份后提交。引擎解绑须撤销未完成操作、关闭流和注销 API。

### Android 统一宿主与 JS 桥

实例所有权入口为 `NyxWebHostView.create(context: Context, profileLease: NyxWebProfileLease?, configure: (WebView) -> Unit): NyxWebHostView`；宿主使用 `setActive(active: Boolean)`、`postToView(action: (WebView) -> Unit): Boolean` 和 `dispose()` 管理。Profile 绑定必须早于任何加载和配置，底层销毁后才归还租约。

消息桥入口为 `NyxWebMessageBridge.install(view, jsObjectName, sessionId, epoch, generation, allowedOrigins, allowedMethods, isSessionCurrent, onRequest)`；回调签名为 `(Request, Reply) -> Unit`。业务负载从 `Request.params` 原样传入处理器，通过 `Reply.success(resultJson)` 或 `Reply.fail(error)` 回执。外层请求标识不能覆盖业务负载中的 `requestId`、`requestLeaseId` 或 `documentLeaseId`。

所有接线继续保留精确 HTTPS origin、主帧身份、外网开关、会话 epoch/generation、文档及请求租约、授权和配额。默认可信策略不提升任意 iframe 的桥接权限。

## 接线完成的证据

源码门禁通过说明边界规则和双端生成基线符合配置。迁移交接同时记录具体 Dart 调用文件、Android 注册入口、解绑入口和事件消费函数，确认实际消费者已使用产物。当前源码接线与门禁结果以本文末尾的 Pigeon 更新及 `docs/p0-validation-2026-12-01.md` 为准；历史门禁编写阶段没有执行门禁或触发远端工作流，后续生产源码接线与运行验证仍分别记录。

### 本轮交付边界（历史记录：2026-11-30）

- Android 共享 owner、Profile 租约和原生消息桥可在现有实例通道之后被宿主消费；这属于宿主内部实现迁移，不代表 Flutter ↔ Android 已切到 Pigeon。
- `CompatibilitySurfaceFactory` 对 `syncProjection`、`syncScriptState` 仅在 JavaScript 明确返回 `true` 后确认；身份失配、拒绝或超时关闭失配宿主。恢复依靠显式新 generation 启动，不自动重放模型调用、写入或其他副作用。
- `TablesViewModel.markSourceChanged` 会针对已失效的审批 guard 通知界面；仅候选索引变化不单独判为稳定身份失配，但会话 revision、正文、选中 candidate 或租约变化仍按审批契约失效。普通记忆页已经沿 `ChatPage._openSessionMemory` → `ChatViewModel.captureTableExtractionSource` → `ChatTableExtractionSource` → `TablesPage` 交付真实 extractor、guard provider 和 sourceChanges；来源在路由退出或 owner 释放时撤销。`TablesViewModel` 构造器以公开 `extractor:` 参数接收，最终写入继续经过表格仓库 CAS。
- `AndroidCompatibilityWebHost` 与 `LocalPluginRuntime` 通过真实 viewId/完整 scope 暴露可选生命周期、视口及消息能力。Plugin JSON 通道仍承载插件业务协议；缺少原生命令的可选操作返回 false，不据接口实现宣称全功能已交付。
- 现代 `/script.request` relay 保留固定允许的业务错误码；`syncProjection` 明确 ACK 后先解除同步重入门，再恢复生命周期协调。不回退重放副作用。
- 恢复发布先完成新代 writer 注册与 shell 切换，再等待旧 shell 的唯一一次 dispose Future，随后关闭旧代 Trash/Usage SQLite owner。关闭失败保留 generation 并向上抛出，重试不重复发布；shell 自身 dispose 失败仍保持冻结，不重复部分销毁。新 shell 构造及未发布代清理包含在失败路径中。
- `chatMessageStreamProvider` 已由 `chatDisplayProjectionProvider` 真实消费，路由订阅将消息、规则、宏上下文和临时推理交给 `ChatDisplayProjection.show`；投影不再持有或直接监听 `ChatViewModel`。不可变消息切片按需从捕获的规范流构造 entries/turns，无关通知不提前复制整段历史；路由先关闭投影订阅再释放容器。其他页面组装仍有 ViewModel 监听，不宣称整页状态完全迁完。限定范围独立静态复核未确认接线问题，不代表运行验证。
- `UsageStatsPage` 的 `didUpdateWidget` 将新 repository 交给 `UsageStatsViewModel.replaceRepository`，清除旧代快照并重读当前时间窗；读取版本同时拒绝旧成功和旧失败，释放后停止通知。可选 `UsageStatsChanges` 已由本地仓库实现，在账本写入/裁剪提交后通知；ViewModel 订阅后重读当前窗口，换仓或释放取消旧订阅，关闭仓库先排空再关通知流。缺报汇总中的零标为未确认，图表保留缺报标识、UTC 请求日及逐日读屏信息；订阅与退出时序仍未运行验证。
- 原生 `StatusHudContribution` 为叶项提供单一标签/值语义，bar 包含进度角色和百分比，分组继续使用原生折叠组件语义；未做 TalkBack 设备验收。备份预览清理仅在删除成功后清空路径，删除失败保留重试引用并撤销可恢复 manifest；已提交恢复不因预览清理失败被报告为未提交。
- 补充生产收尾：`.nyxcard` 原生导出复用显式本地槽位与定位清理，同时保留完整信封、未知扩展和合法 `token/secretDoor` 字段；背景图片操作增加存储可用性准入；正则 isolate 在关闭或握手超时后终止迟到句柄并完成待处理请求，启动失败继续遵守 `RegexFailure` 端口合同；世界书扫描逐消息 trim 后沿既有 U+0001 哨兵分隔；原生插件实例旧通道在 `JSONObject` 前加有界深度检查。以上均为静态修改，未运行验证。
- 集成时撤回了并行结果中新增的 WOFF2 `totalSfntSize` 精确相等限制：该提示值不能替代实际表目录/变换流预算，原有两项有界检查继续保留，不以误拒合法字体作为安全修复。
- 第二批真实消费者收尾：`PersonasViewModel._perform/confirmImport` 不再向已释放模型发布成功，但不回滚已完成保存；正则预览输入变化撤销旧显示，失败分类提供必要重试；开场选择和消息快捷工具恢复 48dp 触区，表格编辑补充目标标签、审批过期/提交错误 live region。模型连接表单、可读导出的规范消息顺序及隐藏合同经静态核对已正确，未重复改写。
- `PluginPackageStorage` 按请求摘要读取索引中保留的版本并复核安装记录身份；可选 `PluginPackageVersionReader` 已由真实仓库实现且由 `ChatPluginPanels` 消费，升级工坊当前版不会把已授权旧摘要偷偷替换为新版，也不再在资产读取前因只查询当前列表跳过旧版。工坊当前版列表与移除/升级 CAS 语义不变，文件读取仍按哈希索引校验。
- 插件模型生成的三条实际入口（原生普通、原生 raw、旧实例 Web 插件面板）均读取当前会话的同一 `PluginSessionPolicy` owner 快照，经 `PluginSessionPolicyEvaluator` 签发精确会话/plugin/digest 凭据，再进入 `PluginModelGenerationScope.authorized`。`pluginGenerationMode` 已随会话 v21 存档、快照、copyWith 与分支持久保留：本阶段记录的新会话默认值曾为 trusted；当前源码的新会话与旧存档/缺字段均为 confirmEachCall，未知存储值为 disabled。真实插件设置页接通信任本会话/每次确认/禁用生成三档，生成期间仍可撤销；保存受 expected/会话代及最终发布检查约束，旧授权在策略切换时立即撤销。trusted 只跳过模型确认，不绕过原插件授权、外网开关或配额。取消/撤销关闭凭据并取消传输，真实 HTTP attempt 仍由原单一租约结算；unknown 在当前额度窗口内阻断后续生成，不计零、不估算。上述只有静态接线证据，尚未验证资费、取消和失败时序。
- Android 系统备份边界补齐：除 manifest 的 `allowBackup=false` 外，`backup_rules.xml` 与 `data_extraction_rules.xml` 对普通及 device-protected 的文档、数据库、共享偏好与应用外部目录均显式排除，设备迁移也不借系统通道复制私有数据；用户迁移走应用内无凭据备份。HTTP 生成失败日志只记录固定分类与状态码，不再输出模型端点域名或未解析的 `retry-after` 响应头。角色编辑器在异步保存期间释放后不返回可导航的成功、不发布错误或通知，也不回滚已提交存储。以上仅静态改动，未执行设备迁移或运行验证。
- 本历史阶段收尾禁止执行测试、构建、编译、分析、格式化和代码生成；其后 Pigeon 产物及消费者已在独立 P0 阶段完成生成与接线，见 `docs/p0-validation-2026-12-01.md`。
- 执行偏差：此前部分代理运行过临时 Node 检查或现有 Node 回归测试，其中回归夹具未展开新增 Kotlin 模板插值而出现失败。收到停止要求后不再执行；不能将本轮描述为“全部测试通过”或“从未执行任何检查”，也不能以禁止执行为由把失败改记为通过。

### 30 路后的主线集成（历史记录：2026-11-30，仍仅静态）

30 路任务已结束，其中 29 路返回结果，消息编辑身份任务遇到服务端 524 超时；主线没有重跑整批，而是直接核对该入口并补齐。任务返回数不代表修改数或验收通过数；已有正确实现保持不动。

- 消息菜单与编辑快照捕获规范流中的不可变 `ChatMessageRecord`；同文不同候选、切回旧正文、删除后重建均不能仅凭旧回合 ID/正文通过准入。保留原回合接口，不新增位置 fallback。
- `buildChatHistory` 的规范流组装归回领域层，由 `ChatSession.historyFor` 传入当前流。独立 system/旁白沿原顺序保留，隐藏行继续按既有历史可见性合同排除，MVU 脚本正文剥离不再另写一套。该路径不代表所有旧 turns 操作已退场。核心流另外拒绝旧接口重排已有回合，并校验关联助手候选身份。
- `WorldbookTrial.evaluateAsync` 与生产 `evaluateWorldbooksAsync` 共用异步正则扫描；试算 runner 在单一可取消/超时终止的专用 isolate 中执行匹配，不再衍生孤儿正则 isolate。结果仍不提交计时检查点；缺少真实 tokenizer 时明确未知且不应用 Token 预算，字符数不冒充 Token。
- `ChatTurnPlanner.reply` 不再把 `RegexFailure` 静默当原文改写成功；交给生成 owner 标记 `resourceProcessing`，保留已接收正文。合法规则结果为空白时仍保留正文。trim 宏只在实际使用的非空捕获组上展开；模板 Unicode 转义逐位校验四个十六进制字符。
- 聊天标题切片已由路由容器消费；用量写入通知已接到当前时间窗重读。规则变量动作按单条规则的候选副本提交，任一变量动作失败不发布该规则的部分变量；不据此宣称所有规则副作用组成全局事务。
- 插件实例通道复用共享严格 JSON 预检，JSONObject 前检查 UTF-8 大小、深度与语法；kernel 每次启动绑定 Profile，后台暂停与显式销毁分离。renderer 不自动重放生成或写入；底层销毁异常后的重试仍未闭合。
- 自定义样式的写入冻结与保存中分离，冻结不禁止草稿编辑或用户确认丢弃；人设导入预览期间封闭其他会改变基线的操作。导出不再因未知作者扩展的键名含嵌入定位子串而误拒，但真实资源引用仍校验。资源包系统保存正常返回后若私有暂存清理失败，界面区分“已导出”与“已取消”，明确提示清理缓存，不引导重复导出；系统保存本身失败时优先保留目标核对错误。

**明确未完：** 真实 tokenizer 的生产实现与注册；剩余 turns/UI 双轨退场；三类宿主业务协议统一；KernelSessionMount 的产品入口决策；强杀恢复、真实设备、性能及运行验收。`ChatRouteAllocation` 已把可注册的 tokenizer provider 传给 `ModelRoutePlanner`；应用仍使用默认 `UnsupportedChatWorldbookTokenizerProvider`，真实 token budget 不应用，字符数不冒充 Token。插件变量 serialize API 的会话写入 host 已接入统一队列；`vars.replace` 的 chat 分支传递活动请求撤销信号。当前消息 presenter 已把插件 `messageInlineCard` 槽位挂到可见的开场与助手消息，槽位读取本会话 registry 贡献并按来源消息/候选筛选；`messageInlineCard` 仍没有内置插件声明者，需由获准注册该槽位的插件发布贡献。本批仅静态修改，未执行测试、脚本、分析、格式化、构建、编译或生成，也未改测试、分支、提交或推送。

### 第二批生产收尾：主线已落位（历史记录：2026-12-01）

- `ChatMessageStream` 按每份不可变消息列表构造稳定 ID → 位置索引，构造校验、回合投影及兼容合并复用索引；新流重建索引，外部消息下标语义保持不变。`MessageApiPlanner.setByStableId/deleteByStableId` 也消费该索引，避免批量稳定 ID 操作重复遍历历史。
- 助手回复正则改写扩张超出正文限额时，生成 runner 保留已接收正文并以 `responseTooLarge/truncated` 收尾，不再跳过改写后发布成功。续写同时计入已有前缀；代写继续使用用户正文限额。
- 临时推理使用按增量失效的字符串快照；同一批增量被多个状态切片读取时复用展开结果，推理仍不落入会话文档。

参考行为定点查阅了 SillyTavern `pr-checks.yml` 的检查隔离、TauriTavern `pr-quality-gate.yml` 的只读权限与超时、Liyuan `ci.yml` 的手动入口，以及 dsh-tavern `dsh-compatibility-checks.yml` 的显式手动选择。Pigeon 标准通道与生成入口核对 Flutter 官方 packages 文档；Dart 文件、进程及 URI API 核对本地 SDK，手动触发语义核对 GitHub Actions 官方文档。

### 第三批交付边界（2026-12-01）

- NyxCard 原生诊断按当前会话通过标题栏单一警告按钮进入详情弹窗；加载完成不自动弹窗，也不另增 banner 或布局占位。状态 HUD 节点诊断和 rulePack 禁用诊断共用此入口；原生 HUD 基础渲染已交付，TalkBack 设备验收仍未完成。
- 模型目录选择器关闭时调用 `cancelCatalogFetch` 取消当前分页/目录请求；已取得目录保留供再次打开，过期请求结果仍受代际检查约束。
- Anthropic Messages 用量接收 `message_start` 初始 input/cache 快照，并仅在完整响应或带终态 `stop_reason` 的 `message_delta` 确认 output 后提供终态输出及总量；取消或异常不会以初始 output 快照作为最终结算。
- `NyxWebHostView` 记录底层销毁及 Profile 释放结果；`KernelHostView` 通过 `disposeAndWait` 消费完成状态，只有 `DESTROYED` 才归还 kernel session lease，失败保持 retiring 状态。
- 世界书扫描深度按每条规范消息计数，最新消息优先，单条消息 trim 后以哨兵起始并按既定分隔符拼接；不再将消息内部换行当作消息边界。计时与随机种子使用本轮实际发送历史条数，不使用含隐藏、删除或未完成记录的物理消息下标；试跑深度显式转为整数。
- CHARX 导入读取声明的头像与允许的离线素材并托管到应用资源，不保留原始 ZIP 作为可完整恢复档案；导出按托管素材重建所支持内容，不承诺原 ZIP 字节或未采纳条目的完整恢复。
- `SessionVariableWriter.serialize` 已在主线落位，host 的单键写入、chat 变换及 chat/非库角色/message/swipe 作用域替换与变换均接入同会话队列。队列跨 writer 实例共享，最多等待 16 项；入队、执行前后核对租约，撤销移除等待项，同步变换回调重入立即拒绝。准入编辑状态在队列执行时检查，消息与候选身份在入队前固定；持久化仍由原会话 owner 校验 revision 和租约后发布。共享 global/库角色变量继续走原仓库 CAS，不改为会话存储。
- `AndroidCompatibilityWebHost.start` 在发布 loading 和调用原生启动前核对返回实例的完整 scope；旧 scope 不得使较新实例转为 loading/failed。共享适配器暂停/恢复的异步结果也重新核对实例身份。
- 文档适配器的 MIME 与扩展名配对已对齐 Android 保存契约：`application/octet-stream` 对应 `.charx`，`application/zip` 对应 `.nyxcard`。

本批涉及的其余 30 路多数因对应实现已存在于工作区而退出；派发任务数不代表实现数、变更数或验收数。本次仅按现存源码静态定点核对并修正文档，未运行测试脚本、分析、格式化、生成、构建或设备验收。

### API 契约静态集成补记（2026-12-01）

- `CompatibilitySurface` 的消息、视口及释放调用使用具名的 `WebHostMessagePort`、`WebHostViewportPort`、`WebHostLifecyclePort` 类型绑定，不在基础 `WebHostPort` 上调用可选方法；不支持可选能力的宿主继续使用原有路径。
- 表格提交与撤销绑定 `SqliteAtomicBatchStore` 后调用原子批次；不将批次方法塞入数据库连接创建端口，也不改变不支持批次的存储兼容路径。用量变更订阅、应用代生命周期及资源私有文件导出同样通过对应能力类型绑定。
- `DatabaseDriverPort` 继续仅创建文档连接，快照仍是独立的 `SqliteSnapshotCapability`。备份 worker 在创建暂存目录前取得该能力；不支持时抛出既有 `unavailable` 分类，不退回活动库。没有为旧 sqflite 驱动伪造快照实现。
- 聊天 HUD 移除外层 `ConstrainedBox` 的无效 `const`，约束值仍为常量，不改变 HUD 布局或增加占位。
- 当时 Kotlin CI 使用 Android unit-test 任务 `:app:testDebugUnitTest`，未注册既有 `object main` 检查的专用入口。后续 P0 已在 `android/app/build.gradle.kts` 注册 `:app:runKotlinJvmChecks`，当前 `ci.yml` 调用这一任务；P0 记录本地五个 JVM main 通过及 `:app:compileDebugKotlin` 退出码 0，未构建 APK。当前没有远端 CI 执行结果。
- 当时表格夹具的 record 缺少 `sourceCandidateId/sourceSessionRevision`，部分入口也未提供 `captureApprovalGuard`。后续 P0 已对齐现有夹具签名，最新全量分析记录为 0 errors；表格行为回归是否通过仍需以具体执行结果为准，不能由签名修正推断。

以上为 2026-12-01 API 契约静态集成时的阶段记录；其历史状态由下方最新执行记录更新。

### NyxCard v1 四层能力合同（2026-12-01）

NyxCard v1 是只读原生状态呈现与受限规则包，不是嵌入式脚本运行时。各层的当前合同如下：

| 层 | 当前生产职责 | v1 可宣称能力 | 不由该层授予的能力 |
| --- | --- | --- | --- |
| 文档信封与包 | `nyxcard_document_codec.dart` 校验 `format=nyxcard`、`version=1`、严格 JSON、8 MiB 文档及 16 层深度；`nyxcard_package_codec.dart` 只读 `card.json`、固定托管封面及 `assets` 声明素材 | 已校验的 v1 文档和有界被动素材可导入；原生导出按净化合同重建受支持条目 | 不运行未知扩展，不保留原 ZIP 字节或未声明条目 |
| 原生蓝图与解码 | `nyx_card_native_codec.dart` 解码 `statusHud` 与 `rulePack`；蓝图负责预算后的条件、模板和变量投影 | HUD 的 `value/bar/badge/text` 及一级 `group`；最多 24 个 HUD 节点、128 个模板标量、32 KiB 标量快照、单值 512 runes、渲染项 1,024 runes；规则仅 `beforeSend`、`afterReply`，字段/条件/动作有界 | HUD 限制于当前 chat 变量投影，不接包内素材或交互写入；未知 HUD 节点仅产生诊断并跳过；未支持规则事件/动作会禁用 rulePack 并产生诊断，其他有效 HUD 仍可显示；不运行卡片脚本 |
| 会话授权与规则消费 | `chat_page.dart` 从当前角色文档装配固定 HUD release；`ChatRuleEvaluation` 从会话规则仓库选取规则，空会话配置仍覆盖卡片默认包 | HUD 只读读取当前会话 chat 变量投影并受 `variables.read`、`ui.render` 等权限约束；规则结果走现有提示组装和候选状态提交路径 | 不支持 HUD 读取其他变量作用域、写入状态或绑定原生包素材；`events.subscribe` 不等于任意规则事件已接线，也不授予生成请求或网络请求 |
| HUD 插槽与呈现 | `nyx_card_native_plugin_adapter.dart` 将白名单投影发布到 `chatStatusHud`；`StatusHudContribution` 负责 Flutter 控件和语义 | 文本、数值、进度条、徽标、一级分组和折叠；HUD 写入和刷新服从宿主租约 | UI 控件不是动作/脚本执行器；TalkBack 静态语义不等于 Android 设备验收 |

`rulePack` 的真实聊天执行目前消费 `beforeSend` 提示贡献及变量覆盖，以及成功回复后的 `afterReply` 变量动作；`emitNotice`、`requestGeneration`、其余事件和规则引擎总提示 token budget 不属于当前 NyxCard 聊天合同。无效或超出受支持范围的 `rulePack` 会在保留 HUD 的同时停用，并通过原生诊断弹窗说明。native export 可保留结构合规但运行时不解释的公开字段；该数据保留不构成运行支持 claim。

### Pigeon 接线状态更新（2026-12-01）

- Pigeon 30.0.4 的 Dart/Kotlin 四份生成产物已存在；Pigeon 字节门禁与纯 Dart ports 门禁结果见 `docs/p0-validation-2026-12-01.md`。
- Compatibility 的 Android 控制命令、帧测量、脚本请求及撤销事件均经实例级 Pigeon API/事件流传输；`CompatibilityPigeonHost` 复用内部业务分发器，不再创建实例 MethodChannel。JavaScript prompt 仍用于旧式 WebView 握手和兼容消息传输，不是 Flutter MethodChannel 回退。
- Local Documents Dart 使用 Pigeon，Android 复用同一 SAF pending owner；旧 `app.nyx/local_documents` MethodChannel 监听已移除。
- Plugin 仍由 `LocalPluginRuntime` 与 `LocalPluginViewFactory` 的实例 MethodChannel 承载业务协议；其宿主已使用共享 `NyxWebHostView`。Kernel 仍保留独立的生产 host 通道及 session lease，亦使用共享 WebView owner。共享底座不等于三类业务协议统一。
- `WebHostLifecyclePort`、`WebHostViewportPort`、`WebHostMessagePort` 是可选能力；Android 适配器没有接通的操作仍按既有 unsupported 语义处理。iframe 文档票据、后台脚本票据及 request/document lease 继续承担各自身份和授权职责，当前记录不宣称可移除票据。
- 最近 P0 执行结果与未通过/超时的既有回归列于 `docs/p0-validation-2026-12-01.md`；该记录更新了历史“四份产物缺失”状态。此后静态收敛移除了 Compatibility 和 Local Documents 的 Android 旧 Flutter MethodChannel 监听；本轮未追加测试、分析、构建、代码生成或设备验收结果。

### 当前迁移状态与保留边界（2026-12-01）

- **本地生成与交付阻塞**：四份 Pigeon 产物在工作树存在且有生产消费者，但均未跟踪；本地 P0 字节门禁通过不解决干净检出的基线缺失。当前 CI 配置有 Flutter、Node、Kotlin、Android APK、Pigeon 五个 job，未取得远端执行结果。
- **已切换**：Compatibility 控制、帧测量、脚本请求与撤销事件使用实例级 Pigeon API/事件流；本地文档继续由 Pigeon 驱动同一 SAF owner。两端不再注册旧 Android MethodChannel 监听。Compatibility WebView 仍可用 JavaScript prompt 承载旧页面握手及兼容业务消息，该协议不属于 Flutter 通道。
- **插件宿主**：`NyxWebHostView` 已统一 WebView/Profile 所有权，但插件启动、存储、生成及事件由 `LocalPluginRuntime` 与 `LocalPluginViewFactory` 保持独立协议。`ActivityPlatformViews` 包装插件工厂以统一 Activity 脱离时的视图释放；直接改用工厂便捷注册会绕过此跟踪，不作机械合并。
- **Kernel**：Dart `KernelHostPlatform` 与 Android `KernelHostView` 仍通过专用实例通道承载 `start/send/close/receive/closed` RPC、scope 和 session lease。现有 Pigeon schema 无等价合同；迁移需覆盖双向消息和销毁归还语义。`KernelSessionMount` 当前仅找到声明，未找到生产 widget tree 挂载点。
- **WebHost 可选端口**：Compatibility 实际消费 lifecycle observer、dispose、viewport 和定向消息；Plugin 消费 viewport 与消息接口，生命周期的 suspend/resume 无原生方法映射，按 unsupported 返回 false。接口实现不代表每个宿主都支持所有可选操作。
- **iframe 身份**：文档身份与脚本请求各有独立租约，涵盖重挂载撤销、请求结算、超时与迟到回执。当前没有 Pigeon/宿主路径同时保留其消费顺序与撤销语义的替代实现，因此保留这些租约。
- **NyxCard v1**：无效或不支持的 `rulePack` 产生诊断并停用，同时保留有效 HUD；具体规则触发与动作边界见四层合同。设备级强杀、SAF 中断、renderer、TalkBack、外接键盘、暗色对比及 D2D 验收等待用户授权执行。
