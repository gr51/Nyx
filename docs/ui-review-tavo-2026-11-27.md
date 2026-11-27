# Nyx UI 问题汇总（Tavo 对照审查）

日期：2026-11-27  
状态：未修复  
结论：`Block`，存在 4 个 HIGH finding。

## 1. 审查范围

- 应用：Nyx，Flutter Android，工作目录 `E:/Project/yetan`。
- 主链路：首次引导 → 角色库/导入 → 模型连接 → 聊天 → 会话侧栏 → 工坊/设置/管理页。
- 参照：Tavo 1.12 实机笔记与截图，位于 `E:/Project/yetan-learning-archive/`：
  - `tavo-ui-study-2026-11-22.md`
  - `tavo-page-map-2026-11-22.md`
  - `tavo-button-crawl-2026-11-22.md`
  - `tavo-ui-study-2026-11-22/button-crawl-2026-11-22/139_chat.png`
- 对照原则：仅采用交互、信息结构和可发现性作为行为参照，不复制 Tavo 资产、配色或超出当前授权范围的 feature。
- 项目约定：`CLAUDE.md`；Android only；聊天页入口属于当前会话，共享配置由工坊/设置管理；正常保存静默，只有失败才提示。

## 2. 覆盖情况

| Domain | Evidence inspected | Result |
| --- | --- | --- |
| Accessibility | Widget source、`NyxMotion`、`uiautomator` 控件树、对比度计算；未做 TalkBack | 3 findings + 2 low |
| Layout | 当前运行截图、drawer/sidebar/stage source；未做 320dp/200% 缩放 | 2 findings |
| Writing | Settings、Trash、Studio、Appearance、memory、onboarding 文案源 | 3 findings |
| Typography | `app_theme.dart`、`nyx_theme.dart`、chat header/status source | 2 findings |
| Colors | 按声明颜色与 alpha 合成计算 4 组对比度 | 2 findings |
| UI polish | Chat、stage、drawer、manager、model setup source/screenshots | 4 findings |
| Motion | `chat_history_controls.dart`、`chat_conversation.dart`、`nyx_motion.dart` | 1 finding |

## 3. Findings

| Severity | Domain | Location | Before | After | Why |
| --- | --- | --- | --- | --- | --- |
| HIGH | UI / Layout | `lib/features/stories/presentation/widgets/chat_conversation.dart:323-356`, `lib/features/stories/presentation/pages/chat_page.dart:1177-1191`, `lib/features/stories/presentation/widgets/nyx_galgame_stage.dart:157-193,312-315` | 视觉小说分支在传入 `bottomOverlay` 前直接返回；批量选择条、继续生成、快捷动作不可见或不可达；隐藏 chrome 后无可见恢复入口 | 将 `bottomOverlay`、`onContinue: turn.onContinue`、`onOpenActions` 传入 stage，并恢复“轻点恢复对话”；或在 stage 禁用“批量选中到此楼层” | 批量选择会进入无控件、无取消提示的死状态；“继续剧情”是常驻死按钮。Tavo 的聊天壳保持输入与最近回复操作稳定可见（`tavo-page-map-2026-11-22.md:100-142`） |
| HIGH | Writing / data safety | `lib/features/settings/presentation/pages/settings_page.dart:169-172`, `lib/app/routes.dart:141-142`, `lib/features/trash/presentation/pages/trash_page.dart:60-83` | 文案承诺“30 天内可恢复已删除项”，但没有生产写入回收站的路径；路由未传 `onRestoreItem`，`takeForRestore` 会移除快照却什么都不恢复 | 接通软删除与恢复，或在未接通前删除入口与承诺文案；无恢复回调时禁用“恢复” | 用户会误以为删除可恢复；当前行为是静默数据丢失，且失败提示在 `_load()` 中被清掉 |
| HIGH | Color / Accessibility | `lib/features/stories/presentation/widgets/chat_dialogue_message.dart:263-278`, `lib/app/theme/nyx_theme.dart:139-153`, `lib/app/theme/app_theme.dart:211-212` | 旧纸典藏状态下，`labelSmall` 10sp 状态文字 `#7A6D5E` 落在合成背景 `#EFE8DC` 上，实测 **4.13:1** | 改用 `bodySmall`，颜色用 `nyx.text`；同背景为 **12.54:1** | 低于 WCAG 1.4.3 AA 的 4.5:1；“回复失败，可重试”等状态最容易被低视力用户漏掉 |
| HIGH | Onboarding / Model setup | `lib/features/model_settings/presentation/view_models/model_provider_view_model.dart:156,509`, `lib/features/model_settings/presentation/pages/model_settings_page.dart:437-447`, `lib/features/onboarding/presentation/pages/onboarding_page.dart:97-100` | 新建供应商并填好模型后，`_target` 仍是 `currentTarget=null`；保存调用 `select(null)`。用户返回引导后第 2 步仍显示“填写连接地址、API Key 和模型…”，首次发消息会得到“尚未选择模型” | 保存首个供应商时自动选择其第一个模型；`currentTarget` 为空时，在模型列表未选中项上提供显式“使用”按钮，而不是只靠无提示的 `onTap` | 核心首启任务做完后仍被判失败，且直接阻断聊天。Tavo 的 New chat API 保存时把模型作为 API 的一部分 |
| MEDIUM | Layout / IA | `lib/features/stories/presentation/pages/chat_page.dart:952-954`, `lib/features/stories/presentation/pages/chat_page.dart:100`, `lib/features/stories/presentation/widgets/chat_header.dart:70-89` | 主标题恒为“对话”；角色名放在 10sp 副标题 | 用会话标题或角色名作主标题，把“对话”降为副标题或去掉 | Tavo 的 `139_chat.png` 直接以 Elara 作标题。当前主页面在任何会话都无法一眼识别对象 |
| MEDIUM | UI / discoverability | `lib/features/stories/presentation/widgets/chat_dialogue_message.dart:179-190` | 消息操作完全依赖长按整段正文；没有可见按钮 | 在最新助手回复下放一排紧凑图标：重新生成、继续生成、复制/角色扮演等，复用现有回调 | Tavo 在最近回复下直接显示 regenerate / continue / inspire；当前长按还容易与文本选择冲突 |
| MEDIUM | Color / UI | `lib/features/stories/presentation/widgets/chat_composer.dart:75-77`, `lib/app/theme/app_theme.dart:58-61` | 输入框描边在白底上几乎不可见：composer 为 `#F3F3F6` / `#FFFFFF` = **1.11:1**，表单输入为 `#E5E5EA` / `#FFFFFF` = **1.26:1** | 使用满足 3:1 的语义输入边框 token；不要靠 alpha 继续削弱 | 低于 WCAG 1.4.11 AA 的 3:1，用户难以判断哪里可编辑、焦点在哪里 |
| MEDIUM | Writing / data safety | `lib/features/memory/presentation/pages/memory_settings_page.dart:459-469` | 红色删除图标一点即删，用户写的记忆正文直接移出列表并自动保存 | 删除前调用项目已有的 `confirmDelete`，明确“无法撤销” | 与角色、资源、回收站的删除保护不一致；误触不可恢复 |
| MEDIUM | Writing / error recovery | `lib/features/memory/presentation/pages/memory_settings_page.dart:92-104,213-231` | “保存记忆设置失败，请重试。”旁的“重试”执行 `_load()`，重新读取旧值，丢弃刚编辑的设置 | 暂存失败 payload，“重试”重新执行 `_saveSettings(pending)` | 按钮文案与实际行为相反，用户会重复输入或以为设置已恢复 |
| MEDIUM | UI / affordance | `lib/features/appearance/presentation/pages/appearance_hub_page.dart:48` | 外观页常驻 `TextButton(onPressed: null, child: Text('导出'))`，项目内无对应实现 | 删除该 action，或接入真实回调后再显示 | 可访问的死控件，降低对整页可信度 |
| MEDIUM | Writing / IA | `lib/features/studio/presentation/widgets/studio_module_tile.dart:11`, `lib/features/studio/presentation/widgets/studio_module_navigation.dart:32`, `lib/features/studio/presentation/pages/studio_page.dart:56-62` | 插件、快捷短语、人设、本地资源管理器没有自定义摘要，统一显示“尚未配置”，但这些入口可用 | `subtitle` 为空时不渲染副标题；有摘要时显示真实摘要 | Tavo More 页显示当前值或状态；Nyx 反而把可用模块说成未配置，阻碍发现 |
| MEDIUM | Layout / data presentation | `lib/features/usage_stats/presentation/pages/usage_stats_page.dart:255-258` | 30 天/全部统计的图表只画最后 14 天，标题和指标卡仍按所选周期显示 | 横向滚动展示完整序列，或明确标注“最近 14 天” | 图表与筛选周期矛盾，用户会把局部趋势当作完整趋势 |
| MEDIUM | Onboarding / recoverability | `lib/features/onboarding/presentation/pages/onboarding_page.dart:49-53`, `lib/features/onboarding/data/repositories/local_onboarding_repository.dart:34-45` | “跳过引导”一点即写完成标记，没有确认，没有重置入口；Tavo 在 Settings → Quick start 保留可重进的引导 | 加确认弹窗，或提供 `clearCompleted()` + Settings 中的“查看引导”入口 | 误触后唯一 setup checklist 消失；功能仍可配置，但新用户失去可返回的指导路径 |
| LOW | Accessibility / UI | `lib/features/stories/presentation/widgets/chat_conversation.dart:286-293` | 沉浸阅读时 header 降到 22% 不透明度，但两个 IconButton 仍可点击 | 用 `IgnorePointer` + 透明，或保持可感知的不透明度 | 用户看不见却可能误触打开抽屉/侧栏 |
| LOW | Motion | `lib/features/stories/presentation/widgets/chat_history_controls.dart:122-124`, `lib/features/stories/presentation/widgets/chat_conversation.dart:287-290` | 硬编码 180ms 动画，绕过 `NyxMotion.duration(context, …)` 的减弱动效策略 | 改用项目已有的 `NyxMotion.duration(context, NyxMotion.short)` | 开启系统“移除动画”后仍有视觉过渡，且与其余页面不一致 |

## 4. 附录：未纳入主表的候选问题

以下问题有源码证据，但受 15 条上限约束，没有纳入正式排序：

- `lib/features/library/presentation/pages/library_page.dart:54-63`：导入成功后只刷新列表，不清除当前搜索/筛选；新卡可能被旧筛选隐藏。
- `lib/features/smart_import/presentation/widgets/character_import_preview.dart:62-67`：`portrait == null` 才显示“选择头像”，PNG/CHARX 已有头像时无法更换。
- `lib/features/library/presentation/widgets/library_empty_state.dart:52-74`, `lib/features/library/presentation/widgets/library_content.dart:86-91`：筛选空态把“导入角色卡”作为主按钮，但真正该做的是“重置筛选”。
- `lib/features/model_settings/presentation/widgets/model_protocol_controls.dart:48-49,65-66`：provider preset chips 的 `SizedBox(height: 36)` 与 `VisualDensity.compact` 低于项目自身 44dp 控件习惯。
- `lib/features/model_settings/presentation/widgets/model_delete_dialog.dart:29-33,129-133,178-181`：浅色主题下删除确认正文 `muted` 落在 `surfaceAlt` 上约为 4.44:1 / 3.95:1，低于 14sp 正文 4.5:1。
- `lib/features/library/presentation/widgets/character_card_fields.dart:40-44`：多个“移除开场白”按钮 accessible name 完全相同，无法区分目标。

## 5. Verification

- `flutter build apk --debug`：成功。
- `adb -s emulator-5590 install -r build/app/outputs/flutter-apk/app-debug.apk`：成功；启动 `app.nyx.nyx/.MainActivity`。
- 实际截图与观察，保存在 `.test-artifacts/ui-review/`：
  - `01-launch.png`：聊天空态、会话入口。
  - `02-history-drawer.png`、`07-drawer-confirm.png`：会话列表、底部四个入口、会话操作。
  - `03-chat-populated.png`：当前会话侧栏、主题/排版/模型/资源入口。
  - `04-chat-populated.png`：视觉小说舞台，底部“继续剧情”确为禁用态。
  - `05-history-actions.png`：归档筛选视图。
  - `06-studio.png`：小说排版与底部输入区。
- 对比度按声明颜色与 alpha 合成计算，非截图估算：
  - 状态文字：`#7A6D5E` on `#EFE8DC` = 4.13:1；换用 `nyx.text` = 12.54:1。
  - Composer 边框：`#F3F3F6` on `#FFFFFF` = 1.11:1。
  - 表单输入边框：`#E5E5EA` on `#FFFFFF` = 1.26:1。
- Tavo 对照依据：`tavo-ui-study-2026-11-22.md:52-214`、`tavo-page-map-2026-11-22.md:100-142`、`tavo-button-crawl-2026-11-22.md:69-95`、截图 `139_chat.png`。
- 未验证：TalkBack 焦点顺序、200% 字体缩放、键盘弹出后的布局、真实删除/恢复写入、所有二级编辑页的运行时状态、首启模型链路未在当前 emulator 中完整重放。

## 6. Verdict

`Block`：4 个 HIGH finding 未修复，分别涉及舞台模式交互陷阱、回收站数据丢失风险、状态文字对比度失败、首启模型配置完成状态错误。其余 MEDIUM/LOW 作为后续修复清单。
