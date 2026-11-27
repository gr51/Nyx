// 约定全局外观文档的读取与发布；只有确认文档不存在时才返回空。
import '../models/appearance_defaults.dart';

abstract interface class AppearanceRepository {
  Future<AppearanceDefaults?> load();
  Future<void> save(AppearanceDefaults defaults);
}

/// 支持在同一份文档中读取和发布基础外观与输入区设置。
abstract interface class AppearanceSettingsRepository
    implements AppearanceRepository {
  Future<AppearanceSettings?> loadSettings();
  Future<void> saveSettings(AppearanceSettings settings);
}
