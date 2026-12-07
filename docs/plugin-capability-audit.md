# 插件公开能力与架构接线记录

更新于 2026-12-08。本清单记录当前工作树中的公开能力、生产所有者、插件装配与本轮验证结果。设备栏保留各能力的实际执行状态。

## 固定参考

| 项目 | 本地归档 | 固定提交与对照面 |
| --- | --- | --- |
| SillyTavern | `E:/Project/yetan-learning-archive/SillyTavern` | `06bde939fb1e9c4c8d8641d810f0a916b5bce127`，扩展、事件、生成、变量与资源入口 |
| 酒馆助手 | `E:/Project/yetan-learning-archive/JS-Slash-Runner` | `fed115be39bad0f033823c890dd4e9744f479783`，`@types/function`、`@types/iframe` 的公开声明 |
| DSH | `E:/Project/yetan-learning-archive/dsh-tavern` | `f480b3c5b454241e7cf6f3918e40ca00f6427cb2`，聊天、工具与扩展调用边界 |

使用归档分析接口与行为。Nyx 的外部 ESM 入口为 `activate(ctx)`，公开门面为 `ctx.sdk`。酒馆助手包负责把旧全局 API 映射到 Nyx SDK。

## 当前生产装配

`lib/features/plugins/` 提供 SDK、注册表、脚本桥、安装仓库与执行宿主。八项预装包位于 `plugins/bundled/`，打包为 `assets/plugins/bundled/*.tpg`，通过真实安装版本仓库加载。`app_bundled_plugins.dart` 保存当前工件摘要、默认状态和可信升级来源。

应用作用域运行 manifest 声明的 `applicationImportEntry`，在导入操作前发布导入器。新会话保存当前启用安装的默认授权快照。会话作用域核对已落盘授权、工坊启用状态、精确摘要、能力与依赖版本范围后启动脚本。默认 `BuiltinNativePluginCatalog` 为空。酒馆格式、助手和 MVU 的生产实现来自三项独立配置、可卸载的 TPG 包。

原生格式解析、会话、资源、变量、规则与存储由本体业务提供。未知交换格式交给已注册导入器转换，再由本体解码与校验。停用、卸载、依赖或授权变化会撤销所属注册、脚本文档租约与沙箱连接。

历史酒馆 Dart 源码保留在工程中，数据层继续承担旧存档迁移。当前预设读取通过 `migrateStPresetOrders` 升级历史顺序数据，发送与编辑消费通用预设模型。

## 能力矩阵

生产状态描述公开入口到业务消费者的调用路径。

| 能力 | Nyx 公开路径与当前实现 | 生产状态 | Android 设备证据 |
| --- | --- | --- | --- |
| 安装、启动、停用、卸载、升级 | TPG 包仓库、可信预装目录、运行时与激活提交 | 预装和外部包使用同一真实安装仓库，保留用户启停状态与卸载墓碑 | 待执行 |
| 应用导入器 | `applicationImportEntry`、`extensions.registerImporter` | 原生解析后查询注册表，导入结果携带有效期并由宿主再次校验 | 待执行 |
| 生命周期与事件 | SDK events、会话租约、文档 generation／注册 token | 注册、替换、失败回滚与撤销共同约束发布和消费者 | 待执行 |
| 会话插件授权 | `ChatPluginAuthorization`、持久授权基线与执行控制器 | 新会话和设置变更保存授权后准入，按精确 digest 与能力运行，工坊停用及依赖失效撤销实例 | 待执行 |
| 依赖版本准入 | `PluginVersion`、`runnableInDependencyOrder` | 应用导入、会话授权、宿主与 SDK 协调共用版本范围判断，缺失、版本不符或循环阻止所属依赖链运行 | 待执行 |
| 消息与候选身份 | SDK chat、会话宿主、消息与候选身份校验 | 既有读写入口保留 | 待执行 |
| 提示词管线 | SDK prompt、提示词扩展、注入 ledger | 既有顺序与一次性注入语义保留 | 待执行 |
| 生成与取消 | `generation.requestRawDetailed/streamRaw`、会话生成 controller | 文本增量、工具调用和结构化终态分别传递，提供取消令牌与任务，模型协议分支显式校验结构化选项 | 待执行 |
| 变量与回放投影 | `extensions.registerReplyVariableProjection` | Dart 接口及外部 JSON 声明式描述接通，同步投影由宿主编译执行 | 待执行 |
| 规则导入解释 | `extensions.registerRuleImportInterpreter` | 文本块／节点解释接入现有规则领域层，结果原子校验并附诊断 | 待执行 |
| 静态 HUD 来源 | `extensions.registerStatusHudSource` | 外部 JSON 描述接入现有蓝图校验与安全模板子集 | 待执行 |
| 卡运行时与可见表面 | `registerCardRuntime`、`buildSurface`、现有 runtime pool | 通用 SDK 表面适配器接通，注册或租约变化清除旧内容 | 待执行 |
| 独立脚本沙箱 | `extensions.registerScriptSandbox`、`openScriptSandbox` | 提供者按协议注册，连接绑定插件、会话、卡片与沙箱身份 | 待执行 |
| 静态文档处理 | `NyxScriptSandboxStaticDocuments`、`onStaticDocument` | 原生消息 ID、索引和候选映射到展示帧，助手核对三者后生成 HTML/CSS，SDK 读取与处理结果共用逐调用租约，卡片作者脚本使用独立授权 | 待执行 |
| 共享变量与静态刷新 | `ChatVariableScope.contentRevision`、`variables.changed`、`sandboxContentChanges` | 共享变量缓存发布后递增版本，会话宿主发布变更事件，静态沙箱重新读取。编辑返回和恢复前台时刷新当前变量 | 待执行 |
| HTML 与内部交互 | `NyxHtmlContent`、受限 HTML 承载组件 | Android 独立 WebView 文档承载受限 HTML | 待执行 |
| 无 UI 执行 | Dart execution controller／manager、Android runtime manager | 会话持有执行实例，可见 UI 按需附着 | 待执行 |
| 网络请求 | SDK network、`PluginNetworkTransport`、HTTP 数据实现 | 组合根显式注入，会话宿主核对租约与取消状态后委托 | 待执行 |
| 表格审阅 | SDK tables、表格功能 service 与审阅组件 | 表格功能持有具体审阅服务与界面 | 待执行 |
| 插件间发现及直接调用 | `nyx.plugins.list/get/waitFor/connect/registerService/call` | 同会话已激活服务目录，注册身份固定、取消／时限／环检查及有界 JSON RPC | 待执行 |
| 世界书／正则／预设正文 | `resources.catalog/list/get/create/update/delete` | 默认持久化会话覆盖，显式 global 交共享目录所有者，正文与目录修订 CAS 约束提交，update 可同时核对 expectedSessionRevision | 待执行 |
| 当前人设／模型／角色 | `resources.currentPreset/currentPersona/currentModel/currentCharacter` | 返回当前会话生效投影，角色文本修改写会话覆盖 | 待执行 |
| 原生卡状态展示 | `characters.documents.presentation`、`ui.register` | 原生业务完成 HUD 投影，`nyx_status_hud` 包读取文档字节并登记展示，事件驱动刷新 | 待执行 |
| 异步自定义宏 | `nyx.macros.register/unregister/expand` | 复用提示词处理目录及注册租约，命名空间、有界调用／输出和总时限 | 待执行 |
| 插件私有结构化记录 | `nyx.records.read/get/put/remove` | 复用私有存储与备份，集合修订和仓库 CAS 防止丢失更新 | 待执行 |
| 弹窗及通知 | `ui.popup/notify/clearNotices` | 插件交互服务及组合根注入，提交前检查当前会话和租约 | 待执行 |

外部同步扩展的描述、限额、默认值及失败处理见 `native-plugin-public-extensions.md`。merge-patch 协议提供通用 JSON 变量更新。MVU 运算符由使用同一公开注册接口的 MVU 包定义。

生产助手通过 `runtime-bridge.js` 装配作者 API，经 `public-dispatch.js` 进入公开 SDK。五项 `importRaw*`、全局正则有序集合替换、显示格式化与指定楼层刷新已补齐生产接线。`resource-client.js` 的 `missingContracts` 只保留当前原生模型或所有权契约不提供的能力：头像写入与托管 URI、角色与世界书的跨所有者原子提交、部分世界书设置与人设字段、角色正则启用设置，以及删除角色时同步删除聊天。不可用项仍明确报错，不将参数静默丢弃或伪装成功。旧 Dart Slash 执行器已随退役目录删除；`triggerSlash`／`triggerSlashWithResult`、`/send`、`/trigger` 的 pipe 与原子语义尚未迁移（P1），当前不提供，也不在核心硬编码酒馆命令。

## 所有权与生产入口

### 公共扩展

- `lib/features/plugins/domain/extensions/nyx_plugin_extensions.dart` 定义 Dart 公开贡献类型。
- `lib/features/plugins/domain/services/nyx_plugin_sdk.dart` 提供 SDK 注册与既有权限／租约门面。
- `lib/features/plugins/domain/services/plugin_domain_extension_bindings.dart` 约束会话发布、注册身份与撤销。
- `lib/features/plugins/data/services/nyx_declarative_extensions.dart` 将有界同步 JSON 描述编译为现有领域处理器。
- `lib/features/plugins/data/services/nyx_plugin_script_bridge_extensions.dart` 与 `assets/plugins/nyx-sdk.js` 将外部 ESM 描述接入同一注册目录。
- `plugins/bundled/nyx-tavern-mvu/index.js` 通过 `nyx.extensions` 注册投影、导入解释和 HUD 来源，生产从真实 TPG 安装版本加载；旧 Dart 实现已从仓库删除。

### 业务所有者与页面协调

- `lib/features/native_card_plugins/presentation/services/native_card_session_contribution.dart` 持有原生卡清单、蓝图、规则授权、诊断与卡内 ESM。`app.dart` 通过 `sessionContributionFactory: NativeCardSessionContribution.new` 注入此实现。
- `lib/features/stories/presentation/services/chat_session_contribution.dart` 定义 ChatPage 使用的通用会话贡献接口，组合根装配具体实现。
- `lib/features/stories/presentation/services/chat_sdk_card_surface_runtime.dart` 提供通用卡表面适配器，复用现有 runtime pool，并检查异步结果的 host、runtime、generation 与注册 token。
- `lib/features/stories/presentation/view_models/chat_plugin_generation_controller.dart` 持有插件生成委托与取消。
- `lib/features/plugins/data/services/http_plugin_network_transport.dart` 持有 HTTP 客户端与请求执行，组合根负责生产注入。
- `lib/features/tables/presentation/services/table_plugin_service.dart`、`widgets/table_plugin_draft_review.dart` 提供表格服务与审阅界面。
- `lib/features/chat_resources/domain/services/native_preset_compatibility.dart` 提供默认预设编辑与角色选择。`preset_order_projection.dart` 按精确 owner 或显式默认组生成请求投影，并应用生成触发条件。
- `lib/features/stories/presentation/services/chat_plugin_resource_service.dart` 将完整资源文档适配到现有目录及会话正文覆盖，资源投影复用目录所有者。
- 助手包通过 `public-dispatch.js` 和 `preset-variables.js` 解释 `preset` 变量，以公开 `resources.currentPreset` 和 `resources.update` 读写当前会话预设正文。没有 `stSource.document` 时省略该作用域。`scopeOwners.preset` 和 `presetCatalogRevision` 标识当前预设及目录版本，脚本镜像据此识别同沙箱内的切换，提交通过 `expectedScopeOwner` 与 `expectedPresetCatalogRevision` 复核目标。变量数值进入脚本时使用 JavaScript Number，超出安全整数范围的原文整数可能在读取时舍入。`preset-source-json.js` 对等于原 Number 投影的提交数值沿用原数字 token，对不同数值按新 Number 生成 token，并沿用其他未修改字段的原文片段。变量及幂等操作回执保存在同一文档，回执身份包含插件 ID 与安装摘要。提交同时携带资源、目录及会话修订，保存回传实际会话修订。宿主提供可选的通用会话作用域端口与工厂。
- `plugins/bundled/nyx-tavern-helper/scoped-variables.js` 将 script 变量与单调修订、幂等回执一起保存到当前公开角色脚本的 `data` 和 `nyx_variable_state`。脚本树替换复用同一校验器并维护变量修订；导入到另一角色后保留 data，但不继承原角色的回执身份。script owner 为 `script:<characterId>:<id>`。extension 变量使用公开 `sharedDocuments.list/replace`，宿主按插件 ID 与 namespace 隔离的共享原子文档持久化；不按会话、角色或安装摘要分区，升级不会清空值。未创建的 extension 使用空对象、修订 0 和稳定 owner `extension:<id>`。共享文档纳入插件备份校验与恢复。
- `NyxPluginResourceCollectionPorts`、脚本桥和 JS SDK 提供 `resources.replaceCollection`。当前支持 regex/global，目录所有者以一次有序集合 CAS 替换 global 来源子集，保留其他来源、默认选择和未修改规则的真实修订；空数组显式清空。
- `NyxPluginImportPorts` 和 `imports.raw` 将文件交给真实内置解析器及有效注册的导入器。角色保存到角色库；聊天创建同角色的新会话而不切换当前会话；资源默认保存会话正文，显式 global 才追加共享目录。解析完成和最终发布时均重验会话及导入器租约。
- `NyxPluginDisplayOperationPorts` 提供 `display.format/refresh`。格式化复用有超时边界的正则匹配器及只读宏上下文；刷新失效真实显示缓存、重跑投影并通知显示消费者，不改写消息原文。
- 助手本地 schema 注册由 `getVariables`、变量写入和聚合读取实际消费，使用 schema 的 parse/default/transform 结果，并拒绝异步或无效结果。schema 错误不先污染乐观镜像；作用域 owner 替换清理对应注册，不把预设切换误用于独立 extension owner。
- `lib/features/plugins/domain/services/nyx_plugin_macros.dart`、`nyx_plugin_records.dart` 分别复用提示词处理目录和私有仓库 CAS。
- `lib/features/plugins/domain/services/plugin_interaction_service.dart` 与 `presentation/services/flutter_plugin_interaction_service.dart` 提供可取消交互契约和页面注入的 Flutter 展示，卡片沙箱通过同一服务交互。
- `lib/features/stories/data/services/native_chat_protocol_codec.dart`、`native_chat_response_parser.dart` 编解码真实模型协议的结构化请求、工具调用与供应商响应块，插件作者控制执行和后续请求。
- 角色编辑页接收外层页面与路由注入的文件选择回调。聊天脚本通过受保护提交修改本会话角色三字段覆盖。

### 执行与界面

- `lib/core/platform/local_plugin_execution_manager.dart`、`local_plugin_runtime.dart` 为 Dart 执行实例与可见 surface 使用同一 runtime 身份。
- `lib/features/stories/presentation/view_models/chat_plugin_execution_controller.dart` 在会话中创建、同步和释放执行实例。
- `lib/features/stories/domain/services/chat_plugin_authorization.dart` 核对工坊启用状态、授权摘要、能力和依赖闭包。`presentation/view_models/chat_plugin_grants.dart` 持有已落盘授权基线，协调默认候选选择与保存后准入。
- `lib/features/plugins/domain/models/plugin_version.dart` 提供安装与运行准入共用的版本范围判断。`installationDependencyAcceptsVersion` 处理安装清单的映射约束和历史 ID 列表。
- `android/app/src/main/kotlin/app/nyx/nyx/plugins/LocalPluginRuntimeManager.kt`、`LocalPluginRuntime.kt` 管理 Android 执行所有权、引擎／Activity 生命周期与通道。
- `LocalPluginView.kt` 向既有会话执行实例附着可见 UI。
- `SandboxHtmlView.kt` 与 `lib/features/plugins/presentation/widgets/plugin_sandbox_html.dart` 承载受限 HTML 内容。

## 实施结果

- [x] 公开投影、规则解释和 HUD 来源扩展，统一激活、替换、失败回滚和撤销。
- [x] 外部 ESM 包可提交不依赖包 ID 的声明式描述。
- [x] 原生卡专用装配移回功能所有者，ChatPage 使用通用贡献接口。
- [x] HTML 使用真实受限文档，并接入统一内容承载路径。
- [x] 执行与界面生命周期在 Dart／Android 两侧分离。
- [x] MVU 使用公开扩展注册接口。
- [x] 网络、生成、表格实现归明确所有者，宿主负责会话协调。
- [x] 预设经通用领域数据和服务进入发送链，角色文件选择由外层注入。
- [x] 八项预装包通过真实 TPG 安装仓库运行，应用导入和会话执行分别按生命周期启动。
- [x] HUD 由普通 `nyx_status_hud` 包通过公开 SDK 读取和注册。
- [ ] 任意外部包从安装到升级／卸载的设备完整闭环。
- [ ] Android WebView 实际交互、无 UI 执行、会话切换和撤销验收。
- [x] 通用跨插件发现／RPC 门面已完成源码接线，设备双包交互待验。
- [x] 会话资源正文与显式全局编辑、当前上下文只读口。
- [x] 异步自定义宏、私有结构化记录及原生交互门面。

## 本次补齐的验证状态

上述追加接线已实际检查：`flutter analyze lib tool` 0 错误、0 警告、6 条 info；63 个 JS 文件 `node --check` 通过；8 个 TPG 由打包工具重新生成，ZIP 成员与源码一致、目录摘要与历史摘要一致，重复打包 0 差异；生产源码 `git diff --check` 通过。设备交互、安装升级和沙箱运行时行为仍未验收。

## 上次已记录的验证结果

以下为原清单记录的 2026 年 12 月 8 日统一检查结果，保留作为基线记录；本次没有重跑。

| 检查 | 结果 |
| --- | --- |
| `dart analyze lib` | 0 error、0 warning、1 info。信息为 `chat_view_model.dart:211` 的 `prefer_initializing_formals` |
| JS 语法检查，覆盖 SDK 与预装包入口及模块 | 61 个文件通过，包含 preset-variables.js、preset-source-json.js |
| 预装 TPG 打包与工件核验 | 8 包源码与 ZIP 成员逐字节一致，manifest、可信目录与摘要一致，重复打包结果一致 |
| Android `:app:compileDebugKotlin --offline --console=plain` | `BUILD SUCCESSFUL in 2s` |
| 生产源码 `git diff --check` | 通过，Git 提示工作树换行转换 |
| 测试文件指纹 | 470 个文件与本轮起点一致 |

测试工作由用户负责。该表仅为历史基线，不代表本次新增接线已验证。2026-12-08 晚些时候已按用户要求删除全部自动化测试与退役 Dart 插件目录，测试指纹不再作为门禁。

设备验收范围包括纯逻辑包执行、HTML 点击及导航限制、卡表面更新、两个会话同时启用同一包、候选切换与停止／续写、生成取消、激活中途失败、旧文档重载、同 ID 注册替换，以及停用或卸载后的句柄和异步结果失效。设备执行结果待用户记录。
