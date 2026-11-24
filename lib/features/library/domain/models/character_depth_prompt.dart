// 定义角色卡随对话深度注入的提示词及其位置、发言身份。
enum CharacterPromptRole { system, user, assistant }

/// A card-owned note inserted [depth] messages above the end of the history.
final class CharacterDepthPrompt {
  const CharacterDepthPrompt({
    required this.prompt,
    this.depth = defaultDepth,
    this.role = CharacterPromptRole.system,
  });

  static const defaultDepth = 4;
  static const maxDepth = 999;

  final String prompt;
  final int depth;
  final CharacterPromptRole role;

  @override
  bool operator ==(Object other) =>
      other is CharacterDepthPrompt &&
      other.prompt == prompt &&
      other.depth == depth &&
      other.role == role;

  @override
  int get hashCode => Object.hash(prompt, depth, role);

  @override
  String toString() => 'CharacterDepthPrompt($depth, ${role.name}, <redacted>)';
}
