// 扫描有界文本中的宿主能力线索，不求值、不跟随导入，不保存源码片段。
import '../../domain/models/st_extension_diagnosis.dart';

abstract final class StExtensionSourceScanner {
  static const _symbols = <String, StExtensionCapability>{
    'document': StExtensionCapability.dom,
    'querySelector': StExtensionCapability.dom,
    'querySelectorAll': StExtensionCapability.dom,
    'getElementById': StExtensionCapability.dom,
    'createElement': StExtensionCapability.dom,
    'MutationObserver': StExtensionCapability.dom,
    'innerHTML': StExtensionCapability.dom,
    'fetch': StExtensionCapability.network,
    'XMLHttpRequest': StExtensionCapability.network,
    'WebSocket': StExtensionCapability.network,
    'EventSource': StExtensionCapability.network,
    'sendBeacon': StExtensionCapability.network,
    'doExtrasFetch': StExtensionCapability.network,
    'getApiUrl': StExtensionCapability.nodeEndpoint,
    'axios': StExtensionCapability.network,
    'SillyTavern': StExtensionCapability.stContext,
    'getContext': StExtensionCapability.stContext,
    'eventSource': StExtensionCapability.events,
    'event_types': StExtensionCapability.events,
    'eventTypes': StExtensionCapability.events,
    'generate': StExtensionCapability.generation,
    'generateQuietPrompt': StExtensionCapability.generation,
    'generateRaw': StExtensionCapability.generation,
    'setExtensionPrompt': StExtensionCapability.promptInjection,
    'extensionPrompts': StExtensionCapability.promptInjection,
    'SlashCommandParser': StExtensionCapability.slashCommands,
    'registerSlashCommand': StExtensionCapability.slashCommands,
    'extension_settings': StExtensionCapability.settings,
    'extensionSettings': StExtensionCapability.settings,
    'saveSettingsDebounced': StExtensionCapability.settings,
    'world_info': StExtensionCapability.worldInfo,
    'worldInfo': StExtensionCapability.worldInfo,
    'loadWorldInfo': StExtensionCapability.worldInfo,
    'saveWorldInfo': StExtensionCapability.worldInfo,
    'chat': StExtensionCapability.chatAccess,
    'chatMetadata': StExtensionCapability.chatAccess,
    'saveChat': StExtensionCapability.chatAccess,
    'addOneMessage': StExtensionCapability.chatAccess,
    'writeExtensionField': StExtensionCapability.chatAccess,
    'substituteParams': StExtensionCapability.macros,
    'macros': StExtensionCapability.macros,
    'messageFormatting': StExtensionCapability.templates,
    'renderExtensionTemplateAsync': StExtensionCapability.templates,
    'tokenizers': StExtensionCapability.tokenizers,
    'eval': StExtensionCapability.dynamicCode,
    'Function': StExtensionCapability.dynamicCode,
  };

  static final _remoteResource = RegExp(
    r'''(?:\b(?:src|href)\s*=\s*['"]?|\burl\(\s*['"]?|@import\s+['"])(?:https?:)?//''',
    caseSensitive: false,
  );
  static final _jqueryUse = RegExp(r'\s*[.(]');
  static final _jqueryRequest = RegExp(
    r'\s*\.\s*(?:ajax|get|post|getJSON|getScript)\s*\(',
  );

  static Set<StExtensionCapability> scan(String text, String suffix) {
    final found = <StExtensionCapability>{};
    if (suffix == 'html' || suffix == 'htm' || suffix == 'css') {
      found.add(StExtensionCapability.dom);
      if (_remoteResource.hasMatch(text)) {
        found.add(StExtensionCapability.network);
      }
      if (suffix == 'css') {
        return found;
      }
    }
    var i = 0;
    while (i < text.length) {
      final char = text.codeUnitAt(i++);
      if (char == 47 && i < text.length) {
        final next = text.codeUnitAt(i);
        if (next == 47) {
          while (i < text.length &&
              text.codeUnitAt(i) != 10 &&
              text.codeUnitAt(i) != 13) {
            i++;
          }
          continue;
        }
        if (next == 42) {
          final end = text.indexOf('*/', i + 1);
          i = end < 0 ? text.length : end + 2;
          continue;
        }
      }
      if (char == 34 || char == 39 || char == 96) {
        // 仅检查字面量前缀。插值、转义拼接等动态目标不作解析。
        if (text.startsWith('/api/', i)) {
          found.addAll({
            StExtensionCapability.network,
            StExtensionCapability.nodeEndpoint,
          });
        } else if (text.startsWith('https://', i) ||
            text.startsWith('http://', i) ||
            text.startsWith('//', i) ||
            text.startsWith('wss://', i) ||
            text.startsWith('ws://', i)) {
          found.add(StExtensionCapability.network);
        }
        while (i < text.length) {
          final c = text.codeUnitAt(i++);
          if (c == char) {
            break;
          }
          if (c == 92 && i < text.length) {
            i++;
          } else if (char == 96 &&
              c == 36 &&
              i < text.length &&
              text.codeUnitAt(i) == 123) {
            found.add(StExtensionCapability.dynamicCode);
          }
        }
        continue;
      }
      if (_word(char)) {
        final start = i - 1;
        while (i < text.length && _word(text.codeUnitAt(i))) {
          i++;
        }
        if (i - start > 32) {
          continue;
        }
        final word = text.substring(start, i);
        final capability = _symbols[word];
        if (capability != null) {
          found.add(capability);
        }
        if ((word == r'$' || word == 'jQuery') &&
            _jqueryUse.matchAsPrefix(text, i) != null) {
          found.add(StExtensionCapability.jquery);
          if (_jqueryRequest.matchAsPrefix(text, i) != null) {
            found.add(StExtensionCapability.network);
          }
        }
      }
    }
    return found;
  }

  static bool _word(int c) =>
      (c >= 65 && c <= 90) ||
      (c >= 97 && c <= 122) ||
      (c >= 48 && c <= 57) ||
      c == 95 ||
      c == 36;
}
