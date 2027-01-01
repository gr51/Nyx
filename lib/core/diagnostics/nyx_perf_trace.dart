import 'package:flutter/foundation.dart';

const nyxPerfTraceEnabled = bool.fromEnvironment('NYX_PERF_TRACE');
final _nyxPerfClock = Stopwatch()..start();

void nyxPerfTrace(String event, [Map<String, Object?> fields = const {}]) {
  if (!nyxPerfTraceEnabled) return;
  debugPrint(
    '[NyxPerfTrace] t=${(_nyxPerfClock.elapsedMicroseconds / 1000).toStringAsFixed(1)}ms '
    '$event${fields.isEmpty ? '' : ' $fields'}',
  );
}
