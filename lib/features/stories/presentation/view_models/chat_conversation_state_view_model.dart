// 管理聊天消息流、运行时权限和生成状态的组合监听与生命周期。
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_input_state.dart';
import 'chat_message_stream_state.dart';
import 'chat_providers.dart';
import 'chat_view_model.dart';

final class ChatConversationStateViewModel extends ChangeNotifier {
  ChatConversationStateViewModel({
    required ProviderContainer scope,
    required ChatViewModel Function() create,
  }) {
    try {
      _messageStreamSubscription = scope.listen(
        chatMessageStreamProvider(create),
        (previous, next) {
          _messageStream = next;
          notifyListeners();
        },
        fireImmediately: true,
      );
      _permissionsSubscription = scope.listen(
        chatRuntimePermissionsProvider(create),
        (previous, next) {
          _permissions = next;
          notifyListeners();
        },
        fireImmediately: true,
      );
      _generationSubscription = scope.listen(
        chatGenerationStateProvider(create),
        (previous, next) {
          _generationState = next;
          notifyListeners();
        },
        fireImmediately: true,
      );
    } on Object {
      _closeSubscriptions();
      super.dispose();
      rethrow;
    }
  }

  ProviderSubscription<ChatMessageStreamState>? _messageStreamSubscription;
  ProviderSubscription<ChatRuntimePermissions>? _permissionsSubscription;
  ProviderSubscription<ChatGenerationState>? _generationSubscription;

  ChatMessageStreamState? _messageStream;
  ChatRuntimePermissions? _permissions;
  ChatGenerationState? _generationState;

  ChatMessageStreamState? get messageStream => _messageStream;
  ChatRuntimePermissions? get permissions => _permissions;
  ChatGenerationState? get generationState => _generationState;

  void _closeSubscriptions() {
    _messageStreamSubscription?.close();
    _messageStreamSubscription = null;
    _permissionsSubscription?.close();
    _permissionsSubscription = null;
    _generationSubscription?.close();
    _generationSubscription = null;
  }

  @override
  void dispose() {
    _closeSubscriptions();
    super.dispose();
  }
}
