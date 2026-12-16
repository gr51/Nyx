// 校验会话与消息 ID 对 ST 私有源归档的绑定，供分支投影和文件交换共用。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../models/chat_transfer_failure.dart';

/// The ID commits to the original source fields, not to editable wire state.
/// A same-name user key alone is never proof of origin. This does not
/// authenticate a wholesale rewrite of local storage.
abstract final class StChatArchiveIdentity {
  static const key = '_nyx_st_jsonl';
  static const version = 2;
  static const _messagePrefix = 'msg-import-';
  static const _sessionPrefix = 'session-st-';
  static final _identity = RegExp(r'^([a-f0-9]{32})-([a-f0-9]{48})$');
  static final _freshCandidate = RegExp(r'^candidate-[a-f0-9]{32}$');

  static bool isFreshCandidateId(String value) =>
      _freshCandidate.stringMatch(value) == value;

  static String messageId(Map<String, Object?> archive) =>
      _id(_messagePrefix, archive);

  static String sessionId(Map<String, Object?> archive) =>
      _id(_sessionPrefix, archive);

  static Map<String, Object?>? message(String id, Map<String, Object?> extra) =>
      _read(_messagePrefix, id, extra);

  static Map<String, Object?>? header(
    String id,
    Map<String, Object?> metadata,
  ) => _read(_sessionPrefix, id, metadata);

  /// 旧归档使用原消息 ID 迁移候选；分支更换消息 ID 时保留该来源。
  static String candidateOrigin(String id, Map<String, Object?> archive) =>
      archive['candidateOrigin'] as String? ?? id;

  static ({String id, Map<String, Object?> extra})? rebindMessage(
    String id,
    Map<String, Object?> extra,
  ) {
    final archive = message(id, extra);
    if (archive == null) return null;
    final rebound = {...archive, 'candidateOrigin': candidateOrigin(id, archive)};
    return (id: messageId(rebound), extra: {...extra, key: rebound});
  }

  static String _id(String prefix, Map<String, Object?> archive) {
    final nonce = newOpaqueId();
    return '$prefix$nonce-${_digest(prefix, nonce, archive)}';
  }

  static Map<String, Object?>? _read(
    String prefix,
    String id,
    Map<String, Object?> container,
  ) {
    if (!id.startsWith(prefix)) {
      return null;
    }
    final match = _identity.firstMatch(id.substring(prefix.length));
    final archive = container[key];
    if (match == null ||
        match.group(0) != id.substring(prefix.length) ||
        archive is! Map<String, Object?> ||
        archive['version'] != version ||
        archive['fields'] is! Map<String, Object?> ||
        archive.keys.any((key) => !const {
          'version', 'fields', 'name', 'createdAt', 'extraState', 'swipeInfoState',
          'candidateOrigin',
        }.contains(key)) ||
        (archive.containsKey('candidateOrigin') &&
            (prefix != _messagePrefix ||
                !_validCandidateOrigin(archive['candidateOrigin']))) ||
        (archive.containsKey('extraState') &&
            !const {'object', 'null', 'absent'}.contains(archive['extraState'])) ||
        (archive.containsKey('swipeInfoState') &&
            !_validSwipeInfoState(archive['swipeInfoState'])) ||
        match.group(2) != _digest(prefix, match.group(1)!, archive)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return archive;
  }

  static String _digest(
    String prefix,
    String nonce,
    Map<String, Object?> archive,
  ) => sha256.convert(utf8.encode(jsonEncode([prefix, nonce, _canonical({
    for (final entry in archive.entries)
      if (entry.key != 'extraState' && entry.key != 'swipeInfoState')
        entry.key: entry.value,
  })]))).toString().substring(0, 48);

  static bool _validCandidateOrigin(Object? value) =>
      value is String &&
      value.startsWith(_messagePrefix) &&
      _identity.stringMatch(value.substring(_messagePrefix.length)) ==
          value.substring(_messagePrefix.length);

  static bool _validSwipeInfoState(Object? value) {
    if (value is! Map<String, Object?> || value.length > 128) {
      return false;
    }
    for (final entry in value.entries) {
      final index = int.tryParse(entry.key);
      if ((!isFreshCandidateId(entry.key) &&
              (index == null || index < 0 || index >= 128 || entry.key != '$index')) ||
          !const {'object', 'null', 'absent'}.contains(entry.value)) {
        return false;
      }
    }
    return true;
  }

  static Object? _canonical(Object? value) {
    if (value is Map<String, Object?>) {
      return {for (final key in value.keys.toList()..sort()) key: _canonical(value[key])};
    }
    if (value is List) {
      return [for (final item in value) _canonical(item)];
    }
    return value;
  }
}
