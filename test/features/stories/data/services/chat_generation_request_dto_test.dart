// 覆盖兼容输入的字段白名单、类型检查、采样边界与字节限制。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/chat_generation_request_dto.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_generation_request.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';

void main() {
  const dto = ChatGenerationRequestDto();

  test('decodes only safe ordered prompts, injections and sampling', () {
    final request = dto.decode({
      'ordered_prompts': [
        {'id': 'main', 'role': 'system', 'content': 'prompt'},
        {'id': 'history', 'history': true},
      ],
      'overrides': {'main': 'replacement'},
      'injects': [
        {'id': 'once', 'role': 'user', 'content': 'injection', 'position': 'at_depth', 'depth': 1, 'once': true},
      ],
      'custom_api': {'temperature': 0.5, 'max_tokens': 64},
    });
    expect(request.orderedPrompts!.first.role, ChatMessageRole.system);
    expect(request.orderedPrompts!.last.isHistory, isTrue);
    expect(request.injects.single.position, ChatInjectionPosition.atDepth);
    expect(request.injects.single.once, isTrue);
    expect(request.customApi!.sampling.maxTokens, 64);
    expect(request.toString(), 'ChatGenerationRequest(<redacted>)');
  });

  test('rejects all ways to choose routes or introduce credentials/network', () {
    for (final key in ['url', 'base_url', 'api_key', 'key', 'model', 'headers', 'provider_id', 'connection', 'route']) {
      expect(() => dto.decode({'custom_api': {key: 'private'}}), throwsA(isA<ChatFailure>()));
      expect(() => dto.decode({key: 'private'}), throwsA(isA<ChatFailure>()));
    }
  });

  test('malformed shapes, unsupported roles and invalid numbers fail closed', () {
    for (final input in <Object?>[
      null,
      {'ordered_prompts': 'wrong'},
      {'ordered_prompts': [{'id': 'x', 'role': 'tool', 'content': 'x'}]},
      {'custom_api': {'temperature': double.nan}},
      {'custom_api': {'top_p': 2}},
      {'custom_api': {'max_tokens': 2.5}},
      {'custom_api': {'max_tokens': 32, 'omit_max_tokens': true}},
      {'injects': [{'id': 'x', 'role': 'user', 'content': 'x', 'once': 'true'}]},
    ]) {
      expect(() => dto.decode(input), throwsA(isA<ChatFailure>()));
    }
  });

  test('rejects excessive UTF-8 bytes and collection count before assembly', () {
    expect(() => dto.decode({'overrides': {'x': List.filled(90000, '界').join()}}), throwsA(
      isA<ChatFailure>().having((failure) => failure.kind, 'kind', ChatFailureKind.requestTooLarge),
    ));
    expect(() => dto.decode({'injects': List.filled(257, null)}), throwsA(isA<ChatFailure>()));
  });
}
