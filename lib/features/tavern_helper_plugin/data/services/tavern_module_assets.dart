// 提供 Nyx 自有酒馆 ESM 门面资源与固定别名，摘要由发布的源码字节计算。
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../../../core/platform/compatibility/compatibility_script_assets.dart';

abstract final class TavernModuleAssets {
  static final List<CompatibilityScriptAsset> assets = List.unmodifiable([
    _asset('script', '/script.js', _script),
    _asset('world-info', '/scripts/world-info.js', _worldInfo),
    _asset('user', '/scripts/user.js', _user),
  ]);

  static CompatibilityScriptAsset _asset(
    String name,
    String alias,
    String source,
  ) {
    final bytes = Uint8List.fromList(utf8.encode(source));
    return CompatibilityScriptAsset.reviewed(
      name: 'nyx/$name.js',
      mime: compatibilityScriptAssetMime,
      version: '1.0.0',
      licenseId: 'Proprietary',
      sha256Hex: sha256.convert(bytes).toString(),
      bytes: bytes,
      aliases: [alias],
    );
  }

  static const _registry = r'''
// 每次调用从当前文档或父页选择仍存活的插件门面，模块缓存不持有作者文档租约。
function currentTavernFacade() {
  let facade = globalThis.__nyxTavernModules;
  if (facade?.isLive?.()) return facade;
  try {
    facade = globalThis.parent?.__nyxTavernModules;
    if (facade?.isLive?.()) return facade;
  } catch (_) {}
  throw Object.assign(Error('unavailable'), {code: 'unavailable'});
}
''';

  static const _script =
      '$_registry'
      r'''
export function isGenerating() { return currentTavernFacade().isGenerating(); }
export let isChatSaving = false;
function refreshSaving() {
  try { isChatSaving = currentTavernFacade().isChatSaving; }
  catch (_) { isChatSaving = false; }
}
refreshSaving();
globalThis.addEventListener('nyx:tavern:modules', refreshSaving);
globalThis.addEventListener('pagehide', () => {
  globalThis.removeEventListener('nyx:tavern:modules', refreshSaving);
  isChatSaving = false;
}, {once: true});
''';

  static const _worldInfo =
      '$_registry'
      r'''
export function convertCharacterBook(book) { return currentTavernFacade().convertCharacterBook(book); }
''';

  static const _user =
      '$_registry'
      r'''
export function getCurrentUserHandle() { return currentTavernFacade().getCurrentUserHandle(); }
''';
}
