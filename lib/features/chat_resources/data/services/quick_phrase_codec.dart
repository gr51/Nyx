// 编解码有界纯文本快捷短语，过滤命令与自动执行项，不复制外部身份。
import 'dart:convert';
import 'dart:typed_data';

import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/quick_phrase_exchange.dart';
import '../../domain/models/resource_catalog_limits.dart';
import '../../domain/models/resource_catalog_snapshot.dart';
import 'resource_catalog_mapper.dart';

abstract final class QuickPhraseCodec {
  static const format = 'nyx.quick-phrases';
  static const maxBytes = 1024 * 1024;
  static const _triggers = {
    'executeOnStartup',
    'executeOnUser',
    'executeOnAi',
    'executeOnChatChange',
    'executeOnGroupMemberDraft',
    'executeOnNewChat',
    'executeBeforeGeneration',
  };
  static const _replyFields = {
    'id',
    'icon',
    'showLabel',
    'label',
    'title',
    'message',
    'contextList',
    'preventAutoExecute',
    'isHidden',
    'automationId',
    ..._triggers,
  };
  static final _unsafe = RegExp(
    r'(^|[\r\n|  ])\s*/|\{\{|\}\}|\{:|:\}|[<>]|```|javascript\s*:|vbscript\s*:',
    caseSensitive: false,
  );
  static final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

  static QuickPhraseImportPreview decode(List<int> bytes) {
    if (bytes.length > maxBytes) _fail(QuickPhraseExchangeIssue.tooLarge);
    final Object? root;
    try {
      root = ResourceCatalogMapper.decodeJson(bytes);
    } catch (_) {
      _fail(QuickPhraseExchangeIssue.unreadable);
    }
    if (root is! Map<String, dynamic>) _fail(QuickPhraseExchangeIssue.invalid);
    final native = root.containsKey('format');
    final List rows;
    if (native) {
      if (root['format'] != format ||
          root['version'] is! int ||
          root['version'] != 1) {
        _fail(QuickPhraseExchangeIssue.unsupported);
      }
      if (root.length != 3 || root['phrases'] is! List) {
        _fail(QuickPhraseExchangeIssue.invalid);
      }
      rows = root['phrases'] as List;
      if (rows.length > ResourceCatalogLimits.resourcesPerKind) {
        _fail(QuickPhraseExchangeIssue.tooLarge);
      }
      if (rows.isEmpty) _fail(QuickPhraseExchangeIssue.invalid);
    } else {
      const allowed = {
        'version',
        'name',
        'qrList',
        'disableSend',
        'placeBeforeInput',
        'injectInput',
        'color',
        'onlyBorderColor',
        'idIndex',
      };
      if (root['version'] is! int ||
          root['version'] != 2 ||
          root['name'] is! String ||
          root['qrList'] is! List ||
          root.keys.any((key) => !allowed.contains(key))) {
        _fail(QuickPhraseExchangeIssue.unsupported);
      }
      rows = root['qrList'] as List;
      if (rows.length > 128) _fail(QuickPhraseExchangeIssue.tooLarge);
    }
    final phrases = <QuickPhrase>[];
    final skipped = <String>[];
    for (final (index, value) in rows.indexed) {
      try {
        if (value is! Map<String, dynamic>) {
          _fail(QuickPhraseExchangeIssue.invalid);
        }
        if (native &&
            (value.length != 3 ||
                value.keys.any(
                  (key) => !{'name', 'actionName', 'text'}.contains(key),
                ))) {
          _fail(QuickPhraseExchangeIssue.invalid);
        }
        if (!native &&
            (value.keys.any((key) => !_replyFields.contains(key)) ||
                _triggers.any(
                  (key) => value.containsKey(key) && value[key] != false,
                ) ||
                (value.containsKey('automationId') &&
                    value['automationId'] != '') ||
                (value.containsKey('contextList') &&
                    (value['contextList'] is! List ||
                        (value['contextList'] as List).isNotEmpty)))) {
          _fail(QuickPhraseExchangeIssue.unsafe);
        }
        final name = value[native ? 'name' : 'label'];
        final action = native ? value['actionName'] : name;
        final text = value[native ? 'text' : 'message'];
        _check(name, action, text);
        phrases.add(
          QuickPhrase(
            id: newOpaqueId(),
            name: name as String,
            actionName: action as String,
            text: text as String,
          ),
        );
      } on QuickPhraseExchangeException catch (failure) {
        if (native) rethrow;
        skipped.add(
          '第 ${index + 1} 项：${failure.issue == QuickPhraseExchangeIssue.unsafe ? '含命令或自动执行设置' : '内容无效或超限'}',
        );
      }
    }
    return QuickPhraseImportPreview(phrases: phrases, skipped: skipped);
  }

  static Uint8List encode(List<QuickPhrase> values) {
    if (values.isEmpty) _fail(QuickPhraseExchangeIssue.invalid);
    if (values.length > ResourceCatalogLimits.resourcesPerKind) {
      _fail(QuickPhraseExchangeIssue.tooLarge);
    }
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
    if (bytes.length > maxBytes) _fail(QuickPhraseExchangeIssue.tooLarge);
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
    if (name.length > ResourceCatalogLimits.name ||
        action.length > ResourceCatalogLimits.name ||
        text.length > ResourceCatalogLimits.phrase) {
      _fail(QuickPhraseExchangeIssue.tooLarge);
    }
    if (!ResourceCatalogLimits.validLabel(name, ResourceCatalogLimits.name) ||
        !ResourceCatalogLimits.validLabel(action, ResourceCatalogLimits.name) ||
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
