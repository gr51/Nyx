// 定义应用本地存储分类和每类文件、字节用量。
enum StorageCategory {
  sessions,
  charactersAndAvatars,
  resourceCatalog,
  appearanceBackgrounds,
  plugins,
  trash,
  temporaryCache,
  database,
  applicationState,
}

final class StorageUsage {
  const StorageUsage({
    required this.category,
    required this.fileCount,
    required this.byteCount,
  });
  final StorageCategory category;
  final int fileCount;
  final int byteCount;
}

final class StorageUsageSnapshot {
  StorageUsageSnapshot(Iterable<StorageUsage> entries)
    : entries = Map.unmodifiable({
        for (final entry in entries) entry.category: entry,
      });
  final Map<StorageCategory, StorageUsage> entries;
  StorageUsage forCategory(StorageCategory category) =>
      entries[category] ??
      StorageUsage(category: category, fileCount: 0, byteCount: 0);
  int get totalBytes =>
      entries.values.fold(0, (sum, value) => sum + value.byteCount);
  int get totalFiles =>
      entries.values.fold(0, (sum, value) => sum + value.fileCount);
  int get clearableCacheBytes =>
      forCategory(StorageCategory.temporaryCache).byteCount;
  int get clearableCacheFiles =>
      forCategory(StorageCategory.temporaryCache).fileCount;
}
