// 校验宿主审核的离线脚本清单、固定摘要和精确地址，不读取卡片、文件或网络。
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'compatibility_failure.dart';

const compatibilityScriptAssetOrigin = 'https://nyx-compat-scripts.invalid';
const compatibilityScriptAssetMime = 'text/javascript';
const compatibilityMaxScriptAssetBytes = 512 * 1024;
const compatibilityMaxScriptAssets = 16;
const compatibilityMaxScriptAliases = 32;
const compatibilityMaxTotalScriptAssetBytes = 2 * 1024 * 1024;
const _mediaHost = 'nyx-compat-assets.invalid';
const _scriptHost = 'nyx-compat-scripts.invalid';
const _urlPrefix = '$compatibilityScriptAssetOrigin/assets/';

final _name = RegExp(
  r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*(/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*$',
);
final _id = RegExp(r'^[A-Za-z0-9][A-Za-z0-9.+_-]{0,127}$');
final _digest = RegExp(r'^[0-9a-f]{64}$');
final _alias = RegExp(
  r'^https://([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
  r'(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*'
  r'\.[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?)'
  r'/([A-Za-z0-9_@+.-]+(?:/[A-Za-z0-9_@+.-]+)*)$',
);

bool _matches(RegExp pattern, String text) =>
    pattern.matchAsPrefix(text)?.end == text.length;

bool _validAlias(String url) {
  if (url.length > 512) return false;
  if (url.startsWith('/') && !url.startsWith('//')) {
    final local = url.substring(1);
    return _matches(_name, local) &&
        !local.split('/').any((segment) => segment == '.' || segment == '..');
  }
  final match = _alias.matchAsPrefix(url);
  if (match == null || match.end != url.length) return false;
  final host = match[1]!;
  return host.length <= 253 &&
      host != _mediaHost &&
      host != _scriptHost &&
      !match[2]!.split('/').any((segment) => segment == '.' || segment == '..');
}

/// 只能由审核过来源和许可证的宿主构造；摘要必须来自预先固定的清单。
/// 摘要用来绑定字节，不替代审核，也不授予卡片脚本执行权限。
final class CompatibilityScriptAsset {
  factory CompatibilityScriptAsset.reviewed({
    required String name,
    required String mime,
    required String version,
    required String licenseId,
    required String sha256Hex,
    required Uint8List bytes,
    List<String> aliases = const [],
  }) {
    if (bytes.length > compatibilityMaxScriptAssetBytes ||
        aliases.length > compatibilityMaxScriptAliases) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    if (bytes.isEmpty ||
        name.length > 240 ||
        !_matches(_name, name) ||
        !name.endsWith('.js') ||
        mime != compatibilityScriptAssetMime ||
        version.length > 128 ||
        !_matches(_id, version) ||
        licenseId.length > 128 ||
        !_matches(_id, licenseId) ||
        sha256Hex.length != 64 ||
        !_matches(_digest, sha256Hex) ||
        aliases.any((url) => !_validAlias(url)) ||
        aliases.toSet().length != aliases.length) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    final snapshot = Uint8List.fromList(bytes).asUnmodifiableView();
    if (sha256.convert(snapshot).toString() != sha256Hex) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return CompatibilityScriptAsset._(
      name,
      mime,
      version,
      licenseId,
      sha256Hex,
      snapshot,
      List.unmodifiable(aliases),
    );
  }

  const CompatibilityScriptAsset._(
    this.name,
    this.mime,
    this.version,
    this.licenseId,
    this.sha256Hex,
    this.bytes,
    this.aliases,
  );

  final String name;
  final String mime;
  final String version;
  final String licenseId;
  final String sha256Hex;
  final Uint8List bytes;
  final List<String> aliases;

  String get url => '$_urlPrefix$name';

  Map<String, Object> _toPlatform() => {
    'name': name,
    'mime': mime,
    'version': version,
    'licenseId': licenseId,
    'sha256': sha256Hex,
    'bytes': bytes,
    'aliases': aliases,
  };

  @override
  String toString() => 'CompatibilityScriptAsset(<redacted>)';
}

final class CompatibilityScriptManifest {
  const CompatibilityScriptManifest.empty()
    : entries = const [],
      byteLength = 0,
      aliases = const {},
      _urls = const {};

  factory CompatibilityScriptManifest.reviewed(
    List<CompatibilityScriptAsset> entries,
  ) {
    if (entries.length > compatibilityMaxScriptAssets) {
      throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
    }
    var byteLength = 0;
    final registeredAliases = <String>{};
    final urls = <String, CompatibilityScriptAsset>{};
    for (final entry in entries) {
      byteLength += entry.bytes.length;
      if (byteLength > compatibilityMaxTotalScriptAssetBytes) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
      for (final url in [entry.url, ...entry.aliases]) {
        if (urls.containsKey(url)) {
          throw const CompatibilityException(CompatibilityIssue.invalidInput);
        }
        urls[url] = entry;
      }
      registeredAliases.addAll(entry.aliases);
      if (registeredAliases.length > compatibilityMaxScriptAliases) {
        throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
      }
    }
    return CompatibilityScriptManifest._(
      List.unmodifiable(entries),
      byteLength,
      Set.unmodifiable(registeredAliases),
      Map.unmodifiable(urls),
    );
  }

  const CompatibilityScriptManifest._(
    this.entries,
    this.byteLength,
    this.aliases,
    this._urls,
  );

  final List<CompatibilityScriptAsset> entries;
  final int byteLength;
  final Set<String> aliases;
  final Map<String, CompatibilityScriptAsset> _urls;

  /// 只按原始地址查找；此方法不代表当前脚本权限已开启。
  CompatibilityScriptAsset? find(String url) =>
      url.length <= 512 ? _urls[url] : null;

  List<Map<String, Object>> toPlatform() => [
    for (final entry in entries) entry._toPlatform(),
  ];

  @override
  String toString() => 'CompatibilityScriptManifest(<redacted>)';
}
