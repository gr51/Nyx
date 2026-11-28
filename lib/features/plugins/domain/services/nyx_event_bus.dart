// 提供有界环形缓冲与游标回放能力的原生插件事件总线。
import 'dart:async';
import 'dart:collection';

import '../../../stories/domain/variables/variable_values.dart';

/// 事件总线中带单调递增游标的不可变事件记录。
final class NyxEventRecord {
  NyxEventRecord({
    required this.cursor,
    required this.topic,
    required this.sessionId,
    required Map<String, Object?> payload,
    required this.timestamp,
  }) : payload = VariableValues(payload).entries;

  final int cursor;
  final String topic;
  final String sessionId;
  final Map<String, Object?> payload;
  final DateTime timestamp;
}

final class _BusSubscription {
  _BusSubscription({
    required this.topic,
    required this.sessionId,
    required this.controller,
  });

  final String topic;
  final String? sessionId;
  final StreamController<NyxEventRecord> controller;
  int lastDeliveredCursor = 0;

  bool matches(NyxEventRecord record) {
    if (topic != '*' && record.topic != topic) return false;
    if (sessionId != null && record.sessionId != sessionId) return false;
    return true;
  }

  void deliver(NyxEventRecord record) {
    if (controller.isClosed) return;
    if (record.cursor <= lastDeliveredCursor) return;
    if (!matches(record)) return;
    lastDeliveredCursor = record.cursor;
    controller.add(record);
  }
}

/// 带最大事件容量上限、支持按游标补发历史事件再转入实时流的事件总线。
final class NyxEventBus {
  NyxEventBus({this.maxEvents = defaultMaxEvents, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    if (maxEvents <= 0) {
      throw ArgumentError.value(maxEvents, 'maxEvents', '事件缓冲上限必须大于 0');
    }
  }

  static const int defaultMaxEvents = 512;

  final int maxEvents;
  final DateTime Function() _clock;
  final ListQueue<NyxEventRecord> _buffer = ListQueue<NyxEventRecord>();
  final Set<_BusSubscription> _subscriptions = <_BusSubscription>{};

  int _cursor = 0;
  bool _disposed = false;

  int get latestCursor => _cursor;

  int get earliestCursor => _buffer.isEmpty ? 0 : _buffer.first.cursor;

  int get bufferedCount => _buffer.length;

  bool get isDisposed => _disposed;

  List<NyxEventRecord> get history => List.unmodifiable(_buffer);

  NyxEventRecord publish(
    String topic,
    String sessionId, [
    Map<String, Object?> payload = const {},
  ]) {
    if (_disposed) {
      throw StateError('NyxEventBus has been disposed');
    }
    if (topic.trim().isEmpty) {
      throw ArgumentError.value(topic, 'topic', '事件主题不能为空');
    }

    final record = NyxEventRecord(
      cursor: ++_cursor,
      topic: topic,
      sessionId: sessionId,
      payload: payload,
      timestamp: _clock(),
    );
    _buffer.addLast(record);
    while (_buffer.length > maxEvents) {
      _buffer.removeFirst();
    }

    for (final subscription in List<_BusSubscription>.from(_subscriptions)) {
      subscription.deliver(record);
    }
    return record;
  }

  /// 订阅指定主题（支持 `*` 通配）；提供 [fromCursor] 时会先回放缓冲内游标大于该值的事件，再持续推送新事件。
  Stream<NyxEventRecord> subscribe(
    String topic, {
    int? fromCursor,
    String? sessionId,
  }) {
    if (_disposed) {
      return const Stream<NyxEventRecord>.empty();
    }
    late final StreamController<NyxEventRecord> controller;
    late final _BusSubscription subscription;

    controller = StreamController<NyxEventRecord>(
      onListen: () {
        if (_disposed) {
          unawaited(controller.close());
          return;
        }
        _subscriptions.add(subscription);
        if (fromCursor != null) {
          subscription.lastDeliveredCursor = fromCursor;
          for (final record in List<NyxEventRecord>.from(_buffer)) {
            if (record.cursor > fromCursor) {
              subscription.deliver(record);
            }
          }
        } else {
          subscription.lastDeliveredCursor = _cursor;
        }
      },
      onCancel: () {
        _subscriptions.remove(subscription);
        if (!controller.isClosed) {
          return controller.close();
        }
        return null;
      },
    );

    subscription = _BusSubscription(
      topic: topic,
      sessionId: sessionId,
      controller: controller,
    );
    return controller.stream;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final active = List<_BusSubscription>.from(_subscriptions);
    _subscriptions.clear();
    _buffer.clear();
    for (final subscription in active) {
      if (!subscription.controller.isClosed) {
        unawaited(subscription.controller.close());
      }
    }
  }
}
