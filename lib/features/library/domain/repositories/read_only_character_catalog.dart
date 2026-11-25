// 为只读外部角色目录提供领域接口，不暴露扫描路径或允许修改资源。
import '../models/character_card.dart';

abstract interface class ReadOnlyCharacterCatalog {
  Future<List<CharacterCard>> load();
}
