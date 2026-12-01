// 在后台隔离区加载并校验内置词表，为配置中的精确模型名称创建完整连接快照绑定。
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:nyx/core/tokenization/local_bpe_tokenizer.dart';
import 'package:nyx/features/stories/domain/services/chat_worldbook_tokenizer_provider.dart';

import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_reference.dart';
import '../../domain/services/model_tokenizer_encodings.dart';
import '../../domain/services/model_worldbook_tokenizers.dart';

/// 构造即开始后台加载；词表就绪前明确返回空注册表，供调用方退回估算。
final class BundledTokenizerProvider implements ChatWorldbookTokenizerProvider {
  BundledTokenizerProvider({this.onError}) {
    ready = _load();
  }

  /// 加载失败时只报告一次，运行中的计量继续走估算。
  final void Function(Object error, StackTrace stack)? onError;
  late final Future<void> ready;
  Map<String, LocalBpeTokenizer> _engines = const {};

  static Future<BundledTokenizerProvider> load({
    void Function(Object error, StackTrace stack)? onError,
  }) async {
    final provider = BundledTokenizerProvider(onError: onError);
    await provider.ready;
    return provider;
  }

  Future<void> _load() async {
    try {
      final assets = <String, List<int>>{};
      for (final encoding in _hashes.keys) {
        final data = await rootBundle.load(
          'assets/tokenizers/$encoding.tiktoken',
        );
        assets[encoding] = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
      }
      _engines = await Isolate.run(() {
        final engines = <String, LocalBpeTokenizer>{};
        for (final entry in assets.entries) {
          if (sha256.convert(entry.value).toString() != _hashes[entry.key]) {
            throw StateError('Invalid bundled tokenizer hash');
          }
          engines[entry.key] = LocalBpeTokenizer(
            entry.key,
            String.fromCharCodes(entry.value),
          );
        }
        return engines;
      });
    } on Object catch (error, stack) {
      onError?.call(error, stack);
    }
  }

  @override
  ModelWorldbookTokenizers forConfiguration(ModelConfiguration configuration) {
    final engines = _engines;
    if (engines.isEmpty) return ModelWorldbookTokenizers.unsupported();
    final bindings = <ModelWorldbookTokenizerBinding>[];
    for (final provider in configuration.providers) {
      for (final model in provider.modelIds) {
        final encoding = ModelTokenizerEncodings.resolve(
          model,
          provider.protocol,
        );
        final tokenizer = engines[encoding];
        if (tokenizer == null) continue;
        bindings.add(
          ModelWorldbookTokenizerBinding(
            reference: ModelReference(providerId: provider.id, modelId: model),
            connection: provider.connectionFor(model),
            tokenizerId: '$encoding:${_hashes[encoding]}',
            tokenizer: tokenizer,
          ),
        );
      }
    }
    return ModelWorldbookTokenizers(bindings);
  }
}

const _hashes = {
  'cl100k_base':
      '223921b76ee99bde995b7ff738513eef100fb51d18c93597a113bcffe865b2a7',
  'o200k_base':
      '446a9538cb6c348e3516120d7c08b09f57c36495e2acfffe59a5bf8b0cfb1a2d',
};
