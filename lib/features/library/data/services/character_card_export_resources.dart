// 投影角色导出的素材声明，只为 CHARX 保留实际随包写入的包内引用。
import '../../domain/models/character_export.dart';
import 'character_offline_assets.dart';
import 'charx_character_decoder.dart'
    show findEmbeddedCharacterImageIcon, findEmbeddedCharacterPngIcon;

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
  final embeddedPng = hasPortrait ? _findReplaceableIcon(assets, isCharx) : null;
  final originalPath = isCharx ? embeddedPng?.path : null;
  final reusablePath = originalPath != null && isCharacterOfflineAssetPath(originalPath)
      ? originalPath
      : null;
  var portraitIndex = embeddedPng?.index;
  final pathsToPack = <String>{};
  final preservedMainIcons = <Map<String, Object?>>[];
  final iconNames = <String>{};
  for (var index = 0; index < assets.length; index++) {
    final asset = assets[index];
    if (asset is! Map<String, Object?>) _unsupported();
    if (index == embeddedPng?.index) continue;
    final type = asset['type'];
    final name = asset['name'];
    final rawUri = asset['uri'];
    if (rawUri is! String) _unsupported();
    final uri = rawUri.trim();
    final isIcon = type is String && type.toLowerCase() == 'icon';
    final iconName = isIcon && name is String ? name.toLowerCase() : null;
    if (iconName != null) iconNames.add(iconName);
    final path = isCharx ? characterOfflinePathForReference(uri) : null;
    if (path != null && (path == reusablePath || hostedPaths.contains(path))) {
      if (path != reusablePath) pathsToPack.add(path);
      // 包内路径不变；将相对声明转成 CHARX 的内嵌 URI。
      if (embeddedCharacterAssetPath(uri) == null) {
        asset['uri'] = 'embeded://$path';
      }
      if (hasPortrait && iconName == 'main') preservedMainIcons.add(asset);
      continue;
    }
    if (!(_isWebLink(uri) || (isIcon && uri == _defaultPortraitUri))) {
      _unsupported();
    }
    if (hasPortrait && iconName == 'main') {
      if (portraitIndex != null) _unsupported();
      portraitIndex = index;
    }
  }

  // 只在导出副本中让托管 PNG 独占 main，保留原图的路径、格式和字节。
  var suffix = 1;
  for (final icon in preservedMainIcons) {
    var name = 'original-main';
    while (!iconNames.add(name)) {
      name = 'original-main-${++suffix}';
    }
    icon['name'] = name;
  }

  final portraitPath = isCharx && hasPortrait
      ? reusablePath ?? _availablePortraitPath(pathsToPack)
      : null;
  Map<String, Object?>? portrait;
  if (hasPortrait && (isCharx || spec == 'chara_card_v3' || embeddedPng != null)) {
    portrait = <String, Object?>{
      if (portraitIndex != null)
        ...assets[portraitIndex] as Map<String, Object?>,
      'type': 'icon',
      'name': 'main',
      'ext': 'png',
      'uri': reusablePath == null ? _defaultPortraitUri : 'embeded://$reusablePath',
    };
    if (isCharx && reusablePath == null) {
      // 新增的 PNG 排在已有素材之后，回导时不占用原素材的配额。
      if (portraitIndex != null) assets.removeAt(portraitIndex);
      assets.add(portrait);
    } else if (portraitIndex == null) {
      assets.insert(0, portrait);
    } else {
      assets[portraitIndex] = portrait;
    }
    fields['assets'] = assets;
  }

  // 先检查原有引用，再登记新分配的头像路径，避免掩盖缺失素材。
  _requirePortableReferences(document, {
    ...pathsToPack,
    if (reusablePath != null) reusablePath,
  });
  if (!isCharx) {
    return (document: document, portraitPath: null, assetPaths: const <String>{});
  }
  _requireDistinctPaths({...pathsToPack, if (portraitPath != null) portraitPath});
  if (portrait != null && portraitPath != null && reusablePath == null) {
    portrait['uri'] = 'embeded://$portraitPath';
  }

  // CHARX 统一使用 V3 外层；已保存的 V3 卡也可能缺少标准字段。
  if (legacy) {
    document.remove('spec');
    document.remove('spec_version');
    document = {'data': fields};
  }
  document['spec'] = 'chara_card_v3';
  document['spec_version'] = '3.0';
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
  fields.putIfAbsent('group_only_greetings', () => <String>[]);
  return (document: document, portraitPath: portraitPath, assetPaths: pathsToPack);
}

({int index, String path})? _findReplaceableIcon(Object? assets, bool isCharx) {
  if (!isCharx) return findEmbeddedCharacterPngIcon(assets);
  final icon = findEmbeddedCharacterImageIcon(assets);
  if (icon == null || icon.format != 'png') return null;
  return (index: icon.index, path: icon.path);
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
