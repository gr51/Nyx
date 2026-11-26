// 在角色卡原文档中映射角色变量、单调修订号和有界回执，保留未识别扩展。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../../stories/data/services/variable_operation_digest.dart';
import '../../../stories/domain/models/chat_session_failure.dart';
import '../../../stories/domain/variables/variable_address.dart';
import '../../../stories/domain/variables/variable_snapshot.dart';
import '../../../stories/domain/variables/variable_values.dart';
import '../../../stories/domain/variables/variable_write_port.dart';
import '../../domain/models/character_card.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_card_decoder.dart';

final class CharacterVariableDocument {
  CharacterVariableDocument._(this.characterId, this._raw, this._extensions,
      this._settings, this._metadata, this.values, this.revision,
      this.generation, this.receipts);

  static const metadataKey = 'nyx_character_variables';
  static const maxReceipts = 256;
  static final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
  static final _random = Random.secure();

  final String characterId;
  final Map<String, dynamic> _raw;
  final Map<String, dynamic> _extensions;
  final Map<String, dynamic> _settings;
  final Map<String, dynamic> _metadata;
  final VariableValues values;
  final int revision;
  final String generation;
  final List<CharacterVariableReceipt> receipts;

  factory CharacterVariableDocument.decode(Uint8List bytes, String characterId) {
    final card = decodeCharacterDocument(bytes, id: characterId);
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final fields = card.format == CharacterCardFormat.v1
        ? raw : _map(raw['data']);
    final extensions = _optionalMap(fields, 'extensions');
    final settings = _settingsMap(extensions['tavern_helper']);
    final rawValues = extensions.containsKey('tavern_helper')
        ? settings['variables']
        : extensions['TavernHelper_characterScriptVariables'];
    final values = VariableValues(rawValues == null
        ? const {} : _map(rawValues));
    final metadata = _optionalMap(extensions, metadataKey);
    if (metadata.isEmpty) {
      return CharacterVariableDocument._(characterId, raw, extensions,
          settings, metadata, values, 0, '00000000000000000000000000000000', const []);
    }
    if (metadata['version'] is! int || metadata['version'] != 1 ||
        metadata['ownerId'] != characterId) {
      _invalid();
    }
    final revision = _revision(metadata['revision']);
    final generation = metadata['generation'];
    if (generation is! String ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(generation)) {
      _invalid();
    }
    final rows = metadata['receipts'];
    if (rows is! List || rows.length != min(revision, maxReceipts)) {
      _invalid();
    }
    final receipts = <CharacterVariableReceipt>[];
    final seen = <String>{};
    for (final row in rows) {
      final receipt = _map(row);
      final opId = receipt['opId'];
      final digest = receipt['digest'];
      final expected = _revision(receipt['expectedRevision']);
      if (opId is! String || digest is! String ||
          !_digestPattern.hasMatch(digest) || !seen.add(opId) ||
          expected != revision - rows.length + receipts.length) {
        _invalid();
      }
      final operation = VariableWriteOperation(opId: opId,
          address: VariableAddress.character(characterId),
          values: VariableValues(const {}));
      if (!operation.isOwnerBound || operation.expectedRevision != expected) {
        _invalid();
      }
      receipts.add(CharacterVariableReceipt(opId, digest, expected));
    }
    if (receipts.isNotEmpty && receipts.last.digest != variableTableDigest(
        VariableAddress.character(characterId), values)) {
      _invalid();
    }
    return CharacterVariableDocument._(characterId, raw, extensions, settings,
        metadata, values, revision, generation, List.unmodifiable(receipts));
  }

  VariableSnapshot get snapshot => VariableSnapshot.fromValues(
    revision: revision,
    values: {VariableAddress.character(characterId): values},
  );

  CharacterVariableReceipt? receipt(String opId) {
    for (final receipt in receipts) {
      if (receipt.opId == opId) return receipt;
    }
    return null;
  }

  Uint8List append(VariableWriteOperation operation) {
    if (operation.address != VariableAddress.character(characterId) ||
        !operation.isOwnerBound || operation.expectedRevision != revision) {
      _invalid();
    }
    if (revision >= VariableSnapshot.maxRevision) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    _settings['variables'] = operation.values.entries;
    _extensions['tavern_helper'] = _settings;
    _extensions[metadataKey] = {
      ..._metadata,
      'version': 1,
      'ownerId': characterId,
      'generation': generation,
      'revision': revision + 1,
      'receipts': [
        for (final receipt in receipts.skip(
            receipts.length == maxReceipts ? 1 : 0)) receipt.toJson(),
        CharacterVariableReceipt(operation.opId,
            variableOperationDigest(operation), revision).toJson(),
      ],
    };
    return _encode();
  }

  /// Removal changes the activation fence without inspecting or dropping public
  /// variable values, including imported trees beyond the runtime's limits.
  static Uint8List fenceForRemoval(Uint8List bytes, String characterId) {
    final card = decodeCharacterDocument(bytes, id: characterId);
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final fields = card.format == CharacterCardFormat.v1
        ? raw : _map(raw['data']);
    final extensions = _optionalMap(fields, 'extensions');
    final metadata = _optionalMap(extensions, metadataKey);
    extensions[metadataKey] = {
      ...metadata,
      if (metadata.isEmpty) ...{
        'version': 1,
        'ownerId': characterId,
        'revision': 0,
        'receipts': <Object?>[],
      },
      'generation': _newGeneration(),
    };
    fields['extensions'] = extensions;
    return _encodeRaw(raw);
  }

  Uint8List _encode() {
    final fields = switch (_raw['spec']) {
      'chara_card_v2' || 'chara_card_v3' => _map(_raw['data']),
      _ => _raw,
    };
    fields['extensions'] = _extensions;
    return _encodeRaw(_raw);
  }

  static Uint8List _encodeRaw(Map<String, dynamic> raw) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(raw)));
    if (bytes.length > maxCardDocumentBytes) {
      throw const ChatSessionFailure(ChatSessionFailureKind.tooLarge);
    }
    return bytes;
  }

  /// A newly imported file is a NEW owner identity. Never adopt foreign opIds,
  /// but preserve its public variables and every unrelated extension field.
  static Uint8List prepareImport(Uint8List bytes, String characterId) {
    final card = decodeCharacterDocument(bytes, id: characterId);
    final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final fields = card.format == CharacterCardFormat.v1
        ? raw : _map(raw['data']);
    final rawExtensions = fields['extensions'];
    if (rawExtensions is! Map<String, dynamic> ||
        !rawExtensions.containsKey(metadataKey)) {
      return bytes;
    }
    final metadata = _map(rawExtensions[metadataKey]);
    rawExtensions[metadataKey] = {
      ...metadata,
      'version': 1,
      'ownerId': characterId,
      'generation': _newGeneration(),
      'revision': 0,
      'receipts': <Object?>[],
    };
    return _encodeRaw(raw);
  }

  static Map<String, dynamic> _map(Object? raw) {
    if (raw is! Map<String, dynamic>) _invalid();
    return raw;
  }

  // Tavern Helper also exports settings as key/value pairs. Normalize only
  // this known representation; never discard an unrecognized settings value.
  static Map<String, dynamic> _settingsMap(Object? raw) {
    if (raw == null) return <String, dynamic>{};
    if (raw is! List) return _map(raw);
    final result = <String, dynamic>{};
    for (final pair in raw) {
      if (pair is! List || pair.length != 2 || pair.first is! String) {
        _invalid();
      }
      final key = pair.first as String;
      if (result.containsKey(key)) _invalid();
      result[key] = pair.last;
    }
    return result;
  }

  static Map<String, dynamic> _optionalMap(
      Map<String, dynamic> parent, String key) =>
      parent[key] == null ? <String, dynamic>{} : _map(parent[key]);

  static int _revision(Object? raw) {
    if (raw is! int || raw < 0 || raw > VariableSnapshot.maxRevision) {
      _invalid();
    }
    return raw;
  }

  static String _newGeneration() => List.generate(16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  static Never _invalid() =>
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);

  @override
  String toString() => 'CharacterVariableDocument(revision: $revision, <redacted>)';
}

final class CharacterVariableReceipt {
  const CharacterVariableReceipt(this.opId, this.digest, this.expectedRevision);
  final String opId;
  final String digest;
  final int expectedRevision;
  int get revision => expectedRevision + 1;

  Map<String, Object?> toJson() => {
    'opId': opId,
    'digest': digest,
    'expectedRevision': expectedRevision,
  };

  @override
  String toString() => 'CharacterVariableReceipt(<redacted>)';
}
