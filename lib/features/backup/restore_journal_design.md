# 备份恢复持久化 journal：当前契约

> 状态日期：2026-11-30。以下按当前工作区源码与生产调用链对账；不按任务或代理数量统计落盘，不沿用旧审查结论作为当前缺陷。

恢复以 `journal.json` 的持久阶段为准。启动闸门在恢复成功后才创建业务 `NyxApp`；记录损坏、路径不符或恢复失败时，停留在独立恢复界面，不装配业务写入者。

## 实现与接线状态

| 状态 | 当前行为 | 静态证据 |
| --- | --- | --- |
| 已接入生产：持久决议 | 以可信 support 根目录和安全随机事务 ID 派生工作区；严格校验阶段、身份与分区，终态不可反转。 | `data/services/restore_journal.dart` 的 `begin`、`scan`、`open`、`decide`。 |
| 已接入生产：仓储编排 | 暂存校验后发布文件／SQLite，再发布所选模型；全部成功才提交。启动恢复和界面重试复用同一决议读取与重放路径。 | `data/repositories/local_backup_repository.dart` 的 `restore`、`recoverInterruptedRestore`、`_recoverRestore`、`_replayRestore`。 |
| 已接入生产：终态清理 | 先删除恢复资料并复查只剩终态 journal，再删除 journal 和空工作区；无 journal 的空目录可在重试或扫描时回收。 | `RestoreJournal.cleanup` 先遍历清理、再复查、最后删除记录；旧审查所述“删除 journal 后仍递归清理恢复资料”的故障路径与当前源码不符。 |
| 已接入生产：隔离与重试 | 旧 worker 确认关闭后才重放；方向无法确认或重放失联时继续冻结，已提交事务只做收尾。 | `LocalBackupRepository._recoverRestore`、`_requireRestoreReplayAvailable` 及 `backup_worker.dart`。 |

### 未闭合项与验证待办

- **旧驱动兼容**：当前生产恢复使用 Drift；旧 `SqfliteDocumentStore` 未实现恢复标记契约，不能直接注入可重放恢复路径。其关闭失败后的句柄保留与重试另需收口，不计为 Drift 生产恢复已完成。
- **运行验证**：Android 强杀／重启后的跨进程重放、文件各移动边界中断、SQLite 快照与连接关闭失败、安全存储回读和清理失败、启动重试与首帧交接，均待运行核验。本轮仅静态阅读与差异检查，不新增或修改测试，也不运行测试、分析器、构建、编译、代码生成或设备操作。
- **生成依赖**：journal、文件／SQLite 参与者与模型恢复使用当前 Dart／存储协议；文档和 WebHost 的 Pigeon 契约属于独立迁移项，契约存在不表示双端生成或生产通道切换完成。

## 路径与记录

事务工作区位于应用私有 support 目录的 `restore-journal-v1/<transactionId>/`，由规范化的 support 根路径和 32 位小写十六进制事务 ID 派生。

| 工作区内路径 | 用途 |
| --- | --- |
| `journal.json` | 严格 v1 JSON，字段为 `format`（`nyx-restore-journal`）、`version`、`transactionId`、`phase`、`selectedSections`。 |
| `stage/sections/<section>/` | 从缓存预览按清单核验后复制的已选分区；模型分区写入净化后的 `configuration.json`。 |
| `rollback/<section>/` | 文件槽位计划和旧目标，或 SQLite 分区的恢复快照。模型恢复槽位于安全存储。 |

Android SAF 导入的 `source.zip` 和解包预览 `stage/` 位于缓存 `nyx-backup-preview-<nonce>/`；导出的 `backup.zip` 位于缓存 `nyx-backup-export-<nonce>/`。这些交换文件不属于持久事务工作区。

阶段记录写入同目录 `journal-<nonce>.tmp`，flush 并关闭后 rename 为 `journal.json`，期间不先删除旧记录。扫描在 journal 根目录的 `.lock` 下校验全部条目；多条事务记录、损坏记录或无记录却留有恢复数据会阻断恢复。无 `journal.json` 的工作区只允许为空，或只含空的 `stage/`、空的 `rollback/`、符合命名规则的普通 journal 临时文件；全部条目通过校验后才回收这些目录。`publishing` 记录要求 `stage/`、`rollback/` 均存在且为目录；终态允许这两处已被清理。

## 阶段与清理顺序

1. **开始发布**：先创建 `stage/` 和 `rollback/` 并持久化 `publishing`，再复制、校验所选分区。worker 按注册顺序发布文件和 SQLite 分区，随后由调用方发布所选模型配置。所有发布返回成功后，仓库才写入 `committed`。
2. **遇到 `publishing`**：先关闭本次尝试持有的 worker，再回滚所选模型配置，然后由新 worker 逆注册顺序回滚其余分区。worker 尝试回滚所有分区后报告首个失败。回滚完成且 worker 关闭成功后，写入 `rolledBack`，再清理所选模型的安全存储恢复快照和事务工作区。
3. **遇到 `committed`**：保留已发布数据。关闭旧 worker 后，新 worker 只清理所选 SQLite 分区匹配本事务的发布标记，无需读取文件槽位计划或恢复快照。等 worker 关闭成功，再清理所选模型的安全存储恢复快照和事务工作区。
4. **遇到 `rolledBack`**：回滚已完成，不再启动 worker 重放；只清理所选模型的安全存储恢复快照和事务工作区。

若决议写入回执失败，仓库重新扫描持久记录再确定方向。清理工作区时，先删除 `journal.json` 以外的条目并复查，确认只剩终态记录后删除 `journal.json`，最后删除空工作区。终态记录存在时按原方向重试；最后一步中断留下的空目录由后续扫描回收。

## 参与者的恢复资料

- **文件**：首次移动正式目标前，先写入 `rollback/<section>/file-publication-plan.pending`，flush 后 rename 为 `file-publication-plan.json`。计划保存相对归档路径、槽位顺序、类型和暂存、目标的初始占位；旧目标移入同目录的 `<slot>.previous`。回滚根据受信任的分区配置重建目标，检查路径归属、祖先、重叠和槽位占位后逆序还原。完成计划缺失时，回滚分区目录不存在、为空，或仅有普通的 `.pending` 计划文件，均视为尚未移动正式目标；存在其他条目则阻断恢复。
- **SQLite**：在 `rollback/<section>/sqlite-recovery.preparing/` 写入 `previous/`、`incoming/` 和 `manifest.json`，回读校验事务身份、记录数、字节数和 SHA-256 摘要后 rename 为 `sqlite-recovery.ready/`。发布在同一数据库事务中比较原分区、替换数据并写入 `nyx_restore_namespaces` 标记。回滚使用完整快照：标记匹配且当前数据仍等于传入快照时，原子恢复旧数据并删除标记；无标记时不覆盖数据。存在发布标记却缺少完整快照时，回滚失败。快照留到事务工作区统一清理。
- **模型配置**：含本机凭据的完整恢复快照只持久化到安全存储 `nyx.model_connection.restore.v1`。发布和回滚通过完整内容回读及比对确认状态；终态清理以无凭据的终态记录覆盖快照，不删除槽位键。

## Worker 失联与启动恢复

worker 从可信 support 根目录按事务 ID 重开 journal，并核对请求中的工作区路径、所选分区和操作对应的阶段。发布要求 `stage/sections/` 及所选分区目录齐全；回滚允许这些目录尚未创建，但仍要求 `stage/` 和 `rollback/` 两个根目录存在。两种操作都允许尚未创建分区回滚目录。

持有恢复独占权的 worker 在未正常关闭时退出、超时或遭遇协议错误，会熔断本进程的恢复重放；运行中待处理的恢复继续隔离业务写入。新进程启动时重新扫描持久状态，不依赖原 worker 的内存句柄。

## 备份用数据库快照

应用和备份 worker 默认使用 Drift 原生后台连接；活动库 `nyx.sqlite` 启用 WAL，沿用 v1 文档表和分区 CAS。导出所选 SQLite 分区或统计用量时，在活动连接上通过 `VACUUM INTO` 生成一致时点的整库快照，再通过只读连接收集分区。活动库文件不存在时使用固定的空只读视图，无需建库。整库快照不进入备份归档，也不用于恢复回滚；回滚使用对应事务的分区快照和标记。
