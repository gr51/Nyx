// 从原生 NyxCard 与 V2/V3 角色卡的 assets 声明读取或改写表情立绘映射。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/character_expression.dart';
import '../../domain/models/character_import_limits.dart';
import 'character_document_fields.dart';
import 'character_offline_assets.dart';
import 'character_offline_image.dart';

const _expressionAssetTypes = {'emotion', 'expression'};

/// 表情立绘在包内的固定目录，与作者素材分开。
const characterExpressionAssetDirectory = 'nyx-expressions';

/// 表情立绘仅使用明确声明的本地静态图片，不请求远程 URL。
/// NyxCard 从根 assets 读取，V2/V3 从 data.assets 读取；复用现有离线素材通道。
CharacterExpressionSprites characterExpressionSpritesOf(
  Map<String, dynamic> root,
) {
  final assets = characterAssetDeclarations(root);
  if (assets is! List) return const {};
  final result = <String, String>{};
  for (final asset in assets) {
    if (asset is! Map) continue;
    final type = asset['type'];
    final name = asset['name'];
    final uri = asset['uri'];
    if (type is! String ||
        !_expressionAssetTypes.contains(type.toLowerCase()) ||
        name is! String ||
        uri is! String) {
      continue;
    }
    final label = normalizeCharacterExpression(name);
    final path = characterOfflinePathForReference(uri);
    if (label == null || path == null || result.containsKey(label)) continue;
    if (!characterOfflineImageExtensions.contains(
      characterOfflineImageExtension(path),
    )) {
      continue;
    }
    result[label] = path;
  }
  return Map.unmodifiable(result);
}

/// 表情立绘的逻辑素材路径；同一表情固定一个路径，替换图片时覆盖同一文件。
String characterExpressionAssetPath(String label, String extension) =>
    '$characterExpressionAssetDirectory/$label.${extension.toLowerCase()}';

/// 从图片字节判断可接受扩展名；只支持现有离线素材允许的静态格式。
String? characterExpressionImageExtension(Uint8List bytes) {
  for (final extension in const ['png', 'jpg', 'webp', 'gif']) {
    if (isStaticCharacterOfflineImage('sheet.$extension', bytes)) {
      return extension;
    }
  }
  return null;
}

/// 写入或删除一个表情声明；返回新文档字节与被移除的逻辑素材路径。
/// [path] 为 null 表示删除该表情。文档其余字段保持原样。
({Uint8List bytes, Set<String> removedPaths}) editCharacterExpressionDeclaration(
  Uint8List source, {
  required String label,
  String? path,
}) {
  final root = jsonDecode(utf8.decode(source)) as Map<String, dynamic>;
  final fields = _assetContainer(root);
  final raw = fields['assets'];
  final assets = switch (raw) {
    null => <Object?>[],
    List() => List<Object?>.of(raw.cast<Object?>()),
    _ => throw const FormatException('Invalid assets declaration'),
  };
  final removed = <String>{};
  final kept = <Object?>[];
  for (final asset in assets) {
    if (!_isExpressionOf(asset, label)) {
      kept.add(asset);
      continue;
    }
    final uri = (asset as Map)['uri'];
    final old = uri is String ? characterOfflinePathForReference(uri) : null;
    if (old != null) removed.add(old);
  }
  if (path != null) {
    kept.add(<String, Object?>{
      'type': 'emotion',
      'name': label,
      'ext': characterOfflineImageExtension(path),
      'uri': 'embeded://$path',
    });
  }
  if (removed.isEmpty && path == null) {
    return (bytes: source, removedPaths: const {});
  }
  if (kept.isEmpty) {
    fields.remove('assets');
  } else {
    fields['assets'] = kept;
  }
  final bytes = Uint8List.fromList(utf8.encode(jsonEncode(root)));
  if (bytes.length > maxCardDocumentBytes) {
    throw const FormatException('Character document too large');
  }
  return (bytes: bytes, removedPaths: Set.unmodifiable(removed));
}

bool _isExpressionOf(Object? asset, String label) {
  if (asset is! Map) return false;
  final type = asset['type'];
  final name = asset['name'];
  return type is String &&
      _expressionAssetTypes.contains(type.toLowerCase()) &&
      name is String &&
      normalizeCharacterExpression(name) == label;
}

/// 素材声明所在层：原生 NyxCard 与 V1 在根，V2/V3 在 data。
Map<String, dynamic> _assetContainer(Map<String, dynamic> root) {
  if (isNyxCardDocument(root)) return root;
  return switch (root['spec']) {
    'chara_card_v2' || 'chara_card_v3' => root['data'] as Map<String, dynamic>,
    _ => root,
  };
}
