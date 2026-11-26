// 严格读写全局变量 v2，单向读取旧 v1 并校验摘要、连续回放链和资源上限。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../../chat_resources/data/services/bounded_resource_json.dart';
import '../../domain/models/chat_session_failure.dart';
import '../../domain/variables/variable_address.dart';
import '../../domain/variables/variable_snapshot.dart';
import '../../domain/variables/variable_values.dart';
import '../../domain/variables/variable_write_port.dart';
import 'global_variable_document.dart';
import 'variable_file_store.dart';
import 'variable_operation_digest.dart';

abstract final class GlobalVariableMapper {
  static const version = 2;
  static const maxNodes = 65536;
  static final _digest = RegExp(r'^[a-f0-9]{64}$');

  static Uint8List encode(GlobalVariableDocument document) {
    final payload = _payload(document);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      ...payload,
      'checksum': _checksum(payload),
    })));
    // Apply the same complete contract on both directions.
    decode(bytes);
    return bytes;
  }

  static GlobalVariableDocument decode(Uint8List bytes) {
    if (bytes.length > VariableFileStore.maxBytes) {
      _large();
    }
    try {
      final raw = decodeBoundedResourceJson(
        utf8.decode(bytes, allowMalformed: false),
        maxDepth: VariableValues.maxDepth + 5,
        maxItems: VariableValues.maxCollectionLength,
      );
      _countNodes(raw);
      if (raw is! Map<String, Object?> || raw['version'] is! int ||
          (raw['version'] != 1 && raw['version'] != version)) {
        _invalid();
      }
      final legacy = raw['version'] == 1;
      final root = _map(raw, {'version', 'checkpoint', 'journal', 'receipts',
        if (legacy) 'retiredOpIds' else 'identityStartRevision', 'checksum'});
      if (root['checksum'] is! String) {
        _invalid();
      }
      final payload = Map<String, Object?>.of(root)..remove('checksum');
      if (root['checksum'] != _checksum(payload)) {
        _invalid();
      }
      final checkpoint = _map(root['checkpoint'], {'revision', 'values'});
      final checkpointRevision = _revision(checkpoint['revision']);
      final checkpointValues = _values(checkpoint['values']);
      // v1's filter is validated only for compatibility; it is never queried or
      // carried forward. Production v1 IDs (v1-sequence-nonce) are outside the
      // new vm2/vo2 namespace and cannot be submitted through the new API.
      if (legacy) {
        final retired = root['retiredOpIds'];
        if (retired is! String || retired.length != 16384 ||
            !RegExp(r'^[a-f0-9]+$').hasMatch(retired)) {
          _invalid();
        }
      }
      final identityStart = legacy ? 0 : _revision(root['identityStartRevision']);
      if (identityStart > checkpointRevision) {
        _invalid();
      }
      final rawJournal = _list(root['journal'], GlobalVariableDocument.maxJournalEntries);
      final rawReceipts = _list(root['receipts'], GlobalVariableDocument.maxReceipts);
      final receipts = <VariableReceipt>[];
      final byId = <String, VariableReceipt>{};
      for (final raw in rawReceipts) {
        final receipt = _receipt(raw, legacy: legacy);
        if (byId.containsKey(receipt.opId) ||
            (receipts.isNotEmpty && receipt.expectedRevision != receipts.last.revision)) {
          _invalid();
        }
        byId[receipt.opId] = receipt;
        receipts.add(receipt);
      }
      final journal = <GlobalVariableJournalEntry>[];
      var revision = checkpointRevision;
      var journalBytes = 0;
      for (final raw in rawJournal) {
        final row = _map(raw, {'opId', 'digest', 'expectedRevision', 'values'});
        final receipt = _receipt({
          'opId': row['opId'], 'digest': row['digest'],
          'expectedRevision': row['expectedRevision'],
        }, legacy: legacy);
        final values = _values(row['values']);
        final saved = byId[receipt.opId];
        if (receipt.expectedRevision != revision || saved == null ||
            saved.digest != receipt.digest || saved.expectedRevision != revision ||
            variableTableDigest(VariableAddress.global(), values) != receipt.digest) {
          _invalid();
        }
        revision++;
        journalBytes += values.byteLength;
        if (journalBytes > GlobalVariableDocument.maxJournalBytes) {
          _large();
        }
        journal.add(GlobalVariableJournalEntry(receipt, values));
      }
      final identityCount = revision - identityStart;
      if (revision > VariableSnapshot.maxRevision ||
          receipts.length != (identityCount < GlobalVariableDocument.maxReceipts
              ? identityCount : GlobalVariableDocument.maxReceipts) ||
          (receipts.isNotEmpty && receipts.last.revision != revision)) {
        _invalid();
      }
      if (legacy) {
        // Read-only migration: materialize the validated v1 replay chain as a
        // checkpoint. Old acknowledgements require reload, never ID translation.
        return GlobalVariableDocument(checkpointRevision: revision,
          checkpoint: journal.isEmpty ? checkpointValues : journal.last.values,
          identityStartRevision: revision, journal: const [], receipts: const []);
      }
      return GlobalVariableDocument(
        checkpointRevision: checkpointRevision,
        identityStartRevision: identityStart,
        checkpoint: checkpointValues, journal: journal, receipts: receipts,
      );
    } on ChatSessionFailure {
      rethrow;
    } on ResourceJsonLimit {
      _large();
    } on Object {
      _invalid();
    }
  }

  static VariableReceipt _receipt(Object? raw, {required bool legacy}) {
    final row = _map(raw, {'opId', 'digest', 'expectedRevision'});
    final opId = row['opId'];
    final digest = row['digest'];
    if (opId is! String || digest is! String || !_digest.hasMatch(digest)) {
      _invalid();
    }
    final expected = _revision(row['expectedRevision']);
    if (expected == VariableSnapshot.maxRevision) {
      _invalid();
    }
    if (legacy) {
      if (opId.isEmpty || opId.length > VariableWriteOperation.maxOpIdLength ||
          !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(opId)) {
        _invalid();
      }
    } else {
      final operation = VariableWriteOperation(opId: opId,
          address: VariableAddress.global(), values: VariableValues(const {}));
      if (operation.expectedRevision != expected) {
        _invalid();
      }
    }
    return VariableReceipt(opId: opId, digest: digest, expectedRevision: expected);
  }

  static Map<String, Object?> _payload(GlobalVariableDocument doc) => {
    'version': version,
    'identityStartRevision': doc.identityStartRevision,
    'checkpoint': {'revision': doc.checkpointRevision, 'values': doc.checkpoint.entries},
    'journal': [for (final entry in doc.journal) {
      ..._receiptMap(entry.receipt), 'values': entry.values.entries,
    }],
    'receipts': [for (final receipt in doc.receipts) _receiptMap(receipt)],
  };

  static Map<String, Object?> _receiptMap(VariableReceipt receipt) => {
    'opId': receipt.opId, 'digest': receipt.digest,
    'expectedRevision': receipt.expectedRevision,
  };

  static String _checksum(Object? value) =>
      sha256.convert(utf8.encode(jsonEncode(_canonical(value)))).toString();

  static Object? _canonical(Object? value) {
    if (value is Map<String, Object?>) {
      final keys = value.keys.toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List<Object?>) {
      return [for (final entry in value) _canonical(entry)];
    }
    return value;
  }

  static void _countNodes(Object? root) {
    var count = 0;
    void visit(Object? value) {
      if (++count > maxNodes) {
        _large();
      }
      if (value is Map<String, Object?>) {
        for (final child in value.values) {
          visit(child);
        }
      } else if (value is List<Object?>) {
        for (final child in value) {
          visit(child);
        }
      }
    }
    visit(root);
  }

  static Map<String, Object?> _map(Object? raw, Set<String> keys) {
    if (raw is! Map<String, Object?> || raw.length != keys.length ||
        !raw.keys.every(keys.contains)) {
      _invalid();
    }
    return raw;
  }

  static List<Object?> _list(Object? raw, int limit) {
    if (raw is! List<Object?>) {
      _invalid();
    }
    if (raw.length > limit) {
      _large();
    }
    return raw;
  }

  static VariableValues _values(Object? raw) {
    if (raw is! Map<String, Object?>) {
      _invalid();
    }
    return VariableValues(raw);
  }

  static int _revision(Object? raw) {
    if (raw is! int || raw < 0 || raw > VariableSnapshot.maxRevision) {
      _invalid();
    }
    return raw;
  }

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
  static Never _large() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
}
