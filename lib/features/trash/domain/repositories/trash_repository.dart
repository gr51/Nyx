// 声明本地回收站的分类查询、恢复取出与永久删除能力。
import '../models/trash_item.dart';

abstract interface class TrashRepository {
  Future<TrashItem> moveToTrash(TrashItem item);
  Future<List<TrashItem>> list({TrashItemCategory? category});
  Future<TrashItem?> takeForRestore(String id);
  Future<bool> permanentlyDelete(String id);
  Future<int> cleanExpired({DateTime? now});
}
