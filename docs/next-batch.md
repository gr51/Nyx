# 下一批任务书（按顺序执行，一次一条）

> 写作时间：2026-12-01 11:30（本地实测基线，非历史文档结论）
> 用途：交给执行方（Claude Code 会话）逐条施工。**不要一次开多条并行子代理**，上一批 20 路子代理造成的就是同一棵工作区互相覆盖。

## 0. 基线（写作时实测）

| 项 | 数值 |
| :--- | :--- |
| `flutter analyze` | 17 error / 48 issues（正在重构中的中间态） |
| 未提交改动 | 151 个文件 |
| `flutter test` | 3078 通过 / 300 失败，其中 2 个用例各挂满 10 分钟 |
| Pigeon 产物 | 4 份齐备，`pigeon` 门禁 PASS |
| 端口门禁 | `ports` PASS（pure-files=11） |
| 真机/构建 | 从未执行 |

## 1. 执行纪律（硬约束）

1. **一次只做一条任务**。做完、跑验收、贴原始输出，再等下一条授权；不得同时改多个无关模块。
2. **不得靠改测试通过**。只有能证明测试落后于新契约时才改测试，并在提交说明里写明理由；断言失败一律先当真实回归处理。
3. **不手写 Pigeon 生成物**，只允许用锁定的 30.0.4 生成。
4. **不新增依赖**（除已锁定的 `pigeon 30.0.4`、`drift 2.35.4`、`flutter_riverpod 3.5.0`）。
5. **保留旧通道可回退**：迁移期间新旧两条路径都要能编译通过。
6. **不自动提交、不推送**；每条完成经用户确认后再提交。
7. 新增/修改源码首行保持中文职责注释（`CLAUDE.md` 约定）。
8. 本地跑测试必须清空代理，否则 372 个文件全部“WebSocket upgrade”加载失败：

```sh
HTTP_PROXY= HTTPS_PROXY= ALL_PROXY= http_proxy= https_proxy= all_proxy= \
NO_PROXY=127.0.0.1,localhost \
"/e/Program Files/flutter-sdk/flutter/bin/flutter.bat" test
```

---

## T0 收敛在途改动（必须先做，其他任务全部阻塞于此）

**目标**：把当前 17 个编译错误清零，恢复可验证基线。

- 涉及：`lib/core/storage/sqlite_driver_store.dart`、`sqlite_snapshot_capability.dart`（新接口）与 `drift_database_driver.dart`、`sqflite_database_driver.dart`、`backup_worker.dart`（缺 import / 变量重名）；
  `lib/features/smart_import/` 探测结果已从 `bool` 改为对象，`character_import_view_model.dart` 仍按 bool 使用；
  `chat_native_plugin_host.dart` 的 `_sessionVariableWriter`、`chat_session.dart` 的 `ChatSession` 引用。
- 不要顺手重构，只补齐引用与类型。

**验收**

```sh
"/e/Program Files/flutter-sdk/flutter/bin/flutter.bat" analyze   # 期望 0 error
dart --disable-dart-dev tool/phase_three_source_inventory.dart ports   # 期望 PASS
dart --disable-dart-dev tool/phase_three_source_inventory.dart pigeon  # 期望 PASS
```

---

## T1 修复两个 10 分钟挂起（最高优先，影响所有后续验证）

**目标**：这两个用例卡在 `Future` 永不完成，`--timeout 90s` 压不住，属于真实死锁/回执缺失。

- `test/features/tables/tables_page_test.dart`：「抽取保持待审阅；批准后一次提交所有候选行并移除卡片」
- `test/features/stories/presentation/widgets/chat_compatibility_surface_test.dart`：「已持有会话授权的旧快照降级后仍恢复兼容脚本执行」

**要求**：先定位“哪个 Future 没被 complete”，再决定改产品代码还是测试；不得给测试加 `pumpAndSettle` 掩盖。

**验收**

```sh
HTTP_PROXY= HTTPS_PROXY= ALL_PROXY= \
"/e/Program Files/flutter-sdk/flutter/bin/flutter.bat" test \
  test/features/tables/tables_page_test.dart \
  test/features/stories/presentation/widgets/chat_compatibility_surface_test.dart
# 期望：全通过，总耗时 < 2 分钟
```

---

## T2 300 个失败归因

**目标**：产出分类清单，不直接开修。

- 分类维度：① Windows 临时目录占用（`PathAccessException errno 32`，环境类）② 测试夹具未跟上契约 ③ 真实回归。
- 输出：`docs/test-failures.md`，每条含 文件:用例 与 归类依据。
- 之后只修 ③，② 单独立项，① 在 CI（Linux）上复核。

**验收**：全量测试输出与 `docs/test-failures.md` 条数一致；真实回归条数为 0 或已列明。

---

## T3 CI 四作业落地并本地演练

**目标**：`.github/workflows/ci.yml` 的 node / kotlin / android 三个新增 job 必须先在本地跑通同名命令，再提交。

- 本地演练：6 个 Node 测试逐个 `node --test`；`android/` 下 `./gradlew :app:testDebugUnitTest`；`flutter build apk --debug`。
- Kotlin 现有 main 检查若不被 JUnit 发现，必须在文档里写明“未执行”，不得标通过。

**验收**：三条本地命令的真实输出 + `docs/phase-three-channel-migration.md` 更新执行记录。

---

## T4 kernel 迁入 `WebHostPort`

**目标**：`lib/core/platform/kernel/kernel_host_platform.dart` 去掉自建 `MethodChannel`（当前 3 处），改由共享宿主承载；`MainActivity` 的 `KernelHostFactory` 标记退场。

- 保留旧通道一个版本的开关，用于回退。
- 消息按 `WebHostMessage` 语义（scope + epoch/generation + 租约），不得复用旧 raw 字段。

**验收**：`grep -rn "MethodChannel" lib/core/platform/kernel` 为空；`ports` 门禁 PASS；kernel 相关测试通过。

---

## T5 插件宿主合并

**目标**：`LocalPluginViewFactory` 不再单独注册 PlatformView，迁入 `NyxWebHostView`；`MainActivity:134` 的独立注册删除。

**验收**：`./gradlew :app:compileDebugKotlin` 通过；插件面板测试通过；`analyze` 0 error。

---

## T6 废除 iframe 一次性票据（`NATIVE-07`）

**目标**：`CompatibilityBootstrap.kt` 剩余 2 处 `ticket` 派发改为按实例身份校验（与 `NyxWebMessageBridge` 一致的 origin + 会话代校验）。

**验收**：`grep -c ticket` 为 0；卡片兼容测试通过。

---

## T7 `DatabaseDriverPort` 快照与关闭排空

**目标**：补 `exportSnapshot` / `openSnapshot`；SQLite `VACUUM INTO`；关闭时带超时排空，失败保持失败并向上抛。

**验收**：备份相关测试通过；`sqlite_snapshot_capability.dart` 有真实实现方与调用方各至少一处。

---

## T8 表格、规则、回收站索引改经 `DatabaseDriverPort`

**目标**：去掉 `sqlite_table_repository.dart` 对 `SqliteDocumentStore` 的直连；三类数据统一走驱动端口。

**验收**：`grep -rn "SqliteDocumentStore" lib/features/tables` 为空；表格测试通过。

---

## T9 `turns` 只读化（先只读，不改存储格式）

**目标**：`chat_view_model.dart` 的 38 处 `turns` 引用收敛为只读投影；写入仍走 `ChatMessageStream`。

**验收**：写入路径 `grep` 不再出现 `turns.add/insert/remove`；聊天相关测试通过。

---

## T10 `ChatViewModel` 继续拆分

**目标**：每次只抽一个边界（建议顺序：搜索 → 生成尝试 → 变量视图），抽完保持行为不变。

**验收**：每抽一次，`flutter analyze` 0 error + 全量测试失败数不增加。

---

## T11 NyxCard 槽位补齐

**目标**：`plugin_abi_v2.dart` 增加 `messageInlineCard`、`stageOverlay`，并在 `plugin_slot_host.dart` 有真实渲染占位。

**验收**：槽位枚举与渲染分支一致；卡片测试通过。

---

## T12 NyxCard 原语与四层规范

**目标**：先出清单（12–15 个原语、四层字段定义），经用户确认后再实现；不得先写代码后补规范。

**验收**：文档先行，`docs/` 下新增规范草案；实现另立任务。

---

## T13 故障恢复与设备验收（agent 不可替代）

需真机执行，agent 只能提供清单与断言：

- 强杀重启后的恢复日志重放；SAF 中断；WebView renderer 退出；插件通道断开。
- TalkBack、48dp 触区、外接键盘焦点、暗黑对比、OEM D2D 迁移。
- 冷启动计时（`FT01`）与帧耗时。

**验收**：设备侧记录，不得由静态代码替代。

---

## 需要用户决策（未定前不要动手）

1. **真实 tokenizer**：是否引入分词器依赖（目前默认“未知”，Token 预算不生效）。
2. **四层规范字段**：状态/布局/交互/资源的边界要先定稿。
3. **`MM-03` / `BRG001`**：回收站恢复角色锁、世界书替换取反校验，目前无静态证据，需确认真实行为后补。
