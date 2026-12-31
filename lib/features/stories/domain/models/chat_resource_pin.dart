// 固定回合参与请求的资源身份与修订，不保存正文或第三方原始资产。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';

final class ChatResourcePin {
  const ChatResourcePin({
    required this.kind,
    required this.id,
    required this.revision,
  });

  final ResourceKind kind;
  final String id;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is ChatResourcePin &&
      kind == other.kind &&
      id == other.id &&
      revision == other.revision;

  @override
  int get hashCode => Object.hash(kind, id, revision);
}
