// 定义用户人设：名字、描述、可选头像引用，以及描述进入请求的方式。
import 'package:nyx/domain/models/prompt_role.dart';

/// Where a persona's description goes in a request.
enum PersonaPlacement {
  /// With the character definition, at the top of the request.
  inPrompt,

  /// Among the latest messages, [Persona.depth] messages above the end.
  atDepth,

  /// Not sent. The name still stands in for `{{user}}`.
  none,
}

/// Who the user is in a conversation.
final class Persona {
  const Persona({
    required this.id,
    required this.name,
    this.description = '',
    this.placement = PersonaPlacement.inPrompt,
    this.depth = defaultDepth,
    this.role = PromptRole.system,
    this.avatarId,
    this.title = '',
    this.lorebook,
    this.connections = const [],
  });

  static const defaultDepth = 2;
  static const maxDepth = 999;

  final String id;
  final String name;
  final String description;
  final PersonaPlacement placement;

  /// Used only with [PersonaPlacement.atDepth], as is [role].
  final int depth;
  final PromptRole role;

  /// A managed avatar image, or null to draw the name's first character.
  final String? avatarId;
  final String title;
  final String? lorebook;
  final List<Map<String, String>> connections;

  @override
  bool operator ==(Object other) =>
      other is Persona &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.placement == placement &&
      other.depth == depth &&
      other.role == role &&
      other.avatarId == avatarId &&
      other.title == title &&
      other.lorebook == lorebook &&
      _connectionsEqual(other.connections, connections);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    description,
    placement,
    depth,
    role,
    avatarId,
    title,
    lorebook,
    Object.hashAll([
      for (final item in connections) Object.hash(item['type'], item['id']),
    ]),
  );

  static bool _connectionsEqual(
    List<Map<String, String>> left,
    List<Map<String, String>> right,
  ) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i]['type'] != right[i]['type'] ||
          left[i]['id'] != right[i]['id']) {
        return false;
      }
    }
    return true;
  }

  @override
  String toString() => 'Persona($id, <redacted>)';
}
