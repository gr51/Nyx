// 记录角色详情页的开局意图（新对话及所选开场白，或继续最近对话），随被选中的角色实例交给聊天会话。
import 'character_card.dart';

enum CharacterLaunchMode { newSession, resume }

final class CharacterLaunchRequest {
  const CharacterLaunchRequest.newSession({this.openingIndex = 0})
    : mode = CharacterLaunchMode.newSession;

  const CharacterLaunchRequest.resume()
    : mode = CharacterLaunchMode.resume,
      openingIndex = 0;

  final CharacterLaunchMode mode;

  /// 0 是默认开场白，其后依次对应 `alternateGreetings`。
  final int openingIndex;

  static final _requests = Expando<CharacterLaunchRequest>();

  /// Binds to this exact card instance; copies or reloaded cards carry none.
  static void attach(CharacterCard card, CharacterLaunchRequest request) =>
      _requests[card] = request;

  /// Reads and clears, so one selection is acted on at most once.
  static CharacterLaunchRequest? take(CharacterCard card) {
    final request = _requests[card];
    _requests[card] = null;
    return request;
  }
}
