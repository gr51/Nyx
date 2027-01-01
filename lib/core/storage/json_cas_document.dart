// 为同文档 CAS 提供有界 JSON 值快照、单调修订与幂等回执，不解释业务身份。
import 'dart:convert';

import 'package:crypto/crypto.dart';

final class JsonCasDocument {
  JsonCasDocument._(
    this.ownerId,
    this.values,
    this.revision,
    this.metadata,
    this._receipts,
  );

  static const maxRevision = 9007199254740991;
  static const maxReceipts = 256;
  static final _digest = RegExp(r'^[a-f0-9]{64}$');

  final String ownerId;
  final Map<String, Object?> values;
  final int revision;
  final Map<String, Object?> metadata;
  final List<Map<String, Object?>> _receipts;

  /// Supply [revision] only when the owning document already has a monotonic
  /// revision. Without it, unmatched out-of-band values are a conflict; a hash
  /// is an integrity check and never substitutes for the revision authority.
  factory JsonCasDocument.read({
    required String ownerId,
    required Map<String, Object?> values,
    Object? metadata,
    int? revision,
  }) {
    if (ownerId.isEmpty || ownerId.length > 512) throw StateError('invalid');
    final frozen = _freezeValues(values);
    final raw = metadata == null ? <String, Object?>{} : _map(metadata);
    if (revision != null) _revision(revision);
    if (raw.isEmpty) {
      return JsonCasDocument._(
        ownerId, frozen, revision ?? 0, const {}, const [],
      );
    }
    final storedRevision = _revision(raw['revision']);
    final effectiveRevision = revision ?? storedRevision;
    if (raw['version'] != 1 || raw['ownerId'] != ownerId ||
        storedRevision > effectiveRevision || !_validDigest(raw['valuesDigest'])) {
      throw StateError('invalid');
    }
    if ((revision == null || storedRevision == revision) &&
        raw['valuesDigest'] != _valueDigest(frozen)) {
      throw StateError('conflict');
    }
    final rows = raw['receipts'];
    if (rows is! List || rows.length > maxReceipts) throw StateError('invalid');
    final receipts = <Map<String, Object?>>[];
    final identities = <String>{};
    var lastRevision = -1;
    for (final item in rows) {
      final row = _map(item);
      final expected = _revision(row['expectedRevision']);
      if (!_validDigest(row['key']) || !_validDigest(row['requestDigest']) ||
          !_validDigest(row['valuesDigest']) ||
          !identities.add(row['key']! as String) ||
          expected <= lastRevision || expected >= storedRevision) {
        throw StateError('invalid');
      }
      lastRevision = expected;
      receipts.add(Map.unmodifiable(row));
    }
    if (receipts.isNotEmpty &&
        (receipts.last['expectedRevision'] != storedRevision - 1 ||
         receipts.last['valuesDigest'] != raw['valuesDigest'])) {
      throw StateError('invalid');
    }
    return JsonCasDocument._(
      ownerId, frozen, effectiveRevision, Map.unmodifiable(raw),
      List.unmodifiable(receipts),
    );
  }

  ({bool replay, Map<String, Object?> metadata}) commit({
    required String pluginId,
    required String pluginDigest,
    required String operationId,
    required String requestDigest,
    required int expectedRevision,
    required Map<String, Object?> values,
  }) {
    if (pluginId.isEmpty || !_validDigest(pluginDigest) ||
        operationId.isEmpty || operationId.length > 128 ||
        operationId.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        !_validDigest(requestDigest)) {
      throw StateError('invalid');
    }
    _revision(expectedRevision);
    final nextValues = _freezeValues(values);
    final valuesDigest = _valueDigest(nextValues);
    final key = sha256.convert(utf8.encode(jsonEncode([
      pluginId, pluginDigest, operationId,
    ]))).toString();
    for (final receipt in _receipts) {
      if (receipt['key'] != key) continue;
      if (receipt['requestDigest'] != requestDigest ||
          receipt['expectedRevision'] != expectedRevision ||
          receipt['valuesDigest'] != valuesDigest) {
        throw StateError('invalid');
      }
      return (replay: true, metadata: metadata);
    }
    if (expectedRevision != revision) throw StateError('conflict');
    if (revision == maxRevision) throw StateError('limit');
    return (replay: false, metadata: Map<String, Object?>.unmodifiable({
      ...metadata,
      'version': 1,
      'ownerId': ownerId,
      'revision': revision + 1,
      'valuesDigest': valuesDigest,
      'receipts': List<Map<String, Object?>>.unmodifiable([
        ..._receipts.skip(_receipts.length == maxReceipts ? 1 : 0),
        Map<String, Object?>.unmodifiable({
          'key': key,
          'requestDigest': requestDigest,
          'expectedRevision': expectedRevision,
          'valuesDigest': valuesDigest,
        }),
      ]),
    }));
  }

  static Map<String, Object?> _freezeValues(Map<String, Object?> values) {
    var nodes = 0;
    final active = Set<Object>.identity();
    Object? freeze(Object? value, int depth) {
      if (depth > 16 || ++nodes > 8192) throw StateError('limit');
      if (value == null || value is bool || value is int) return value;
      if (value is double) {
        if (!value.isFinite) throw StateError('invalid');
        return value;
      }
      if (value is String) {
        if (value.length > 65536) throw StateError('limit');
        return value;
      }
      if (value is Map) {
        if (value.length > 1024) throw StateError('limit');
        if (!active.add(value)) throw StateError('invalid');
        try {
          final keys = <String>[];
          for (final key in value.keys) {
            if (key is! String) throw StateError('invalid');
            keys.add(key);
          }
          keys.sort();
          return Map<String, Object?>.unmodifiable({
            for (final key in keys) key: freeze(value[key], depth + 1),
          });
        } finally { active.remove(value); }
      }
      if (value is List) {
        if (value.length > 1024) throw StateError('limit');
        if (!active.add(value)) throw StateError('invalid');
        try {
          return List<Object?>.unmodifiable([
            for (final item in value) freeze(item, depth + 1),
          ]);
        } finally { active.remove(value); }
      }
      throw StateError('invalid');
    }
    final frozen = freeze(values, 0) as Map<String, Object?>;
    if (utf8.encode(jsonEncode(frozen)).length > 256 * 1024) {
      throw StateError('limit');
    }
    return frozen;
  }

  static Map<String, Object?> _map(Object? value) {
    if (value is! Map || value.keys.any((key) => key is! String)) {
      throw StateError('invalid');
    }
    return Map<String, Object?>.from(value);
  }

  static int _revision(Object? value) {
    if (value is! int || value < 0 || value > maxRevision) {
      throw StateError('invalid');
    }
    return value;
  }

  static bool _validDigest(Object? value) =>
      value is String && _digest.hasMatch(value);

  static String _valueDigest(Map<String, Object?> value) =>
      sha256.convert(utf8.encode(jsonEncode(value))).toString();
}
