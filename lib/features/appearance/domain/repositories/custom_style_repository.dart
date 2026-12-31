// 约定工坊气泡样式的本地读取与显式保存。
import '../models/custom_bubble_style.dart';

abstract interface class CustomStyleRepository {
  Future<CustomStyleDocument> load();
  Future<void> save(CustomStyleDocument document);
}
