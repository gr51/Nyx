# 静态依赖与接口集成记录（2026-11-30）

## 依赖与 SDK

当前 `pubspec.yaml` 的 15 个直接依赖在 `pubspec.lock` 中均有实际条目，main/dev 分类正确；13 个 hosted 包的锁定版本均满足声明。以下为当前新增集成依赖：

| 包 | 声明 | 锁定版本 | 位置 |
| --- | --- | --- | --- |
| drift | ^2.32.0 | 2.35.4 | pubspec.lock:148–155 |
| flutter_riverpod | ^3.5.0 | 3.5.0 | pubspec.lock:278–285 |
| sqlite3 | ^3.9.2 | 3.9.2 | pubspec.lock:685–692 |
| pigeon | 30.0.4 | 30.0.4（direct dev） | pubspec.lock:576–583 |

`riverpod 3.5.0` 也已有传递锁条目（pubspec.lock:624–631）。这些 hosted 条目均包含来源和 SHA-256 字段；本次只读取现有 lock，未手填版本、校验和或生成来源。

- Dart：`pubspec.yaml:7` 的 `^3.14.0` 与 `pubspec.lock:822` 的 `>=3.14.0 <4.0.0` 一致。
- Flutter：lock 另要求 `>=3.47.0`（pubspec.lock:823）；manifest 未单独声明 Flutter 版本范围，因此没有相反约束。实际安装的 Dart/Flutter 版本不在本次授权读取文件内，交付环境须满足这两个范围。

## 明确阻塞与交付项

1. **Pigeon 四份双端产物缺失，强类型通道尚未切换。** 两份输入已指定输出，但当前以下文件均不存在：
   - `lib/core/platform/generated/web_host.g.dart`
   - `android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt`
   - `lib/core/platform/generated/local_documents.g.dart`
   - `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt`
   后续须使用锁定的 Pigeon 30.0.4 同批生成双端产物，再完成 Dart 调用适配及 Android 引擎注册/解绑。本轮禁止生成，因此没有手写生成文件，也没有提前导入不存在的产物。现有 `app.nyx/local_documents` 和实例级宿主通道继续作为有效生产传输；共享 owner、消息桥和纯 Dart 端口的接线不等于 Pigeon 切换完成。完整消费者清单及后续门禁条件见 [第三阶段通道迁移](phase-three-channel-migration.md)。
2. **Android Kotlin 插件配置缺口已闭合。** 已复核 `android/app/build.gradle.kts:4` 显式应用 `org.jetbrains.kotlin.android`，并在 Android/Kotlin 插件之后应用 Flutter 插件；与 `android/settings.gradle.kts:24` 声明的外部 Kotlin 插件 2.4.20、`android/gradle.properties` 的 `android.builtInKotlin=false` / `android.newDsl=false` 配置衔接。原先缺少应用 Kotlin 插件的问题已解除；本项结论来自静态配置核对，未执行 Gradle。
3. **Android 配置基线。** AGP 9.3.1、Gradle wrapper 9.5.0；Java 与 Kotlin 编译目标均为 17。compile/min/target SDK 和 NDK 版本全部委托 Flutter，授权配置中没有其具体数值，交付环境须另行核对实际 Flutter SDK 提供的值。

## 接口交接清单

`pigeons/local_documents.dart` 保留 `NyxLocalDocumentsHostApi.saveDocument`，并声明 `pickDocument`、`exportDocument`、`exportPrivateDocument` 和 `importBackup`。这些方法使用 `@asyncCallback`、普通 Platform Channels（`useJni: false`），Kotlin 包名为 `app.nyx.nyx.documents`、错误类为 `LocalDocumentsPigeonError`。小型保存请求仍只含 `suggestedName`、`mimeType`、`Uint8List bytes`，结果为 `saved/cancelled`，正文非空且不超过 8 MiB；新传输入口以 `LocalDocumentRequestScope` 关联操作，并返回 `completed/cancelled/failed`，失败使用固定枚举及可选 `reviewDestination` 恢复提示。系统 URI、授权信息和原始提供方错误不进入领域结果；私有导出路径仅在可信平台适配层之间使用。以上是待生成并接通双方时应保持的契约，不是当前已注册的 Pigeon 实现。

## 首行注释与执行记录

初次集成审查快照中，44 个新增自有 Dart/Kotlin 源码文件首行均为中文说明注释，第三方 vendor 资源未按自有源码检查；该计数不是后续全部变更文件的重新扫描结果。初次审查只新增本记录，未修改生产文件、测试、manifest 或 lock，也未运行检查命令。

后续生产收尾已编辑 Dart、Kotlin 与迁移文档，不能再用上述“只新增本记录”概括整轮交付。当前收尾阶段遵守禁止测试、脚本、分析、格式化、构建、编译和生成的要求；此前部分代理执行过 Node 临时检查及既有回归，存在模板夹具失败，已停止且未改写为通过。未生成 Pigeon 产物，未触发手动工作流，未提交或推送。完整边界记录见 [第三阶段通道迁移](phase-three-channel-migration.md)。
