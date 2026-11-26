// 声明本地用量扫描和仅清理临时缓存的接口。
import '../models/storage_usage.dart';

abstract interface class StorageStatsRepository {
  Future<StorageUsageSnapshot> scan();
  Future<int> clearTemporaryCache();
}
