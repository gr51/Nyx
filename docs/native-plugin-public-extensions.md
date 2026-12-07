# 原生插件公开扩展点

本页描述 Nyx 自有插件 API。原生 Dart 扩展与外部 ESM 包使用同一会话注册目录、激活提交和撤销语义。酒馆助手包负责将旧卡 API 映射到这些公开接口。

## 入口与所有权

外部 ESM 入口导出 `activate(ctx)`，公开门面是 `ctx.sdk`。注册内容只在本次激活成功后向消费者发布。启动失败、注册替换、显式撤销、停用、会话租约撤销和文档失效均使旧引用失效；旧注册句柄不能移除同 ID 的新注册。宿主不根据包 ID 决定业务行为。

`await nyx.host.info()` 返回当前执行实例的 `abiVersion`、`pluginId`、`digest`、`sessionId`、`manifest` 和 `capabilities`。`digest` 是该实例冻结的实际安装版本摘要，可与 `pluginId`、`sessionId` 一起标识插件自己的操作回执。工坊升级后，已授权会话继续使用其冻结版本对应的摘要。

```js
// 示例文件仅说明公开注册方式；不依赖 Nyx 私有 Dart 类。
export async function activate(ctx) {
  const nyx = ctx.sdk;
  await nyx.extensions.registerReplyVariableProjection({
    id: 'example-state',
    directivePattern: {prefix: '<example-state>', suffix: '</example-state>'},
  });
  await nyx.extensions.registerRuleImportInterpreter({
    id: 'example-facts',
    blockPattern: {prefix: '<example-facts>', suffix: '</example-facts>'},
    nodeKind: 'example-facts',
    nodePath: ['declarations'],
    feature: 'example-facts',
  });
  await nyx.extensions.registerStatusHudSource({
    id: 'example-hud',
    sourcePattern: {prefix: '<example-hud>', suffix: '</example-hud>'},
  });
}
```

每次注册返回 `{id, registrationId, dispose()}` 句柄。需要提前撤销时 `await handle.dispose()`；停用时宿主仍会回收全部注册。也可以使用 `nyx.extensions.register(kind, descriptor)`，其中 kind 分别是 `replyVariableProjection`、`ruleImportInterpreter`、`statusHudSource`。

## 同步声明式扩展

这三类消费者在 Dart 的同步投影、静态导入和静态 HUD 解析中执行。脚本提交 JSON 描述，宿主将其编译成有界同步实现。描述接受已定义的语法和操作，拒绝 JavaScript 回调、可执行表达式、动态代码和任意正则表达式。

### 回复变量投影

`registerReplyVariableProjection` 接受 `id` 和 `directivePattern: {prefix, suffix}`。边界是非空字面量。边界内载荷是 JSON 对象 merge patch：对象递归合并，`null` 删除，数组和标量替换。

```text
正文 <example-state>{"actor":{"score":8},"obsolete":null}</example-state>
```

投影只读取当前候选中已经释放的指令范围；未释放文本不参与投影。每次从给定 base 重放，不累计写回宿主变量；候选切换再次从 base 计算，避免把上一候选的结果带入下一候选。插件停用后，已捕获的投影器也不能继续施加旧逻辑。展示用剥离只去除本插件识别的块。

### 规则导入解释

`registerRuleImportInterpreter` 接受：

- `id`；
- `blockPattern: {prefix, suffix}` 和／或 `nodeKind`；
- 可选 `nodePath: string[]`，使用时必须提供 `nodeKind`；缺省读取节点的 `declarations` 字段，显式空数组读取节点本身；
- 可选 `feature` 特性标识，缺省为 `declarative_variables`。

文本块或匹配节点路径的载荷是 JSON 声明数组；路径终值也可为此数组的 JSON 字符串。

```json
[
  {"key":"actor.score","value":8},
  {"key":"actor.bonus","value":1,"increment":true},
  {"key":"actor.level","value":1,"defaultValue":true},
  {"key":"actor.mode","value":"ready","oldValue":"idle","checksOldValue":true}
]
```

解释结果交给既有规则领域层登记初始值、增量或条件赋值，不执行导入文件中的脚本。未知字段、无效结构、越界数据不被静默接受。

### HUD 来源

`registerStatusHudSource` 接受 `id` 与 `sourcePattern: {prefix, suffix}`。边界内为 `NyxCardStatusHudItem` 形状的 JSON 数组，复用原生卡蓝图模型与校验约束，检查键、布局、数值范围和安全模板子集。

```text
<example-hud>[{"key":"actor.score","label":"得分","kind":"value"}]</example-hud>
```

该注册提供静态 HUD 来源解析。HUD 块或状态项无效时，整个来源返回空结果。

## 声明式协议的边界与失败处理

所有长度以 UTF-16 code unit 计数；`Ki` 表示 1024 个单位。

| 对象 | 上限 |
| --- | --- |
| 单个字面量前缀／后缀 | 各 128 |
| 单个注册描述 | 256 个 JSON 节点、4096 个字符串与键单位 |
| 单次解析文本／单块 JSON 载荷 | 256 Ki／64 Ki |
| 单次文本中的块数 | 64 |
| JSON 结构 | 深度 32、8192 个节点、字符串与键合计 256 Ki |
| 单次规则导入声明 | 256 条 |
| `nodePath` | 16 段，每段至多 128 |
| 单次 HUD 解析 | 24 个唯一键，至多一层分组 |
| 投影累计重放 | 2048 个物理 turn、256 个释放区间、512 个块、4 Mi 输入 |

第一个字面量后缀结束当前块；JSON 字符串内需要使用相同后缀文本时，将相应字符写成 JSON Unicode 转义。协议不支持嵌套同类分隔块。

投影以每个已释放区间为原子单位：区间内任一载荷无效，该区间整体不应用。重叠、越界或切开代理项的区间元数据会使该回复被跳过；累计重放超限则返回 base 的独立只读副本，不保留部分重放结果。新的释放区间要求回复完成且单调追加；已合法释放的区间在停止／续写状态下仍可重放。

规则文本中的所有匹配块一起校验：失败时保留原文并返回诊断；属于解释器的无效节点仍标记为已处理并返回诊断。HUD 的任一块或项无效时，整个来源返回空结果。返回的变量树与调用者输入分离，并深度只读。

## Dart 自定义实现

需要比上述 JSON 协议更复杂的同步原生算法时，Dart 入口使用 `NyxPluginHostContext.extensions` 的公开方法：

- `registerReplyVariableProjection(NyxReplyVariableProjection)`；
- `registerRuleImportInterpreter(RuleImportBlockInterpreter)`；
- `registerStatusHudSource(NativeStatusHudSource)`。

接口定义分别位于 `plugins/domain/extensions`、`rules/domain/services`、`smart_import/domain/services`。插件不应直接操作 `ReplyVariableProjection.install`、`RuleImportInterpreters.instance` 或 `NativeStatusHudSources.instance`；注册租约、失败回滚和撤销由公开目录管理。

当前生产 MVU 来自 `plugins/bundled/nyx-tavern-mvu/` 生成的 TPG 安装包。包通过公开接口登记变量更新语法、初始变量解释和状态宏来源，宿主将描述编译为同步消费者。`lib/features/mvu_plugin/` 保留旧 Dart 实现源码。

## 卡与界面承载

`registerCardRuntime` 的 `attach` 负责逻辑交接；需要可见界面的脚本另外提供 `buildSurface(request)`，返回受支持的内容描述。宿主在用户已启用的当前插件租约下承载该表面，不在卡加载时偷偷安装或启动插件。

```js
await nyx.extensions.registerCardRuntime({
  id: 'example-card-runtime',
  protocols: ['example-card-protocol'],
  attach: async request => { /* 初始化本插件管理的卡状态 */ },
  buildSurface: async request => ({
    type: 'html',
    html: '<button type="button" onclick="this.textContent=\'已点击\'">点击</button>',
  }),
});
```

`type: 'html'` 使用独立受限 WebView 文档，不交给 Markdown 解析器。该文档不注入宿主 SDK，禁止网络／文件／内容 URL 访问、弹窗和跨页跳转；插件内容内部的 DOM／JavaScript 交互与取得宿主写权限是两回事。Dart 作者需要受控原生动作时可使用 `NyxWidgetContent`。消息装饰、会话层、工具栏面板和卡表面均走统一内容承载组件。

## 脚本沙箱与消息协议

本地 ESM 插件用 `ctx.sdk.extensions.registerScriptSandbox` 注册自己负责的协议。内置 Dart 插件用 `NyxPluginHostContext.extensions.registerScriptSandbox` 注册 `NyxScriptSandboxRuntime`。同一会话的运行时从已激活的插件中按协议选择提供者，并为当前卡片打开连接。

以下示例注册旧卡的卡片运行时和沙箱。插件获得 `chat.read`、`ui.render` 和 `variables.read` 后，在卡片脚本启动前读取当前会话变量，提供同步的 `getVariables({type: 'chat'})`。卡片可调用 `refreshNyxChatVariables()` 重新读取宿主的值。

```js
export async function activate(ctx) {
  const protocol = 'tavernCompatibility';
  const {extensions, variables} = ctx.sdk;
  await extensions.registerScriptSandbox({
    id: 'legacy-card-bridge',
    protocols: [protocol],
    async onMessage(request, signal) {
      signal?.throwIfAborted();
      const {method, params} = request.message;
      if (method === 'sandbox.message' && params?.message?.method === 'variables.readChat') {
        return request.call('variables.readScope', {scope: 'chat'});
      }
      throw Object.assign(new Error('unsupported_method'), {code: 'unsupported_method'});
    },
  });
  await extensions.registerCardRuntime({
    id: 'legacy-card-runtime',
    protocols: [protocol],
    async buildSurface() {
      const initial = await variables.readScope('chat');
      const serialized = JSON.stringify(JSON.stringify(initial));
      return {
        type: 'scriptSandbox',
        protocol,
        useConversationDocuments: true,
        bridgeScript: `
          (() => {
            let chatVariables = JSON.parse(${serialized});
            function getVariables({type} = {}) {
              if (type !== 'chat') throw new Error('unsupported_scope');
              return JSON.parse(JSON.stringify(chatVariables));
            }
            window.getVariables = getVariables;
            (window.TavernHelper ??= {}).getVariables = getVariables;
            window.refreshNyxChatVariables = async () => {
              chatVariables = await NyxSandbox.request({method: 'variables.readChat'});
              return getVariables({type: 'chat'});
            };
          })();
        `,
      };
    },
  });
}
```

`useConversationDocuments: true` 将当前会话的卡片 HTML 接入原消息楼层。插件可以用 `characters.documents.read(request.cardId)` 读取公开角色文档，自行解释脚本声明并返回后台脚本清单。用户同意当前会话运行卡片脚本后，宿主加载素材并启动沙箱。没有可挂载的消息楼层时，后台脚本继续在前台会话中运行。旧卡声明 `requires:<插件 ID>` 时，宿主按指定 ID 查找卡运行时。

插件提供自己的文档时，`buildSurface` 可返回 `{type: 'scriptSandbox', protocol, html}`。两种方式均可附带 `bridgeScript`、`externalResourcesEnabled` 和 `backgroundScripts`。后台脚本使用 `id`、`source` 和可选 `initialData` 描述。较长源码可使用 UTF-8 `Uint8Array` 类型的 `sourceBytes` 字段传输。`protocol` 与本卡及同一插件注册的沙箱协议匹配。

`onAttach` 可省略，每个连接执行一次。`onMessage` 接收宿主绑定的会话、卡片和连接身份。`NyxSandbox.request(payload)` 将作者负载放在 `request.message.params.message`，同时提供宿主签发的帧或后台脚本身份。`request.call(operation, args)` 按该插件的 SDK 权限执行，继承本次文档请求的有效期。可以通过第二个参数 `AbortSignal` 响应取消。输入和回执使用有界 JSON。

接管插件按旧卡实际使用的 API 提供全局函数、变量作用域与镜像更新逻辑。异步的 `request.call` 可用于这些接口的宿主读取和写入。

宿主使用 `openScriptSandbox({cardId, protocol, pluginId?})` 查找提供者。无匹配时返回 `null`。已打开的连接通过 `sendMessage` 调用，首次调用会先等待挂载完成。宿主在承载文档卸载时关闭连接。停用插件或替换同 ID 注册会使旧连接及其待处理调用失效。注册句柄可用 `dispose()` 主动撤销。

## 执行与 UI 生命周期

Android 上的本地 ESM 执行实例由会话执行管理器持有。插件面板附着到既有实例，卸载面板后实例仍随会话存活。卡片沙箱有自己的文档租约，随卡运行时注册和当前会话的承载撤销。

自动化验证与真实设备运行是不同证据。有关当前验证结果、缺口和上游对照见 `plugin-capability-audit.md`；未做设备 WebView 验证时不得据此宣称 Android 端到端已完成。

## 插件发现与服务 RPC

`nyx.plugins` 只发现同一会话中已经提交激活且仍有效的插件；不枚举其他会话、未启用包或安装目录。发现项包含插件 `id/name/version/digest` 与服务 `id/version/description/registrationId/methods`，不包含宿主句柄、回调或其他插件的私有存储。

```js
// 服务提供方：注册属于当前插件；激活失败时不会向其他插件发布。
export async function activate(ctx) {
  await ctx.sdk.plugins.registerService({
    id: 'text.format',
    version: '1.0.0',
    description: '文本规范化',
    methods: {
      normalize({text}, callContext) {
        callContext.checkCurrent();
        return {text: String(text).trim()};
      },
    },
  });
}

// 消费方：在激活后的事件、命令或用户动作中调用，而非阻塞激活提交。
async function normalizeWithPeer(nyx, text) {
  await nyx.plugins.waitFor('example.formatter', {
    serviceId: 'text.format', timeoutMs: 10000,
  });
  const service = await nyx.plugins.connect('example.formatter', 'text.format');
  return service.methods.normalize({text}, {timeoutMs: 5000});
}
```

公开方法：

- `list({serviceId?})`、`get(pluginId)`：返回当前快照；未激活插件的 `get` 返回 `null`。
- `waitFor(pluginId, {serviceId?, timeoutMs?, taskId?})`：等待服务就绪，返回带 `id/cancel()` 的任务 Promise。
- `registerService({id, version?, description?, methods})`、`unregisterService(id)`：注册方法回调表或撤销自己的服务；注册返回带 `registrationId/dispose()` 的句柄。
- `call(pluginId, serviceId, method, arguments = null, options = {})`：按当前服务调用；`options` 支持 `registrationId/timeoutMs/taskId`。
- `connect(pluginId, serviceId)`：捕获该次注册，返回只读描述、`call(method, arguments, options)` 与 `methods.<method>(arguments, options)`。同 ID 服务替换后，旧连接报 `service_revoked`，不会悄悄转向新实现；重新 `connect` 才采用新注册。

Dart 使用同一 `NyxPluginHostContext.plugins`、`NyxPluginService` 和 `NyxPluginCallContext`，不经过 WebView。服务版本是提供方声明的协议版本，不替消费者自动决定语义版本兼容。

调用上下文中的 `sessionId/callerPluginId/callerDigest/providerPluginId/serviceId/serviceVersion/registrationId/requestId` 由宿主固定，不采信参数中的自报身份。脚本还获得 `signal`、`checkCurrent()` 和 `call(...)`；服务内部继续调用另一个服务时使用 `callContext.call(...)`，以继承调用链、父级取消和剩余时限。Dart 异步调用链自动继承上下文。

服务替换、任一端停用／升级、会话撤销、调用取消或超时，会让待完成调用和旧句柄失效；普通异常对另一插件只暴露 `peer_failed`，不泄漏异常文本与栈。取消是合作式的，不回滚已经完成的网络或存储副作用；提供方须在异步副作用提交前调用 `checkCurrent()`，网络工作应接入 `signal` 或相应取消令牌，不能宣称可以强制终止任意插件代码。

当前边界：每插件最多 32 个服务、每服务最多 32 个方法；会话最多 128 个在途 RPC，单个调用方或提供方最多 32 个；调用链最多 16 层并拒绝重复的目标／服务／方法环。默认时限 30 秒、上限 2 分钟。请求与结果只交换深拷贝的有界 JSON：深度 32、8192 个节点、字符串与键合计 64 Ki UTF-16 单位，拒绝非有限数字与不能在 JavaScript 精确表示的整数。稳定错误码包括 `peer_unavailable`、`service_unavailable`、`method_unavailable`、`service_revoked`、`stale_context`、`cancelled`、`rpc_timeout`、`rpc_limit`、`rpc_cycle`、`peer_failed`。

## 外部 HTTP 工具通道

`nyx.network.request({uri, method?, headers?, body?})` 返回可取消任务，结果为 `{statusCode, body, headers}`。支持 `GET/POST/PUT/PATCH/DELETE/HEAD/OPTIONS`（方法大小写不敏感）；`body` 为字符串，JSON 由插件自己序列化并设置 `content-type`。非 2xx 响应仍返回状态、正文与响应头，供工具按协议处理。

```js
const task = nyx.network.request({
  uri: 'https://api.example.org/search',
  method: 'POST',
  headers: {'content-type': 'application/json'},
  body: JSON.stringify({query: 'example'}),
});
const response = await task;
if (response.statusCode !== 200) throw new Error('search_unavailable');
const result = JSON.parse(response.body);
// 不再需要请求时可以 await task.cancel()。
```

请求仅接受合法 HTTPS URL，拒绝 URL 用户凭据和 fragment。请求头由插件显式提供；不会自动复制应用的模型密钥、连接凭据或 Cookie。传输拥有 `host/content-length/connection/transfer-encoding/proxy-*` 等头，拒绝重复大小写头与 CR/LF/NUL 注入。最多 64 个头、单值 8192 字符、头合计 32768 字符。

HTTP 总时限默认 30 秒，请求与响应正文各不超过 2 MiB；响应在读取流时限流，不先无限缓存再检查。脚本同时受通用 JSON 及字节通道边界约束。重定向不自动跟随，3xx 和响应头交回插件，避免向另一个来源隐式转送显式凭据。任务取消或会话撤销会关闭本次独立客户端；Dart 请求可携带 `NyxPluginCancellationToken`。该通道是完整有限响应请求，不伪装成 SSE／WebSocket；模型增量生成使用 `generation.streamRaw`。

## 资源正文与当前上下文

`nyx.resources` 的完整文档口不再只有资源引用和启用标志：

- `catalog({scope?})` 返回 `{scope, catalogRevision, resources}`；空目录也有可用于创建的修订号。
- `list(kind, {scope?})` 返回摘要；`get(kind, id, {scope?})` 返回 `{kind, scope, catalogRevision, content}` 或 `null`。
- `create(kind, content, {scope?, expectedCatalogRevision})` 创建正文。
- `update(kind, id, content, {scope?, expectedRevision, expectedCatalogRevision, expectedSessionRevision?})` 和 `delete(kind, id, options)` 同时检查正文及目录修订。
- `currentPreset()`、`currentPersona()`、`currentModel()`、`currentCharacter()` 读取当前会话生效上下文，而非任意共享库或其他会话。模型口不暴露连接密钥、请求头或网络客户端；角色口只返回白名单文本与当前发言角色，不返回脚本、路径及共享写口。

`kind` 为 `worldbook/regex/preset`。省略 `scope` 时始终是 `session`：列举当前绑定资源，正文覆盖持久化到当前会话的资源选择，真实提示词编译、显示正则、记忆与编辑处理读取同一覆盖。它不是只对 SDK 返回值做一层假覆盖。只有显式 `scope: 'global'` 才会通过目录所有者修改工坊共享正文。

`update` 可额外传入从 `conversation.snapshot()` 取得的 `revision` 作为 `expectedSessionRevision`，使分次读取的会话上下文与资源写入使用同一会话修订。该参数只用于 `scope: 'session'`，接受从 0 到 9007199254740990 的整数。SDK 在调用准入、排队执行和实际发布检查中核对修订，其他操作已改变会话时返回 `conflict`。资源正文与目录修订仍同时校验。本次保存成功后，所有者把实际提交的会话修订交回 SDK，后续有效期检查使用该新修订。省略该参数时保留原有的资源正文、目录修订及会话提交检查。

```js
const summaries = await nyx.resources.list('worldbook');
if (summaries.length) {
  const document = await nyx.resources.get('worldbook', summaries[0].id);
  await nyx.resources.update('worldbook', document.content.id,
    {...document.content, name: '本会话的世界书'}, {
      expectedRevision: document.content.revision,
      expectedCatalogRevision: document.catalogRevision,
    });
}
```

`content` 沿用资源所有者的完整存储投影，包含世界书条目、正则规则、预设正文及兼容归档，不用截断后的摘要冒充原文。文档通过 UTF-8 字节通道传输，避免套用小型变量的配额；单文档最多 16 MiB、262144 个节点、48 层。写入仍经资源所有者的结构、字段和容量校验。资源绑定／隐藏与正文编辑在同一次会话 CAS 提交，冲突时应重新读取而不是盲重试。

原有 `resources.read/requestOverrides` 保留。聊天角色文档的 `description/personality/scenario` 更新只映射到 `characterOverrides`；其他结构字段的修改明确拒绝，不再从聊天文档默认写共享角色库。

## 异步自定义宏

`nyx.macros.register({name, expand, priority?})` 把异步宏注册到现有提示词处理目录；不是另一套提示词状态。占位符为 `{{plugin::<本插件ID>::<name>}}` 或 `{{plugin::<本插件ID>::<name>::<argument>}}`。参数是原样字符串，不执行表达式，不允许嵌套花括号。

```js
export async function activate(ctx) {
  await ctx.sdk.macros.register({
    name: 'label',
    async expand(argument, context) {
      context.checkCurrent();
      return argument.trim().toUpperCase();
    },
  });
}
```

注册返回带 `registrationId/dispose()` 的句柄；`unregister(name)` 撤销本插件的宏。注册在激活提交后才进入生产提示词管线，替换、撤销或会话失效使旧回调结果不能提交。回调上下文有 `pluginId/sessionId/checkCurrent/signal`；取消是合作式的，不撤销已经完成的外部副作用。Dart 对应 `NyxPluginHostContext.macros` 与 `NyxPluginMacroContext`。

`expand(text)` 可显式展开本插件当前宏，整次展开共用最多 128 次调用和 30 秒总时限。单插件最多 32 个宏；提示词管线中每个宏处理器的一次处理同样受这组调用／时限约束，并限制到 1024 个片段、输入输出各合计 1 Mi。每个回调输出最多 64 Ki、单段累计最多 256 Ki。自己的输出不会在同一宏中递归展开；不同宏仍按注册目录的确定顺序处理。宏返回值必须是字符串。

## 插件私有结构化记录

`nyx.records` 在现有插件私有持久化仓库上提供有修订的 JSON 记录集合，不新增数据库、跨插件文件访问或服务器。它与插件私有存储保持相同身份／隔离范围，不是会话角色数据的共享写入口。

- `read(collection)` 返回 `{revision, records}`；新集合从 `revision: 0` 开始。
- `get(collection, id)` 返回 `{id, value, revision}`，找不到时返回 `null`。
- `put(collection, id, value, {expectedRevision})` 与 `remove(collection, id, {expectedRevision})` 必须携带刚读到的集合修订，返回新快照。

```js
const snapshot = await nyx.records.read('notes');
await nyx.records.put('notes', 'chapter-1', {title: '开场', done: false}, {
  expectedRevision: snapshot.revision,
});
```

并发修改不会以最后写入者静默覆盖；冲突报 `revision_conflict`，调用方重新读取并重新计算。记录是深拷贝的有界 JSON，拒绝循环、非有限数字与不能在 JavaScript 精确表示的整数。集合最多 64 条记录，序列化后最多 8192 字符，继续受既有私有仓库总配额约束。这是结构化键值记录，不冒充 SQL、通用查询引擎或完整上游数据库接口。

## 原始生成、结构化结果与工具历史

`generation.requestRawDetailed(request)` 返回 `{text, reasoning, tool_calls, provider_parts, finish_reason, json}`，没有结果时返回 `null`。请求支持 `systemPrompt/messages/maxTokens/jsonSchema/tools/toolChoice`；脚本也接受 `json_schema/tool_choice` 字段别名。`jsonSchema` 为 `{name, schema, description?, strict?}`；函数工具使用 `{type: 'function', function: {name, description?, parameters?, strict?}}`。最多 64 个工具，高级选项序列化后最多 64 KiB。

```js
const messages = [{id: 'question-1', role: 'user', text: '查阅当前笔记'}];
const result = await nyx.generation.requestRawDetailed({
  messages,
  tools: [{type: 'function', function: {
    name: 'lookup_note',
    parameters: {type: 'object', properties: {}, additionalProperties: false},
  }}],
  toolChoice: 'auto',
});
if (result) {
  messages.push({id: 'answer-1', role: 'assistant', text: result.text,
    toolCalls: result.tool_calls, providerParts: result.provider_parts});
  // 这里只展示一个明确允许的只读工具；实际工具需各自校验参数。
  for (const call of result.tool_calls) {
    if (call.function.name !== 'lookup_note') throw new Error('unknown_tool');
    const args = JSON.parse(call.function.arguments);
    if (!args || Array.isArray(args) || typeof args !== 'object' || Object.keys(args).length) {
      throw new Error('invalid_tool_arguments');
    }
    const value = await nyx.records.get('notes', 'current');
    messages.push({id: `result-${call.id}`, role: 'user',
      toolCallId: call.id, toolName: call.function.name,
      text: JSON.stringify(value)});
  }
  // 下一轮由作者在相同连接下携带 messages 和相同工具定义发起；自行限制轮数。
}
```

请求消息中的 `toolCalls/toolCallId/toolName/providerParts` 为 camelCase，而详情结果中的 `tool_calls/provider_parts/finish_reason` 为 snake_case。助手原始响应块应原样回填到同一服务商，保留 Anthropic 签名思考块、Gemini thought signature 与块顺序；不要把它们当成可跨供应商迁移的通用内容。工具结果以带匹配 `toolCallId/toolName` 的 user 消息回填，协议编码器再映射到各家工具结果结构。

OpenAI Chat、Anthropic Messages、Gemini GenerateContent 分支各自映射 JSON Schema、函数工具、工具选择和历史；供应商／模型是否支持相应协议仍取决于实际服务。已知不合法组合会失败，例如 Anthropic 强制工具选择与启用 extended thinking 的组合。`json` 是正文的 JSON 语法解析结果，不表示宿主完成了任意 JSON Schema 的结果验证。

纯文本 `requestRaw/streamRaw` 明确拒绝带工具声明的请求，避免丢掉工具调用却返回空串冒充成功；`streamRaw` 保持文本增量接口。`streamRawDetailed(request, {onDelta?, onReasoning?, taskId?})` 在沿用有界文本消费队列的同时，由 `.done` 返回完整详细终态，包括工具调用与供应商历史块；工具调用不是伪造的文字 delta。正文可以通过异步迭代或 `onDelta` 接收，思考增量可经 `onReasoning` 观察；回调为同步消费，缓慢／异步工作应自行处理，不假设 JS 回调 Promise 会产生传输背压。

```js
const stream = nyx.generation.streamRawDetailed({messages}, {
  onReasoning: delta => console.log('reasoning:', delta),
});
for await (const delta of stream) console.log(delta);
const final = await stream.done;
console.log(final?.tool_calls);
```

脚本详情和普通 raw 请求返回带 `id/cancel()` 的任务 Promise；流式接口提供 `id/done/cancel()` 和异步迭代，停止迭代也会取消底层工作。Dart 使用 `NyxPluginCancellationToken`；详细请求可指定 `onTextDelta/onReasoningDelta` 可等待观察器，宿主会在等待中继续响应租约撤销或取消。调用方取消和宿主租约撤销均链接到本次生成操作，未消费文本队列超限报错并取消，而非无限积累。

### 函数工具注册与自动执行循环

公开 SDK 现在提供独立于酒馆兼容全局的函数工具 API。注册复用当前会话 RPC 服务目录，停用、替换或文档销毁会同步撤销工具，旧句柄不能撤销新注册；不会另建一套服务生命周期。

```js
const lookup = await nyx.tools.register({
  name: 'lookup_note',
  displayName: '读取当前笔记',
  description: '读取当前插件保存的笔记，不修改会话。',
  readOnly: true,
  parameters: {type: 'object', properties: {}, additionalProperties: false},
  execute: async (args, context) => {
    context.checkCurrent();
    const note = await nyx.records.get('notes', 'current');
    context.checkCurrent();
    return note;
  },
});
const task = nyx.generation.runTools({
  messages: [{id: 'question-1', role: 'user', text: '查阅当前笔记并概括'}],
}, {
  limits: {maxRounds: 8, maxToolCalls: 32, parallelism: 4,
    timeoutMs: 120000, toolTimeoutMs: 30000},
  onDelta: delta => console.log(delta),
});
const result = await task; // task.id / task.cancel() 保留底层任务身份
if (result) console.log(result.stopReason, result.result.text);
await lookup.dispose();
```

- `tools.register({name, parameters, description?, displayName?, readOnly?, execute})` 返回带注册修订的销毁句柄；`action` 可作 `execute` 的别名。名称以字母开头，随后允许字母、数字、`_`、`-`，最多 32 字符。每个插件工具仍占用一个现有服务配额。
- `tools.list()` 默认只列本插件；`tools.list({includePeers: true})` 才发现同会话其他已激活插件的工具。跨插件工具须显式放入 `runTools(request, {tools: selectedDescriptors})`，不会自动把其他插件的工具送给模型。描述符固定 `pluginId/serviceId/registrationId`，同名工具的模型名按来源稳定去重。
- `tools.invoke(descriptor, arguments, {timeoutMs?, taskId?, parentRequestId?})` 为单次调用。在脚本工具回调中继续调用另一个工具时，传入 `parentRequestId: context.requestId` 关联真实 RPC 父调用，继承取消、剩余时限和循环检测；该 ID 必须属于当前提供者，不能冒充别的插件的调用。工具参数在提供者和调用方边界校验；有副作用工具默认为 `readOnly: false`，动作执行前显示来源及准确参数并等待用户确认。`readOnly` 是安装插件作者的声明，不是可以检测任意代码副作用的沙箱。
- `generation.runTools(request, options?)` 从注册快照生成工具定义，不接受请求中另外指定无执行器的 `tools`。沿用每次生成的原有会话授权，不自动写入聊天；返回 `{result, stopReason, rounds, toolCalls, messages}`，`result` 为详细生成结果。`messages` 保留完整工具回填和供应商原始块，经既有有界字节通道返回。
- `stopReason` 为 `complete/roundLimit/toolLimit/declined`。首轮生成被拒绝返回 `null`；后续轮次被拒绝仍返回已有执行历史，标记 `declined`。达到预算时不会执行尚未准入的调用，也不把待执行的工具调用当成完成的正文。已执行动作不会自动撤销或重试。
- 每批工具先全部校验再执行；只读连续段有限并发，有副作用动作串行，结果按模型原顺序回填。默认 8 轮、32 次调用、只读并发 4、总时限 2 分钟；允许上限分别为 16、64、8、5 分钟，单工具时限不超过 2 分钟。沿用 RPC 循环检测、取消、注册撤销与限额。
- 参数 JSON 最多 16 KiB 字符，单个回填结果最多 32 KiB 字符；另有整体历史和 RPC JSON 配额，批次会为结果预留空间，不无限增长上下文。模型历史只在同一会话和模型配置修订内复用首轮连接；配置／目标变化时失败，不将 Anthropic/Gemini 签名历史迁移到另一服务商。

工具参数采用**有界 JSON Schema 子集**：根对象，支持 `type/properties/required/additionalProperties/items/prefixItems/enum/const/anyOf/oneOf/allOf/not`、数值界限与 `multipleOf`、字符串／数组／对象长度、`uniqueItems`、本地 `$defs/definitions/$ref` 和文档注解。Schema 最多 32 KiB 字符，编译／验证有深度和工作量限制；未知验证关键字（例如 `pattern/format` 或远程引用）明确拒绝，不静默当作已验证。不等同任意 JSON Schema 实现。

这是 Nyx 的公开函数工具机制，**不是**对旧版 `registerFunctionTool/ToolManager`、`shouldRegister/stealth` 或任意上游 agent loop 的兼容承诺。

## 弹窗与通知

原生 SDK 和兼容卡脚本通过同一个页面注入的 `PluginInteractionService` 展示交互，业务宿主不直接构造 UI。原生接口为：

- `ui.popup({kind, message, title?, defaultValue?, confirmLabel?, cancelLabel?, multiline?, customButtons?})`：`kind` 为 `text/confirm/input/display`，返回可取消任务；结果是 `{code, value}`，`code` 为确认 `1`、否定 `0`、关闭 `null`，自定义按钮为 `1001` 至 `1005`。
- `ui.notify({message, title?, kind?, durationMs?, id?})`：`kind` 为 `info/success/warning/error`，返回通知 ID；时长为 500 至 30000 毫秒。
- `ui.clearNotices(id?)`：只清除当前插件所属的通知；省略 ID 清除本插件通知，不清空其他所有者。

```js
const answer = await nyx.ui.popup({kind: 'input', message: '笔记标题', title: '新笔记'});
if (answer.code === 1) {
  await nyx.ui.notify({kind: 'success', message: `已选择：${answer.value ?? ''}`});
}
```

文本以受控文本界面展示，不把外部 HTML 注入应用。租约撤销或任务取消会关闭所属弹窗，迟到结果不能完成新会话的请求；用户主动关闭则保留真实关闭结果，而不是伪造确认。兼容入口只映射已实现的弹窗类型／选项与通知选项，不支持的选项明确失败；这不等于任意上游 DOM、HTML 弹窗扩展或通知插件配置均已实现。

兼容 `extensionSettings` 通过脚本／扩展变量域写穿，`saveSettingsDebounced` 对应实际 flush 并检查私有设置基线，不修改全局扩展配置。`chatCompletionSettings` 提供当前会话的稀疏采样覆盖：`temp_openai/top_p_openai/freq_pen_openai/pres_pen_openai/openai_max_tokens` 可修改并保存，删除键恢复继承，显式 `null` 省略请求参数；其他键明确 `unsupported`。保存复用会话租约、幂等回执、修订 CAS 与保存后发布，不假称整份上游全局设置生效。

兼容 `character.get`、同步 `context.characterData` 和角色文档的 V1 根字段／V2 `data` 统一读取当前 `promptCharacter` 及宏上下文的有效原始 description/personality/scenario。文档读取有异步后身份检查；写入基线绑定角色身份，群聊其他成员的修改不会误写到基础角色覆盖。



