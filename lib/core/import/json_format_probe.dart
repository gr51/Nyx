// 有界扫描 JSON 根对象的格式标记，不反序列化正文，供各导入入口共用。
import 'dart:convert';
import 'dart:typed_data';

/// Nyx 原生导出聊天格式标识，供格式探测与聊天编解码共用。
const nyxChatExportFormat = 'nyx-chat';

enum JsonFormatProbeIssue { unreadable, tooLarge }

final class JsonFormatProbeException implements Exception {
  const JsonFormatProbeException(this.issue);

  final JsonFormatProbeIssue issue;
}

typedef JsonFormatMarkers = ({
  bool hasFormat,
  String? format,
  bool hasSpec,
  String? spec,
  bool chatHeader,
});

Uint8List stripUtf8Bom(Uint8List bytes) =>
    bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf
    ? Uint8List.sublistView(bytes, 3)
    : bytes;

JsonFormatMarkers probeJsonFormat(Uint8List bytes) {
  var depth = 0;
  var rootObject = false;
  var expectingKey = false;
  String? key;
  String? spec;
  String? format;
  var userName = false;
  var characterName = false;
  var chatMetadata = false;
  var hasFormat = false;
  var hasSpec = false;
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
      if (i - start <= 256 &&
          (expectingKey || key == 'format' || key == 'spec')) {
        try {
          token =
              jsonDecode(utf8.decode(bytes.sublist(start, i + 1))) as String;
        } on FormatException {
          throw const JsonFormatProbeException(JsonFormatProbeIssue.unreadable);
        }
      }
      if (expectingKey) {
        key = token;
        if (key == 'format') {
          if (hasFormat) {
            throw const JsonFormatProbeException(
              JsonFormatProbeIssue.unreadable,
            );
          }
          hasFormat = true;
        }
        if (key == 'spec') {
          if (hasSpec) {
            throw const JsonFormatProbeException(
              JsonFormatProbeIssue.unreadable,
            );
          }
          hasSpec = true;
        }
        expectingKey = false;
      } else {
        if (key == 'format') {
          format = token;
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
      if (depth == 1 && rootObject) {
        if (key == 'chat_metadata' && byte == 0x7b) {
          chatMetadata = true;
        }
        key = null;
      }
      depth++;
      if (depth > 64) {
        throw const JsonFormatProbeException(JsonFormatProbeIssue.tooLarge);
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
    } else if (depth == 1 &&
        rootObject &&
        byte != 0x3a &&
        byte != 9 &&
        byte != 10 &&
        byte != 13 &&
        byte != 32) {
      key = null;
    }
  }
  return (
    hasFormat: hasFormat,
    format: format,
    hasSpec: hasSpec,
    spec: spec,
    chatHeader: userName && characterName && chatMetadata,
  );
}
