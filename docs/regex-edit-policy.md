# 正则：编辑运行开关与按条件预览

## 作用范围

- 工坊正则编辑页提供“手动编辑消息时运行”，默认关闭；原规则已开启时自动展开进阶设置。
- 沿用现有 `runOnEdit` 字段、mapper 与 `regexRuleApplies`，不修改目录版本、消息存储或发送/显示链路。
- 预览不再临时强行启用规则或改写其作用范围。可选择正常运行的消息/显示/发送阶段、输入身份和深度；停用或条件不符时明确显示不适用。
- 手动编辑预览固定使用消息阶段、`isEdit: true` 与空深度，和 `rewriteChatMessageEdit` 一致；不提供世界书身份，不触发世界书编译或模型请求。
- 示例与预览条件只是页面状态，不改变草稿或持久化；独立的预览深度表单不阻止规则保存。输入变更立即作废旧异步结果，仍沿用有界匹配器、300 毫秒防抖及减少动效设置。

## 行为参考与审阅

查阅以下归档片段，仅比较行为，不复制源码：

- SillyTavern `public/scripts/extensions/regex/engine.js` 的编辑运行与深度筛选，以及 `index.js` 默认关闭和保存 `runOnEdit` 的编辑器行为。
- TauriTavern `src/scripts/extensions/regex/engine.js` 的 `isRegexScriptActiveForParams`：范围、编辑条件和可选深度分别判断。
- Liyuan `src/card-changes.ts` 的正则字段白名单及新增规则默认值。
- dsh-tavern `tavern-plugin/lib/client.js` 的 `enabledFor` 与编辑开关：启用状态、身份、范围、编辑条件、可选忽略深度。

协调审阅对照了现有 `regexRuleApplies`、`RegexRewriter`、`rewriteChatMessageEdit`、导入及持久化字段、草稿变化检测和预览生命周期；本项仅补齐 UI，未另造正则执行引擎。

## 验证状态

按用户当前要求，仅代码审核，未运行分析、测试或构建。已有及新增 widget 测试源码覆盖开关保存、预览范围与身份、深度、停用、字面替换及不影响保存；源码存在不代表运行通过。没有设备交互验证。
