// 声明本地回收站的分类查询、恢复取出与永久删除能力。
import '../models/trash_item.dart';

abstract interface class TrashRepository {
  Future<TrashItem> moveToTrash(TrashItem item);
  Future<List<TrashItem>> list({TrashItemCategory? category});
  Future<TrashItem?> takeForRestore(String id);
  Future<bool> permanentlyDelete(String id);
  Future<int> cleanExpired({DateTime? now});
}

/// 在恢复目标确认成功后才移除条目；失败或抛错时保留原快照。
abstract interface class RecoverableTrashRepository implements TrashRepository {
  /// 目标按 originalId 幂等写入；返回 true 后才删除回收站快照。
  Future<bool> restore(
    String id,
    Future<bool> Function(TrashItem item) restoreItem,
  );
}
