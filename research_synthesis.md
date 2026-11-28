# Nyx 架构演进与移动端 AI UI 设计调研报告

## 第一部分：架构演进与参考项目洞察 (`RefAndArchAnalyzer`)

本部分分析了 Nyx 的垂直分层架构与 SillyTavern 生态的兼容边界。

### 1. 核心架构洞察
* **运行时契约分层**：
    * **卡内前端脚本 (TavernHelper)**：通过 WebView 挂载 `<iframe>` 注入 `TavernHelper.*` API，处理消息 CRUD 与宏触发。Nyx 目前已通过 `CompatibilityScriptHost` 实现了该层级的主动式隔离与生命周期控制。
    * **MVU 状态引擎**：Nyx 完美适配了 MVU 数据规约，将状态挂载于 `message.variables`，不需改动即可对接社区 MVU 数据。
    * **前端扩展**：针对强依赖 DOM 操作的桌面端插件（如 RPG Companion），未来需通过 `CompatBridge` 模拟轻量级 DOM API。
* **Nyx 优势**：纵深防御的 Android WebView 沙箱（`Ticket` URL 校验）、乐观镜像同步协议（解决 JS 同步读取与 Dart 异步持久化的冲突）、以及备份冻结排空机制（数据一致性保护）。
* **优化方向**：
    * **多楼层渲染**：提升 `CompatibilityProjection` 渲染深度，支持多卡片联动。
    * **存储分层**：将热数据（会话日志）迁移至 SQLite，仅将 JSON 快照作为导出格式，解决 8MB 整包保存瓶颈。

## 第二部分：移动端 AI 角色扮演 UI 设计提案 (`RealUiDesignScout`)

本部分调研了 Character.ai、Claude 等行业标杆，并结合 Material 3 规范制定 Nyx 的视觉重构方案。

### 1. 设计建议概要
* **布局模式（Layout Modes）**：
    * **Bubble（快速对话）**：轻量化聊天流，AI 采用编辑排版而非气泡堆砌。
    * **Novel（沉浸叙事）**：全宽 editorial 排版，通过行高（`1.62`）与段间距实现沉浸阅读。
    * **Galgame（视觉舞台）**：底部 docking 半透明叙事框，支持单点 HUD 隐藏，强化立绘与背景的表现力。
* **色系与语义表面（Dark Mode 优先）**：
    * 采用暖 Obsidian（暖曜石）色系：根表面 `#0F1014`，交互容器 `#1E212B`，配合 `1dp` 极细 hairline border。
    * 避免使用强对比的阴影，转向基于 Tonal Ladder（色调梯次）的分层设计。

---

## 第三部分：待办事项完成度
- [X] 子代理调研整理 (架构对比与 UI 基准模式)
- [X] 放宽大卡脚本大小限制（已解开 512KiB 枷锁）
- [X] 修复卡片授权持久化语法错误
- [X] 解决 Galgame 舞台渲染布局嵌套故障
