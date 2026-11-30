# 第三阶段通道迁移与手动源码门禁

## 通道切换条件

迁移顺序为：纯 Dart 端口 → Android 适配器 → Pigeon 标准 Platform Channels → Android 宿主。Pigeon DTO 不进入 feature 或领域接口。当前契约固定 `useJni: false`，仅配置 Dart 与 Android Kotlin 输出。

两个 schema 的四份生成产物必须成对存在，并由锁定的 Pigeon 30.0.4 生成：

| 契约输入 | Dart 输出 | Kotlin 输出 |
| --- | --- | --- |
| `pigeons/web_host.dart` | `lib/core/platform/generated/web_host.g.dart` | `android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt` |
| `pigeons/local_documents.dart` | `lib/core/platform/generated/local_documents.g.dart` | `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt` |

四份产物在本轮接线前均缺失。生成产物齐备后，还需同批完成 Dart 调用、Android 注册/解绑、事件回执和错误映射，才切换生产路径。缺少任一端产物时保留有效旧通道，不手写生成文件、不提前导入产物。

现有路径包括：

- 卡片：`AndroidCompatibilityWebHost` 实现 `WebHostPort`，使用 `app.nyx/compatibility_surface/<viewId>`。
- 插件：`LocalPluginRuntime.attach(int viewId)` 使用实例级旧通道。
- 文档：`AndroidLocalDocumentAdapter implements LocalDocumentPort, LocalPrivateDocumentPort` 使用 `app.nyx/local_documents`。
- kernel：继续由现有独立宿主通道承接；源码盘点包含此路径。

## 手动门禁入口

`.github/workflows/phase-three-manual.yml` 仅声明 `workflow_dispatch`。它不增加 push、PR、定时或联动触发器；原有 `ci.yml` 保持原样。工作流进入远端默认分支后，维护者可在 Actions 中选择 **Phase three manual source gates** 和待检查版本手动运行。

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

源码门禁通过说明边界规则和双端生成基线符合配置。迁移交接同时记录具体 Dart 调用文件、Android 注册入口、解绑入口和事件消费函数，确认实际消费者已使用产物。当前最先阻塞字节门禁的是四份生成产物缺失；之后按上述契约接入适配器并核对生产装配。门禁编写阶段没有执行门禁或触发远端工作流；后续生产源码接线与其运行验证状态须分开记录，不能以本文中的接口签名代替验收结果。

### 本轮交付边界（2026-11-30）

- Android 共享 owner、Profile 租约和原生消息桥可在现有实例通道之后被宿主消费；这属于宿主内部实现迁移，不代表 Flutter ↔ Android 已切到 Pigeon。
- `CompatibilitySurfaceFactory` 对 `syncProjection`、`syncScriptState` 仅在 JavaScript 明确返回 `true` 后确认；身份失配、拒绝或超时关闭失配宿主。恢复依靠显式新 generation 启动，不自动重放模型调用、写入或其他副作用。
- `TablesViewModel.markSourceChanged` 会针对已失效的审批 guard 通知界面；仅候选索引变化不单独判为稳定身份失配，但会话 revision、正文、选中 candidate 或租约变化仍按审批契约失效。普通记忆页已经沿 `ChatPage._openSessionMemory` → `ChatViewModel.captureTableExtractionSource` → `ChatTableExtractionSource` → `TablesPage` 交付真实 extractor、guard provider 和 sourceChanges；来源在路由退出或 owner 释放时撤销。`TablesViewModel` 构造器以公开 `extractor:` 参数接收，最终写入继续经过表格仓库 CAS。
- `AndroidCompatibilityWebHost` 与 `LocalPluginRuntime` 通过真实 viewId/完整 scope 暴露可选生命周期、视口及消息能力。仍保留卡片 MethodChannel 与插件 JSON 通道，缺少原生命令的可选操作返回 false，不据接口实现宣称全功能已交付。
- 现代 `/script.request` relay 保留固定允许的业务错误码；`syncProjection` 明确 ACK 后先解除同步重入门，再恢复生命周期协调。不回退重放副作用。
- 恢复发布先完成新代 writer 注册与 shell 切换，再等待旧 shell 的唯一一次 dispose Future，随后关闭旧代 Trash/Usage SQLite owner。关闭失败保留 generation 并向上抛出，重试不重复发布；shell 自身 dispose 失败仍保持冻结，不重复部分销毁。新 shell 构造及未发布代清理包含在失败路径中。
- `chatMessageStreamProvider` 已由 `chatDisplayProjectionProvider` 真实消费，路由订阅将消息、规则、宏上下文和临时推理交给 `ChatDisplayProjection.show`；投影不再持有或直接监听 `ChatViewModel`。不可变消息切片按需从捕获的规范流构造 entries/turns，无关通知不提前复制整段历史；路由先关闭投影订阅再释放容器。其他页面组装仍有 ViewModel 监听，不宣称整页状态完全迁完。限定范围独立静态复核未确认接线问题，不代表运行验证。
- `UsageStatsPage` 的 `didUpdateWidget` 将新 repository 交给 `UsageStatsViewModel.replaceRepository`，清除旧代快照并重读当前时间窗；读取版本同时拒绝旧成功和旧失败，释放后停止通知。可选 `UsageStatsChanges` 已由本地仓库实现，在账本写入/裁剪提交后通知；ViewModel 订阅后重读当前窗口，换仓或释放取消旧订阅，关闭仓库先排空再关通知流。缺报汇总中的零标为未确认，图表保留缺报标识、UTC 请求日及逐日读屏信息；订阅与退出时序仍未运行验证。
- 原生 `StatusHudContribution` 为叶项提供单一标签/值语义，bar 包含进度角色和百分比，分组继续使用原生折叠组件语义；未做 TalkBack 设备验收。备份预览清理仅在删除成功后清空路径，删除失败保留重试引用并撤销可恢复 manifest；已提交恢复不因预览清理失败被报告为未提交。
- 补充生产收尾：`.nyxcard` 原生导出复用显式本地槽位与定位清理，同时保留完整信封、未知扩展和合法 `token/secretDoor` 字段；背景图片操作增加存储可用性准入；正则 isolate 在关闭或握手超时后终止迟到句柄并完成待处理请求，启动失败继续遵守 `RegexFailure` 端口合同；世界书扫描逐消息 trim 后沿既有 U+0001 哨兵分隔；原生插件实例旧通道在 `JSONObject` 前加有界深度检查。以上均为静态修改，未运行验证。
- 集成时撤回了并行结果中新增的 WOFF2 `totalSfntSize` 精确相等限制：该提示值不能替代实际表目录/变换流预算，原有两项有界检查继续保留，不以误拒合法字体作为安全修复。
- 第二批真实消费者收尾：`PersonasViewModel._perform/confirmImport` 不再向已释放模型发布成功，但不回滚已完成保存；正则预览输入变化撤销旧显示，失败分类提供必要重试；开场选择和消息快捷工具恢复 48dp 触区，表格编辑补充目标标签、审批过期/提交错误 live region。模型连接表单、可读导出的规范消息顺序及隐藏合同经静态核对已正确，未重复改写。
- `PluginPackageStorage` 按请求摘要读取索引中保留的版本并复核安装记录身份；可选 `PluginPackageVersionReader` 已由真实仓库实现且由 `ChatPluginPanels` 消费，升级工坊当前版不会把已授权旧摘要偷偷替换为新版，也不再在资产读取前因只查询当前列表跳过旧版。工坊当前版列表与移除/升级 CAS 语义不变，文件读取仍按哈希索引校验。
- 插件模型生成的三条实际入口（原生普通、原生 raw、旧实例 Web 插件面板）均读取当前会话的同一 `PluginSessionPolicy` owner 快照，经 `PluginSessionPolicyEvaluator` 签发精确会话/plugin/digest 凭据，再进入 `PluginModelGenerationScope.authorized`。`pluginGenerationMode` 已随会话 v21 存档、快照、copyWith 与分支持久保留：新会话为 trusted，旧存档/缺字段保留 confirmEachCall，未知存储值为 disabled。真实插件设置页接通信任本会话/每次确认/禁用生成三档，生成期间仍可撤销；保存受 expected/会话代及最终发布检查约束，旧授权在策略切换时立即撤销。trusted 只跳过模型确认，不绕过原插件授权、外网开关或配额。取消/撤销关闭凭据并取消传输，真实 HTTP attempt 仍由原单一租约结算；unknown 在当前额度窗口内阻断后续生成，不计零、不估算。上述只有静态接线证据，尚未验证资费、取消和失败时序。
- Android 系统备份边界补齐：除 manifest 的 `allowBackup=false` 外，`backup_rules.xml` 与 `data_extraction_rules.xml` 对普通及 device-protected 的文档、数据库、共享偏好与应用外部目录均显式排除，设备迁移也不借系统通道复制私有数据；用户迁移走应用内无凭据备份。HTTP 生成失败日志只记录固定分类与状态码，不再输出模型端点域名或未解析的 `retry-after` 响应头。角色编辑器在异步保存期间释放后不返回可导航的成功、不发布错误或通知，也不回滚已提交存储。以上仅静态改动，未执行设备迁移或运行验证。
- 本轮收尾禁止执行测试、构建、编译、分析、格式化和代码生成；因此 Pigeon 产物及其消费者切换不在已完成项中。保留现有通道是避免破坏生产路径，不是对缺失产物的替代验收。
- 执行偏差：此前部分代理运行过临时 Node 检查或现有 Node 回归测试，其中回归夹具未展开新增 Kotlin 模板插值而出现失败。收到停止要求后不再执行；不能将本轮描述为“全部测试通过”或“从未执行任何检查”，也不能以禁止执行为由把失败改记为通过。

### 30 路后的主线集成（2026-11-30，仍仅静态）

30 路任务已结束，其中 29 路返回结果，消息编辑身份任务遇到服务端 524 超时；主线没有重跑整批，而是直接核对该入口并补齐。任务返回数不代表修改数或验收通过数；已有正确实现保持不动。

- 消息菜单与编辑快照捕获规范流中的不可变 `ChatMessageRecord`；同文不同候选、切回旧正文、删除后重建均不能仅凭旧回合 ID/正文通过准入。保留原回合接口，不新增位置 fallback。
- `buildChatHistory` 的规范流组装归回领域层，由 `ChatSession.historyFor` 传入当前流。独立 system/旁白沿原顺序保留，隐藏行继续按既有历史可见性合同排除，MVU 脚本正文剥离不再另写一套。该路径不代表所有旧 turns 操作已退场。核心流另外拒绝旧接口重排已有回合，并校验关联助手候选身份。
- `WorldbookTrial.evaluateAsync` 与生产 `evaluateWorldbooksAsync` 共用异步正则扫描；试算 runner 在单一可取消/超时终止的专用 isolate 中执行匹配，不再衍生孤儿正则 isolate。结果仍不提交计时检查点；缺少真实 tokenizer 时明确未知且不应用 Token 预算，字符数不冒充 Token。
- `ChatTurnPlanner.reply` 不再把 `RegexFailure` 静默当原文改写成功；交给生成 owner 标记 `resourceProcessing`，保留已接收正文。合法规则结果为空白时仍保留正文。trim 宏只在实际使用的非空捕获组上展开；模板 Unicode 转义逐位校验四个十六进制字符。
- 聊天标题切片已由路由容器消费；用量写入通知已接到当前时间窗重读。规则变量动作按单条规则的候选副本提交，任一变量动作失败不发布该规则的部分变量；不据此宣称所有规则副作用组成全局事务。
- 插件实例通道复用共享严格 JSON 预检，JSONObject 前检查 UTF-8 大小、深度与语法；kernel 每次启动绑定 Profile，后台暂停与显式销毁分离。renderer 不自动重放生成或写入；底层销毁异常后的重试仍未闭合。
- 自定义样式的写入冻结与保存中分离，冻结不禁止草稿编辑或用户确认丢弃；人设导入预览期间封闭其他会改变基线的操作。导出不再因未知作者扩展的键名含嵌入定位子串而误拒，但真实资源引用仍校验。资源包系统保存正常返回后若私有暂存清理失败，界面区分“已导出”与“已取消”，明确提示清理缓存，不引导重复导出；系统保存本身失败时优先保留目标核对错误。

**明确未完：** 四份 Pigeon 生成产物和消费者切换；真实 tokenizer 的模型路由注册；剩余 turns/UI 双轨退场；三类宿主业务协议统一；强杀恢复、真实设备、性能及运行验收。插件变量 serialize API 的会话写入 host 接线已在第三批静态收尾中落位，尚未运行验收。本批未执行测试、脚本、分析、格式化、构建、编译或生成，也未改测试、分支、提交或推送。

### 第二批生产收尾：主线已落位（2026-12-01）

- `ChatMessageStream` 按每份不可变消息列表构造稳定 ID → 位置索引，构造校验、回合投影及兼容合并复用索引；新流重建索引，外部消息下标语义保持不变。`MessageApiPlanner.setByStableId/deleteByStableId` 也消费该索引，避免批量稳定 ID 操作重复遍历历史。
- 助手回复正则改写扩张超出正文限额时，生成 runner 保留已接收正文并以 `responseTooLarge/truncated` 收尾，不再跳过改写后发布成功。续写同时计入已有前缀；代写继续使用用户正文限额。
- 临时推理使用按增量失效的字符串快照；同一批增量被多个状态切片读取时复用展开结果，推理仍不落入会话文档。

参考行为定点查阅了 SillyTavern `pr-checks.yml` 的检查隔离、TauriTavern `pr-quality-gate.yml` 的只读权限与超时、Liyuan `ci.yml` 的手动入口，以及 dsh-tavern `dsh-compatibility-checks.yml` 的显式手动选择。Pigeon 标准通道与生成入口核对 Flutter 官方 packages 文档；Dart 文件、进程及 URI API 核对本地 SDK，手动触发语义核对 GitHub Actions 官方文档。

### 第三批交付边界（2026-12-01）

- NyxCard 状态 HUD 诊断按当前会话通过标题栏单一警告按钮进入详情弹窗；加载完成不自动弹窗，也不另增 banner 或布局占位。原生 HUD 基础渲染已交付，TalkBack 设备验收仍未完成。
- 模型目录选择器关闭时调用 `cancelCatalogFetch` 取消当前分页/目录请求；已取得目录保留供再次打开，过期请求结果仍受代际检查约束。
- Anthropic Messages 用量接收 `message_start` 初始 input/cache 快照，并仅在完整响应或带终态 `stop_reason` 的 `message_delta` 确认 output 后提供终态输出及总量；取消或异常不会以初始 output 快照作为最终结算。
- `NyxWebHostView` 记录底层销毁及 Profile 释放结果；`KernelHostView` 通过 `disposeAndWait` 消费完成状态，只有 `DESTROYED` 才归还 kernel session lease，失败保持 retiring 状态。
- 世界书扫描深度按每条规范消息计数，最新消息优先，单条消息 trim 后以哨兵起始并按既定分隔符拼接；不再将消息内部换行当作消息边界。计时与随机种子使用本轮实际发送历史条数，不使用含隐藏、删除或未完成记录的物理消息下标；试跑深度显式转为整数。
- CHARX 导入读取声明的头像与允许的离线素材并托管到应用资源，不保留原始 ZIP 作为可完整恢复档案；导出按托管素材重建所支持内容，不承诺原 ZIP 字节或未采纳条目的完整恢复。
- `SessionVariableWriter.serialize` 已在主线落位，host 的单键写入、chat 变换及 chat/非库角色/message/swipe 作用域替换与变换均接入同会话队列。队列跨 writer 实例共享，最多等待 16 项；入队、执行前后核对租约，撤销移除等待项，同步变换回调重入立即拒绝。准入编辑状态在队列执行时检查，消息与候选身份在入队前固定；持久化仍由原会话 owner 校验 revision 和租约后发布。共享 global/库角色变量继续走原仓库 CAS，不改为会话存储。
- `AndroidCompatibilityWebHost.start` 在发布 loading 和调用原生启动前核对返回实例的完整 scope；旧 scope 不得使较新实例转为 loading/failed。共享适配器暂停/恢复的异步结果也重新核对实例身份。
- 文档适配器的 MIME 与扩展名配对已对齐 Android 保存契约：`application/octet-stream` 对应 `.charx`，`application/zip` 对应 `.nyxcard`。

本批涉及的其余 30 路多数因对应实现已存在于工作区而退出；派发任务数不代表实现数、变更数或验收数。本次仅按现存源码静态定点核对并修正文档，未运行测试脚本、分析、格式化、生成、构建或设备验收。
