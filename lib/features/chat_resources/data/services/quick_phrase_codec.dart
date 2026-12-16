// 编解码 Nyx 原生纯文本快捷短语，校验正文并为导入条目分配新身份。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/quick_phrase_exchange.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_catalog_mapper.dart';

abstract final class QuickPhraseCodec {
  static const format = 'nyx.quick-phrases';
  static const int? maxBytes = null;
  static final _unsafe = RegExp(
    r'(^|[\r\n|  ])\s*/|\{\{|\}\}|\{:|:\}|[<>]|```|javascript\s*:|vbscript\s*:',
    caseSensitive: false,
  );
  static final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

  static QuickPhraseImportPreview decode(List<int> bytes) {
    final Object? root;
    try {
      root = ResourceCatalogMapper.decodeJson(bytes);
    } catch (_) {
      _fail(QuickPhraseExchangeIssue.unreadable);
    }
    if (root is! Map<String, dynamic>) _fail(QuickPhraseExchangeIssue.invalid);
    if (root['format'] != format ||
        root['version'] is! int ||
        root['version'] != 1) {
      _fail(QuickPhraseExchangeIssue.unsupported);
    }
    if (root.length != 3 || root['phrases'] is! List) {
      _fail(QuickPhraseExchangeIssue.invalid);
    }
    final rows = root['phrases'] as List;
    if (rows.isEmpty) _fail(QuickPhraseExchangeIssue.invalid);
    final phrases = <QuickPhrase>[];
    for (final value in rows) {
      if (value is! Map<String, dynamic> ||
          value.length != 3 ||
          value.keys.any(
            (key) => !{'name', 'actionName', 'text'}.contains(key),
          )) {
        _fail(QuickPhraseExchangeIssue.invalid);
      }
      final name = value['name'];
      final action = value['actionName'];
      final text = value['text'];
      _check(name, action, text);
      phrases.add(
        QuickPhrase(
          id: newOpaqueId(),
          name: name as String,
          actionName: action as String,
          text: text as String,
        ),
      );
    }
    return QuickPhraseImportPreview(phrases: phrases);
  }

  static Uint8List encode(List<QuickPhrase> values) {
    if (values.isEmpty) _fail(QuickPhraseExchangeIssue.invalid);
    for (final value in values) {
      _check(value.name, value.actionName, value.text);
    }
    final bytes = utf8.encode(
      jsonEncode({
        'format': format,
        'version': 1,
        'phrases': [
          for (final value in values)
            {
              'name': value.name,
              'actionName': value.actionName,
              'text': value.text,
            },
        ],
      }),
    );
    return Uint8List.fromList(bytes);
  }

  static bool _wellFormed(String value) {
    final units = value.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      if (unit >= 0xd800 && unit <= 0xdbff) {
        if (++i >= units.length || units[i] < 0xdc00 || units[i] > 0xdfff) {
          return false;
        }
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        return false;
      }
    }
    return true;
  }

  static void _check(Object? name, Object? action, Object? text) {
    if (name is! String || action is! String || text is! String) {
      _fail(QuickPhraseExchangeIssue.invalid);
    }
    if (!ResourceCatalogLimits.validStoredLabel(name) ||
        !ResourceCatalogLimits.validStoredLabel(action) ||
        text.trim().isEmpty ||
        text.contains(_controls) ||
        ![name, action, text].every(_wellFormed)) {
      _fail(QuickPhraseExchangeIssue.invalid);
    }
    if (_unsafe.hasMatch(text)) _fail(QuickPhraseExchangeIssue.unsafe);
  }

  static Never _fail(QuickPhraseExchangeIssue issue) =>
      throw QuickPhraseExchangeException(issue);
}
