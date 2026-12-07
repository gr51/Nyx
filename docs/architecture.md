# Nyx 本体与插件架构

Nyx 是本地优先的原生角色扮演应用，当前构建目标为 Android。本体提供角色、会话、生成、资源、变量、规则与存储业务。插件通过公开 SDK 注册导入器、提示处理器、回复处理器、界面、卡片运行时和沙箱协议，在对应操作或会话生命周期中生效。

## 源码目录与职责

| 目录 | 当前职责 |
| --- | --- |
| `lib/app/` | 组合根、依赖注入、路由、主题、应用作用域与备份恢复协调 |
| `lib/core/` | 平台端口、原子存储、网络和跨业务公共组件 |
| `lib/features/stories/` | 会话、消息、候选、生成、保存和聊天页面 |
| `lib/features/library/` | 角色库、NyxCard 解析、编辑与托管素材 |
| `lib/features/chat_resources/` | 预设、世界书、正则、快捷短语与资源编译 |
| `lib/features/rules/`、`tables/`、`memory/` | 原生规则、表格、记忆及各自的数据所有权 |
| `lib/features/plugins/` | SDK、扩展注册表、安装仓库、脚本桥、应用导入运行时和通用沙箱 |
| `plugins/bundled/` | 八项预装 ESM 插件的源码、manifest 和可信目录 |
| `assets/plugins/bundled/` | 由插件源码生成的八项可安装 TPG 工件 |
| `lib/features/native_card_plugins/` | NyxCard 蓝图、规则授权、诊断与卡内 ESM 承载，生产装配仍注入此贡献 |
| `lib/features/tavern_format_plugin/`、`tavern_helper_plugin/`、`mvu_plugin/` | 旧 Dart 插件源码与历史数据映射。当前三项酒馆插件入口从 TPG 安装版本加载 |

`lib/features/plugins/` 定义供扩展使用的 SDK 和宿主设施。`plugins/bundled/` 下每个目录定义一个具体插件包，包之间通过 manifest 声明依赖。

历史酒馆 Dart 源码仍保留在工程中。数据层继续负责旧存档迁移，例如 `PresetMapper` 读取历史预设时调用 `migrateStPresetOrders` 升级顺序组。文件级图包含这些保留源码与数据迁移关系。

## 本体业务与扩展

| 领域 | 本体职责 | 插件扩展 |
| --- | --- | --- |
| 角色、人设与会话 | 身份、选择、绑定、消息与候选、分支和保存 | 角色选择流程、额外玩法与外部文档映射 |
| 模型与生成 | 连接、路由、请求、取消、生成授权和用量 | 工具、自动化流程与特定服务适配 |
| 提示词与预设 | 片段、顺序、上下文预算与默认装配 | 提示处理器、宏与模板语言 |
| 世界书与正则 | 资源管理、作用域、默认激活和处理规则 | 特殊匹配器、处理器与外部格式转换 |
| 变量与规则 | 作用域、统一写入、类型校验、版本与规则执行 | MVU 更新协议、初始化语法与游戏规则 |
| 记忆与表格 | 数据、来源、结构、校验、审阅、版本和存储 | 摘要、召回、整理、背包与商店玩法 |
| 显示与媒体 | 原生聊天、主题、舞台、附件与资源引用 | 卡片表面、状态栏、语音、生图与翻译服务 |
| 插件系统 | 公开契约、事件、生命周期、会话租约与扩展槽位 | 通过契约登记的具体实现 |

消息、变量、角色、资源、表格与存档由各自原生业务所有者持有。SDK 将这些能力公开给插件，JS 桥负责传输与映射。原生界面直接使用本体业务服务，脚本插件通过 SDK 访问同一业务服务。

## 装配与运行

```mermaid
flowchart TD
    Source[plugins/bundled 源码与 manifest] --> Pack[打包工具]
    Pack --> TPG[TPG 工件与可信摘要目录]
    TPG --> Install[真实安装版本仓库]
    Install --> App[应用导入运行时]
    Install --> Defaults[当前启用安装的默认授权候选]
    Defaults --> Grants[保存会话授权快照]
    Grants --> Session[会话插件执行控制器]
    Install --> Session[会话插件执行控制器]
    App --> Imports[SDK 导入器注册表]
    Session --> SDK[公开 SDK 与会话租约]
    SDK --> Extensions[提示 / 回复 / 规则 / 卡片 / 沙箱注册表]
    Imports --> Native[原生解析与业务所有者]
    Extensions --> Native
    SDK --> Native
    Native --> Storage[原生仓库与版本化存储]
```

`tool/pack_bundled_plugins.py` 从源码产生可复现 TPG，并生成 `lib/app/di/app_bundled_plugins.dart`。可信目录保存当前摘要、允许自动升级的历史摘要及旧私有状态来源。安装仓库校验工件后发布实际安装版本，保存启停偏好和显式卸载墓碑。

可信预装升级要求现有安装来自 `appProvided`，且摘要命中该包的 `previousDigests`。新版本首次读取当前会话私有状态前，执行控制器从同一 `sessionId` 和 `pluginId` 的历史摘要读取旧键，通过仓库 generation CAS 原子补齐目标版本缺少的键并写入完成标记。当前版本已有的键值优先生效，迁移提交同时核对当前会话运行租约。

`AppShellScope` 持有 `ApplicationPluginImports`。已启用、授权与依赖有效的包可以声明 `applicationImportEntry`，在应用作用域通过受限 SDK 注册导入器。导入入口等待当前应用插件装配完成后再查询注册表。

新会话从工坊当前启用的安装版本生成默认授权候选，将 `id`、`digest` 和 `capabilities` 保存到会话。候选超限或依赖条件不成立时，由注入的选择器确定本会话采用的授权集合。初始保存完成后，授权才进入可运行基线。会话设置的授权变更同样经过保存后生效。

`ChatPluginAuthorization` 核对会话授权、工坊启用状态、保留安装版本、已批准能力和依赖闭包。`ChatPluginExecutionController` 逐项检查当前会话授权与已落盘基线，按依赖就绪顺序启动有效授权。每个包获得独立执行实例、冻结的安装摘要与能力，以及 `ChatPluginScriptLease` 管理的脚本文档租约。工坊升级保留会话已经授权的版本，停用、卸载或授权失效会释放对应实例及其依赖方。

依赖清单同时约束包 ID 和版本范围。应用导入、会话授权、宿主挂载与 SDK 注册协调共用 `PluginVersion` 的版本判断，支持精确版本、比较项、`^`、`~`、`any`／`*` 和 `||`。历史 ID 列表接受任意依赖版本。依赖缺失、版本不符、无效范围或循环会阻止所属依赖链运行。

`AppPluginComposition` 缓存显式注入的 Dart 扩展注册。其默认 `BuiltinNativePluginCatalog` 为空，预装包通过真实安装仓库与执行控制器加载。

## 预装插件

| 包 ID | 职责 | 默认状态 | 依赖 |
| --- | --- | --- | --- |
| `nyx-tavern-format` | 酒馆角色、资源、快捷短语和聊天交换格式转换 | 启用 | 无 |
| `nyx-tavern-helper` | 旧卡 API、脚本沙箱协议、静态文档处理与卡片运行时 | 启用 | 无 |
| `nyx-tavern-mvu` | 回复变量投影、初始化规则解释与状态宏来源 | 启用 | 无 |
| `nyx_opening_selector` | 开局选择与提示注入 | 启用 | 无 |
| `nyx_roster_selector` | 角色编队与在场角色注入 | 启用 | 无 |
| `nyx_status_hud` | 当前卡状态展示与交互面板 | 启用 | 无 |
| `nyx-phone` | 会话手机消息、联系人、动态和备忘 | 停用 | 无 |
| `dynamic-story-events-native` | 回合冷却、剧情事件与提示注入 | 停用 | 无 |

默认状态来自 `plugins/bundled/catalog.json`。用户已经保存的启停与卸载状态优先生效。包的入口、能力、槽位、依赖和设置由各自 manifest 声明。格式、助手和 MVU 三包独立配置，按各自注册的导入器、卡片协议和处理阶段生效。

## 原生解析与旧卡链路

原生角色采用 NyxCard，聊天交换采用 `nyx-chat v1`，资源目录采用 `nyx-resource-catalog`，快捷短语采用 `nyx.quick-phrases`。角色编辑器新建角色和复制内置角色时默认保存 NyxCard，编辑已有卡时保留其格式。

导入操作先执行原生解析。无法识别的文档交给已经注册的导入器。酒馆格式包将旧 JSON、PNG、CHARX、资源或聊天文档转成原生文档及通用导入结果。宿主再次解码校验，保存时核对调用与导入器租约。角色保存后由原生资源收编器建立随卡世界书、正则与角色的绑定。

旧卡游玩时，格式转换结果提供卡片协议。酒馆助手包注册该协议的卡片运行时和独立沙箱，包内负责解释 `getVariables()` 等旧 API，再经 Nyx SDK 调用当前会话的变量、消息、资源和生成端口。正常对话在已注册的提示、回复与展示阶段调用相应扩展。

`preset` 变量由助手包的 `public-dispatch.js` 和 `preset-variables.js` 处理。包通过公开 `resources.currentPreset` 读取当前预设，在包内解释 `stSource.document`，没有来源文档时省略该作用域。快照中的 `scopeOwners.preset` 和 `presetCatalogRevision` 标识当前预设及目录版本，脚本镜像据此识别同一沙箱内的预设切换，写入携带 `expectedScopeOwner` 与 `expectedPresetCatalogRevision` 复核目标。变量数值进入脚本时使用 JavaScript Number，超出安全整数范围的原文整数可能在读取时舍入。`preset-source-json.js` 记录原文片段，提交数值等于原 Number 投影时沿用原数字 token，提交不同数值时按新 Number 生成 token，其他未修改字段继续沿用原文。变量及幂等操作回执写回同一正文，回执身份包含 `host.info` 返回的 `pluginId` 和安装 `digest`。`resources.update` 同时携带正文、目录及会话修订，资源宿主复用当前会话保存与调用租约检查，成功保存后回传实际会话修订。通用会话作用域端口与可选工厂保留为扩展能力。

MVU 包通过公开扩展接口提交更新语法描述。宿主将描述编译为同步变量投影、规则解释器和 HUD 来源，在候选、规则导入和展示生命周期中使用。更新指令由插件定义，普通变量、修订及保存仍归原生业务。

停用或卸载格式包会撤销酒馆格式导入和导出能力，之后的新导入使用原生解析器与其他仍启用的导入器。停用助手会撤销其卡片运行时、沙箱协议与静态处理器，旧卡脚本及旧 API 随之停止运行。停用 MVU 会撤销其变量投影、规则解释和状态来源。已经转换并保存的原生角色、消息与资源继续由原生仓库读取。

当前助手的作者 API 从 `runtime-bridge.js` 经 `public-dispatch.js` 调用公开 SDK。`resource-client.js` 的 `missingContracts` 记录了尚缺公开契约的调用，包括五项 `importRawCharacter/Chat/Preset/Worldbook/TavernRegex`、全局正则有序集合原子替换、头像写入与托管 URI、角色与世界书的跨所有者原子提交、部分世界书设置和人设字段、角色正则启用设置，以及删除角色时同步删除聊天。`getNyxCapabilityDetails()` 会将这些项标为不可用，依赖这些调用的旧卡脚本会在对应操作处无法完成。

## 通用预设与发送链

`Preset` 保存共享提示片段定义、`promptOrders` 顺序组、显式 `defaultPromptOrderId` 和编辑用的 `selectedPromptOrderId`。每个顺序组有独立 `id`、可选的不透明 `ownerId` 和有序的 `promptId`、`enabled` 引用。`generationTriggers` 属于提示片段定义，描述普通生成、重新生成、继续和代写等动作的适用条件。

发送时，资源目录投影先查找与当前角色精确匹配的 `ownerId`，否则选择 `defaultPromptOrderId`。通用投影根据组内顺序和开关生成 `requestPrompts`，再应用本次生成动作的触发条件。`ChatResourceCompiler` 消费这份请求投影，与角色、世界书、历史、记忆和注册提示输入一起组装请求。预设装配器通过 `presetRequestPrompts` 消费已冻结的请求投影，直接接收原生预设时共用角色顺序选择。共享提示定义和所有顺序组保留在预设正文中。

预设编辑器按 `selectedPromptOrderId` 展开当前组。保存时把正文修改合回共享定义，把顺序和启用状态合回所选组。默认 `NativePresetCompatibility` 使用通用领域数据提供角色选择与编辑视图。酒馆预设的字段解释、原文绑定与历史数据升级位于格式转换和数据映射边界。

## 聊天交换与保存

原生聊天交换文档采用 `nyx-chat v1`，默认导出文件名为 `chat-<sessionId>.nyx-chat.json`。文档保存消息、候选及其状态、变量、开场可见性和回合关系。导出先冻结当前会话和用户名，编码前后核对当前有效期，再通过本地文档端口交给 Android SAF。TXT 和 Markdown 使用原生正文编码器，外部格式由已注册的导出器提供。

聊天导入先识别 `nyx-chat`。未知格式交给注册导入器，插件解释来源消息、候选和回合语义，输出 `nyx-chat-import v1`。宿主解码通用草稿，为消息和候选分配本机身份，绑定目标角色并校验原生消息流。插件来源数据由 `ChatImportSource` 承载。

导入有效期随结果进入 `ChatViewModel.importSession`。新会话经共享写入队列暂存，原子发布前复核当前调用、导入器有效期和目标文件状态，成功后加入会话目录。

## 原生卡与状态展示

`app.dart` 通过 `sessionContributionFactory: NativeCardSessionContribution.new` 注入原生卡基础承载。该实现位于 `native_card_plugins`，读取 NyxCard 蓝图，协调规则授权、诊断和卡内 ESM。卡内脚本创建独立执行实例，通过 `ChatPluginScriptLease` 调用公开 SDK。

SDK 的 `nyx.characters.documents.presentation()` 返回当前 `characterId`、会话 `revision` 和 `statusHud`。原生业务完成 HUD 条件、模板和数值格式化，宿主检查变量读取能力及当前租约，脚本桥通过文档字节通道传输展示投影。

普通 `nyx_status_hud` 包读取该投影，通过 `nyx.ui.register` 登记状态栏。`chat.session.changed` 和 `resources.changed` 驱动重新读取。包停用、卸载或租约撤销时，所属 UI 注册同步失效。

## 平台、沙箱与撤销

`LocalPluginRuntime` 和 Android `LocalPluginRuntimeManager` 持有插件执行实例。`LocalPluginView` 将可见界面附着到既有实例。通用 `PluginScriptSandbox` 按协议选择已激活提供者，为卡片文档或后台脚本建立独立连接。

沙箱提供者可实现 `NyxScriptSandboxStaticDocuments`，ESM 通过 `onStaticDocument` 提供同一能力。宿主将选中文档的原始 HTML、消息及帧地址交给提供者，插件在自身运行环境中使用逐调用 SDK 租约生成 HTML/CSS，结果交回关闭文档脚本的静态展示宿主。卡片作者脚本和后台脚本由单独的卡片授权控制。静态点击可通过 `onStaticClick` 解析为待用户确认的回复。

`chat_sandbox_document_source.dart` 从原生消息流取得真实的消息 ID、索引和选中候选，再与展示帧建立映射。`PluginScriptSandbox` 按投影帧调用静态处理器。酒馆助手在 `static-document.js` 中读取公开 `conversation.snapshot`，核对消息 ID、索引和候选，解释变量宏并添加视口样式，返回有界的 UTF-8 文档字节。宿主核对当前消息、候选与批次后发布完整展示投影。消息、候选、注册或当前处理批次变化会撤销旧调用及点击租约。

共享变量读取成功后，`ChatVariableScope.contentRevision` 递增。`ChatViewModel.variableContentRevision` 将版本交给当前会话宿主，后者发布 `variables.changed`。沙箱的内容变更订阅触发新的静态处理批次。角色变量或全局变量编辑返回聊天页、应用恢复前台时会重新读取当前变量。

每次注册返回专属撤销句柄。激活成功后才向消费者发布注册，激活失败、替换、停用、卸载或租约撤销时回收所属贡献。异步调用提交前复核会话、安装摘要、文档和注册身份，旧句柄只能撤销所属注册。

停止运行时先关闭业务准入、撤销 SDK 与文档租约、取消生成并清理事件，再异步停止原生实例。原生停止回执绑定所属运行，终态由该运行独立持有。

完整文件、声明、依赖和调度链见 [源码架构图](source-architecture/index.html)。插件公开接口及具体限额见 [公开扩展契约](native-plugin-public-extensions.md)。
