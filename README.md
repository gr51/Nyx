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

## 当前结构

- `lib/`：应用入口、主题和角色库首屏；平台能力后续集中封装，不在 UI 内混入 Android 专用调用。
- `android/`：唯一平台工程。
- `test/`：首屏和交互测试。
- `scripts/`、`.vscode/`：Android 调试入口。

角色卡导入目前仅有预览入口，尚未接入文件解析、存储或模型。旧工程和学习资料在 `E:\Project\yetan-learning-archive`，不参与新应用构建。
