// 以有界纯文本扫描区分离线登记和联网依赖，不加载资源或执行脚本。
import 'dart:convert';

import 'compatibility_assets.dart';
import 'compatibility_offline_catalog.dart'
    show compatibilityBundledModuleUrl, isCompatibilityBundledModule;
import 'compatibility_script_assets.dart';

const compatibilityDependencyMaxSourceBytes = 256 * 1024;
const compatibilityDependencyMaxBatchBytes = 1024 * 1024;
const compatibilityDependencyMaxSources = 48;
const compatibilityDependencyMaxEntries = 128;
const compatibilityDependencyMaxDiagnostics = 32;
const compatibilityDependencyMaxTagLength = 4096;
const compatibilityDependencyMaxTokens = 32768;
const compatibilityDependencyMaxSpecifierLength = 512;

enum CompatibilityDependencyKind { scriptSource, stylesheet, moduleImport }

/// 状态描述离线登记；不探测连通性，也不读取当前会话的外链授权。
enum CompatibilityDependencyStatus {
  /// 声明的这一项具有对应类型的本地字节，不代表其传递依赖也离线。
  registeredOffline,
  missingOffline,

  /// 离线模式下被阻止的外部引用；联网模式是否能加载由运行面判定。
  blockedNetwork,
  rejectedReference,
}

enum CompatibilityDependencyReason {
  exactRegistration,
  unregisteredResource,
  networkNotAllowed,
  unsupportedNetworkHost,
  relativeBaseRequired,
  bareModuleSpecifier,
  nonCanonicalReference,
  unsupportedScheme,
  unsupportedResourceType,
}

enum CompatibilityDependencyDiagnosticCode {
  sourceLimit,
  entryLimit,
  diagnosticLimit,
  tokenLimit,
  tagLimit,
  malformedHtml,
  unsupportedHtmlContext,
  unsupportedBaseElement,
  unsupportedImportMap,
  unsupportedScriptType,
  unsupportedScriptSyntax,
  unsupportedImportSyntax,
  invalidDocumentUrl,
}

/// 不保留 URL、属性值、正文或文件名；位置是输入字符串的 UTF-16 偏移。
final class CompatibilityDependency {
  const CompatibilityDependency._(
    this.kind,
    this.offset,
    this.status,
    this.reason,
  );

  final CompatibilityDependencyKind kind;
  final int offset;
  final CompatibilityDependencyStatus status;
  final CompatibilityDependencyReason reason;

  Map<String, Object> toJson() => {
    'kind': kind.name,
    'offset': offset,
    'status': status.name,
    'reason': reason.name,
  };

  @override
  String toString() => 'CompatibilityDependency(${jsonEncode(toJson())})';
}

final class CompatibilityDependencyDiagnostic {
  const CompatibilityDependencyDiagnostic._(this.code, this.offset);

  final CompatibilityDependencyDiagnosticCode code;
  final int offset;

  Map<String, Object> toJson() => {'code': code.name, 'offset': offset};

  @override
  String toString() =>
      'CompatibilityDependencyDiagnostic(${code.name}, $offset)';
}

/// 惰性诊断快照，不能作为 CSP、租约、执行授权或库兼容性的判定依据。
///
/// HTML 支持普通开始/结束标签、注释、script src、link rel=stylesheet。
/// 不解码实体；重复属性、base、importmap、模板/外来命名空间等会令结果不完整。
/// importmap 页面不解析别名；模块引用必须匹配审核的完整 ESM 地址。
/// 内联 JS 只做词法扫描，支持无转义字符串的静态 import、export ... from、
/// 单字符串 import(...)；静态依赖声明必须以分号或输入结尾结束。
/// 跳过普通字符串及注释；模板、正则/除法、转义标识符、
/// import 属性和计算式 import 不受支持。
/// 没有 CSS @import、require、运行期 DOM、递归/传递依赖分析，
/// 也不会读取已登记资源的内容。
///
/// [isComplete] 仅说明上述窄语法扫描没有遇到限制，不代表整个程序的依赖已知。
/// 未提供实际 [documentUrl] 时，相对引用始终不能判为已登记；不会猜测资源目录。
/// 静态资源按 [CompatibilityAssets.resolve] 匹配，脚本按宿主审核清单匹配；
/// 仅精确地址和别名可命中，不按库名、文件名或 CDN 域名推断离线可用。
/// 脚本命中仅说明本地字节已登记，不代表执行已获授权。
/// 未登记的 HTTPS 引用按离线状态盘点；运行面按会话授权决定是否联网。
final class CompatibilityDependencyInventory {
  CompatibilityDependencyInventory._(_DependencyScan scan)
    : dependencies = List.unmodifiable(scan.dependencies),
      diagnostics = List.unmodifiable(scan.diagnostics);

  factory CompatibilityDependencyInventory.inspectHtml(
    String html, {
    CompatibilityAssets? assets,
    String? documentUrl,
  }) {
    final scan = _DependencyScan(assets ?? CompatibilityAssets(), documentUrl);
    if (scan.acceptSource(html)) scan.html(html);
    return CompatibilityDependencyInventory._(scan);
  }

  /// 用于宿主已持有的独立脚本文本；不从 script src 加载脚本。
  factory CompatibilityDependencyInventory.inspectScript(
    String script, {
    CompatibilityAssets? assets,
    String? documentUrl,
  }) {
    final scan = _DependencyScan(assets ?? CompatibilityAssets(), documentUrl);
    if (scan.acceptSource(script)) scan.script(script, 0);
    return CompatibilityDependencyInventory._(scan);
  }

  /// 盘点实际提交给运行面的文档和已启用脚本，共用扫描预算。
  /// 未取得原生文档地址时保留相对引用的不确定性，不推测资源基址。
  factory CompatibilityDependencyInventory.inspectSources({
    required Iterable<String> documents,
    Iterable<String> scripts = const [],
    required CompatibilityAssets assets,
  }) {
    final scan = _DependencyScan(assets, null);
    for (final document in documents) {
      if (!scan.acceptSource(document)) break;
      scan.html(document);
    }
    if (!scan.stopped) {
      for (final script in scripts) {
        if (!scan.acceptSource(script)) break;
        scan.script(script, 0);
      }
    }
    return CompatibilityDependencyInventory._(scan);
  }

  final List<CompatibilityDependency> dependencies;
  final List<CompatibilityDependencyDiagnostic> diagnostics;

  bool get isComplete => diagnostics.isEmpty;
  bool get hasUnavailableDependencies => dependencies.any(
    (entry) => entry.status != CompatibilityDependencyStatus.registeredOffline,
  );

  Map<String, Object> toJson() => {
    'isComplete': isComplete,
    'dependencies': dependencies.map((entry) => entry.toJson()).toList(),
    'diagnostics': diagnostics.map((entry) => entry.toJson()).toList(),
  };

  @override
  String toString() =>
      'CompatibilityDependencyInventory(${jsonEncode(toJson())})';
}

final _space = RegExp(r'[\x09\x0a\x0c\x0d\x20]');
final _name = RegExp(r'[A-Za-z0-9_:-]');
final _identifierStart = RegExp(r'[A-Za-z_$]');
final _identifierPart = RegExp(r'[A-Za-z0-9_$]');
final _absolute = RegExp(r'^https?://[A-Za-z0-9.-]+/[A-Za-z0-9_./@+-]*$');
final _relative = RegExp(r'^[A-Za-z0-9_./@+-]+$');
final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');

bool _canonicalUrl(String value) {
  if (value.length > compatibilityDependencyMaxSpecifierLength ||
      !_absolute.hasMatch(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.toString() != value) {
    return false;
  }
  // 在 Uri 归一化之前检查原文，避免点段被消除后误命中白名单。
  final path = value.substring(value.indexOf('/', value.indexOf('://') + 3));
  return !path.contains('//') &&
      !path.split('/').any((part) => part == '.' || part == '..');
}

final class _Attribute {
  const _Attribute(this.value, this.offset);
  final String value;
  final int offset;
}

final class _Tag {
  const _Tag(this.name, this.attributes, this.end, this.closing);
  final String name;
  final Map<String, _Attribute> attributes;
  final int end;
  final bool closing;
}

final class _Token {
  const _Token(
    this.text,
    this.offset, {
    this.string = false,
    this.escaped = false,
  });
  final String text;
  final int offset;
  final bool string;
  final bool escaped;
}

final class _DependencyScan {
  _DependencyScan(this.assets, String? documentUrl) {
    if (documentUrl != null) {
      if (_canonicalUrl(documentUrl)) {
        base = Uri.parse(documentUrl);
      } else {
        issue(CompatibilityDependencyDiagnosticCode.invalidDocumentUrl, 0);
      }
    }
  }

  final CompatibilityAssets assets;
  Uri? base;
  final dependencies = <CompatibilityDependency>[];
  final diagnostics = <CompatibilityDependencyDiagnostic>[];
  var stopped = false;
  var tokenCount = 0;
  var sourceCount = 0;
  var sourceBytes = 0;

  void issue(CompatibilityDependencyDiagnosticCode code, int offset) {
    if (diagnostics.length < compatibilityDependencyMaxDiagnostics) {
      diagnostics.add(CompatibilityDependencyDiagnostic._(code, offset));
    } else {
      diagnostics[diagnostics.length - 1] = CompatibilityDependencyDiagnostic._(
        CompatibilityDependencyDiagnosticCode.diagnosticLimit,
        offset,
      );
      stopped = true;
    }
  }

  bool acceptSource(String source) {
    if (stopped) return false;
    if (++sourceCount > compatibilityDependencyMaxSources ||
        source.length > compatibilityDependencyMaxSourceBytes ||
        source.length > compatibilityDependencyMaxBatchBytes - sourceBytes) {
      issue(CompatibilityDependencyDiagnosticCode.sourceLimit, 0);
      stopped = true;
      return false;
    }
    final bytes = utf8.encode(source).length;
    if (bytes > compatibilityDependencyMaxSourceBytes ||
        bytes > compatibilityDependencyMaxBatchBytes - sourceBytes) {
      issue(CompatibilityDependencyDiagnosticCode.sourceLimit, 0);
      stopped = true;
      return false;
    }
    sourceBytes += bytes;
    return true;
  }

  void dependency(
    CompatibilityDependencyKind kind,
    String reference,
    int offset, {
    bool escaped = false,
  }) {
    if (stopped) return;
    if (dependencies.length >= compatibilityDependencyMaxEntries) {
      issue(CompatibilityDependencyDiagnosticCode.entryLimit, offset);
      stopped = true;
      return;
    }
    var status = CompatibilityDependencyStatus.rejectedReference;
    var reason = CompatibilityDependencyReason.nonCanonicalReference;
    String? url;
    final absolute = _scheme.hasMatch(reference);
    if (escaped ||
        reference.isEmpty ||
        reference.length > compatibilityDependencyMaxSpecifierLength) {
      // 保持拒绝；绝不把转义、超长字符串或空值修复为可用资源。
    } else if (absolute) {
      if (!reference.startsWith('https:') && !reference.startsWith('http:')) {
        reason = CompatibilityDependencyReason.unsupportedScheme;
      } else if (_canonicalUrl(reference)) {
        url = reference;
      }
    } else {
      final path = reference.startsWith('./')
          ? reference.substring(2)
          : reference;
      if (_relative.hasMatch(path) &&
          !(reference.startsWith('./') && path.startsWith('/')) &&
          !path.contains('//') &&
          !path.split('/').any((part) => part == '.' || part == '..')) {
        if (kind == CompatibilityDependencyKind.moduleImport &&
            !reference.startsWith('./') &&
            !reference.startsWith('/')) {
          status = CompatibilityDependencyStatus.missingOffline;
          reason = CompatibilityDependencyReason.bareModuleSpecifier;
        } else if (base == null) {
          status = CompatibilityDependencyStatus.missingOffline;
          reason = CompatibilityDependencyReason.relativeBaseRequired;
        } else {
          url = base!.resolve(path).toString();
        }
      }
    }
    if (url != null) {
      var uri = Uri.parse(url);
      if (kind == CompatibilityDependencyKind.moduleImport) {
        final bundledUrl = compatibilityBundledModuleUrl(assets, url);
        if (bundledUrl != null) {
          url = bundledUrl;
          uri = Uri.parse(url);
        }
      }
      final registered = assets.resolve(url);
      // 只查询来源和摘要已审核的清单；不借用运行期开关授予脚本执行权限。
      final registeredScript = assets.scriptManifest.find(url);
      if (registered != null || registeredScript != null) {
        final matchesKind = switch (kind) {
          CompatibilityDependencyKind.stylesheet =>
            registered?.endsWith('.css') ?? false,
          CompatibilityDependencyKind.scriptSource => registeredScript != null,
          CompatibilityDependencyKind.moduleImport =>
            registeredScript != null &&
                isCompatibilityBundledModule(registeredScript),
        };
        if (matchesKind) {
          status = CompatibilityDependencyStatus.registeredOffline;
          reason = CompatibilityDependencyReason.exactRegistration;
        } else {
          reason = CompatibilityDependencyReason.unsupportedResourceType;
        }
      } else if (uri.scheme != 'https') {
        reason = CompatibilityDependencyReason.unsupportedScheme;
      } else if (url.startsWith('$compatibilityAssetOrigin/') ||
          url.startsWith('$compatibilityScriptAssetOrigin/') ||
          (uri.host.endsWith('.invalid') && uri.host == base?.host)) {
        status = CompatibilityDependencyStatus.missingOffline;
        reason = CompatibilityDependencyReason.unregisteredResource;
      } else if (uri.host == 'localhost' || uri.host.endsWith('.invalid')) {
        reason = CompatibilityDependencyReason.unsupportedNetworkHost;
      } else {
        status = CompatibilityDependencyStatus.blockedNetwork;
        reason = CompatibilityDependencyReason.networkNotAllowed;
      }
    }
    dependencies.add(CompatibilityDependency._(kind, offset, status, reason));
  }

  void html(String source) {
    var cursor = 0;
    while (cursor < source.length && !stopped) {
      final start = source.indexOf('<', cursor);
      if (start < 0) break;
      if (source.startsWith('<!--', start)) {
        final end = source.indexOf('-->', start + 4);
        if (end < 0) {
          issue(CompatibilityDependencyDiagnosticCode.malformedHtml, start);
          break;
        }
        final content = source.substring(start + 4, end);
        if (content.contains('--') || content.startsWith('>')) {
          issue(CompatibilityDependencyDiagnosticCode.malformedHtml, start);
          break;
        }
        cursor = end + 3;
        continue;
      }
      if (RegExp(
            r'<!doctype\s+html\s*>',
            caseSensitive: false,
          ).matchAsPrefix(source, start)
          case final match?) {
        cursor = match.end;
        continue;
      }
      // 普通文本中的小于号不是标签；其他声明采用显式不支持策略。
      if (start + 1 >= source.length ||
          !RegExp(r'[A-Za-z/!?]').hasMatch(source[start + 1])) {
        cursor = start + 1;
        continue;
      }
      final tag = readTag(source, start);
      if (tag == null) break;
      cursor = tag.end;
      if (tag.closing) continue;
      if (tag.name == 'base') {
        issue(
          CompatibilityDependencyDiagnosticCode.unsupportedBaseElement,
          start,
        );
        break;
      }
      if (const {'template', 'svg', 'math', 'noscript'}.contains(tag.name)) {
        issue(
          CompatibilityDependencyDiagnosticCode.unsupportedHtmlContext,
          start,
        );
        break;
      }
      if (tag.name == 'link') {
        final relValue = tag.attributes['rel']?.value ?? '';
        if (relValue.contains('&')) {
          issue(
            CompatibilityDependencyDiagnosticCode.unsupportedHtmlContext,
            start,
          );
        }
        final rel = relValue.toLowerCase().split(_space);
        if (rel.contains('stylesheet')) {
          final href = tag.attributes['href'];
          dependency(
            CompatibilityDependencyKind.stylesheet,
            href?.value ?? '',
            href?.offset ?? start,
          );
        }
      }
      if (!const {
        'script',
        'style',
        'textarea',
        'title',
        'xmp',
        'iframe',
        'noembed',
        'noframes',
        'plaintext',
      }.contains(tag.name)) {
        continue;
      }
      if (tag.name == 'plaintext') break;
      final closingStart = RegExp(
        '</${tag.name}(?=[\\x09\\x0a\\x0c\\x0d\\x20/>])',
        caseSensitive: false,
      ).allMatches(source, cursor).firstOrNull;
      if (closingStart == null) {
        issue(CompatibilityDependencyDiagnosticCode.malformedHtml, start);
        break;
      }
      final closing = readTag(source, closingStart.start);
      if (closing == null) break;
      final contentEnd = closingStart.start;
      if (tag.name == 'script') {
        final src = tag.attributes['src'];
        final type = tag.attributes['type']?.value.toLowerCase().trim() ?? '';
        if (type == 'importmap') {
          issue(
            CompatibilityDependencyDiagnosticCode.unsupportedImportMap,
            start,
          );
        } else if (const {
          '',
          'module',
          'text/javascript',
          'application/javascript',
        }.contains(type)) {
          if (src != null) {
            dependency(
              CompatibilityDependencyKind.scriptSource,
              src.value,
              src.offset,
            );
          } else {
            script(source.substring(cursor, contentEnd), cursor);
          }
        } else {
          issue(
            CompatibilityDependencyDiagnosticCode.unsupportedScriptType,
            start,
          );
        }
      }
      cursor = closing.end;
    }
  }

  _Tag? readTag(String source, int start) {
    var cursor = start + 1;
    final closing = cursor < source.length && source[cursor] == '/';
    if (closing) cursor++;
    final nameStart = cursor;
    while (cursor < source.length && _name.hasMatch(source[cursor])) {
      cursor++;
    }
    final name = source.substring(nameStart, cursor).toLowerCase();
    final attributes = <String, _Attribute>{};
    while (cursor < source.length) {
      if (cursor - start >= compatibilityDependencyMaxTagLength) {
        issue(CompatibilityDependencyDiagnosticCode.tagLimit, start);
        return null;
      }
      if (_space.hasMatch(source[cursor])) {
        cursor++;
        continue;
      }
      if (name.isNotEmpty && source[cursor] == '>') {
        return _Tag(name, attributes, cursor + 1, closing);
      }
      if (!closing && source.startsWith('/>', cursor)) {
        // HTML script/style 的自闭合外观仍按原始文本元素处理。
        return _Tag(name, attributes, cursor + 2, closing);
      }
      if (closing) break;
      final attributeStart = cursor;
      while (cursor < source.length && _name.hasMatch(source[cursor])) {
        cursor++;
      }
      if (cursor == attributeStart) break;
      final key = source.substring(attributeStart, cursor).toLowerCase();
      while (cursor < source.length && _space.hasMatch(source[cursor])) {
        cursor++;
      }
      var value = '';
      var valueStart = attributeStart;
      if (cursor < source.length && source[cursor] == '=') {
        cursor++;
        while (cursor < source.length && _space.hasMatch(source[cursor])) {
          cursor++;
        }
        if (cursor >= source.length) break;
        final quote = source[cursor];
        final quoted = quote == '"' || quote == "'";
        if (quoted) cursor++;
        valueStart = cursor;
        while (cursor < source.length &&
            cursor - start <= compatibilityDependencyMaxTagLength &&
            (quoted
                ? source[cursor] != quote
                : !_space.hasMatch(source[cursor]) && source[cursor] != '>')) {
          if (!quoted &&
              const {'"', "'", '<', '=', '`'}.contains(source[cursor])) {
            issue(CompatibilityDependencyDiagnosticCode.malformedHtml, cursor);
            return null;
          }
          cursor++;
        }
        if (cursor - start > compatibilityDependencyMaxTagLength) {
          issue(CompatibilityDependencyDiagnosticCode.tagLimit, start);
          return null;
        }
        if (cursor >= source.length) break;
        value = source.substring(valueStart, cursor);
        if (quoted) cursor++;
      }
      if (attributes.containsKey(key)) break;
      attributes[key] = _Attribute(value, valueStart);
    }
    issue(CompatibilityDependencyDiagnosticCode.malformedHtml, start);
    return null;
  }

  void script(String source, int origin) {
    final tokens = <_Token>[];
    var cursor = 0;
    while (cursor < source.length && !stopped) {
      final char = source[cursor];
      if (_space.hasMatch(char) || char == '\u2028' || char == '\u2029') {
        cursor++;
        continue;
      }
      if (source.startsWith('//', cursor)) {
        while (cursor < source.length &&
            !const {'\r', '\n', '\u2028', '\u2029'}.contains(source[cursor])) {
          cursor++;
        }
        continue;
      }
      if (source.startsWith('/*', cursor)) {
        final end = source.indexOf('*/', cursor + 2);
        if (end < 0) {
          issue(
            CompatibilityDependencyDiagnosticCode.unsupportedScriptSyntax,
            origin + cursor,
          );
          break;
        }
        cursor = end + 2;
        continue;
      }
      if (++tokenCount > compatibilityDependencyMaxTokens) {
        issue(
          CompatibilityDependencyDiagnosticCode.tokenLimit,
          origin + cursor,
        );
        stopped = true;
        break;
      }
      final start = cursor++;
      if (char == '"' || char == "'") {
        var escaped = false;
        var closed = false;
        while (cursor < source.length) {
          final next = source[cursor++];
          if (next == char) {
            closed = true;
            break;
          }
          if (next == '\\') {
            escaped = true;
            if (cursor < source.length) cursor++;
          } else if (next == '\n' || next == '\r') {
            break;
          }
        }
        if (!closed) {
          issue(
            CompatibilityDependencyDiagnosticCode.unsupportedScriptSyntax,
            origin + start,
          );
          break;
        }
        tokens.add(
          _Token(
            source.substring(start + 1, cursor - 1),
            origin + start,
            string: true,
            escaped: escaped,
          ),
        );
      } else if (_identifierStart.hasMatch(char)) {
        while (cursor < source.length &&
            _identifierPart.hasMatch(source[cursor])) {
          cursor++;
        }
        tokens.add(_Token(source.substring(start, cursor), origin + start));
      } else if (RegExp(r'[0-9{}\[\]();,.:?=+*!<>%&|~^-]').hasMatch(char) &&
          !source.startsWith('<!--', start) &&
          !source.startsWith('-->', start)) {
        tokens.add(_Token(char, origin + start));
      } else {
        // 不尝试猜测正则/除法、模板插值或 Unicode/转义标识符。
        issue(
          CompatibilityDependencyDiagnosticCode.unsupportedScriptSyntax,
          origin + start,
        );
        break;
      }
    }
    for (var index = 0; index < tokens.length && !stopped; index++) {
      final token = tokens[index];
      if (token.string || (token.text != 'import' && token.text != 'export')) {
        continue;
      }
      if (index > 0 &&
          !tokens[index - 1].string &&
          tokens[index - 1].text == '.') {
        continue;
      }
      final end = importEnd(tokens, index);
      if (end == null) {
        issue(
          CompatibilityDependencyDiagnosticCode.unsupportedImportSyntax,
          token.offset,
        );
      } else {
        index = end;
      }
    }
  }

  int? importEnd(List<_Token> tokens, int start) {
    bool at(int index, String text) =>
        index < tokens.length &&
        !tokens[index].string &&
        tokens[index].text == text;
    bool identifier(int index) =>
        index < tokens.length &&
        !tokens[index].string &&
        RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(tokens[index].text);
    var cursor = start + 1;
    if (cursor >= tokens.length) return null;
    final importing = tokens[start].text == 'import';
    if (importing && at(cursor, '.')) {
      return at(cursor + 1, 'meta') ? cursor + 1 : null;
    }
    if (importing && at(cursor, '(')) {
      if (cursor + 2 >= tokens.length ||
          !tokens[cursor + 1].string ||
          !at(cursor + 2, ')') ||
          at(cursor + 3, '{')) {
        return null;
      }
      final specifier = tokens[cursor + 1];
      dependency(
        CompatibilityDependencyKind.moduleImport,
        specifier.text,
        specifier.offset,
        escaped: specifier.escaped,
      );
      return cursor + 2;
    }
    if (!(importing && tokens[cursor].string)) {
      if (importing && identifier(cursor)) {
        cursor++;
        if (at(cursor, ',')) {
          cursor++;
          if (!at(cursor, '*') && !at(cursor, '{')) return null;
        } else if (!at(cursor, 'from')) {
          return null;
        }
      }
      if (at(cursor, '*')) {
        cursor++;
        if (at(cursor, 'as')) {
          cursor++;
          if (!identifier(cursor)) return null;
          cursor++;
        } else if (importing) {
          return null;
        }
      } else if (at(cursor, '{')) {
        cursor++;
        while (!at(cursor, '}')) {
          if (!identifier(cursor)) return null;
          cursor++;
          if (at(cursor, 'as')) {
            cursor++;
            if (!identifier(cursor)) return null;
            cursor++;
          }
          if (!at(cursor, ',')) break;
          cursor++;
        }
        if (!at(cursor, '}')) return null;
        cursor++;
        // 无 from 的 export {x} 不创建依赖项。
        if (!importing && !at(cursor, 'from')) return cursor - 1;
      } else if (!importing) {
        // export const/default/function 等普通声明没有静态资源说明符。
        return start;
      }
      if (!at(cursor, 'from')) return null;
      cursor++;
    }
    if (cursor >= tokens.length || !tokens[cursor].string) return null;
    if (cursor + 1 < tokens.length && !at(cursor + 1, ';')) return null;
    final specifier = tokens[cursor];
    dependency(
      CompatibilityDependencyKind.moduleImport,
      specifier.text,
      specifier.offset,
      escaped: specifier.escaped,
    );
    return cursor;
  }
}
