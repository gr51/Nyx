// 经 Nyx 公开角色文档端口映射 Tavern Helper 脚本树，兼容结构不进入通用会话宿主。
import 'dart:convert';

import 'package:nyx/features/library/domain/services/character_script_inventory.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

/// 将兼容脚本操作适配到角色文档端口。
final class TavernCharacterScriptOwner
    implements NyxPluginScriptPorts, NyxPluginScriptMetadataPorts {
  TavernCharacterScriptOwner({required this.documents});

  final NyxPluginCharacterDocumentPorts Function() documents;

  @override
  bool get scriptOwnerAvailable => documents().characterDocumentsAvailable;

  @override
  Future<Map<String, Object?>> readScript(
    NyxPluginAccess access,
    String scriptId,
  ) => _forAccess(access).read(scriptId);

  @override
  Future<Map<String, Object?>> replaceScriptTrees(
    NyxPluginAccess access,
    String scriptId,
    List<Object?> trees,
  ) => _forAccess(access).replace(scriptId, trees);

  @override
  Future<Map<String, Object?>> replaceScriptInfo(
    NyxPluginAccess access,
    String scriptId,
    String info,
  ) => _forAccess(access).setInfo(scriptId, info);

  TavernCharacterScripts _forAccess(NyxPluginAccess access) =>
      TavernCharacterScripts._(
        () => documents().readCharacterDocument(access, 'current'),
        (id, content, {required expected}) => documents()
            .replaceCharacterDocument(access, id, content, expected: expected),
      );
}

/// 酒馆助手通过当前插件的 SDK 租约解释脚本树，完整文档写入沿用宿主 CAS。
final class TavernCharacterScripts {
  TavernCharacterScripts(NyxPluginCharacterDocuments documents)
    : this._(documents.read, documents.replace);

  TavernCharacterScripts._(this._readDocument, this._replaceDocument);

  final Future<NyxPluginCharacterDocument?> Function() _readDocument;
  final Future<Map<String, Object?>> Function(
    String characterId,
    Map<String, Object?> content, {
    required Map<String, Object?> expected,
  })
  _replaceDocument;

  Future<Map<String, Object?>> read(String scriptId) async {
    final document = await _read();
    final inventory = CharacterScriptInventory.extract(
      document.content,
      cardId: document.characterId,
    );
    final script = _script(inventory, scriptId);
    return {
      'id': script.identity.externalId,
      'name': script.name,
      'info': script.metadata['info'] ?? '',
      'trees': [for (final entry in inventory.entries) entry.metadata],
    };
  }

  Future<Map<String, Object?>> replace(String scriptId, List<Object?> trees) async {
    // 在第一次 await 前冻结输入；后台脚本不能在等待文档期间改变树或 CAS 内容。
    final snapshot = jsonDecode(jsonEncode(trees)) as List<Object?>;
    final document = await _read();
    final inventory = CharacterScriptInventory.extract(
      document.content,
      cardId: document.characterId,
    );
    _script(inventory, scriptId);
    return _replace(document, snapshot);
  }

  Future<Map<String, Object?>> setInfo(String scriptId, String info) async {
    final document = await _read();
    final inventory = CharacterScriptInventory.extract(
      document.content,
      cardId: document.characterId,
    );
    _script(inventory, scriptId);
    Map<String, Object?> change(Map<String, Object?> entry) => {
      ...entry,
      if (entry['id'] == scriptId) 'info': info,
      if (entry['scripts'] case final List<Object?> nested)
        'scripts': [
          for (final child in nested)
            if (child is Map<String, Object?>) change(child) else child,
        ],
    };
    final trees = [
      for (final entry in inventory.entries) change(entry.metadata),
    ];
    // 同一次完整文档 CAS 必须使用读取该脚本时的基线，不能重读后覆盖并发修改。
    await _replace(document, trees);
    return {'id': scriptId, 'info': info};
  }

  Future<Map<String, Object?>> _replace(
    NyxPluginCharacterDocument document,
    List<Object?> snapshot,
  ) async {
    final next = jsonDecode(jsonEncode(document.content));
    if (next is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    final fields = switch ((next['format'], next['spec'])) {
      ('nyxcard', _) => next['card'],
      (_, 'chara_card_v2' || 'chara_card_v3') => next['data'],
      _ => next,
    };
    if (fields is! Map<String, Object?>) {
      throw const FormatException('角色文档无效');
    }
    final extensions = fields['extensions'];
    if (extensions is! Map<String, Object?>) {
      throw const FormatException('角色脚本结构无效');
    }
    final helper = extensions['tavern_helper'];
    if (helper is Map<String, Object?>) {
      helper['scripts'] = snapshot;
    } else if (helper is List<Object?>) {
      // 与库存读取器保持一致，兼容旧的键值对设置且保留其余未知设置。
      var replaced = false;
      for (var index = 0; index < helper.length; index++) {
        final pair = helper[index];
        if (pair is List<Object?> &&
            pair.length == 2 &&
            pair.first == 'scripts') {
          helper[index] = ['scripts', snapshot];
          replaced = true;
          break;
        }
      }
      if (!replaced) helper.add(['scripts', snapshot]);
    } else {
      throw const FormatException('角色脚本结构无效');
    }
    // 完整替换不强制保留调用脚本，但必须在发布前校验新树的类型、ID 和预算。
    final validated = CharacterScriptInventory.extract(
      next,
      cardId: document.characterId,
    );
    final saved = await _replaceDocument(
      document.characterId,
      next,
      expected: document.content,
    );
    return {
      'ok': true,
      'id': saved['id'],
      'trees': [for (final entry in validated.entries) entry.metadata],
    };
  }

  Future<NyxPluginCharacterDocument> _read() async {
    final document = await _readDocument();
    if (document == null) throw StateError('角色文档不存在');
    return document;
  }

  CharacterScript _script(CharacterScriptInventory inventory, String id) {
    if (id.isEmpty) throw ArgumentError('脚本标识不能为空');
    final script = inventory.scripts
        .where((item) => item.identity.externalId == id)
        .singleOrNull;
    if (script == null) throw StateError('脚本不存在');
    return script;
  }
}
