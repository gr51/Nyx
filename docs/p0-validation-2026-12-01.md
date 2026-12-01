# P0 分析、Pigeon 与门禁执行记录（2026-12-01）

## 执行范围

本次从静态审查进入实际生成与回归：允许使用锁定的 Pigeon 30.0.4 生成双端产物、修改现有测试签名并运行分析、源码门禁、Node/JVM/Flutter 测试。不新增测试类，不构建 APK，不操作设备，不新建分支、提交或推送。

本地 Flutter SDK：`E:/Program Files/flutter-sdk/flutter`；Dart SDK 实测为 `3.14.0 stable`。Node 实测为 `v24.13.0`。系统 PATH 中未找到 Java，JVM 任务须使用项目约定的 JDK 21 路径。

## 初始分析

命令：

```sh
flutter analyze --no-pub
```

结果：**退出码 1，26 error / 7 warning / 139 info，共 172 项**。

原始日志：本次 Claude 任务目录 `jobs/49c5bb5e/tmp/analyze-baseline.log`。用户清单中的“36 个编译错误”作为历史定位线索；本轮以这份实际输出定位和复查，不将旧计数作为当前结果。

当前 error 分布：

| 文件或模块 | 数量 | 直接原因 |
| --- | ---: | --- |
| 用量生命周期适配器 | 4 | `AppExitResponse` 类型入口、插件生成可选接口调用 |
| 启动恢复界面 | 2 | 非 const 构造器被 const 调用 |
| 卡片 Android 适配器 | 1 | 可空实例返回非空类型 |
| 可读导出 | 1 | 可空 turn link 成员访问 |
| ChatSession | 2 | 已有失败类型未导入 |
| 规则重放 | 1 | 命名参数列表语法 |
| 聊天页面 | 1 | 异步闭包中的可空蓝图 |
| 原生插件结构操作 | 6 | 调用不存在的 `revoked:` 参数 |
| 规范消息状态切片 | 3 | `ChatFailure` 未导入 |
| 插件生成设置 | 1 | 非 const 构造器被 const 调用 |
| 插件面板 | 2 | 精确版本可选接口接收者、局部函数声明顺序 |
| 表格现有测试 | 2 | 提取结果 record 未带来源身份字段 |

## 执行队列

本轮以 30 个独立子任务分三阶段执行；同一阶段最多 6 路并行，文件所有权互斥。

1. 分析修复、现有夹具对齐、锁定版本代码生成及 CI/JVM 入口准备。
2. 文档与 WebHost 的 Dart/Kotlin 双端接线：控制调用、事件和请求回执、注册/解绑、错误映射。
3. 原始字节与端口门禁、Kotlin 注册静态复核、分范围现有回归及最终全量分析。

任务派发数不作为完成数。各命令实际退出状态与剩余失败在收到结果后更新；APK 与设备项目本轮不执行。

## 当前阶段结果

### 全量分析复查

初次修复后的全量 `flutter analyze --no-pub`：**退出码 1，0 errors / 3 warnings / 143 issues**。WebHost Dart adapter 与 chat native host 定点分析均为退出码 0、`No issues found!`。最新全量 `flutter analyze --no-pub`：**退出码 1，0 errors / 0 warnings / 7 infos**，分别位于两个故事层实现文件及三个既有测试文件；Pigeon adapter 新增的提示已清理。

### Pigeon 生成

两份 schema 已移除无用 import。使用锁定的 Pigeon 30.0.4 分别执行两次代码生成，**两次退出码均为 0**。四份生成产物均已存在：

- `lib/core/platform/generated/web_host.g.dart`
- `lib/core/platform/generated/local_documents.g.dart`
- `android/app/src/main/kotlin/app/nyx/nyx/webview/WebHostApi.g.kt`
- `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt`

### 门禁与回归进展

- `dart tool/phase_three_source_inventory.dart ports`：退出码 0，`PASS ports pure-files=11`。
- `dart tool/phase_three_source_inventory.dart pigeon`：退出码 0，`PASS pigeon artifacts=4 version=30.0.4`；门禁在临时目录重新生成并逐字节比较四份产物。
- 本地文档 Dart 适配器已接入 scoped Pigeon API。两个现有测试文件的 codec mock 同步完成；`flutter analyze` 针对适配器及聊天页的定向调用退出码 0；`flutter test test/core/platform/local_document_save_test.dart test/core/platform/local_backup_documents_test.dart --no-pub` 退出码 0，共 42 项通过。
- `:app:runKotlinJvmChecks` 已注册并执行成功，五个既有 JVM main 均通过。闭合过程中补齐 WebKit AAR 及 AndroidX Core JVM classpath，修正资源流撤销逻辑，并按生产资源前缀同步 kernel 现有 fixture；未新增测试类。
- `:app:compileDebugKotlin --no-daemon` 退出码 0，Android Kotlin 生产源码编译通过；未构建 APK。
- JVM runner 本地通过方式：从 `android/` 使用 JDK 21 调用 Gradle 9.5 的 launcher，任务为 `:app:runKotlinJvmChecks --no-daemon`。仓库忽略 Gradle wrapper 文件，CI Kotlin job 因此安装 Gradle 9.5 后直接执行同一任务。
- Node v24.13.0 的 9 个既有 `.cjs/.mjs` 文件：3 个通过、6 个失败，TAP 合计 162 项中 113 通过、49 失败。失败包括模板插值未展开导致语法错误、快照同步断言漂移及 Bootstrap 源码断言不匹配。
- `flutter test test/features/plugins --no-pub` 退出码 1，首个失败是测试预期内置插件注入为空，实际存在 `story.next-event` 注入。
- `flutter test test/core --no-pub` 退出码 1，测试编译缓存复制遇到 `PathExistsException`。
- `flutter test test/core/platform/compatibility/compatibility_surface_test.dart --no-pub` 退出码 1，27 项失败；该现有测试仍以旧 MethodChannel mock 驱动 Android adapter，并含已过时的 worldbook 能力断言，未迁移到生成 Pigeon codec。
- 最新 `flutter analyze --no-pub` 退出码 1：0 errors、0 warnings、7 infos（两个 Stories 生产文件与三个既有测试文件）。三个 Pigeon Dart adapter 定点 analyze 退出码 0。
- `flutter test test/features/stories --no-pub` 超过 10 分钟后停止；停止前 837 项通过、115 项失败，首个记录失败位于 `galgame_stage_test.dart:100`，`Iterable.single` 无元素。
- 排除上述领域后的 125 个现有 Flutter 测试执行超时，未取得最终退出码；输出指出四份生成文件触发代码卫生检查，要求首行中文注释。现已将卫生检查豁免限定到这四个 Pigeon 生成路径，并定向运行代码卫生测试退出码 0，9 项通过。

WebHost Dart 与本地文档 Dart/Kotlin 已接入生成 Pigeon 通道；WebHost Kotlin 宿主补齐静态启动参数映射及事件退订时的请求租约撤销。端口纯 Dart 与 Pigeon 再生字节门禁均通过；Kotlin 五项 JVM 检查及 Android Kotlin 生产源码编译通过。全量 analyzer 留有 7 条既有 info，Node 与部分 Flutter 回归存在上列失败。
