// 验证仅精确列出的模型和协议可使用内置词表，未知名称与部署别名必须保持估算。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/services/model_tokenizer_encodings.dart';

void main() {
  for (final entry in ModelTokenizerEncodings.models.entries) {
    test('exact supported model ${entry.key}', () {
      expect(
        ModelTokenizerEncodings.resolve(entry.key, ModelProtocol.openAiChat),
        entry.value,
      );
    });
  }

  for (final model in [
    '',
    'gpt-4o-2028-unknown',
    'GPT-4o',
    ' gpt-4o',
    'gpt-4o ',
    'openai/gpt-4o',
    'my-gpt-4o-deployment',
    'claude-3-5-sonnet',
    'gemini-2.0-pro',
    'llama-3.1-70b',
    'my-local-model',
  ]) {
    test('unknown or aliased model remains estimated: $model', () {
      expect(
        ModelTokenizerEncodings.resolve(model, ModelProtocol.openAiChat),
        isNull,
      );
    });
  }

  for (final protocol in ModelProtocol.values) {
    if (protocol == ModelProtocol.openAiChat) continue;
    test(
      'other protocol never inherits an OpenAI tokenizer: ${protocol.name}',
      () {
        expect(ModelTokenizerEncodings.resolve('gpt-4o', protocol), isNull);
      },
    );
  }
}
