// 有界扫描 JSON 根对象的格式标记，不反序列化模型配置或聊天正文。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/smart_import_detection.dart';

typedef SmartJsonMarkers = ({bool hasFormat, String? format, String? spec, bool chatHeader});

SmartJsonMarkers probeSmartJson(Uint8List bytes) {
  var depth = 0;
  var rootObject = false;
  var expectingKey = false;
  String? key;
  String? spec;
  var userName = false;
  var characterName = false;
  var chatMetadata = false;
  var hasFormat = false;
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte == 0x22) {
      final start = i;
      var ended = false;
      while (++i < bytes.length) {
        if (bytes[i] == 0x5c) {
          i++;
        } else if (bytes[i] == 0x22) {
          ended = true;
          break;
        }
      }
      if (!ended) {
        break;
      }
      if (depth != 1 || !rootObject) {
        continue;
      }
      String? token;
      if (i - start <= 256 && (expectingKey || key == 'format' || key == 'spec')) {
        try {
          token = jsonDecode(utf8.decode(bytes.sublist(start, i + 1))) as String;
        } on FormatException {
          throw const SmartImportException(SmartImportIssue.unreadable);
        }
      }
      if (expectingKey) {
        key = token;
        hasFormat = hasFormat || key == 'format';
        expectingKey = false;
      } else {
        if (key == 'format') {
          return (hasFormat: true, format: token, spec: spec, chatHeader: false);
        }
        if (key == 'spec') {
          spec = token;
        }
        if (key == 'user_name') {
          userName = true;
        }
        if (key == 'character_name') {
          characterName = true;
        }
        key = null;
      }
    } else if (byte == 0x7b || byte == 0x5b) {
      if (depth == 1 && rootObject && key == 'format') {
        return (hasFormat: true, format: null, spec: spec, chatHeader: false);
      }
      if (depth == 1 && rootObject && key == 'chat_metadata' && byte == 0x7b) {
        chatMetadata = true;
      }
      depth++;
      if (depth > 64) {
        throw const SmartImportException(SmartImportIssue.tooLarge);
      }
      if (depth == 1) {
        rootObject = byte == 0x7b;
        expectingKey = rootObject;
      }
    } else if (byte == 0x7d || byte == 0x5d) {
      depth--;
      if (depth <= 0) {
        break;
      }
    } else if (byte == 0x2c && depth == 1 && rootObject) {
      expectingKey = true;
      key = null;
    } else if (depth == 1 && rootObject && key == 'format' &&
        byte != 0x3a && byte != 9 && byte != 10 && byte != 13 && byte != 32) {
      return (hasFormat: true, format: null, spec: spec, chatHeader: false);
    }
  }
  return (hasFormat: hasFormat, format: null, spec: spec,
      chatHeader: userName && characterName && chatMetadata);
}
