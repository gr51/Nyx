// 用内部身份绑定 JSONL 原文归档，在冻结的会话模型中区分归档与用户数据。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/chat_transfer_failure.dart';

/// Transitional storage only. The persisted internal ID commits to the raw
/// archive; the presence or shape of an extra key is never proof of origin.
/// External callers must not be able to supply internal record/session IDs.
/// The commitment does not authenticate a wholesale rewrite of local storage.
abstract final class StChatArchive {
  static const key = '_nyx_st_jsonl';
  static const _version = 2;
  static const _messagePrefix = 'msg-import-';
  static const _sessionPrefix = 'session-st-';
  static final _identity = RegExp(r'^([a-f0-9]{32})-([a-f0-9]{48})$');

  static Map<String, Object?> payload(Map<String, Object?> fields, {
    String? name, String? createdAt,
  }) => {
    'version': _version, 'fields': fields, 'name': ?name, 'createdAt': ?createdAt,
  };

  static String messageId(Map<String, Object?> archive) => _id(_messagePrefix, archive);
  static String sessionId(Map<String, Object?> archive) => _id(_sessionPrefix, archive);

  static Map<String, Object?>? message(String id, Map<String, Object?> extra) =>
      _read(_messagePrefix, id, extra);
  static Map<String, Object?>? header(String id, Map<String, Object?> metadata) =>
      _read(_sessionPrefix, id, metadata);

  /// Wire-state overrides only; raw source fields remain bound to the ID.
  /// Public adapters must first prove the source archive against the message ID.
  static Map<String, Object?> withExtraState(Map<String, Object?> archive,
      String state) {
    if (!const {'object', 'null', 'absent'}.contains(state)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return {...archive, 'extraState': state};
  }

  /// Records an explicit selected swipe_info edit without changing the frozen
  /// record shape. The source index is carried through the 16-slot window.
  static Map<String, Object?> withSwipeInfoState(Map<String, Object?> archive,
      int sourceIndex, String state) {
    if (sourceIndex < 0 || sourceIndex >= 128 ||
        !const {'object', 'null', 'absent'}.contains(state)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    final current = archive['swipeInfoState'];
    final edits = current is Map<String, Object?>
        ? Map<String, Object?>.of(current) : <String, Object?>{};
    edits['$sourceIndex'] = state;
    return {...archive, 'swipeInfoState': edits};
  }

  static String _id(String prefix, Map<String, Object?> archive) {
    final nonce = newOpaqueId();
    return '$prefix$nonce-${_digest(prefix, nonce, archive)}';
  }

  static Map<String, Object?>? _read(String prefix, String id,
      Map<String, Object?> container) {
    if (!id.startsWith(prefix)) {
      return null;
    }
    final match = _identity.firstMatch(id.substring(prefix.length));
    final archive = container[key];
    if (match == null || archive is! Map<String, Object?> ||
        archive['version'] != _version || archive['fields'] is! Map<String, Object?> ||
        archive.keys.any((key) => !const {
          'version', 'fields', 'name', 'createdAt', 'extraState', 'swipeInfoState',
        }.contains(key)) ||
        (archive.containsKey('extraState') &&
          !const {'object', 'null', 'absent'}.contains(archive['extraState'])) ||
        (archive.containsKey('swipeInfoState') &&
          (archive['swipeInfoState'] == null ||
            !_validSwipeInfoState(archive['swipeInfoState']))) ||
        match.group(2) != _digest(prefix, match.group(1)!, archive)) {
      throw const ChatTransferFailure(ChatTransferIssue.unsupported);
    }
    return archive;
  }

  static String _digest(String prefix, String nonce, Map<String, Object?> archive) =>
      sha256.convert(utf8.encode(jsonEncode([prefix, nonce, _canonical({
        for (final entry in archive.entries)
          if (entry.key != 'extraState' && entry.key != 'swipeInfoState')
            entry.key: entry.value,
      })])))
          .toString().substring(0, 48);

  static bool _validSwipeInfoState(Object? value) {
    if (value == null) {
      return true;
    }
    if (value is! Map<String, Object?> || value.length > 128) {
      return false;
    }
    for (final entry in value.entries) {
      final index = int.tryParse(entry.key);
      if (index == null || index < 0 || index >= 128 ||
          entry.key != '$index' ||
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
