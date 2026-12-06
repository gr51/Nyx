# 插件公开能力与架构整合验收

审查日期：2026-12-05。本清单区分生产接线、源码检查、构建与设备行为证据；对照固定的本地归档版本，不将源码接通等同于完整上游兼容。

## 固定参考

| 项目 | 本地归档 | 固定提交与对照面 |
| --- | --- | --- |
| SillyTavern | `E:/Project/yetan-learning-archive/SillyTavern` | `06bde939fb1e9c4c8d8641d810f0a916b5bce127`；扩展、事件、生成、变量与资源入口 |
| 酒馆助手 | `E:/Project/yetan-learning-archive/JS-Slash-Runner` | `fed115be39bad0f033823c890dd4e9744f479783`；`@types/function`、`@types/iframe` 的公开声明 |
| DSH | `E:/Project/yetan-learning-archive/dsh-tavern` | `f480b3c5b454241e7cf6f3918e40ca00f6427cb2`；聊天、工具与扩展调用边界 |

使用归档分析接口与行为，不复制其源码、角色卡或资产。Nyx 的外部 ESM 入口为 `activate(ctx)`，公开门面为 `ctx.sdk`；此接口与旧酒馆全局 API 分别定义。

## 能力矩阵

“生产已接通”表示公开入口到生产消费者有调用路径；设备栏只记录实际执行证据。

| 能力 | Nyx 公开路径与当前实现 | 生产状态 | Android 设备证据 |
| --- | --- | --- | --- |
| 安装、启动、停用、卸载、升级 | 包仓库、运行时目录、脚本桥与激活提交 | 既有链路保留；需任意外部包走完整闭环 | 待执行 |
| 生命周期与事件 | SDK events、会话租约、文档 generation／注册 token | 注册、替换、失败回滚与撤销共同约束发布和消费者 | 待执行 |
| 消息与候选身份 | SDK chat、会话宿主、消息与候选身份校验 | 既有读写入口保留 | 待执行 |
| 提示词管线 | SDK prompt、提示词扩展、注入 ledger | 既有顺序与一次性注入语义保留 | 待执行 |
| 生成与取消 | `generation.requestRawDetailed/streamRaw`、会话生成 controller | 分离文本增量与工具调用／结构化终态；公开取消令牌与任务，模型协议分支显式拒绝不支持的结构化选项 | 待执行 |
| 变量与回放投影 | `extensions.registerReplyVariableProjection` | Dart 接口及外部 JSON 声明式描述已接通；同步投影不调用异步脚本 | 待执行 |
| 规则导入解释 | `extensions.registerRuleImportInterpreter` | 文本块／节点解释接入现有规则领域层，结果原子校验并附诊断 | 待执行 |
| 静态 HUD 来源 | `extensions.registerStatusHudSource` | 外部 JSON 描述接入现有蓝图校验与安全模板子集 | 待执行 |
| 卡运行时与可见表面 | `registerCardRuntime`、`buildSurface`、现有 runtime pool | 通用 SDK surface adapter 接通，注册或租约变化清除旧内容 | 待执行 |
| HTML 与内部交互 | `NyxHtmlContent`、受限 HTML 承载组件 | Android 独立 WebView 文档；不经 Markdown，不注入宿主 SDK | 待执行 |
| 无 UI 执行 | Dart execution controller／manager、Android runtime manager | 会话持有执行实例，UI 借用实例，不靠隐藏 PlatformView 维持执行 | 待执行 |
| 网络请求 | SDK network、`PluginNetworkTransport`、HTTP 数据实现 | 组合根显式注入，会话宿主保留租约／取消检查并委托 | 待执行 |
| 表格审阅 | SDK tables、表格功能 service 与审阅组件 | 宿主不再持有具体审阅 UI | 待执行 |
| 插件间发现及直接调用 | `nyx.plugins.list/get/waitFor/connect/registerService/call` | 同会话已激活服务目录，注册身份固定、取消／时限／环检查及有界 JSON RPC | 待执行 |
| 世界书／正则／预设正文 | `resources.catalog/list/get/create/update/delete` | 默认持久化会话覆盖，显式 global 交共享目录所有者；双修订 CAS 与真实消费者接线 | 待执行 |
| 当前人设／模型／角色 | `resources.currentPreset/currentPersona/currentModel/currentCharacter` | 当前会话生效投影，模型凭据与角色脚本／路径不外露；角色文本修改仅写会话覆盖 | 待执行 |
| 异步自定义宏 | `nyx.macros.register/unregister/expand` | 复用提示词处理目录及注册租约，命名空间、有界调用／输出和总时限 | 待执行 |
| 插件私有结构化记录 | `nyx.records.read/get/put/remove` | 复用现有私有存储与备份，集合修订和仓库 CAS 防止丢失更新，不冒充 SQL 数据库 | 待执行 |
| 弹窗及通知 | `ui.popup/notify/clearNotices` | 插件交互服务及组合根注入，旧租约不能完成或写入新会话；拒绝选项不静默改选 | 待执行 |

外部同步扩展的描述、限额、默认值及失败处理见 `native-plugin-public-extensions.md`。其 merge-patch 协议提供通用 JSON 变量更新；完整 MVU 运算符仍由使用同一公开注册接口的 MVU 插件负责。

## 所有权与生产入口

### 公共扩展

- `lib/features/plugins/domain/extensions/nyx_plugin_extensions.dart`：Dart 公开贡献类型。
- `lib/features/plugins/domain/services/nyx_plugin_sdk.dart`：SDK 注册与既有权限／租约门面。
- `lib/features/plugins/domain/services/plugin_domain_extension_bindings.dart`：会话发布、注册身份与撤销约束。
- `lib/features/plugins/data/services/nyx_declarative_extensions.dart`：有界同步 JSON 编译，不持有独立会话状态，不执行脚本回调或正则表达式。
- `lib/features/plugins/data/services/nyx_plugin_script_bridge_extensions.dart` 与 `assets/plugins/nyx-sdk.js`：外部 ESM 描述到同一注册目录的接线。
- `lib/features/mvu_plugin/mvu_native_plugin.dart`：通过 `nyx.extensions` 注册投影、导入解释和 HUD 来源。

### 业务所有者与页面协调

- `lib/features/native_card_plugins/presentation/services/native_card_session_contribution.dart`：原生卡清单、蓝图、规则授权、脚本状态与专属面板的功能所有者。
- `lib/features/stories/presentation/services/chat_session_contribution.dart`：ChatPage 使用的通用会话贡献接口；组合根装配具体实现。
- `lib/features/stories/presentation/services/chat_sdk_card_surface_runtime.dart`：通用卡表面适配器，复用现有 runtime pool；检查异步结果的 host、runtime、generation 与注册 token。
- `lib/features/stories/presentation/view_models/chat_plugin_generation_controller.dart`：插件生成委托与取消所有者。
- `lib/features/plugins/data/services/http_plugin_network_transport.dart`：HTTP 客户端与请求执行所有者；组合根负责生产注入。
- `lib/features/tables/presentation/services/table_plugin_service.dart`、`widgets/table_plugin_draft_review.dart`：表格服务与审阅界面。
- `lib/features/chat_resources/domain/services/preset_compatibility.dart`：预设兼容领域接口；具体 ST 兼容实现留在 data 层。
- `lib/features/stories/presentation/services/chat_plugin_resource_service.dart`：完整资源文档到现有目录／会话正文覆盖的适配；资源投影复用目录所有者，不在 SDK 里重写预设解释器。
- `lib/features/plugins/domain/services/nyx_plugin_macros.dart`、`nyx_plugin_records.dart`：分别复用提示词处理目录和现有私有仓库 CAS；不建立独立提示词系统或数据库。
- `lib/features/plugins/domain/services/plugin_interaction_service.dart` 与 `presentation/services/flutter_plugin_interaction_service.dart`：可取消交互契约和页面注入的 Flutter 展示；兼容卡脚本走同一服务。
- `lib/features/stories/data/services/native_chat_protocol_codec.dart`、`native_chat_response_parser.dart`：真实模型协议的结构化请求、工具调用与供应商响应块编解码；插件作者控制执行和后续请求。
- 角色编辑页接收文件选择回调，由外层页面与路由注入；聊天脚本只通过受保护提交修改本会话角色三字段覆盖。

### 执行与界面

- `lib/core/platform/local_plugin_execution_manager.dart`、`local_plugin_runtime.dart`：Dart 执行实例与可见 surface 使用同一 runtime 身份。
- `lib/features/stories/presentation/view_models/chat_plugin_execution_controller.dart`：会话创建／同步／释放执行实例。
- `android/app/src/main/kotlin/app/nyx/nyx/plugins/LocalPluginRuntimeManager.kt`、`LocalPluginRuntime.kt`：Android 执行所有权、引擎／Activity 生命周期与通道管理。
- `LocalPluginView.kt`：只附着可见 UI；视图移除不等于会话执行实例销毁。
- `SandboxHtmlView.kt` 与 `lib/features/plugins/presentation/widgets/plugin_sandbox_html.dart`：HTML 内容承载，不借用执行 SDK 权限。

## 实施结果

- [x] 公开投影、规则解释和 HUD 来源扩展，统一激活、替换、失败回滚和撤销。
- [x] 外部 ESM 包可提交不依赖包 ID 的声明式描述。
- [x] 原生卡专用装配移回功能所有者，ChatPage 使用通用贡献接口。
- [x] HTML 使用真实受限文档，并接入统一内容承载路径。
- [x] 执行与界面生命周期在 Dart／Android 两侧分离。
- [x] MVU 使用公开扩展注册接口。
- [x] 网络、生成、表格实现归明确所有者；宿主保留会话协调。
- [x] 预设兼容经领域接口提供，角色文件选择由外层注入。
- [x] 最终应用源码分析与 Android debug 构建通过。
- [ ] 任意外部包从安装到升级／卸载的设备完整闭环。
- [ ] Android WebView 实际交互、无 UI 执行、会话切换和撤销验收。
- [x] 通用跨插件发现／RPC 门面（源码接线；设备双包交互待验）。
- [x] 会话资源正文与显式全局编辑、当前上下文只读口。
- [x] 异步自定义宏、私有结构化记录及原生交互门面。

## 最终验证记录

以下命令在最终源码接线完成后执行：

| 检查 | 结果 |
| --- | --- |
| `dart format`：SDK／桥接、资源、宏／记录及交互生产文件 | 完成 |
| `dart analyze lib` | `No issues found!` |
| `node --check assets/plugins/nyx-sdk.js` | 退出码 0 |
| `git diff --check` | 通过；只有 LF／CRLF 提示，无空白错误 |
| `flutter build apk --debug --no-pub` | 通过；Gradle 26.5 秒，产物 `build/app/outputs/flutter-apk/app-debug.apk` |

构建包含关于应用及 `flutter_tts` 所用 Kotlin Gradle Plugin 的后续迁移警告，未阻塞此次产物生成。测试工作按全局约定交由用户；不将此前单个架构测试或开发中的定向运行记录当作最终全库回归证据。

设备验收应覆盖：无 `ui.render` 的纯逻辑包、HTML 点击及导航限制、卡表面更新、两个会话同时启用同一包、候选切换与停止／续写、生成取消、激活中途失败、旧文档重载、同 ID 注册替换、停用／卸载后的旧句柄与待完成异步结果失效。上述设备场景尚未记录执行结果。
