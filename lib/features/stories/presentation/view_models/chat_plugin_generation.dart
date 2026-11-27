// 把一次已确认的局部插件生成绑定到聊天修订、保存屏障和现有内核生成分发器。
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_adapter.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_dispatcher.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_generation_host.dart';
import 'package:nyx/features/tavern_kernel/data/services/kernel_host_bridge.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';

final class ChatPluginGenerationOperation {
  const ChatPluginGenerationOperation({required this.result, required this.cancel});

  final Future<String> result;
  final void Function() cancel;
}

final class ChatPluginGeneration implements KernelGenerationHost {
  ChatPluginGeneration({
    required this.scope,
    required this.revision,
    required ChatGenerationRepository repository,
    required bool Function() current,
    required Future<bool> Function() flush,
    required this.prepare,
  }) : _current = current,
       _flush = flush,
       _service = ChatGenerationService(repository);

  final KernelGenerationScope scope;
  final int revision;
  final bool Function() _current;
  final Future<bool> Function() _flush;
  final Future<KernelGenerationInput> Function(bool includeHistory) prepare;
  final ChatGenerationService _service;
  late final _adapter = KernelGenerationAdapter(
    dispatcher: KernelGenerationDispatcher(
      scope: scope,
      host: this,
      generations: _service,
      flush: _flushRevision,
    ),
  );
  bool _cancelled = false;

  @override
  bool isCurrent(KernelGenerationScope scope) =>
      identical(scope, this.scope) && !_cancelled && _current();

  void _requireCurrent(KernelWriteLease lease) {
    if (!lease.isCurrent || !isCurrent(scope)) {
      throw const ChatFailure(ChatFailureKind.interrupted);
    }
  }

  Future<int> _flushRevision(KernelWriteLease lease) async {
    _requireCurrent(lease);
    if (!await _flush()) throw const ChatFailure(ChatFailureKind.interrupted);
    _requireCurrent(lease);
    return revision;
  }

  @override
  Future<KernelGenerationInput?> resolveGeneration({
    required KernelGenerationScope scope,
    required int revision,
    required bool includeHistory,
    required KernelWriteLease lease,
  }) async {
    if (!identical(scope, this.scope) || revision != this.revision) return null;
    _requireCurrent(lease);
    final input = await prepare(includeHistory);
    _requireCurrent(lease);
    return input;
  }

  Future<String> run({
    List<ChatMessage>? rawMessages,
    void Function(String)? onDelta,
  }) async {
    ChatFailureKind? failure;
    try {
      final id = await _adapter.invoke(
        rawMessages == null ? 'tavern.generation.start' : 'tavern.generation.startRaw',
        {
          'config': <String, Object?>{
            if (rawMessages != null)
              'ordered_prompts': [
                for (final message in rawMessages)
                  <String, Object?>{
                    'role': message.role.name,
                    'content': message.content,
                  },
              ],
          },
        },
        onEvent: (signal) {
          final event = signal['event'];
          switch (signal['kind']) {
            case 'delta':
              if (event is Map && event['type'] == 'text' && event['text'] is String) {
                onDelta?.call(event['text'] as String);
              }
            case 'completed':
              if (event is Map) {
                failure = switch (event['reason']) {
                  'length' => ChatFailureKind.length,
                  'contentFilter' => ChatFailureKind.contentFilter,
                  _ => null,
                };
              }
            case 'failed':
              failure = ChatFailureKind.values
                      .where((kind) => kind.name == signal['failure'])
                      .firstOrNull ??
                  ChatFailureKind.request;
          }
        },
      ) as String;
      final text = await _adapter.invoke('tavern.generation.result', {
        'generationId': id,
      });
      if (!isCurrent(scope)) throw const ChatFailure(ChatFailureKind.interrupted);
      if (failure case final kind?) throw ChatFailure(kind);
      if (text is! String) throw const ChatFailure(ChatFailureKind.interrupted);
      return text;
    } finally {
      cancel();
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _adapter.dispose();
    _service.dispose();
  }
}
