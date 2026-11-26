// 验证全局变量文档严格键集合、摘要和回放连续性以及字节节点条目边界。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/stories/data/services/global_variable_document.dart';
import 'package:nyx/features/stories/data/services/global_variable_mapper.dart';
import 'package:nyx/features/stories/data/services/variable_file_store.dart';
import 'package:nyx/features/stories/domain/models/chat_session_failure.dart';
import 'package:nyx/features/stories/domain/variables/variable_address.dart';
import 'package:nyx/features/stories/domain/variables/variable_snapshot.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';
import 'package:nyx/features/stories/domain/variables/variable_write_port.dart';

Matcher _failure(ChatSessionFailureKind kind) => throwsA(
    isA<ChatSessionFailure>().having((failure) => failure.kind, 'kind', kind));

void main() {
  Map<String, dynamic> payload() {
    final document = GlobalVariableDocument.empty().append(VariableWriteOperation.issue(
      expectedRevision: 0, address: VariableAddress.global(), values: VariableValues({'value': 1}),
    ));
    return jsonDecode(utf8.decode(GlobalVariableMapper.encode(document))) as Map<String, dynamic>;
  }

  test('checkpoint and replay values survive round trip and explicit compaction', () {
    final doc = GlobalVariableMapper.decode(_seal(payload()));
    expect(doc.revision, 1);
    expect(doc.values.entries, {'value': 1});
    final compacted = GlobalVariableMapper.decode(GlobalVariableMapper.encode(doc.compacted()));
    expect(compacted.journal, isEmpty);
    expect(compacted.checkpointRevision, 1);
    expect(compacted.receipt(doc.receipts.single.opId)!.revision, 1);
  });

  test('strict keys at every structural level reject even a valid checksum', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (root) { root['extra'] = true; },
      (root) { (root['checkpoint'] as Map)['extra'] = true; },
      (root) { ((root['journal'] as List).first as Map)['extra'] = true; },
      (root) { ((root['receipts'] as List).first as Map)['extra'] = true; },
      (root) { root.remove('journal'); },
      (root) { root['version'] = 1.0; },
    ]) {
      final root = payload();
      mutate(root);
      expect(() => GlobalVariableMapper.decode(_seal(root)),
          _failure(ChatSessionFailureKind.invalidRecord));
    }
  });

  test('replay refuses gaps, changed values, duplicate receipts and missing receipts', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (root) { (root['checkpoint'] as Map)['revision'] = 2; },
      (root) { ((root['journal'] as List).first as Map)['values'] = {'value': 9}; },
      (root) { ((root['journal'] as List).first as Map)['expectedRevision'] = 3; },
      (root) { root['receipts'] = []; },
      (root) { (root['receipts'] as List).add((root['receipts'] as List).first); },
    ]) {
      final root = payload();
      mutate(root);
      expect(() => GlobalVariableMapper.decode(_seal(root)),
          _failure(ChatSessionFailureKind.invalidRecord));
    }
  });

  test('unknown versions, malformed UTF8, duplicate keys and nonfinite numbers redact', () {
    final root = payload()..['version'] = 99;
    expect(() => GlobalVariableMapper.decode(_seal(root)), _failure(ChatSessionFailureKind.invalidRecord));
    for (final bytes in [
      Uint8List.fromList([0xff]),
      Uint8List.fromList(utf8.encode('{"secret":"synthetic","secret":"second"}')),
      Uint8List.fromList(utf8.encode('{"secret":1e999}')),
    ]) {
      expect(() => GlobalVariableMapper.decode(bytes), _failure(ChatSessionFailureKind.invalidRecord));
    }
  });

  test('file size, depth and collection limits fail as tooLarge', () {
    expect(() => GlobalVariableMapper.decode(Uint8List(VariableFileStore.maxBytes + 1)),
        _failure(ChatSessionFailureKind.tooLarge));
    final deep = '${'[' * 30}0${']' * 30}';
    expect(() => GlobalVariableMapper.decode(Uint8List.fromList(utf8.encode(deep))),
        _failure(ChatSessionFailureKind.tooLarge));
    final root = payload();
    root['journal'] = List.filled(GlobalVariableDocument.maxJournalEntries + 1,
        (root['journal'] as List).first);
    expect(() => GlobalVariableMapper.decode(_seal(root)), _failure(ChatSessionFailureKind.tooLarge));
    final manyValues = payload();
    (manyValues['checkpoint'] as Map)['values'] = {
      for (var index = 0; index <= VariableValues.maxCollectionLength; index++) '$index': 0,
    };
    expect(() => GlobalVariableMapper.decode(_seal(manyValues)), _failure(ChatSessionFailureKind.tooLarge));
  });

  test('node and byte budgets compact before admitting another large table', () {
    var doc = GlobalVariableDocument.empty();
    final nodes = VariableValues({
      for (var index = 0; index < 7; index++) '$index': List.filled(1000, 0),
    });
    for (var index = 0; index < 12; index++) {
      doc = doc.append(VariableWriteOperation.issue(expectedRevision: doc.revision,
          address: VariableAddress.global(), values: nodes));
      expect(GlobalVariableMapper.decode(GlobalVariableMapper.encode(doc)).revision, index + 1);
    }
    expect(doc.checkpointRevision, greaterThan(0));
    final large = VariableValues({'a': 'x' * 64000, 'b': 'x' * 64000, 'c': 'x' * 64000});
    for (var index = 0; index < 4; index++) {
      doc = doc.append(VariableWriteOperation.issue(expectedRevision: doc.revision,
          address: VariableAddress.global(), values: large));
    }
    expect(doc.journal.length, lessThan(4));
    expect(GlobalVariableMapper.decode(GlobalVariableMapper.encode(doc)).revision, 16);
  });

  test('whole-document node limit rejects a small but node-heavy payload', () {
    final root = payload();
    final values = {
      for (var index = 0; index < 7; index++) '$index': List.filled(1000, 0),
    };
    root['journal'] = List.generate(10, (index) => {
      'opId': 'node-$index', 'digest': '0' * 64,
      'expectedRevision': index, 'values': values,
    });
    expect(() => GlobalVariableMapper.decode(_seal(root)), _failure(ChatSessionFailureKind.tooLarge));
  });

  test('v2 identity revision and migration boundary are strict', () {
    for (final mutate in <void Function(Map<String, dynamic>)>[
      (root) { root['identityStartRevision'] = 1; },
      (root) { root['identityStartRevision'] = -1; },
      (root) { root['retiredOpIds'] = '0' * 16384; },
      (root) { ((root['receipts'] as List).first as Map)['opId'] = 'legacy'; },
      (root) {
        final id = VariableWriteOperation.issue(expectedRevision: 2,
            address: VariableAddress.global(), values: VariableValues(const {})).opId;
        ((root['receipts'] as List).first as Map)['opId'] = id;
        ((root['journal'] as List).first as Map)['opId'] = id;
      },
    ]) {
      final root = payload();
      mutate(root);
      expect(() => GlobalVariableMapper.decode(_seal(root)),
          _failure(ChatSessionFailureKind.invalidRecord));
    }
  });

  test('saturated v1 filter migrates read-only and never poisons new identities', () {
    final source = payload();
    final row = (source['receipts'] as List).single as Map;
    final legacyId = 'v1-1-${'a' * 32}';
    row['opId'] = legacyId;
    ((source['journal'] as List).single as Map)['opId'] = legacyId;
    source.remove('identityStartRevision');
    source['version'] = 1;
    source['retiredOpIds'] = 'f' * 16384;
    final legacy = _seal(source);
    final migrated = GlobalVariableMapper.decode(legacy);
    expect(migrated.revision, 1);
    expect(migrated.values.entries, {'value': 1});
    expect(migrated.identityStartRevision, 1);
    expect(migrated.receipts, isEmpty);
    expect(migrated.journal, isEmpty);
    final next = migrated.append(VariableWriteOperation.issue(expectedRevision: 1,
        address: VariableAddress.global(), values: VariableValues({'value': 2})));
    final encoded = GlobalVariableMapper.encode(next);
    final root = jsonDecode(utf8.decode(encoded)) as Map;
    expect(root['version'], 2);
    expect(root.containsKey('retiredOpIds'), isFalse);
    expect(GlobalVariableMapper.decode(encoded).revision, 2);
    expect(GlobalVariableMapper.decode(legacy).values.entries, {'value': 1});
    source['retiredOpIds'] = 'bad';
    expect(() => GlobalVariableMapper.decode(_seal(source)),
        _failure(ChatSessionFailureKind.invalidRecord));
    source['retiredOpIds'] = 'f' * 16384;
    ((source['journal'] as List).single as Map)['values'] = {'value': 'corrupt'};
    expect(() => GlobalVariableMapper.decode(_seal(source)),
        _failure(ChatSessionFailureKind.invalidRecord));
  });

  test('large monotonic histories require no extra retired-ID state', () {
    for (final start in [0, 1000000, VariableSnapshot.maxRevision - 20]) {
      var document = GlobalVariableDocument(checkpointRevision: start,
        checkpoint: VariableValues(const {}), identityStartRevision: start,
        journal: const [], receipts: const []);
      for (var step = 0; step < 10; step++) {
        document = document.append(VariableWriteOperation.issue(
          expectedRevision: document.revision, address: VariableAddress.global(),
          values: VariableValues({'count': step}),
        ));
      }
      document = GlobalVariableMapper.decode(GlobalVariableMapper.encode(document.compacted()));
      expect(document.revision, start + 10);
      expect(document.receipts, hasLength(10));
      expect(document.values.entries, {'count': 9});
    }
  });
}

Uint8List _seal(Map<String, dynamic> root) {
  final payload = Map<String, dynamic>.of(root)..remove('checksum');
  final digest = sha256.convert(utf8.encode(jsonEncode(_canonical(payload)))).toString();
  return Uint8List.fromList(utf8.encode(jsonEncode({...payload, 'checksum': digest})));
}

Object? _canonical(Object? value) {
  if (value is Map<String, dynamic>) {
    final keys = value.keys.toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List<Object?>) {
    return [for (final child in value) _canonical(child)];
  }
  return value;
}
