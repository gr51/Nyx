// 解析插件语义版本，并统一安装与运行准入使用的依赖版本范围。
import 'plugin_abi_v2.dart';
import 'plugin_package.dart';

final class PluginVersion implements Comparable<PluginVersion> {
  const PluginVersion(
    this.major,
    this.minor,
    this.patch, [
    this.pre = const [],
  ]);

  final int major;
  final int minor;
  final int patch;
  final List<String> pre;
  static final _numeric = RegExp(r'^[0-9]+$');

  static PluginVersion parseApp(String raw) {
    final parts = raw.split('+');
    if (parts.length > 2 ||
        (parts.length == 2 &&
            !RegExp(r'^[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*$')
                .hasMatch(parts[1]))) {
      throw PluginPackageException('app_version', 'Nyx 版本号无效：$raw');
    }
    return PluginVersion.parse(parts.first);
  }

  factory PluginVersion.parse(String raw) {
    if (!PluginManifestV2.isValidVersion(raw)) {
      throw PluginPackageException('version', '插件版本号无效：$raw');
    }
    final hyphen = raw.indexOf('-');
    final core = (hyphen == -1 ? raw : raw.substring(0, hyphen))
        .split('.')
        .map(int.parse)
        .toList();
    final pre = hyphen == -1
        ? const <String>[]
        : raw.substring(hyphen + 1).split('.');
    if (pre.contains('')) {
      throw PluginPackageException('version', '插件预发布版本号无效：$raw');
    }
    return PluginVersion(core[0], core[1], core[2], pre);
  }

  @override
  int compareTo(PluginVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (pre.isEmpty || other.pre.isEmpty) {
      return (other.pre.isEmpty ? 0 : 1) - (pre.isEmpty ? 0 : 1);
    }
    for (var i = 0; i < pre.length && i < other.pre.length; i++) {
      final a = pre[i];
      final b = other.pre[i];
      final aNumeric = _numeric.hasMatch(a);
      final bNumeric = _numeric.hasMatch(b);
      final comparison = aNumeric && bNumeric
          ? BigInt.parse(a).compareTo(BigInt.parse(b))
          : aNumeric != bNumeric
          ? (aNumeric ? -1 : 1)
          : a.compareTo(b);
      if (comparison != 0) return comparison;
    }
    return pre.length.compareTo(other.pre.length);
  }

  static final _versionTerm = RegExp(
    r'^(>=|<=|>|<|=|\^|~)?\s*(\d+\.\d+\.\d+\S*)',
  );

  /// 支持精确版本、空格分隔的比较项、^、~、any/* 和 ||。
  bool matches(String raw) {
    final malformed = PluginPackageException(
      'dependency_version',
      '无效的依赖版本范围：$raw',
    );
    var matches = false;
    for (final group in raw.split('||')) {
      var remaining = group.trim();
      if (remaining.isEmpty) throw malformed;
      if (remaining == '*' || remaining == 'any') {
        matches = true;
        continue;
      }
      var groupMatches = true;
      while (remaining.isNotEmpty) {
        final match = _versionTerm.firstMatch(remaining);
        if (match == null) throw malformed;
        final minimum = PluginVersion.parse(match[2]!);
        final order = compareTo(minimum);
        final termMatches = switch (match[1]) {
          '>=' => order >= 0,
          '<=' => order <= 0,
          '>' => order > 0,
          '<' => order < 0,
          '^' => order >= 0 && compareTo(_caretUpperBound(minimum)) < 0,
          '~' =>
            order >= 0 &&
                compareTo(PluginVersion(minimum.major, minimum.minor + 1, 0)) <
                    0,
          _ => order == 0,
        };
        groupMatches = groupMatches && termMatches;
        remaining = remaining.substring(match.end).trimLeft();
      }
      matches = matches || groupMatches;
    }
    return matches;
  }

  static PluginVersion _caretUpperBound(PluginVersion version) {
    if (version.major > 0) return PluginVersion(version.major + 1, 0, 0);
    if (version.minor > 0) return PluginVersion(0, version.minor + 1, 0);
    return PluginVersion(0, 0, version.patch + 1);
  }
}

/// 无效声明只阻止对应依赖链，不中断其他插件的运行协调。
bool acceptsPluginDependencyVersion(String actual, String constraint) {
  try {
    return PluginVersion.parse(actual).matches(constraint);
  } on PluginPackageException {
    return false;
  }
}
