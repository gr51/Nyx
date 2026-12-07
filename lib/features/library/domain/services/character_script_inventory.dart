// 校验并清点角色卡声明的酒馆助手后台脚本，保留只读元数据。
import 'dart:collection';

/// An identity within the library, independent of position, name, or folder.
/// It identifies an inventory entry and does not identify approved content.
typedef CharacterScriptIdentity = ({String cardId, String externalId});

enum CharacterScriptInventoryIssue {
  malformed,
  unsupportedShape,
  duplicateId,
  limitExceeded,
  unsafeMetadata,
}

/// An inventory failure, with a structural path and no imported text.
final class CharacterScriptInventoryException implements Exception {
  const CharacterScriptInventoryException(this.issue, this.path, this.message);

  final CharacterScriptInventoryIssue issue;
  final String path;
  final String message;

  @override
  String toString() =>
      'CharacterScriptInventoryException(${issue.name}, '
      '$path): $message';
}

sealed class CharacterScriptEntry {
  const CharacterScriptEntry._(
    this.identity,
    this.name,
    this.declaredEnabled,
    this.metadata,
  );

  final CharacterScriptIdentity identity;
  final String name;
  final bool declaredEnabled;

  /// A detached, deeply immutable snapshot of this whole entry, including
  /// unknown JSON metadata. Treat all imported values as untrusted data.
  final Map<String, Object?> metadata;
}

final class CharacterScriptFolder extends CharacterScriptEntry {
  const CharacterScriptFolder._(
    super.identity,
    super.name,
    super.declaredEnabled,
    super.metadata,
    this.scripts,
  ) : super._();

  final List<CharacterScript> scripts;
}

final class CharacterScript extends CharacterScriptEntry {
  const CharacterScript._(
    super.identity,
    super.name,
    super.declaredEnabled,
    super.metadata, {
    required this.folderIdentity,
    required this.effectivelyEnabled,
    required this.content,
    required this.buttonSettings,
  }) : super._();

  final CharacterScriptIdentity? folderIdentity;

  /// True when the script and its containing folder both declare enabled.
  /// This describes the card's settings; it grants no permission.
  final bool effectivelyEnabled;

  /// The documented inline script text (`content`), verbatim.
  final String content;
  final CharacterScriptButtonSettings? buttonSettings;

  // These extra fields have no public ScriptTree schema. Keep their JSON
  // values without interpreting paths, URLs, dependency syntax, or code.
  Object? get source => metadata['source'];
  Object? get code => metadata['code'];
  Object? get dependencies => metadata['dependencies'];
}

final class CharacterScriptButtonSettings {
  const CharacterScriptButtonSettings._(this.enabled, this.buttons);

  final bool enabled;
  final List<CharacterScriptButton> buttons;
}

final class CharacterScriptButton {
  const CharacterScriptButton._(this.name, this.visible);

  final String name;
  final bool visible;
}

final class CharacterScriptInventory {
  const CharacterScriptInventory._(this.entries, this.scripts);

  /// Top-level entries in card order, including disabled and empty folders.
  final List<CharacterScriptEntry> entries;

  /// Scripts in card order, flattening folders in place, including disabled
  /// scripts. Every script is included exactly once.
  final List<CharacterScript> scripts;

  static const maxEntries = 256;
  static const maxButtonsPerScript = 64;
  static const maxCollectionEntries = 256;
  static const maxNodes = 16384;

  /// Maximum depth measured from the `scripts` array at depth zero.
  static const maxDepth = 16;
  static const maxStringBytes = 50 * 1024 * 1024;

  /// Total UTF-8 text budget for all keys and string values in `scripts`.
  /// Collection sizes and node count bound data that does not consume text.
  static const maxTotalTextBytes = 100 * 1024 * 1024;

  /// Reads the public `extensions.tavern_helper.scripts` path from a flat card
  /// map or the `data` of a tagged V2/V3 document. [cardId] is the caller's
  /// stable local library ID, never an ID taken from the card's metadata.
  ///
  /// An absent script extension yields an empty inventory. Invalid data throws
  /// [CharacterScriptInventoryException] without returning a partial result.
  static CharacterScriptInventory extract(
    Map<String, Object?> rawCard, {
    required String cardId,
  }) {
    _validateId(cardId, 'cardId');
    final wrapped = switch (rawCard['spec']) {
      null || 'chara_card_v1' => false,
      'chara_card_v2' || 'chara_card_v3' => true,
      _ => _reject(
        CharacterScriptInventoryIssue.unsupportedShape,
        r'$.spec',
        'Unsupported character card format.',
      ),
    };
    final base = switch (rawCard['format']) {
      'nyxcard' => r'$.card',
      _ when wrapped => r'$.data',
      _ => r'$',
    };
    final fields = switch (base) {
      r'$.card' => _asMap(rawCard['card'], base),
      r'$.data' => _asMap(rawCard['data'], base),
      _ => rawCard,
    };
    const empty = CharacterScriptInventory._([], []);
    if (!fields.containsKey('extensions')) return empty;
    final extensions = _asMap(fields['extensions'], '$base.extensions');
    if (!extensions.containsKey('tavern_helper')) return empty;
    final helperPath = '$base.extensions.tavern_helper';
    final helper = _helperSettings(extensions['tavern_helper'], helperPath);
    if (!helper.containsKey('scripts')) return empty;
    final path = '$helperPath.scripts';
    final list = _asList(helper['scripts'], path);
    final snapshot = _MetadataSnapshot().copy(list, path, 0) as List<Object?>;
    return _InventoryReader(cardId).read(snapshot, path);
  }
}

final class _InventoryReader {
  _InventoryReader(this.cardId);

  final String cardId;
  final Set<String> _ids = {};
  final List<CharacterScript> _scripts = [];

  CharacterScriptInventory read(List<Object?> nodes, String path) {
    final entries = <CharacterScriptEntry>[];
    for (var index = 0; index < nodes.length; index++) {
      final nodePath = '$path[$index]';
      final node = _asMap(nodes[index], nodePath).cast<String, Object?>();
      entries.add(switch (node['type']) {
        'script' => _script(node, nodePath),
        'folder' => _folder(node, nodePath),
        _ => _unsupportedType(nodePath, 'Expected a script or folder.'),
      });
    }
    return CharacterScriptInventory._(
      List.unmodifiable(entries),
      List.unmodifiable(_scripts),
    );
  }

  CharacterScriptIdentity _identity(Map<String, Object?> node, String path) {
    if (_ids.length >= CharacterScriptInventory.maxEntries) {
      _limit(path, 'Too many script and folder entries.');
    }
    final id = _string(node, 'id', path);
    _validateId(id, '$path.id');
    if (!_ids.add(id)) {
      _reject(
        CharacterScriptInventoryIssue.duplicateId,
        '$path.id',
        'Duplicate ID within this card.',
      );
    }
    return (cardId: cardId, externalId: id);
  }

  CharacterScriptFolder _folder(Map<String, Object?> node, String path) {
    final identity = _identity(node, path);
    final name = _string(node, 'name', path);
    final enabled = _bool(node, 'enabled', path);
    _optionalStrings(node, path, const ['icon', 'color']);
    final childNodes = _asList(node['scripts'], '$path.scripts');
    final children = <CharacterScript>[];
    for (var index = 0; index < childNodes.length; index++) {
      final childPath = '$path.scripts[$index]';
      final child = _asMap(
        childNodes[index],
        childPath,
      ).cast<String, Object?>();
      if (child['type'] != 'script') {
        _unsupportedType(childPath, 'A folder may only contain scripts.');
      }
      children.add(
        _script(
          child,
          childPath,
          folderIdentity: identity,
          folderEnabled: enabled,
        ),
      );
    }
    return CharacterScriptFolder._(
      identity,
      name,
      enabled,
      node,
      List.unmodifiable(children),
    );
  }

  CharacterScript _script(
    Map<String, Object?> node,
    String path, {
    CharacterScriptIdentity? folderIdentity,
    bool folderEnabled = true,
  }) {
    final identity = _identity(node, path);
    final name = _string(node, 'name', path);
    final enabled = _bool(node, 'enabled', path);
    final content = _string(node, 'content', path);
    _optionalStrings(node, path, const ['info']);
    if (node.containsKey('data')) _asMap(node['data'], '$path.data');
    if (node.containsKey('export_with')) {
      final exportPath = '$path.export_with';
      final flags = _asMap(node['export_with'], exportPath);
      _bool(flags, 'data', exportPath);
      _bool(flags, 'button', exportPath);
    }
    final script = CharacterScript._(
      identity,
      name,
      enabled,
      node,
      folderIdentity: folderIdentity,
      effectivelyEnabled: enabled && folderEnabled,
      content: content,
      buttonSettings: node.containsKey('button')
          ? _buttonSettings(node['button'], '$path.button')
          : null,
    );
    _scripts.add(script);
    return script;
  }

  CharacterScriptButtonSettings _buttonSettings(Object? value, String path) {
    final settings = _asMap(value, path);
    final enabled = _bool(settings, 'enabled', path);
    final values = _asList(settings['buttons'], '$path.buttons');
    if (values.length > CharacterScriptInventory.maxButtonsPerScript) {
      _limit('$path.buttons', 'Too many buttons in one script.');
    }
    final buttons = <CharacterScriptButton>[];
    for (var index = 0; index < values.length; index++) {
      final buttonPath = '$path.buttons[$index]';
      final button = _asMap(values[index], buttonPath);
      buttons.add(
        CharacterScriptButton._(
          _string(button, 'name', buttonPath),
          _bool(button, 'visible', buttonPath),
        ),
      );
    }
    return CharacterScriptButtonSettings._(enabled, List.unmodifiable(buttons));
  }
}

/// Bounds and copies only the public script subtree, before interpreting it.
final class _MetadataSnapshot {
  static const _blockedKeys = {'__proto__', 'constructor', 'prototype'};
  final Set<Object> _ancestors = HashSet.identity();
  var _nodes = 0;
  var _textBytes = 0;

  Object? copy(Object? value, String path, int depth) {
    if (depth > CharacterScriptInventory.maxDepth) {
      _limit(path, 'Script metadata is nested too deeply.');
    }
    if (++_nodes > CharacterScriptInventory.maxNodes) {
      _limit(path, 'Too many script metadata values.');
    }
    switch (value) {
      case null || bool() || int():
        return value;
      case double():
        if (!value.isFinite) _unsafe(path, 'Expected a finite JSON number.');
        return value;
      case String():
        _accountText(value, path);
        return value;
      case List<Object?>():
        _enter(value, value.length, path);
        final result = List<Object?>.unmodifiable([
          for (var i = 0; i < value.length; i++)
            copy(value[i], '$path[$i]', depth + 1),
        ]);
        _ancestors.remove(value);
        return result;
      case Map<Object?, Object?>():
        _enter(value, value.length, path);
        final result = <String, Object?>{};
        var index = 0;
        for (final entry in value.entries) {
          // Use an index so that diagnostic paths never interpolate raw keys.
          final entryPath = '$path{field:${index++}}';
          final key = entry.key;
          if (key is! String) _unsafe(entryPath, 'Expected a JSON string key.');
          if (_blockedKeys.contains(key)) {
            _unsafe(entryPath, 'Unsafe object key in script metadata.');
          }
          _accountText(key, entryPath);
          result[key] = copy(entry.value, entryPath, depth + 1);
        }
        _ancestors.remove(value);
        return Map<String, Object?>.unmodifiable(result);
      default:
        _unsafe(path, 'Expected JSON data.');
    }
  }

  void _enter(Object collection, int length, String path) {
    if (length > CharacterScriptInventory.maxCollectionEntries) {
      _limit(path, 'Too many elements in a script metadata collection.');
    }
    if (!_ancestors.add(collection)) {
      _unsafe(path, 'Cyclic script metadata.');
    }
  }

  void _accountText(String value, String path) {
    final remaining = CharacterScriptInventory.maxTotalTextBytes - _textBytes;
    const maxString = CharacterScriptInventory.maxStringBytes;
    if (value.length > maxString || value.length > remaining) {
      _limit(path, 'Script metadata exceeds its UTF-8 text budget.');
    }
    var size = 0;
    for (final rune in value.runes) {
      if (rune >= 0xd800 && rune <= 0xdfff) {
        _unsafe(path, 'Script metadata contains an unpaired surrogate.');
      }
      size += switch (rune) {
        <= 0x7f => 1,
        <= 0x7ff => 2,
        <= 0xffff => 3,
        _ => 4,
      };
      if (size > maxString || size > remaining) {
        _limit(path, 'Script metadata exceeds its UTF-8 text budget.');
      }
    }
    _textBytes += size;
  }
}

/// 旧版助手把同一设置对象导出为键值对数组；仅归一化这个已知容器，
/// 脚本子树仍由原有快照和清单校验完整检查，不猜测其他脚本来源。
Map<Object?, Object?> _helperSettings(Object? value, String path) {
  if (value is! List<Object?>) return _asMap(value, path);
  if (value.length > CharacterScriptInventory.maxCollectionEntries) {
    _limit(path, 'Too many helper settings entries.');
  }
  final settings = <String, Object?>{};
  for (var index = 0; index < value.length; index++) {
    final pairPath = '$path[$index]';
    final pair = _asList(value[index], pairPath);
    if (pair.length != 2 || pair.first is! String) {
      _reject(
        CharacterScriptInventoryIssue.malformed,
        pairPath,
        'Expected a settings key/value pair.',
      );
    }
    final key = pair.first as String;
    if (_MetadataSnapshot._blockedKeys.contains(key)) {
      _unsafe(pairPath, 'Unsafe object key in helper settings.');
    }
    if (settings.containsKey(key)) {
      _reject(
        CharacterScriptInventoryIssue.malformed,
        pairPath,
        'Duplicate helper settings key.',
      );
    }
    settings[key] = pair.last;
  }
  return settings;
}

Map<Object?, Object?> _asMap(Object? value, String path) =>
    value is Map<Object?, Object?>
    ? value
    : _reject(
        CharacterScriptInventoryIssue.malformed,
        path,
        'Expected an object.',
      );

List<Object?> _asList(Object? value, String path) => value is List<Object?>
    ? value
    : _reject(
        CharacterScriptInventoryIssue.malformed,
        path,
        'Expected an array.',
      );

String _string(Map<Object?, Object?> node, String key, String path) {
  final value = node[key];
  if (value is String) return value;
  _reject(
    CharacterScriptInventoryIssue.malformed,
    '$path.$key',
    'Expected a string.',
  );
}

bool _bool(Map<Object?, Object?> node, String key, String path) {
  final value = node[key];
  if (value is bool) return value;
  _reject(
    CharacterScriptInventoryIssue.malformed,
    '$path.$key',
    'Expected a boolean.',
  );
}

void _optionalStrings(
  Map<String, Object?> node,
  String path,
  List<String> keys,
) {
  for (final key in keys) {
    if (node.containsKey(key)) _string(node, key, path);
  }
}

final _controlCharacters = RegExp(r'[\x00-\x1f\x7f-\x9f]');

void _validateId(String id, String path) {
  if (id.length > 256) _limit(path, 'ID is too long.');
  if (id.isEmpty || id.trim() != id || _controlCharacters.hasMatch(id)) {
    _reject(CharacterScriptInventoryIssue.malformed, path, 'Invalid ID.');
  }
}

Never _unsupportedType(String path, String message) => _reject(
  CharacterScriptInventoryIssue.unsupportedShape,
  '$path.type',
  message,
);

Never _limit(String path, String message) =>
    _reject(CharacterScriptInventoryIssue.limitExceeded, path, message);

Never _unsafe(String path, String message) =>
    _reject(CharacterScriptInventoryIssue.unsafeMetadata, path, message);

Never _reject(
  CharacterScriptInventoryIssue issue,
  String path,
  String message,
) => throw CharacterScriptInventoryException(issue, path, message);
