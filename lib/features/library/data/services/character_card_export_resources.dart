// 投影角色导出的素材声明，只为 CHARX 保留实际随包写入的包内引用。
import '../../domain/models/character_export.dart';
import '../../domain/models/character_import_draft.dart';
import 'character_offline_assets.dart';
import 'character_offline_image.dart';
import 'charx_character_decoder.dart' show findEmbeddedCharacterPngIcon;

const charxPortraitPath = 'assets/icon/image/main.png';
const characterResourceLocationFields = {'uri', 'url', 'path', 'src', 'href'};
const _defaultPortraitUri = 'ccdefault:';
final _embeddedScheme = characterEmbeddedAssetPrefixes.map(RegExp.escape).join('|');
final _embeddedUri = RegExp(_embeddedScheme, caseSensitive: false);
const _referenceTail = r'''[^\s"'<>()\[\]{},;]*''';
final _embeddedReference = RegExp(
  '(?:$_embeddedScheme)$_referenceTail',
  caseSensitive: false,
);
final _relativeAssetReference = RegExp(
  r'''(?:^|[\s"'(=])((?:(?:\.{1,2})?[/\\])?assets[/\\]''' '$_referenceTail)',
  caseSensitive: false,
);

typedef CharacterExportResources = ({
  Map<String, Object?> document,
  String? portraitPath,
  Set<String> assetPaths,
});

/// 只修改已净化的副本，不重写正文或猜测未声明的路径。
CharacterExportResources projectCharacterExportResources(
  Map<String, Object?> document,
  CharacterExportFormat format, {
  required bool hasPortrait,
  required Set<String> hostedPaths,
}) {
  final spec = document['spec'];
  final legacy = spec == null || spec == 'chara_card_v1';
  final fields = legacy ? document : document['data'] as Map<String, Object?>;
  final assets = switch (fields['assets']) {
    null => <Object?>[],
    final List<Object?> list => list,
    _ => _unsupported(),
  };
  final isCharx = format == CharacterExportFormat.charx;
  final ({int index, String path})? embeddedIcon;
  try {
    embeddedIcon = findEmbeddedCharacterPngIcon(assets);
  } on CharacterImportException {
    _unsupported();
  }
  final embeddedIndex = hasPortrait ? embeddedIcon?.index : null;
  final originalPath = isCharx && hasPortrait ? embeddedIcon?.path : null;
  // 若可沿用原 PNG 路径，直接以净化后的托管头像替换该条目；正文中的引用不变。
  final originalPortraitPath = originalPath != null &&
          isCharacterOfflineAssetPath(originalPath) &&
          characterOfflineImageExtension(originalPath) == 'png'
      ? originalPath
      : null;
  final pathsToPack = <String>{};
  var portraitIndex = embeddedIndex;
  for (var index = 0; index < assets.length; index++) {
    final asset = assets[index];
    if (asset is! Map<String, Object?>) _unsupported();
    if (index == embeddedIndex) continue;
    final type = asset['type'];
    final name = asset['name'];
    final uri = asset['uri'];
    if (uri is! String) _unsupported();
    final isIcon = type is String && type.toLowerCase() == 'icon';
    final path = isCharx ? characterOfflinePathForReference(uri) : null;
    if (path != null && (path == originalPortraitPath || hostedPaths.contains(path))) {
      if (path != originalPortraitPath) pathsToPack.add(path);
      // 包内路径不变；将非标准相对声明转换为可被 CHARX 读取的内嵌 URI。
      if (embeddedCharacterAssetPath(uri.trim()) == null) {
        asset['uri'] = 'embeded://$path';
      }
      continue;
    }
    if (!(_isWebLink(uri.trim()) || (isIcon && uri.trim() == _defaultPortraitUri))) {
      _unsupported();
    }
    if (hasPortrait && isIcon && name is String && name.toLowerCase() == 'main') {
      if (portraitIndex != null) _unsupported();
      portraitIndex = index;
    }
  }

  final portraitPath = isCharx && hasPortrait
      ? originalPortraitPath ?? _availablePortraitPath(pathsToPack)
      : null;
  if (hasPortrait && (isCharx || spec == 'chara_card_v3' || embeddedIndex != null)) {
    final portrait = <String, Object?>{
      if (portraitIndex != null)
        ...assets[portraitIndex] as Map<String, Object?>,
      'type': 'icon',
      'name': 'main',
      'ext': 'png',
      'uri': portraitPath == null ? _defaultPortraitUri : 'embeded://$portraitPath',
    };
    if (portraitIndex == null) {
      assets.insert(0, portrait);
    } else {
      assets[portraitIndex] = portrait;
    }
    fields['assets'] = assets;
  }

  final portablePaths = {...pathsToPack, if (portraitPath != null) portraitPath};
  _requireDistinctPaths(portablePaths);
  // 无法随卡解析的已知本地引用一律拒绝；PNG 不会带上附加文件。
  _requirePortableReferences(document, portablePaths);
  if (!isCharx) {
    return (document: document, portraitPath: null, assetPaths: const <String>{});
  }

  // CHARX 统一使用 V3 外层，保留作者字段并补齐缺少的标准字段。
  if (legacy) {
    document.remove('spec');
    document.remove('spec_version');
    document = {'data': fields};
  }
  document['spec'] = 'chara_card_v3';
  document['spec_version'] = '3.0';
  if (spec != 'chara_card_v3') {
    for (final key in const [
      'description',
      'personality',
      'scenario',
      'first_mes',
      'mes_example',
      'system_prompt',
      'post_history_instructions',
      'creator',
      'character_version',
    ]) {
      fields.putIfAbsent(key, () => '');
    }
    final legacyNotes = fields['creatorcomment'];
    fields.putIfAbsent(
      'creator_notes',
      () => legacyNotes is String ? legacyNotes : '',
    );
    fields.putIfAbsent('extensions', () => <String, Object?>{});
    fields.putIfAbsent('tags', () => <String>[]);
    fields.putIfAbsent('alternate_greetings', () => <String>[]);
  }
  fields.putIfAbsent('group_only_greetings', () => <String>[]);
  return (document: document, portraitPath: portraitPath, assetPaths: pathsToPack);
}

String _availablePortraitPath(Set<String> used) {
  for (final path in const [
    charxPortraitPath,
    'assets/icon/image/nyx-portrait.png',
    'nyx-portrait.png',
  ]) {
    if (!used.any((other) => _pathsCollide(path, other))) return path;
  }
  _unsupported();
}

void _requireDistinctPaths(Set<String> paths) {
  final seen = ['card.json'];
  for (final path in paths) {
    if (seen.any((other) => _pathsCollide(path, other))) _unsupported();
    seen.add(path);
  }
}

bool _pathsCollide(String a, String b) {
  final first = a.toLowerCase();
  final second = b.toLowerCase();
  return first == second || first.startsWith('$second/') || second.startsWith('$first/');
}

void _requirePortableReferences(
  Object? value,
  Set<String> packaged, {
  bool isLocation = false,
}) {
  bool isPackaged(String reference) {
    final path = characterOfflinePathForReference(reference);
    return path != null && packaged.contains(path);
  }

  if (value is Map<String, Object?>) {
    for (final entry in value.entries) {
      if (_embeddedUri.hasMatch(entry.key)) _unsupported();
      _requirePortableReferences(
        entry.value,
        packaged,
        isLocation: characterResourceLocationFields.contains(
          entry.key.toLowerCase(),
        ),
      );
    }
  } else if (value is List) {
    for (final item in value) {
      _requirePortableReferences(item, packaged, isLocation: isLocation);
    }
  } else if (value is String) {
    final text = value.trim();
    for (final match in _embeddedReference.allMatches(text)) {
      if (!isPackaged(match[0]!)) _unsupported();
    }
    for (final match in _relativeAssetReference.allMatches(text)) {
      if (!isPackaged(match[1]!)) _unsupported();
    }
    if (isLocation &&
        text.isNotEmpty &&
        text != _defaultPortraitUri &&
        !text.startsWith('#') &&
        !_isWebLink(text) &&
        !isPackaged(text)) {
      _unsupported();
    }
  }
}

bool _isWebLink(String text) {
  final uri = Uri.tryParse(text);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.hasAuthority &&
      uri.host.isNotEmpty;
}

Never _unsupported() => throw const CharacterExportException(
  CharacterExportIssue.unsupportedResources,
);
