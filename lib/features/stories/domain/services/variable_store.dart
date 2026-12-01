// 维护有界同步变量镜像和写穿队列，公开 flush 门闩并在持久化失败后要求权威重载。
import 'dart:async';

import '../models/chat_session_failure.dart';
import 'runtime_variable_port.dart';
import '../models/variable_address.dart';
import '../models/variable_snapshot.dart';
import '../models/variable_values.dart';
import 'variable_write_port.dart';

export 'runtime_variable_port.dart';
export '../models/variable_snapshot.dart';
export 'variable_write_port.dart';

/// A variable-only mirror. The host hydrates it from the document owner and
/// flushes before generation; only that owner validates live message/swipe IDs.
final class VariableStore {
  VariableStore({
    required this._snapshot,
    required this._writer,
    this.runtime,
  });

  static const maxPendingOperations = 1024;
  static const maxPendingBytes = 1024 * 1024;

  final VariableWritePort _writer;
  final RuntimeVariablePort? runtime;
  final List<VariableWriteOperation> _pending = [];
  VariableSnapshot _snapshot;
  int _pendingBytes = 0;
  Future<bool>? _flushing;
  bool _needsReset = false;

  int get revision => _snapshot.revision;
  int get pendingOperationCount => _pending.length;
  bool get needsReset => _needsReset;
  bool get isFlushing => _flushing != null;
  VariableSnapshot get snapshot => _snapshot;

  Map<String, Object?> values(VariableAddress address) =>
      _snapshot.values[address]?.entries ?? const {};

  Map<String, Object?> scriptRuntimeValues(String instanceId) => VariableValues(
    runtime?.readScript(VariableAddress.validateId(instanceId)) ?? const {},
  ).entries;

  bool replaceScriptRuntimeValues(
    String instanceId,
    Map<String, Object?> values,
  ) => _replaceRuntime(
    VariableAddress.validateId(instanceId),
    values,
    runtime?.replaceScript,
  );

  Map<String, Object?> extensionRuntimeValues(String instanceId) =>
      VariableValues(
        runtime?.readExtension(VariableAddress.validateId(instanceId)) ?? const {},
      ).entries;

  bool replaceExtensionRuntimeValues(
    String instanceId,
    Map<String, Object?> values,
  ) => _replaceRuntime(
    VariableAddress.validateId(instanceId),
    values,
    runtime?.replaceExtension,
  );

  bool _replaceRuntime(
    String instanceId,
    Map<String, Object?> values,
    bool Function(String instanceId, Map<String, Object?> values)? replace,
  ) {
    final target = replace;
    if (target == null) {
      return false;
    }
    final frozen = VariableValues(values);
    return target(instanceId, frozen.entries);
  }

  Object? valueAt(
    VariableAddress address,
    String path, {
    bool hideMetadata = false,
  }) => valueAtPath(values(address), path, hideMetadata: hideMetadata);

  static Object? valueAtPath(
    Map<String, Object?> table,
    String path, {
    bool hideMetadata = false,
  }) {
    VariableValues.checkKey(path);
    final segments = _pathSegments(path);
    if (segments == null) {
      return null;
    }
    Object? value = table;
    for (final segment in segments) {
      VariableValues.checkKey(segment);
      if (hideMetadata && segment.startsWith(r'$')) {
        return null;
      }
      if (value is Map<String, Object?>) {
        value = value[segment];
      } else if (value is List<Object?>) {
        final itemIndex = int.tryParse(segment);
        if (itemIndex == null || itemIndex < 0 || itemIndex >= value.length) {
          return null;
        }
        value = value[itemIndex];
      } else {
        return null;
      }
    }
    return value;
  }

  /// Supports escaped dots/backslashes and numeric subscripts, no expressions.
  static List<String>? _pathSegments(String path) {
    final segments = <String>[];
    var index = 0;
    while (index < path.length) {
      final part = StringBuffer();
      while (index < path.length && path[index] != '.' && path[index] != '[') {
        if (path.codeUnitAt(index) == 92) {
          index++;
          if (index == path.length) {
            return null;
          }
        } else if (path[index] == ']') {
          return null;
        }
        part.write(path[index++]);
      }
      if (part.isEmpty) {
        return null;
      }
      segments.add(part.toString());
      while (index < path.length && path[index] == '[') {
        index++;
        final start = index;
        while (index < path.length &&
            path.codeUnitAt(index) >= 48 && path.codeUnitAt(index) <= 57) {
          index++;
        }
        if (start == index || index == path.length || path[index] != ']') {
          return null;
        }
        segments.add(path.substring(start, index));
        index++;
      }
      if (index < path.length) {
        if (path[index] != '.' || index + 1 == path.length) {
          return null;
        }
        index++;
      }
    }
    return segments;
  }

  /// Null means missing or JSON null; values() distinguishes those cases.
  Object? get(VariableAddress address, String key) {
    VariableValues.checkKey(key);
    return values(address)[key];
  }

  /// Shallow precedence: global < character < script < chat.
  /// Reads the latest instance values without persisting the runtime overlay.
  Map<String, Object?> mergedScript({
    required String characterId,
    required String scriptId,
    required String chatId,
  }) {
    VariableAddress.validateId(scriptId);
    return VariableValues({
      ...values(VariableAddress.global()),
      ...values(VariableAddress.character(characterId)),
      ...scriptRuntimeValues(scriptId),
      ...values(VariableAddress.chat(chatId)),
    }).entries;
  }

  /// Shallow precedence: global < character < chat < one message/swipe.
  Map<String, Object?> mergedMessage({
    required String characterId,
    required String chatId,
    required String messageId,
    required int swipeId,
  }) => VariableValues({
    ...values(VariableAddress.global()),
    ...values(VariableAddress.character(characterId)),
    ...values(VariableAddress.chat(chatId)),
    ...values(VariableAddress.message(
      chatId: chatId,
      messageId: messageId,
      swipeId: swipeId,
    )),
  }).entries;

  /// False while a failed flush requires reset. Invalid/oversized inputs throw
  /// invalidRecord/tooLarge through the existing storage failure classes.
  bool set(VariableAddress address, String key, Object? value) {
    VariableValues.checkKey(key);
    return replace(address, {...values(address), key: value});
  }

  /// Replaces a whole table, removing absent keys. Reads change immediately;
  /// revision advances only after the writer acknowledges durability.
  bool replace(VariableAddress address, Map<String, Object?> values) {
    if (_needsReset) {
      return false;
    }
    final frozen = VariableValues(values);
    if (_pending.length >= maxPendingOperations ||
        _pendingBytes + frozen.byteLength > maxPendingBytes ||
        revision + _pending.length >= VariableSnapshot.maxRevision) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    final next = VariableSnapshot.fromValues(
      revision: revision,
      values: {..._snapshot.values, address: frozen},
    );
    final operation = VariableWriteOperation.issue(
      expectedRevision: revision + _pending.length,
      address: address,
      values: frozen,
    );
    _snapshot = next;
    _pending.add(operation);
    _pendingBytes += frozen.byteLength;
    return true;
  }

  /// False for a missing key, or when reset is required. JSON null counts as
  /// present. Deleting the last key writes an empty table to the same owner.
  bool delete(VariableAddress address, String key) {
    VariableValues.checkKey(key);
    if (!values(address).containsKey(key)) {
      return false;
    }
    return replace(address, {...values(address)}..remove(key));
  }

  /// Missing/null starts at zero. Finite numeric strings are accepted;
  /// booleans, blank/non-numeric strings and non-finite results return false
  /// without mutation. Arithmetic uses IEEE-754 doubles, matching JS numbers;
  /// safe integral results are stored as ints. False also means reset is required.
  bool adjust(VariableAddress address, String key, num delta) {
    final old = get(address, key);
    final number = old == null ? 0 : _finiteNumber(old);
    if (number == null || !delta.isFinite) {
      return false;
    }
    final result = number.toDouble() + delta.toDouble();
    if (!result.isFinite) {
      return false;
    }
    final Object next = result.abs() <= VariableSnapshot.maxRevision &&
            result == result.truncateToDouble()
        ? result.toInt()
        : result;
    return set(address, key, next);
  }

  /// Concurrent callers share one future. False freezes writes and retains
  /// pending opIds until reset. Ambiguous persistence failures are not retried.
  Future<bool> flush() {
    final running = _flushing;
    if (running != null) {
      return running;
    }
    final completion = Completer<bool>();
    // Install the gate before invoking the host, which can call back
    // synchronously even though its acknowledgement is asynchronous.
    _flushing = completion.future;
    unawaited(_finishFlush(completion));
    return completion.future;
  }

  Future<void> _finishFlush(Completer<bool> completion) async {
    var succeeded = false;
    try {
      succeeded = await _flush();
    } on Object {
      _needsReset = true;
    }
    _flushing = null;
    completion.complete(succeeded);
  }

  Future<bool> _flush() async {
    if (_needsReset) {
      return false;
    }
    while (_pending.isNotEmpty) {
      final operation = _pending.first;
      try {
        final nextRevision = await _writer.write(
          expectedRevision: revision,
          operation: operation,
        );
        if (nextRevision == null || nextRevision != revision + 1) {
          _needsReset = true;
          return false;
        }
        _snapshot = VariableSnapshot.fromValues(
          revision: nextRevision,
          values: _snapshot.values,
        );
        _pendingBytes -= operation.values.byteLength;
        _pending.removeAt(0);
      } on Object {
        _needsReset = true;
        return false;
      }
    }
    return true;
  }

  /// Replaces the optimistic mirror and discards its queue. False while a
  /// flush is running: its late acknowledgement must never affect a new chat.
  bool reset(VariableSnapshot authoritative) {
    if (_flushing != null) {
      return false;
    }
    _snapshot = authoritative;
    _pending.clear();
    _pendingBytes = 0;
    _needsReset = false;
    return true;
  }

  static num? _finiteNumber(Object value) {
    final number = value is num
        ? value
        : value is String
        ? num.tryParse(value.trim())
        : null;
    return number != null && number.isFinite ? number : null;
  }

  @override
  String toString() => 'VariableStore(revision: $revision, <redacted>)';
}
