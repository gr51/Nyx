// 冻结已授权角色后台脚本的通道数据，限制源码和初始变量预算。
import 'dart:convert';

import 'compatibility_failure.dart';

const _maxScripts = 32;
const _maxScriptBytes = 16 * 1024 * 1024;
const _maxBatchScriptBytes = 32 * 1024 * 1024;
const _maxInitialDataBytes = 1024 * 1024;
const _maxInitialDataNodes = 65536;
const _maxInitialDataDepth = 24;
const _maxInitialDataKeyLength = 4096;
const _blockedKeys = {'__proto__', 'prototype', 'constructor'};
final _scriptId = RegExp(r'[A-Za-z0-9_-]{1,128}');

/// 只携带脚本身份、原始源码与惰性初值；不授予运行或业务权限。
final class CompatibilityBackgroundScript {
  factory CompatibilityBackgroundScript({
    required String id,
    required String content,
    Map<String, Object?> initialData = const {},
  }) {
    if (id.isEmpty || _scriptId.matchAsPrefix(id)?.end != id.length) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    if (content.length > _maxScriptBytes) _tooLarge();
    final contentBytes = utf8.encode(content).length;
    if (contentBytes > _maxScriptBytes) _tooLarge();

    final data =
        _InitialDataSnapshot().copy(initialData, 0) as Map<String, Object?>;
    final dataBytes = utf8.encode(jsonEncode(data)).length;
    if (dataBytes > _maxInitialDataBytes) _tooLarge();
    return CompatibilityBackgroundScript._(
      id,
      content,
      data,
      contentBytes,
      dataBytes,
    );
  }

  const CompatibilityBackgroundScript._(
    this.id,
    this.content,
    this.initialData,
    this._contentBytes,
    this._dataBytes,
  );

  final String id;
  final String content;
  final Map<String, Object?> initialData;
  final int _contentBytes;
  final int _dataBytes;

  Map<String, Object?> _toPlatform() => {
    'id': id,
    'content': content,
    'initialData': initialData,
  };
}

/// 一次启动提交的完整有序清单；空清单与未请求新版协议不同。
final class CompatibilityBackgroundScriptSet {
  factory CompatibilityBackgroundScriptSet(
    List<CompatibilityBackgroundScript> scripts,
  ) {
    if (scripts.length > _maxScripts) _tooLarge();
    final ids = <String>{};
    var sourceBytes = 0;
    var dataBytes = 0;
    for (final script in scripts) {
      if (!ids.add(script.id)) {
        throw const CompatibilityException(CompatibilityIssue.invalidInput);
      }
      sourceBytes += script._contentBytes;
      dataBytes += script._dataBytes;
      if (sourceBytes > _maxBatchScriptBytes ||
          dataBytes > _maxInitialDataBytes) {
        _tooLarge();
      }
    }
    return CompatibilityBackgroundScriptSet._(List.unmodifiable(scripts));
  }

  const CompatibilityBackgroundScriptSet._(this.scripts);

  final List<CompatibilityBackgroundScript> scripts;

  static const _protocol = 'backgroundScriptProtocol';
  static const _version = 1;

  static bool supports(Object? response) =>
      response is Map<Object?, Object?> &&
      response.length == 1 &&
      response[_protocol] is int &&
      response[_protocol] == _version;

  Map<String, Object> toStartArguments() => {
    _protocol: _version,
    'backgroundScriptsRevision': 1,
    'backgroundScripts': [for (final script in scripts) script._toPlatform()],
  };
}

final class _InitialDataSnapshot {
  var _nodes = 0;
  var _textBytes = 0;

  Object? copy(Object? value, int depth) {
    if (depth > _maxInitialDataDepth || ++_nodes > _maxInitialDataNodes) {
      _tooLarge();
    }
    return switch (value) {
      null || bool() => value,
      num() when value.isFinite => value,
      String() => _text(value),
      List<Object?>() => List<Object?>.unmodifiable([
        for (final child in value) copy(child, depth + 1),
      ]),
      Map<Object?, Object?>() => Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          _key(entry.key): copy(entry.value, depth + 1),
      }),
      _ => throw const CompatibilityException(CompatibilityIssue.invalidInput),
    };
  }

  String _key(Object? value) {
    if (value is! String ||
        value.length > _maxInitialDataKeyLength ||
        _blockedKeys.contains(value)) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return _text(value);
  }

  String _text(String value) {
    if (value.length > _maxInitialDataBytes - _textBytes) _tooLarge();
    _textBytes += utf8.encode(value).length;
    if (_textBytes > _maxInitialDataBytes) _tooLarge();
    return value;
  }
}

Never _tooLarge() =>
    throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
