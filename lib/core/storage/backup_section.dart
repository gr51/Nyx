// 定义跨 feature 备份契约共用的数据分区标识。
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
