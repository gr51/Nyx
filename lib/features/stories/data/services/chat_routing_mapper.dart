// 严格读写非凭据路由历史与有界游标，不依赖仍然存在的当前供应商配置。
import 'package:nyx/features/model_settings/data/services/model_reference_mapper.dart';
import 'package:nyx/features/model_settings/domain/models/model_connection_validation.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_routing_group.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/services/model_configuration_validation.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_routing.dart';
import '../../domain/models/chat_session_failure.dart';

abstract final class ChatRoutingMapper {
  static const maxCursors = 64;

  static List<Object?> cursors(List<ChatRoutingCursor> values) => [
    for (final value in values)
      {
        'groupId': value.groupId,
        'groupVersion': value.groupVersion,
        'nextIndex': value.nextIndex,
      },
  ];

  static Map<String, Object?>? routing(ChatTurnRouting? value) => value == null
      ? null
      : {
          'target': ModelReferenceMapper.target(value.target),
          'strategy': value.strategy.name,
          'groupVersion': value.groupVersion,
          'rotationIndex': value.rotationIndex,
          'attempts': [
            for (final attempt in value.attempts)
              {
                'reference': ModelReferenceMapper.reference(attempt.reference),
                'result': attempt.result.name,
                'failure': attempt.failure == null
                    ? null
                    : {
                        'kind': attempt.failure!.kind.name,
                        'phase': attempt.failure!.phase.name,
                        'statusCode': attempt.failure!.statusCode,
                      },
              },
          ],
        };

  static List<ChatRoutingCursor> readCursors(Object? value) => _read(() {
    if (value is! List || value.length > maxCursors) _invalid();
    final ids = <String>{};
    return List.unmodifiable([for (final item in value) _cursor(item, ids)]);
  });

  static ChatRoutingCursor _cursor(Object? value, Set<String> ids) {
    final fields = ModelReferenceMapper.object(value, {
      'groupId',
      'groupVersion',
      'nextIndex',
    });
    final id = ModelReferenceMapper.string(fields, 'groupId');
    if (!ModelConfigurationValidation.validId(id) || !ids.add(id)) _invalid();
    return ChatRoutingCursor(
      groupId: id,
      groupVersion: _version(fields['groupVersion']),
      nextIndex: _index(fields['nextIndex']),
    );
  }

  static ChatTurnRouting? readRouting(Object? value) => _read(() {
    if (value == null) return null;
    final fields = ModelReferenceMapper.object(value, {
      'target',
      'strategy',
      'groupVersion',
      'rotationIndex',
      'attempts',
    });
    final target = ModelReferenceMapper.readTarget(fields['target']);
    if (target == null) _invalid();
    final strategy = _enum(ModelRoutingStrategy.values, fields['strategy']);
    int? version;
    int? index;
    switch (target) {
      case DirectModelTarget(:final reference):
        _reference(reference);
        if (fields['groupVersion'] != null ||
            fields['rotationIndex'] != null ||
            strategy != ModelRoutingStrategy.manual) {
          _invalid();
        }
      case RoutingModelTarget(:final groupId):
        if (!ModelConfigurationValidation.validId(groupId)) _invalid();
        version = _version(fields['groupVersion']);
        if (strategy == ModelRoutingStrategy.roundRobin) {
          index = _index(fields['rotationIndex']);
        } else if (fields['rotationIndex'] != null) {
          _invalid();
        }
    }
    final raw = fields['attempts'];
    if (raw is! List ||
        raw.length > 8 ||
        (strategy != ModelRoutingStrategy.ordered && raw.length > 1)) {
      _invalid();
    }
    final refs = <ModelReference>{};
    final attempts = <ChatRouteAttempt>[];
    for (final value in raw) {
      final entry = ModelReferenceMapper.object(value, {
        'reference',
        'result',
        'failure',
      });
      final reference = ModelReferenceMapper.readReference(entry['reference']);
      _reference(reference);
      if (!refs.add(reference)) _invalid();
      if (target is DirectModelTarget && target.reference != reference) {
        _invalid();
      }
      final result = _enum(ChatRouteResult.values, entry['result']);
      final failure = _failure(entry['failure']);
      if ((result == ChatRouteResult.failed ||
              result == ChatRouteResult.interrupted ||
              result == ChatRouteResult.truncated) !=
          (failure != null)) {
        _invalid();
      }
      attempts.add(
        ChatRouteAttempt(
          reference: reference,
          result: result,
          failure: failure,
        ),
      );
    }
    for (final attempt in attempts.take(
      attempts.isEmpty ? 0 : attempts.length - 1,
    )) {
      if (attempt.result != ChatRouteResult.failed ||
          !attempt.failure!.permitsOrderedFallback) {
        _invalid();
      }
    }
    return ChatTurnRouting(
      target: target,
      strategy: strategy,
      groupVersion: version,
      rotationIndex: index,
      attempts: attempts,
    );
  });

  static ChatFailure? _failure(Object? value) {
    if (value == null) return null;
    final fields = ModelReferenceMapper.object(value, {
      'kind',
      'phase',
      'statusCode',
    });
    final kind = _enum(ChatFailureKind.values, fields['kind']);
    final phase = _enum(ChatFailurePhase.values, fields['phase']);
    final status = fields['statusCode'];
    if (status != null && (status is! int || status < 100 || status > 599)) {
      _invalid();
    }
    if ((phase == ChatFailurePhase.beforeResponse && status != null) ||
        (phase == ChatFailurePhase.responseRejected &&
            (status == null || status == 200)) ||
        (phase == ChatFailurePhase.responseAccepted &&
            status != null &&
            status != 200)) {
      _invalid();
    }
    return ChatFailure(kind, phase: phase, statusCode: status as int?);
  }

  static void _reference(ModelReference value) {
    if (!ModelConfigurationValidation.validId(value.providerId) ||
        ModelConnectionValidation.normalizeModelId(value.modelId) !=
            value.modelId) {
      _invalid();
    }
  }

  static int _version(Object? value) {
    if (value is! int ||
        value < 1 ||
        value > ModelConfigurationValidation.maxRevision) {
      _invalid();
    }
    return value;
  }

  static int _index(Object? value) {
    if (value is! int || value < 0 || value > 7) _invalid();
    return value;
  }

  static T _enum<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    _invalid();
  }

  static T _read<T>(T Function() read) {
    try {
      return read();
    } on ChatSessionFailure {
      rethrow;
    } catch (_) {
      _invalid();
    }
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
}
