<div align="center">
  <img src="assets/brand/nyx_static_icon.png" width="96" height="96" alt="Nyx" />
  <h1>Nyx</h1>
  <p><strong>Android 原生 AI 角色扮演应用：完整兼容 SillyTavern 角色卡 / 预设 / 世界书 / 正则，装好就能开聊，支持视觉小说舞台、长期记忆与沙箱插件。</strong></p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases">Releases</a> &nbsp;|&nbsp;
    <a href="https://discord.gg/QQJGsDEFne">Discord</a> &nbsp;|&nbsp;
    <a href="README.md">中文</a> &nbsp;|&nbsp;
    <a href="README.en.md">English</a>
  </p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases"><img src="https://img.shields.io/github/v/release/gr51/Nyx?style=flat-square&label=release&sort=semver" alt="Release" /></a>
    <a href="https://discord.gg/QQJGsDEFne"><img src="https://img.shields.io/badge/Discord-加入社区-5865F2?style=flat-square&logo=discord&logoColor=white" alt="Discord" /></a>
    <a href="https://github.com/gr51/Nyx/stargazers"><img src="https://img.shields.io/github/stars/gr51/Nyx?style=flat-square&label=stars" alt="Stars" /></a>
    <a href="https://github.com/gr51/Nyx/blob/main/LICENSE"><img src="https://img.shields.io/github/license/gr51/Nyx?style=flat-square&label=license" alt="License" /></a>
    <img src="https://img.shields.io/badge/platform-Android%208.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Platform" />
    <img src="https://img.shields.io/badge/flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
  </p>
</div>

---

在手机上玩 AI 角色扮演，很多时候不是在部署服务端、折腾浏览器套壳，就是在忍受卡顿的网页排版和丢失的上下文。

> **打开手机，就能拥有一台顺手、好看、可扩展的原生角色扮演客户端。**

Nyx 使用 Flutter 构建，专为 Android 交互与阅读体验打磨。你可以**一键导入 SillyTavern 的角色卡、预设、世界书与正则**，零成本迁移现有资源；自由切换气泡、小说或视觉小说舞台布局；接入任意 OpenAI 兼容 / Anthropic / Gemini 接口。所有记录与配置都安全留在你的设备里，不经过任何第三方服务器。

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="原生角色卡对话" width="240" /><br /><sub>原生角色卡与视觉小说舞台</sub></td>
      <td align="center"><img src="assets/readme/theme_light.png" alt="主题与排版" width="240" /><br /><sub>四套主题与三种阅读排版</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="当前会话设置" width="240" /><br /><sub>会话配置与资源绑定</sub></td>
    </tr>
  </table>
</div>

---

## 主要功能

- **多格式角色卡与人设**：支持 SillyTavern 标准 `chara_card_v1 / v2 / v3` JSON、内嵌 `PNG`、`CHARX` 与 `.nyxcard` 导入导出；支持封面与离线素材托管、多套用户人设、群聊轮转（顺序 / 触发 / 手动发言）与表情立绘联动。
- **三种阅读布局与四套昼夜主题**：支持 **气泡（Bubble）**、**小说（Novel）** 与 **视觉小说舞台（Galgame）** 三种布局，内置深潭青瓷、靛青薄雾、晨雾青瓷、旧纸典藏四套主题，支持高度与字号自定义。
- **完整的对话流控制**：支持多候选回复（Swipe）、消息编辑/删除/隐藏、带意见重写、会话分支、会话内搜索、书签时间轴与剧情回顾。
- **剧情剧本、记忆与上下文压缩**：支持最多 64 幕分幕剧本、会话记忆与跨会话角色记忆（支持升格与遗忘）、SQLite 向量召回、自动摘要与按令牌阈值触发的上下文压缩。
- **提示词资源与多模型路由**：支持预设片段、顺序组、令牌预算、触发条件、递归世界书（黏性 / 冷却 / 延迟）、正则规则与快捷短语；支持多厂商供应商管理、会话独立模型覆盖、辅助模型分流（摘要 / 翻译 / 压缩）与用量统计。
- **会话生图与角色形象**：支持按当前剧情自动或手动生成插图、维护角色形象档案、选择同场出场角色及一键设为角色/人设头像。
- **插件系统与原生卡片脚本**：内置预装 ESM 插件（酒馆格式导入、酒馆助手 API、MVU 变量），支持安装外部 TPG 插件包；脚本运行在受限 QuickJS-NG / WebView 沙箱中，按会话独立授权。

---

## 与网页套壳酒馆对比

| | Nyx | 手机浏览器 + SillyTavern 服务端 |
| --- | --- | --- |
| 部署 | 装 APK 即用 | 需要自部署服务端（Termux / PC / 云主机） |
| 交互 | 原生界面，手势/动画流畅 | 网页套壳，排版与手势常为桌面设计 |
| 数据存储 | 全部本地，无服务端依赖 | 依赖服务端存活，换设备需迁移 |
| 资源兼容 | 直接导入酒馆角色卡 / 预设 / 世界书 / 正则 | 原生 |
| 阅读布局 | 气泡 / 小说 / 视觉小说舞台 | 单一网页布局 |
| API Key | Android Keystore 加密存储 | 明文存于服务端配置 |

---

## 下载与安装

前往 [GitHub Releases](https://github.com/gr51/Nyx/releases) 下载最新的 Nyx APK。一个安装包支持 arm64-v8a 和 x86_64 设备，离线语音引擎仅支持 arm64-v8a。

运行环境：Android 8.0（API 26）及以上。

**从 0.2.6 升级**：请用浏览器下载新版 APK，直接覆盖安装。保留原应用即可，无需卸载。

**从 0.2.7 起**：在「设置 → 检测更新」中选择「应用内更新」。Nyx 校验安装包后会打开系统安装器。首次使用时，按系统提示允许 Nyx 安装未知来源应用，返回后点击「立即安装」。

---

## 基本用法

1. 安装并打开 Nyx，前往 **模型设置 → 供应商** 添加你的模型接口（支持 OpenAI 兼容、Anthropic、Gemini）。
2. 在 **角色** 页点击右上角导入 `.png` / `.json` / `.charx` / `.nyxcard` 角色卡，或直接体验内置的原生角色卡。
3. 在 **工坊** 中可统一管理全局预设、世界书、正则规则、快捷短语与插件。
4. 进入对话后，点击右上角打开 **当前会话侧栏**，可随时切换布局外观、模型、绑定资源或调整插件权限。

---

## 常见问题

**需要联网吗？**
调用在线模型、检查和下载更新时需要联网。Nyx 启动时会访问 GitHub 检查更新，不做遥测上报。

**API Key 安全吗？**
Key 加密保存在 Android 系统 Keystore，只在向你配置的接口地址发起请求时使用。

**有 iOS / Windows 版吗？**
目前专注 Android；iOS 与桌面端视社区需求排期。

**从 SillyTavern 迁移麻烦吗？**
角色卡（`PNG` / `JSON` / `CHARX`）、预设、世界书、正则均可直接导入；已有聊天记录暂不支持迁移。

**如何备份数据？**
应用数据全部保存在本地应用目录，备份该目录即可完整还原。

---

## 架构概览

<details>
<summary>展开架构图</summary>

<div align="center">
  <img src="assets/readme/architecture.zh-CN.svg" alt="Nyx 架构概览" width="760" />
</div>

</details>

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

# 构建覆盖 arm64-v8a 与 x86_64 的单个 Release APK
flutter build apk --release --target-platform android-arm64,android-x64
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

## 开源协议

- 本项目基于 [GNU Affero General Public License v3.0 (AGPLv3)](LICENSE) 开源。
- 项目内嵌的第三方组件（QuickJS-NG、Vue、jQuery、Lodash、Zod、YAML、Tiktoken 等）均保留其各自原始许可证（MIT / ISC）。
