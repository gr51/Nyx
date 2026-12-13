<div align="center">
  <img src="assets/brand/nyx_static_icon.png" width="96" height="96" alt="Nyx" />
  <h1>Nyx</h1>
  <p><strong>Android 原生角色扮演应用：装好就能开聊，支持多格式角色卡、视觉小说舞台、长期记忆与沙箱插件。</strong></p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases">Releases</a> &nbsp;|&nbsp;
    <a href="README.md">中文</a> &nbsp;|&nbsp;
    <a href="README.en.md">English</a>
  </p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases"><img src="https://img.shields.io/github/v/release/gr51/Nyx?style=flat-square&label=release&sort=semver" alt="Release" /></a>
    <a href="https://github.com/gr51/Nyx/stargazers"><img src="https://img.shields.io/github/stars/gr51/Nyx?style=flat-square&label=stars" alt="Stars" /></a>
    <a href="https://github.com/gr51/Nyx/blob/main/LICENSE"><img src="https://img.shields.io/github/license/gr51/Nyx?style=flat-square&label=license" alt="License" /></a>
    <img src="https://img.shields.io/badge/platform-Android%208.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Platform" />
    <img src="https://img.shields.io/badge/flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
  </p>
</div>

---

在手机上玩 AI 角色扮演，很多时候不是在部署服务端、折腾浏览器套壳，就是在忍受卡顿的网页排版和丢失的上下文。

> **打开手机，就能拥有一台顺手、好看、可扩展的原生角色扮演客户端。**

Nyx 使用 Flutter 构建，专为 Android 交互与阅读体验打磨。你可以直接导入常见角色卡、预设、世界书与正则，自由切换气泡、小说或视觉小说舞台布局，接入任意 OpenAI 兼容 / Anthropic / Gemini 接口，所有记录与配置都安全留在你的设备里。

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="原生角色卡对话" width="240" /><br /><sub>原生角色卡与交互脚本面板</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="当前会话设置" width="240" /><br /><sub>会话配置与资源绑定</sub></td>
      <td align="center"><img src="assets/readme/workshop.png" alt="工坊与资产管理" width="240" /><br /><sub>工坊与全局资产管理</sub></td>
    </tr>
  </table>
</div>

---

## 主要功能

- **多格式角色卡与人设**：支持 `chara_card_v1 / v2 / v3` JSON、内嵌 `PNG`、`CHARX` 与 `.nyxcard` 导入导出；支持封面与离线素材托管、多套用户人设、群聊轮转（顺序 / 触发 / 手动发言）与表情立绘联动。
- **三种阅读布局与四套昼夜主题**：支持 **气泡（Bubble）**、**小说（Novel）** 与 **视觉小说舞台（Galgame）** 三种布局，内置深潭青瓷、靛青薄雾、晨雾青瓷、旧纸典藏四套主题，支持高度与字号自定义。
- **完整的对话流控制**：支持多候选回复（Swipe）、消息编辑/删除/隐藏、带意见重写、会话分支、会话内搜索、书签时间轴与剧情回顾。
- **剧情剧本、记忆与上下文压缩**：支持最多 64 幕分幕剧本、会话记忆与跨会话角色记忆（支持升格与遗忘）、SQLite 向量召回、自动摘要与按令牌阈值触发的上下文压缩。
- **提示词资源与多模型路由**：支持预设片段、顺序组、令牌预算、触发条件、递归世界书（黏性 / 冷却 / 延迟）、正则规则与快捷短语；支持多厂商供应商管理、会话独立模型覆盖、辅助模型分流（摘要 / 翻译 / 压缩）与用量统计。
- **会话生图与角色形象**：支持按当前剧情自动或手动生成插图、维护角色形象档案、选择同场出场角色及一键设为角色/人设头像。
- **插件系统与原生卡片脚本**：内置预装 ESM 插件（酒馆格式导入、酒馆助手 API、MVU 变量、状态栏 HUD 等），支持安装外部 TPG 插件包；脚本运行在受限 QuickJS-NG / WebView 沙箱中，按会话独立授权。

---

## 下载与安装

前往 [GitHub Releases](https://github.com/gr51/Nyx/releases) 下载 APK 直接安装：

| 文件名 | 适用设备 |
| --- | --- |
| `nyx-v0.2.0-android-arm64-v8a.apk` | 主流 64 位 Android 手机 / 平板（推荐） |

运行环境：Android 8.0（API 26）及以上。

---

## 基本用法

1. 安装并打开 Nyx，前往 **模型设置 → 供应商** 添加你的模型接口（支持 OpenAI 兼容、Anthropic、Gemini）。
2. 在 **角色** 页点击右上角导入 `.png` / `.json` / `.charx` / `.nyxcard` 角色卡，或直接体验内置的原生角色卡。
3. 在 **工坊** 中可统一管理全局预设、世界书、正则规则、快捷短语与插件。
4. 进入对话后，点击右上角打开 **当前会话侧栏**，可随时切换布局外观、模型、绑定资源或调整插件权限。

---

## 架构概览

<div align="center">
  <img src="assets/readme/architecture.zh-CN.svg" alt="Nyx 架构概览" width="760" />
</div>

---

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

# 构建 arm64 Release APK
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

修改 `plugins/bundled/` 下的预装插件后，运行打包脚本重新生成工件：

```bash
python tool/pack_bundled_plugins.py
```

---

## 数据与隐私

- 所有聊天记录、角色卡、记忆、预设与世界书均保存在设备本地应用目录。
- API Key 保存在 Android 系统安全存储（Keystore），仅在发起对话或生图请求时发送至你自行配置的接口地址。

---

## 致谢

- 感谢以下参考项目带来的设计启发：[SillyTavern](https://github.com/SillyTavern/SillyTavern) · [TauriTavern](https://github.com/Darkatse/TauriTavern)
- 友情链接：[LINUX DO](https://linux.do/) —— 学 AI，上 L 站

## 开源协议

- 本项目基于 [GNU Affero General Public License v3.0 (AGPLv3)](LICENSE) 开源。
- 项目内嵌的第三方组件（QuickJS-NG、Vue、jQuery、Lodash、Zod、YAML、Tiktoken 等）均保留其各自原始许可证（MIT / ISC）。
