// 验证生产词表离线加载、哈希校验和完整连接绑定，不支持模型或协议不得声明精确。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/model_settings/data/services/bundled_tokenizer_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection.dart';
import 'package:nyx/features/model_settings/domain/models/model_protocol.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BundledTokenizerProvider tokenizers;
  setUpAll(() async {
    tokenizers = await BundledTokenizerProvider.load();
  });

  for (final sample in {
    'gpt-4o': ('o200k_base', 2),
    'gpt-4': ('cl100k_base', 3),
  }.entries) {
    test('loads and binds the real ${sample.value.$1} vocabulary', () {
      final provider = _provider(sample.key);
      final registry = tokenizers.forConfiguration(
        ModelConfiguration(providers: [provider]),
      );
      final reference = ModelReference(
        providerId: provider.id,
        modelId: sample.key,
      );
      final binding = registry.resolve(
        reference: reference,
        connection: provider.connectionFor(sample.key),
      );
      expect(binding, isNotNull);
      expect(binding!.tokenizerId, startsWith('${sample.value.$1}:'));
      expect(binding.countTokens('你好 world'), sample.value.$2);
      expect(
        registry.resolve(
          reference: reference,
          connection: ModelConnection(
            baseUrl: provider.baseUrl,
            apiKey: 'changed-synthetic-secret',
            modelId: sample.key,
          ),
        ),
        isNull,
      );
    });
  }

  test('unknown model remains unsupported', () {
    final provider = _provider('my-local-model');
    final registry = tokenizers.forConfiguration(
      ModelConfiguration(providers: [provider]),
    );
    expect(
      registry.resolve(
        reference: ModelReference(
          providerId: provider.id,
          modelId: 'my-local-model',
        ),
        connection: provider.connectionFor('my-local-model'),
      ),
      isNull,
    );
  });

  test('non-OpenAI protocol does not inherit a known model tokenizer', () {
    final provider = _provider(
      'gpt-4o',
      protocol: ModelProtocol.anthropicMessages,
    );
    final registry = tokenizers.forConfiguration(
      ModelConfiguration(providers: [provider]),
    );
    expect(
      registry.resolve(
        reference: ModelReference(providerId: provider.id, modelId: 'gpt-4o'),
        connection: provider.connectionFor('gpt-4o'),
      ),
      isNull,
    );
  });
}

ModelProvider _provider(
  String model, {
  ModelProtocol protocol = ModelProtocol.openAiChat,
}) => ModelProvider(
  id: 'synthetic-provider',
  name: 'Synthetic',
  baseUrl: 'https://synthetic.invalid/v1',
  apiKey: 'synthetic-key',
  modelIds: [model],
  protocol: protocol,
);
