// 定义全量备份可独立选择、统计和恢复的数据分区。
enum BackupSection {
  characters,
  personas,
  sessions,
  resources,
  appearance,
  models,
  plugins,
  tables,
  rules;

  String get wireName => name;
}
