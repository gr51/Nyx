# 夜谈

**现在只做 Android。** 共享 Dart/Flutter 代码注意未来 iOS、鸿蒙移植，不提前生成其他平台工程。

## 调试

本机 Flutter 3.50.1 / Dart 3.14.0、Android SDK、JDK 21；CodeBuddy 已安装 Flutter/Dart 插件。

```powershell
. .\scripts\flutter-env.ps1
Set-YetanFlutterEnvironment
flutter analyze
flutter test
.\scripts\dev.ps1 -DeviceId emulator-5590
```

也可使用 CodeBuddy 的 Android 运行与调试配置。DevTools 是调试工具，不是 Web 应用端。

## 工程组织

```text
lib/
  main.dart                         # 仅负责启动
  app/
    app.dart                        # 应用装配、主题状态、三项导航
    theme/                          # 明暗主题、颜色与排版令牌
    widgets/                        # 环境场景、导航等跨页面 UI
  features/
    stories/presentation/
      pages/story_home_page.dart    # 故事首页入口
      widgets/story_empty_state.dart
    library/presentation/
      pages/library_page.dart       # 角色页入口
      view_models/library_view_model.dart
      widgets/                      # 搜索空态、导入说明
    settings/presentation/
      pages/settings_page.dart      # 我的页入口
android/                            # 唯一平台工程
scripts/、.vscode/                   # 本机 Android 调试入口
test/                               # 手机布局、交互、主题与减少动态效果测试
```

入口链固定为 `main.dart → app/app.dart → features/*/presentation/pages/*_page.dart`；页面状态放 `view_models/`，页面内部块放 `widgets/`。角色卡和聊天接入真实数据时，在对应 feature 下填充 `domain/` 与 `data/`；跨 feature 复用才上移。`core/`、`library/domain`、`library/data` 已用 `.gitkeep` 预留，第一份实现进入后删除对应占位。

依赖方向：入口 → 应用装配 → 特性页面；特性只依赖共享主题和组件，不互相持有页面状态。搜索使用页面级 view model，导航与外观状态由 app shell 持有；不为首屏引入全局状态管理框架。以后接入真实数据时再增加独立数据与平台适配层，不在 UI 内散入 Android 专用调用。组织原则参考 [Flutter 官方架构建议](https://docs.flutter.dev/app-architecture/recommendations)。

## 当前范围

故事为默认首页，深色开场；支持“故事／角色／我的”导航、角色搜索空态、导入说明和本次运行内的外观选择。原创夜景由 Dart 绘制，环境动效与入口过渡尊重系统的减少动态效果设置，离开故事页停止场景动画。

这是**首屏预览**，未接入文件选择、卡片解析、数据库或模型请求；没有预置角色或模拟故事，导入入口不会伪报成功。旧工程和学习资料在 `E:\Project\yetan-learning-archive`，只用于研究，不参与新应用构建。
