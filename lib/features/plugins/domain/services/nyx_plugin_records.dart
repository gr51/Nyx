// 在既有插件私有存储中提供有界 JSON 集合，以仓库 CAS 和显式修订防止丢失更新。
part of 'nyx_plugin_sdk.dart';

/// 集合修订覆盖整个集合；删除保留修订，旧写入不能让已删除记录复活。
final class NyxPluginRecordCollection {
  NyxPluginRecordCollection._(this.revision, Map<String, Object?> values)
    : values = Map.unmodifiable(values);

  final int revision;
  final Map<String, Object?> values;

  Map<String, Object?> toJson() => {
    'revision': revision,
    'records': [
      for (final entry in values.entries)
        {'id': entry.key, 'value': entry.value},
    ],
  };
}

/// 与 storage/settings 共用 (sessionId, pluginId, digest) 文件和备份链路。
/// 不接受外报 owner，不枚举其他插件；写入只在当前激活租约下执行。
final class NyxPluginRecords {
  NyxPluginRecords._(this._host, this._repository);

  final NyxPluginHostContext _host;
  final PluginSessionStateRepository _repository;
  static const _prefix = 'nyx.records.';
  static const _maxRevision = 9007199254740991;

  Future<NyxPluginRecordCollection> read(String collection) => _host._call(
    'storage.local',
    () async =>
        _decode(await _repository.get(_host._access.scope, _key(collection))),
  );

  Future<Map<String, Object?>?> get(String collection, String id) async {
    _id(id);
    final snapshot = await read(collection);
    if (!snapshot.values.containsKey(id)) return null;
    return Map.unmodifiable({
      'id': id,
      'value': snapshot.values[id],
      'revision': snapshot.revision,
    });
  }

  Future<NyxPluginRecordCollection> put(
    String collection,
    String id,
    Object? value, {
    required int expectedRevision,
  }) {
    _id(id);
    // 有界深拷贝在进入异步队列前完成；不保存调用者仍可变的对象。
    final copy = _peerJson(value);
    return _change(collection, expectedRevision, (values) => values[id] = copy);
  }

  Future<NyxPluginRecordCollection> remove(
    String collection,
    String id, {
    required int expectedRevision,
  }) {
    _id(id);
    return _change(collection, expectedRevision, (values) => values.remove(id));
  }

  Future<NyxPluginRecordCollection> _change(
    String collection,
    int expectedRevision,
    void Function(Map<String, Object?> values) change,
  ) {
    final key = _key(collection);
    if (expectedRevision < 0 || expectedRevision >= _maxRevision) {
      throw ArgumentError.value(expectedRevision, 'expectedRevision');
    }
    return _host._write('storage.local', () async {
      final repository = _repository;
      if (repository is! PluginSessionStateCompareAndSet) {
        throw UnsupportedError('宿主存储未提供原子集合写入');
      }
      final atomic = repository as PluginSessionStateCompareAndSet;
      final before = await atomic.readSnapshot(_host._access.scope);
      _host._access._check();
      final current = _decode(before.values[key]);
      if (current.revision != expectedRevision) {
        throw const NyxPluginRpcException('revision_conflict');
      }
      final values = Map<String, Object?>.of(current.values);
      change(values);
      if (values.length > 64) throw ArgumentError('集合最多包含 64 条记录');
      final revision = current.revision + 1;
      final encoded = jsonEncode({'revision': revision, 'values': values});
      // 复用仓库单值上限；不在 SDK 内提高整个私有存储的配额。
      if (encoded.length > 8192) throw ArgumentError('集合内容超过 8192 字符');
      try {
        await atomic.compareAndSet(
          _host._access.scope,
          key,
          encoded,
          expectedGeneration: before.generation,
          isCurrent: () => _host._access.isCurrent,
        );
      } on PluginStateException catch (error) {
        if (error.issue == PluginStateIssue.stale && _host.isCurrent) {
          throw const NyxPluginRpcException('revision_conflict');
        }
        rethrow;
      }
      _host._access._check();
      return NyxPluginRecordCollection._(revision, values);
    });
  }

  static NyxPluginRecordCollection _decode(String? raw) {
    if (raw == null) return NyxPluginRecordCollection._(0, const {});
    try {
      if (raw.length > 8192) throw const FormatException();
      final data = jsonDecode(raw);
      if (data is! Map<String, Object?> ||
          data.length != 2 ||
          data['revision'] is! int ||
          (data['revision']! as int) < 1 ||
          (data['revision']! as int) > _maxRevision ||
          data['values'] is! Map<String, Object?>) {
        throw const FormatException();
      }
      final values = data['values']! as Map<String, Object?>;
      if (values.length > 64) throw const FormatException();
      for (final id in values.keys) {
        _id(id);
      }
      final copy = _peerJson(values) as Map<String, Object?>;
      return NyxPluginRecordCollection._(data['revision']! as int, copy);
    } on Object {
      throw const PluginStateException(PluginStateIssue.corrupt);
    }
  }

  static String _key(String name) {
    if (RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$').stringMatch(name) !=
        name) {
      throw ArgumentError.value(name, 'collection');
    }
    return '$_prefix$name';
  }

  static void _id(String id) {
    if (RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$').stringMatch(id) != id) {
      throw ArgumentError.value(id, 'id');
    }
  }
}
