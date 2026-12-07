// 缓存当前会话的共享变量，并在会话或群聊发言者切换时失效并按新作用域重读。
import '../../domain/models/chat_session.dart';
import 'chat_shared_variable_reader.dart';
import 'chat_variable_view.dart';

final class ChatVariableScope {
  ChatVariableScope(this.reader);

  final ChatSharedVariableReader reader;
  ChatSession? _session;
  ChatSharedVariables _shared = (global: null, character: null);
  String? _characterId;
  int _read = 0;
  int _contentRevision = 0;

  /// 已发布缓存的版本，读取开始时不递增，供展示订阅者判断内容失效。
  int get contentRevision => _contentRevision;

  /// 会话对象或发言者变化后，旧缓存不再代表当前提示词作用域。
  ChatVariableView view(ChatSession session) => ChatVariableView(
    session,
    identical(session, _session) ? _shared : (global: null, character: null),
  );

  /// 通知当前会话；返回 true 表示调用方需要异步重读共享变量。
  bool sync(ChatSession? session) {
    if (!identical(session, _session)) {
      _session = session;
      _shared = (global: null, character: null);
      _characterId = session?.promptCharacter.id;
      _read++;
      _contentRevision++;
      return session != null;
    }
    if (session != null && session.promptCharacter.id != _characterId) {
      _characterId = session.promptCharacter.id;
      _shared = (global: _shared.global, character: null);
      _read++;
      _contentRevision++;
      return true;
    }
    return false;
  }

  /// 读取当前角色与全局变量；作用域变化或 [isCurrent] 失效时丢弃结果。
  Future<bool> refresh(
    ChatSession session, {
    required bool Function() isCurrent,
  }) async {
    final character = session.promptCharacter;
    final read = ++_read;
    final shared = await reader.load(character);
    if (read != _read || !isCurrent()) return false;
    _shared = shared;
    _characterId = character.id;
    _contentRevision++;
    return true;
  }

  Future<ChatSharedVariables> load(ChatSession session) =>
      reader.load(session.promptCharacter);
}
