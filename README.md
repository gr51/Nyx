# Nyx

**现在只做 Android。** 共享 Dart/Flutter 代码注意未来 iOS、鸿蒙移植，不提前生成其他平台工程。

## 调试

本机 Flutter 3.50.1 / Dart 3.14.0、Android SDK、JDK 21；CodeBuddy 已安装 Flutter/Dart 插件。

```powershell
. .\scripts\flutter-env.ps1
Set-NyxFlutterEnvironment
flutter analyze
flutter test
.\scripts\dev.ps1 -DeviceId emulator-5590
```

也可使用 CodeBuddy 的 Android 运行与调试配置。DevTools 是调试工具，不是 Web 应用端。

Material 组件使用 Flutter 官方拆分包 `material_ui`（当前锁定 1.11.1）。本机 Flutter 3.50.1 已将 `package:flutter/material.dart` 标为弃用并指向该包，因此保留现有导入与依赖，不反向迁回旧入口；主题令牌与组件样式仍由 `app/theme/` 管理。

## 工程组织

```text
lib/
  main.dart                         # 仅负责启动
  app/
    app.dart                        # 应用装配、主题状态和根聊天页
    routes.dart                     # 应用级二级路由
    theme/                          # 明暗主题、颜色与排版令牌
    widgets/                        # 页面外壳、草稿编辑页骨架、启动和入场 UI
  core/
    platform/                       # 文件选择、本地图片、加密存储与启动画面交接
    storage/                        # 单文档的有界读取与原子替换
    widgets/                        # 无业务的公共交互：动效时长、删除与放弃确认、整页表单校验与分节标题、提示词身份与数字字段
  domain/                           # 两个以上 feature 共用的领域能力：宏展开、提示词身份、采样参数、随机身份
  features/
    stories/                       # domain/ + data/ + presentation/：会话、生成与本机保存
    model_settings/                # domain/ + data/ + presentation/：模型配置、路由与连接校验
    library/                       # domain/ + data/ + presentation/：角色卡解析、导入与角色库
    onboarding/                    # domain/ + data/ + presentation/：首次运行引导
    smart_import/presentation/      # 通用导入说明面板
    studio/presentation/            # 工坊导航汇总
    appearance/presentation/        # 外观快捷设置及四个子页
    chat_resources/                # domain/ + data/ + presentation/：预设、世界书、正则、快捷短语目录与工坊编辑
    plugins/                       # domain/ + data/ + presentation/：插件包校验、授权与安装
    personas/                      # domain/ + data/ + presentation/：人设库、默认人设与工坊编辑
    memory/、local_assets/
    settings/presentation/          # 明暗主题选择
android/                            # 唯一平台工程
scripts/、.vscode/                   # 本机 Android 调试入口
test/
  app/                              # 应用装配、路由与启动流程测试
  core/                             # 平台边界与本地文档存储测试
  domain/                           # 共用领域能力测试
  features/                         # 镜像 lib/features 的页面、组件、状态和数据层测试
  support/                          # 跨测试共享夹具
```

入口链固定为 `main.dart → app/app.dart → features/*/presentation/pages/*_page.dart`；页面只做组装，状态放各 feature 的 `view_models/`，可复用块放 `widgets/`，所有二级路由统一放 `app/routes.dart`。页面通过语义化回调导航，不持有其他 feature 的状态。角色导入与本地存储、会话保存与恢复、模型配置和流式聊天已分别落在对应 feature 的 `domain/` 与 `data/` 层；跨 feature 复用才上移。组织原则参考 [Flutter 官方架构建议](https://docs.flutter.dev/app-architecture/recommendations)。

依赖方向：入口 → 应用装配 → 特性页面；特性只依赖共享主题与外壳，不互相引用私有 widget。`test/` 按 `lib/` 镜像分层：页面 widget test 放 `presentation/pages/`，组件测试放 `presentation/widgets/`，状态、领域与数据测试分别放对应层，应用装配和导航测试放 `test/app/`。共享测试夹具放 `test/support/`。

## 当前范围

对话页是应用根页，无底部产品导航。左抽屉显示本机会话历史及角色、工坊入口；右抽屉提供主题、三种阅读排版和字号快捷项，以及模型、人设、预设、插件、世界书、正则与会话内搜索入口。外观全页设置与抽屉共用同一份已保存的主题、排版和字号默认值；工坊导航到模型和管理页。

**已接入的数据能力：**角色库含内置角色，可选择 PNG 角色卡元数据或 JSON 角色卡（V1/V2/V3）导入；文件和头像有格式、大小及图片校验，去重后保存在应用私有文档目录。模型供应商、模型 ID、路由组和 API Key 保存在 Android 加密存储；模型目录只在用户显式触发时请求。聊天对接 OpenAI 兼容的 `/chat/completions` SSE 流，支持手动模型、轮询及按序备用路由。每个本机会话保存角色快照、草稿、回合与路由进度；发送前先保存用户回合，重新启动时恢复已存内容并标记中断，不自动续发请求；错误时保留输入以便重试。首次引导完成标记也会本地保存。角色卡的主提示、示例对话、深度提示与历史后指令随请求发送，文本中的 `{{char}}`、`{{user}}` 等宏在展示和发送时展开。人设在工坊集中管理并可设默认；会话只保存引用，可在右抽屉为单个会话另选，描述可随角色设定发送、插入对话指定深度或不发送。预设是一份有序的提示词列表加采样参数：主提示、世界书、人设、角色描述、性格、场景、示例对话、对话记录与后置指令各占一条，可开关、拖动排序、改发送身份或插入对话指定深度，也可添加自定义条目；温度、Top P、两种惩罚与最大回复长度留空即不发送。工坊可新建、编辑预设并导入 SillyTavern 预设 JSON；会话引用预设（或使用全局默认）时按它编排请求，未选预设时按内置的标准预设编排。世界书是一组词条：每条由关键词触发（可加附加关键词及四种组合条件）或设为常驻，可指定发送位置（角色设定前后、示例对话前后，或插入对话的深度与身份）、次序和触发概率，进阶设置含扫描深度、区分大小写、全词匹配、是否参与递归触发、互斥分组与不受长度预算限制。发送时扫描最近的对话原文，命中词条的正文可继续触发其他词条。工坊可新建、搜索、编辑世界书，并导入 SillyTavern 世界书或角色卡内嵌设定集的 JSON；会话在右抽屉引用要用的世界书。

**边界：**聊天和角色数据采用应用私有目录中的本地文件，不是数据库，且不支持跨进程并发写入；只有模型凭据使用 Android 加密存储。重新启动时会恢复已存内容并将未完成回复标记为中断，不会自动续发请求。模型目录不会自动获取；手动选择和轮询各发送一次请求。只有显式保存的按序备用路由，在成功流被接受前收到明确的 429、502、503 或 504 拒绝响应时，才会按保存的尝试预算串行尝试下一模型；一旦接受 HTTP 200 响应（即使没有正文），不会备用。单次发送也不随配置变化改道。模型 URL 仅允许 HTTPS，或私有网络/本机地址上的 HTTP。PNG/JSON 角色卡导入不含 CHARX；智能导入面板仍是说明预览。视觉小说舞台有消息时才显示，空会话不插入示例消息。画布、背景、气泡细节和自定义样式当前仅预览；脚本、插件等管理数据尚不能执行/导入，备份也未接入。导入 SillyTavern 预设只取提示词条目、顺序、开关、身份、深度、对话标记与上述采样值；上下文长度与按词元裁剪、名称写法、世界书与场景的包裹格式、连接设置、群聊与续写提示、Top K 等其余采样项不读取，未知的占位条目会跳过。世界书按字符而非词元计算预算，默认扫描最近 2 条消息、预算 32768 字符，暂无全局设置入口；粘滞、冷却与延迟等定时效果、向量检索、正则关键词、最少触发数、按角色或标签过滤、触发场合均未实现。导入时锚点（outlet）或未知位置的词条会停用，作者注释位置按插入对话深度 4 处理，超过 256 字符的关键词舍去，分级的递归延迟一律按第一轮处理；角色卡内嵌的设定集不随角色自动启用，需单独导入为世界书。请求目前不按词元预算裁剪历史，只受 1 MiB 请求体上限约束。会话内搜索目前只有面板入口，尚未过滤对话内容。

冷启动时播放一次 850ms 的星芒入场：肖像用约 500ms 缓缓吸气，接着短暂停留；呼气刚开始就启动 200ms 的对角方块消散，让呼吸与首页显露自然交叠。首页已在遮罩下完成布局。遮罩只拦截仍被覆盖的触摸，操作已露出的区域可立即收束入场；焦点与无障碍在遮罩移除后恢复。减少动态或无障碍导航直接进入首页，切后台、设置返回及主题切换不重播。Android 启动窗口与 Flutter 首帧使用相同底色，时间轴从 Flutter 首帧光栅化且应用在前台后开始。

Dart 包名为 `nyx`，Android 应用 ID 为 `app.nyx.nyx`。改名后的 APK 会被 Android 识别为独立应用。旧工程和学习资料仍保存在仓库外的学习归档中，只用于研究，不参与新应用构建。
