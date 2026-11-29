// 定义角色仓库的单角色权威变量文档工厂，供 stories 装配跨作用域绑定。
import '../../../stories/domain/variables/variable_document_owner.dart';

/// Optional repository capability; read-only catalogs and repository doubles
/// need not claim character-variable persistence support.
abstract interface class CharacterVariableRepository {
  /// Opens one activation of an existing, available imported or user-made card.
  /// Built-in/test cards have no writable authoritative document and are refused.
  Future<VariableDocumentOwner> openVariableOwner(String characterId);
}
