// 冻结已授权角色后台脚本的通道数据。
import 'sandbox_failure.dart';

const _maxInitialDataDepth = 256;
const _blockedKeys = {'__proto__', 'prototype', 'constructor'};
final _scriptId = RegExp(r'[A-Za-z0-9_-]{1,128}');

/// 只携带脚本身份、原始源码与惰性初值；不授予运行或业务权限。
final class SandboxBackgroundScript {
  factory SandboxBackgroundScript({
    required String id,
    required String content,
    Map<String, Object?> initialData = const {},
    bool module = false,
  }) {
    if (id.isEmpty || _scriptId.matchAsPrefix(id)?.end != id.length) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
    final data =
        _InitialDataSnapshot().copy(initialData, 0) as Map<String, Object?>;
    return SandboxBackgroundScript._(
      id,
      content,
      data,
      module,
    );
  }

  const SandboxBackgroundScript._(
    this.id,
    this.content,
    this.initialData,
    this.module,
  );

  final String id;
  final String content;
  final Map<String, Object?> initialData;
  final bool module;

  Map<String, Object?> _toPlatform() => {
    'id': id,
    'content': content,
    'initialData': initialData,
    if (module) 'module': true,
  };
}

/// 一次启动提交的完整有序清单；空清单与未请求新版协议不同。
final class SandboxBackgroundScriptSet {
  factory SandboxBackgroundScriptSet(
    List<SandboxBackgroundScript> scripts,
  ) {
    final ids = <String>{};
    for (final script in scripts) {
      if (!ids.add(script.id)) {
        throw const SandboxException(SandboxIssue.invalidInput);
      }
    }
    return SandboxBackgroundScriptSet._(List.unmodifiable(scripts));
  }

  const SandboxBackgroundScriptSet._(this.scripts);

  final List<SandboxBackgroundScript> scripts;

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
  Object? copy(Object? value, int depth) {
    if (depth > _maxInitialDataDepth) {
      _tooLarge();
    }
    return switch (value) {
      null || bool() => value,
      num() when value.isFinite => value,
      String() => value,
      List<Object?>() => List<Object?>.unmodifiable([
        for (final child in value) copy(child, depth + 1),
      ]),
      Map<Object?, Object?>() => Map<String, Object?>.unmodifiable({
        for (final entry in value.entries)
          _key(entry.key): copy(entry.value, depth + 1),
      }),
      _ => throw const SandboxException(SandboxIssue.invalidInput),
    };
  }

  String _key(Object? value) {
    if (value is! String || _blockedKeys.contains(value)) {
      throw const SandboxException(SandboxIssue.invalidInput);
    }
    return value;
  }
}

Never _tooLarge() =>
    throw const SandboxException(SandboxIssue.inputTooLarge);
