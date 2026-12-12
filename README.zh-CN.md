<div align="center">

<img src="assets/brand/nyx_static_icon.png" alt="Nyx" width="120" height="120" />

# Nyx

**本地优先的原生 Android 角色扮演应用，开箱即用，可插拔扩展。**

[English](README.md) · **简体中文**

[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://github.com/gr51/Nyx)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Version](https://img.shields.io/badge/Version-0.1.0-111827)](https://github.com/gr51/Nyx/releases)

</div>

---

Nyx 是一套从零构建的原生 Flutter 角色扮演客户端。核心坚持**本地优先、零外部依赖**：不安装任何插件、不执行卡内脚本，也能完成完整的角色扮演流程——导入角色卡、管理预设与世界书、推进剧情、保存分支并随时续玩。

当你需要更丰富的玩法时，公开插件 SDK 与沙箱协议让酒馆兼容、状态栏 HUD、规则引擎、表格与卡片脚本都以**可选、显式授权的插件**形态运行，而不是把所有历史包袱硬编码进内核。

## Nyx 适合你吗？

- **想要手机端原生流畅体验**：告别浏览器套壳与频繁刷新，消息流、会话搜索、书签跳转与卡片渲染围绕移动端首帧与低内存深度优化。
- **重视数据主权与离线可用**：会话、角色卡、人设、世界书、记忆与向量索引全部存在本地；API Key 走系统安全存储，支持完整备份与原子恢复。
- **同时玩原生卡与酒馆生态**：原生支持 `V1 / V2 / V3`、`PNG`、`CHARX` 与 `.nyxcard` 角色卡，内置预装插件即可无缝衔接酒馆世界书、正则、MVU 变量与卡内脚本。
- **喜欢把故事当作作品经营**：提供带意见重写、分幕剧情剧本、群聊多角色轮转、跨会话角色记忆、自动上下文压缩与会话级生图。

## 核心能力

### 角色与人设
- **多格式导入导出**：支持 `chara_card_v1 / v2 / v3` JSON、内嵌 `PNG`、`CHARX` 与原生 `.nyxcard`；声明的离线图片与字体素材按规范托管。
- **独立人设体系**：支持多套用户人设与托管头像，可在全局与单会话级别随时切换或编辑。
- **群聊与舞台**：支持多角色群聊轮转（顺序 / 触发 / 手动指定发言），以及气泡、小说、视觉小说舞台三种阅读布局与表情立绘联动。

### 对话、剧情与记忆
- **消息流与分支**：支持多候选回复（Swipe）、原地编辑、删除、隐藏、按意见重写（Regenerate with Guidance）、会话分支、全文搜索与书签原地定位。
- **剧情剧本（Story Script）**：支持总体大纲与最多 64 幕分幕目标，按需注入上下文并随分支继承。
- **双层记忆与压缩**：内置会话记忆与角色级跨会话记忆（支持升格与物理遗忘）、本地 SQLite 向量召回、自动摘要与基于令牌阈值的自动上下文压缩。

### 资源、模型与生图
- **提示词工程**：完整支持预设片段、顺序组、上下文令牌预算、生成触发条件、世界书（递归激活 / 黏性 / 冷却 / 延迟）与正则替换。
- **多模型连接**：支持 OpenAI 兼容、Anthropic、Gemini 等多厂商连接配置、渠道路由、独立辅助模型（摘要 / 翻译 / 压缩）与本地用量账本。
- **会话级生图与角色形象**：根据剧情自动提炼画面并生成插图，支持角色外观档案、同场景出场人物绑定、头像一键设为角色/人设头像。

### 插件架构与 NyxCard
- **核心与生态解耦**：本体持有消息、变量、资源、规则、表格与存储；酒馆格式导入、酒馆助手脚本 API、MVU 协议等能力通过预装 ESM 插件经公开 SDK（ABI v2）接入。
- **NyxCard 原生运行时**：`.nyxcard` 支持声明式 `statusHud` 状态栏、`rulePack` 触发规则（`beforeSend` / `afterReply` 等六类事件）、卡级偏好以及显式授权的卡内 ESM 脚本。
- **严格隔离**：每个会话独立记录插件授权与租约；卡内脚本运行在受限 WebView / QuickJS 沙箱中，私有文件按插件隔离。

## 模块概览

| 目录 | 说明 |
| --- | --- |
| `lib/app/` | 应用组合根、依赖注入、路由、主题与备份恢复协调 |
| `lib/core/` | 平台通道、原子文件存储、Drift/SQLite 文档库、网络与诊断 |
| `lib/features/stories/` | 会话、消息流、生成调度、分支、搜索、书签与聊天界面 |
| `lib/features/library/` | 角色库、多格式编解码、托管素材与导出 |
| `lib/features/chat_resources/` | 预设、世界书、正则、快捷短语与提示词装配 |
| `lib/features/memory/` | 会话记忆、跨会话角色记忆与本地向量检索 |
| `lib/features/image_generation/` | 会话生图、角色形象与生图调度 |
| `lib/features/rules/`、`tables/` | 原生规则引擎与结构化表格 |
| `lib/features/plugins/` | 插件公开契约、宿主接线、JS 桥与安装包仓库 |
| `plugins/bundled/` | 预装 ESM 插件源码与 manifest |

## 快速开始

### 环境要求
- Flutter SDK（Dart `^3.14.0`）
- Android SDK（用于构建与运行 Android 客户端）
- Python 3（仅在重新打包 `plugins/bundled/` 预装插件时需要）

### 运行与构建

```bash
# 获取依赖
flutter pub get

# 静态分析
flutter analyze lib/

# 在已连接的 Android 设备或模拟器上运行
flutter run

# 构建 Android Release APK
flutter build apk --release
```

如需修改 `plugins/bundled/` 下的预装插件，修改后执行打包脚本同步生成 TPG 工件与清单：

```bash
python tool/pack_bundled_plugins.py
```

## 文档

- [产品与模块说明](docs/业务说明.md)
- [开发规范](docs/开发规范.md)

## 隐私与数据

Nyx 不依赖中心化账号或云端同步服务。所有聊天记录、角色卡、记忆、预设与世界书均保存在设备本地应用目录；模型与生图 API 密钥存储于系统安全存储（Android Keystore），仅在发起对应模型请求时发送至你自行配置的接口地址。
