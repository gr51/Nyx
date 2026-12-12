<div align="center">

<img src="assets/brand/nyx_static_icon.png" alt="Nyx" width="120" height="120" />

# Nyx

**本地优先的 Android 原生角色扮演应用**

[English](README.md) · **简体中文**

[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://github.com/gr51/Nyx)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Release](https://img.shields.io/badge/Release-v0.1.0-111827)](https://github.com/gr51/Nyx/releases)

</div>

---

Nyx 是一个使用 Flutter 编写的本地优先 Android 角色扮演客户端。所有角色卡、会话、预设、世界书、记忆与向量索引均存储在本地设备；不依赖中心化账号或云端同步服务，可按需接入 OpenAI 兼容、Anthropic、Gemini 等模型接口。

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="对话界面" width="240" /><br /><sub>对话与卡片交互</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="当前会话设置" width="240" /><br /><sub>会话配置与资源绑定</sub></td>
      <td align="center"><img src="assets/readme/workshop.png" alt="工坊与资产管理" width="240" /><br /><sub>工坊与全局资产</sub></td>
    </tr>
  </table>
</div>

## 功能一览

### 角色卡与人设
- **多格式导入导出**：支持 `chara_card_v1 / v2 / v3` JSON、内嵌 `PNG`、`CHARX` 与 `.nyxcard`；支持封面与离线素材托管。
- **人设管理**：支持多套用户人设与自定义头像，可在全局与单会话级别切换和编辑。
- **群聊与阅读模式**：支持多角色群聊轮转（顺序 / 触发 / 手动发言），提供气泡、小说、视觉小说舞台三种布局与表情立绘显示。

### 对话、剧情与记忆
- **消息流操作**：支持多候选回复（Swipe）、消息编辑/删除/隐藏、带意见重写、会话分支、会话内搜索与书签跳转。
- **剧情剧本**：支持总体大纲与最多 64 幕分幕目标，按配置深度注入上下文并随分支继承。
- **记忆与上下文压缩**：内置会话记忆、角色级跨会话记忆（支持升格与物理遗忘）、本地 SQLite 向量检索、自动摘要与按令牌阈值触发的上下文压缩。

### 预设、世界书、模型与生图
- **提示词与资源**：支持预设片段、顺序组、上下文令牌预算、生成触发条件、世界书（递归激活 / 黏性 / 冷却 / 延迟）、正则规则与快捷短语。
- **多模型路由**：支持多厂商模型连接、会话独立模型覆盖、辅助模型分流（摘要 / 翻译 / 压缩）与本地用量统计。
- **会话生图与角色形象**：支持按当前剧情提炼画面生成插图、维护角色形象档案、选择同场出场角色及一键设为角色/人设头像。

### 插件与扩展
- 内置预装 ESM 插件（酒馆格式导入、酒馆助手 API、MVU 变量、状态栏 HUD 等），支持安装外部 TPG 插件包。
- 每个会话独立管理插件授权；卡内脚本运行在受限 WebView / QuickJS 沙箱中。
- 支持 `.nyxcard` 原生卡片的声明式状态栏、触发规则、卡级偏好与卡内脚本。

## 下载与安装

前往 [Releases](https://github.com/gr51/Nyx/releases) 下载对应架构的 APK：

| 文件名 | 适用设备 |
| --- | --- |
| `nyx-v0.1.0-android-arm64-v8a.apk` | 主流 64 位 Android 手机/平板（推荐） |
| `nyx-v0.1.0-android-armeabi-v7a.apk` | 32 位 ARM Android 设备 |
| `nyx-v0.1.0-android-x86_64.apk` | x86_64 模拟器或平板 |
| `nyx-v0.1.0-android-universal.apk` | 全架构通用安装包 |

## 从源码构建

### 环境要求
- Flutter SDK（Dart `^3.14.0`）
- Android SDK（`minSdk 26`）
- Python 3（仅重新打包 `plugins/bundled/` 预装插件时需要）

### 常用命令

```bash
# 获取依赖
flutter pub get

# 静态分析
flutter analyze lib/

# 运行到已连接的 Android 设备
flutter run

# 按架构拆分构建 Release APK
flutter build apk --release --split-per-abi

# 构建全架构通用 Release APK
flutter build apk --release
```

修改 `plugins/bundled/` 下的预装插件后，运行打包脚本重新生成工件：

```bash
python tool/pack_bundled_plugins.py
```

## 目录结构

| 目录 | 说明 |
| --- | --- |
| `lib/app/` | 依赖注入、路由、主题与备份恢复 |
| `lib/core/` | 平台通道、原子文件存储、Drift/SQLite 文档库与网络层 |
| `lib/features/stories/` | 会话、消息流、生成调度、分支、搜索、书签与聊天界面 |
| `lib/features/library/` | 角色库、多格式编解码、托管素材与导出 |
| `lib/features/chat_resources/` | 预设、世界书、正则、快捷短语与提示词装配 |
| `lib/features/memory/` | 会话记忆、跨会话角色记忆与向量检索 |
| `lib/features/image_generation/` | 会话生图、角色形象与生图调度 |
| `lib/features/rules/`、`tables/` | 规则引擎与结构化表格 |
| `lib/features/plugins/` | 插件契约、宿主接线、JS 桥与安装包仓库 |
| `plugins/bundled/` | 预装 ESM 插件源码与 manifest |

## 数据与隐私

所有聊天记录、角色卡、记忆、预设与世界书保存在设备本地应用目录；API Key 保存在 Android 系统安全存储（Keystore），仅在发起请求时发送至你配置的接口地址。
