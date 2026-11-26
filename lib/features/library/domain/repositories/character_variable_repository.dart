// 定义角色仓库的原文档变量工厂，供会话变量控制器绑定角色权威存储。
import '../../../stories/domain/variables/global_variable_repository.dart';
import '../../../stories/domain/variables/variable_binding.dart';
import '../../../stories/domain/variables/variable_document_owner.dart';

/// Optional repository capability; read-only catalogs and repository doubles
/// need not claim character-variable persistence support.
abstract interface class CharacterVariableRepository {
  /// Opens one activation of an existing, available imported or user-made card.
  /// Built-in/test cards have no writable authoritative document and are refused.
  Future<VariableDocumentOwner> openVariableOwner(String characterId);

  /// Directly usable as VariableController.openBinding via (lease) => ... .
  /// The caller still owns authorization and must revoke the lease on switching.
  Future<VariableBinding> openVariableBinding({
    required GlobalVariableRepository global,
    required String characterId,
    required String chatId,
    required VariableWriteLease lease,
    VariableDocumentOwner? chatOwner,
  });
}
