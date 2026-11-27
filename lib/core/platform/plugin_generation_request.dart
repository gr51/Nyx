// 定义局部插件的文本生成提案和只属于当前渲染实例的取消与回流接口。
const localPluginGenerationCapability = 'chat.generate';
const localPluginGenerationOutputLimit = 1024 * 1024;

typedef PluginPrompt = ({String role, String content});

final class PluginGenerationRequest {
  PluginGenerationRequest({
    required this.spec,
    required this.isCurrent,
    required this.cancelled,
    required this.publishDelta,
  });

  final PluginGenerationSpec spec;
  final bool Function() isCurrent;
  final Future<void> cancelled;
  final void Function(String) publishDelta;
}

final class PluginGenerationSpec {
  const PluginGenerationSpec._(this.userInput, this.rawPrompts, this.stream);

  static const _inputLimit = 8192;
  static const _promptLimit = 16;

  final String userInput;
  final List<PluginPrompt>? rawPrompts;
  final bool stream;

  static PluginGenerationSpec decode(Object? value, {required bool raw}) {
    const invalid = FormatException('Unsupported generation parameters');
    final keys = {'user_input', 'should_stream', if (raw) 'ordered_prompts'};
    if (value is! Map<String, Object?> || !keys.containsAll(value.keys)) {
      throw invalid;
    }
    final input = value['user_input'];
    if (value.containsKey('user_input') &&
        (input is! String || input.length > _inputLimit || input.contains('\u0000'))) {
      throw invalid;
    }
    final stream = value['should_stream'];
    if (value.containsKey('should_stream') && stream is! bool) throw invalid;
    final userText = (input as String?) ?? '';
    if (!value.containsKey('ordered_prompts')) {
      return PluginGenerationSpec._(userText.trim(), null, stream == true);
    }
    final ordered = value['ordered_prompts'];
    if (ordered is! List || ordered.isEmpty || ordered.length > _promptLimit) {
      throw invalid;
    }
    final messages = <PluginPrompt>[];
    var usedInput = false;
    var size = 0;
    for (final item in ordered) {
      final String role;
      final String content;
      if (item == 'user_input' && !usedInput && input is String) {
        usedInput = true;
        role = 'user';
        content = input;
      } else if (item is Map<String, Object?> &&
          item.length == 2 &&
          item['role'] is String && item['content'] is String) {
        role = item['role'] as String;
        content = item['content'] as String;
      } else {
        throw invalid;
      }
      if (!const {'system', 'user', 'assistant'}.contains(role) ||
          content.trim().isEmpty || content.contains('\u0000')) {
        throw invalid;
      }
      size += content.length;
      if (size > _inputLimit) throw invalid;
      messages.add((role: role, content: content));
    }
    if (input != null && !usedInput) throw invalid;
    return PluginGenerationSpec._('', List.unmodifiable(messages), stream == true);
  }
}
