// 严格映射会话独有的世界书计时检查点，不保存资源正文或全局状态。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_entry.dart';
import 'package:nyx/features/chat_resources/domain/models/worldbook_timing.dart';

import '../../domain/models/chat_session_failure.dart';

abstract final class ChatWorldbookTimingMapper {
  static const maxEffects = 33 * ResourceCatalogLimits.entries;
  static const maxBoundary = 2050 + 2 * WorldbookEntry.maxTiming;

  static Map<String, Object?>? encode(WorldbookTimingCheckpoint? value) =>
      value == null
      ? null
      : {
          'turnId': value.turnId,
          'before': _effects(value.before),
          'after': _effects(value.after),
        };

  static List<Map<String, Object>> _effects(WorldbookTimingState state) => [
    for (final effect in state.effects)
      {
        'bookId': effect.bookId,
        'entryId': effect.entryId,
        'revision': effect.revision,
        'activatedAt': effect.activatedAt,
        'stickyUntil': effect.stickyUntil,
        'cooldownUntil': effect.cooldownUntil,
      },
  ];

  static WorldbookTimingCheckpoint? decode(Object? value, String? lastTurnId) {
    if (value == null) return null;
    final map = _object(value, const {'turnId', 'before', 'after'});
    if (lastTurnId == null || map['turnId'] != lastTurnId) _invalid();
    return WorldbookTimingCheckpoint(
      turnId: lastTurnId,
      before: _state(map['before']),
      after: _state(map['after']),
    );
  }

  static WorldbookTimingState _state(Object? value) {
    if (value is! List) _invalid();
    if (value.length > maxEffects) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final seen = <(String, String)>{};
    final effects = <WorldbookTimedEffect>[];
    for (final item in value) {
      final map = _object(item, const {
        'bookId',
        'entryId',
        'revision',
        'activatedAt',
        'stickyUntil',
        'cooldownUntil',
      });
      final bookId = _id(map['bookId']);
      final entryId = _id(map['entryId']);
      if (!seen.add((bookId, entryId))) _invalid();
      final activatedAt = _number(map['activatedAt'], 2050);
      final stickyUntil = _number(map['stickyUntil'], maxBoundary);
      final cooldownUntil = _number(map['cooldownUntil'], maxBoundary);
      if (stickyUntil < activatedAt ||
          stickyUntil - activatedAt > WorldbookEntry.maxTiming ||
          (cooldownUntil != 0 &&
              (cooldownUntil <= activatedAt ||
                  cooldownUntil < stickyUntil ||
                  cooldownUntil - stickyUntil > WorldbookEntry.maxTiming)) ||
          (stickyUntil == activatedAt && cooldownUntil == 0)) {
        _invalid();
      }
      effects.add(
        WorldbookTimedEffect(
          bookId: bookId,
          entryId: entryId,
          revision: _number(map['revision'], ResourceCatalogLimits.revision, min: 1),
          activatedAt: activatedAt,
          stickyUntil: stickyUntil,
          cooldownUntil: cooldownUntil,
        ),
      );
    }
    return WorldbookTimingState(effects);
  }

  static Map<String, Object?> _object(Object? value, Set<String> keys) {
    if (value is! Map<String, Object?> ||
        value.length != keys.length ||
        !keys.every(value.containsKey)) {
      _invalid();
    }
    return value;
  }

  static String _id(Object? value) {
    if (value is! String || !ResourceCatalogLimits.validId(value)) _invalid();
    return value;
  }

  static int _number(Object? value, int max, {int min = 0}) {
    if (value is! int || value < min || value > max) _invalid();
    return value;
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
