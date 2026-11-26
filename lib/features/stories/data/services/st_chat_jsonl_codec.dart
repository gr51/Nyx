// 按字节逐行读写 ST JSONL，预检大小与 JSON 深度并报告物理错行，保留所有合法未知字段。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/chat_transfer_failure.dart';
import '../models/st_chat_document.dart';
import 'st_chat_wire_value.dart';

abstract final class StChatJsonlCodec {
  static StChatDocument decode(List<int> bytes) {
    if (bytes.length > StChatWireLimits.maxBytes) {
      _fail(ChatTransferIssue.tooLarge);
    }
    StChatHeader? header;
    final messages = <StChatMessage>[];
    var start = 0;
    var lineNumber = 1;
    // A terminal LF closes its preceding line; it does not add an empty line.
    for (var offset = 0; offset <= bytes.length; offset++) {
      if (offset < bytes.length && (bytes[offset] < 0 || bytes[offset] > 255)) {
        _fail(ChatTransferIssue.malformed, lineNumber);
      }
      if (offset < bytes.length && bytes[offset] != 10) {
        if (offset - start >= StChatWireLimits.maxLineBytes) {
          _fail(ChatTransferIssue.tooLarge, lineNumber);
        }
        continue;
      }
      if (offset == bytes.length && start == offset) {
        break;
      }
      if (lineNumber > StChatWireLimits.maxLines) {
        _fail(ChatTransferIssue.tooLarge, lineNumber);
      }
      try {
        var line = utf8.decode(bytes.sublist(start, offset), allowMalformed: false);
        if (lineNumber == 1 && line.startsWith('\uFEFF')) {
          line = line.substring(1);
        }
        if (line.trim().isNotEmpty) {
          _checkDepth(line, lineNumber);
          final value = jsonDecode(line);
          if (value is! Map<String, Object?>) {
            _fail(ChatTransferIssue.malformed, lineNumber);
          }
          if (header == null) {
            // Validate here so header errors retain their original line number.
            header = StChatHeader.fromJson(value, sourceLineNumber: lineNumber);
          } else {
            if (messages.length >= StChatWireLimits.maxMessages) {
              _fail(ChatTransferIssue.tooLarge, lineNumber);
            }
            messages.add(StChatMessage.fromJson(value, sourceLineNumber: lineNumber));
          }
        }
      } on ChatTransferFailure catch (failure) {
        throw ChatTransferFailure(failure.issue, lineNumber: lineNumber);
      } on FormatException {
        _fail(ChatTransferIssue.malformed, lineNumber);
      }
      start = offset + 1;
      lineNumber++;
    }
    if (header == null || messages.isEmpty) {
      _fail(ChatTransferIssue.unsupported);
    }
    return StChatDocument(header: header, messages: messages);
  }

  static Uint8List encode(StChatDocument document) {
    final output = _BoundedJsonlBytes();
    void add(Map<String, Object?> row, int lineNumber) {
      output.beginLine(lineNumber);
      final encoder = JsonUtf8Encoder().startChunkedConversion(output);
      encoder.add(row);
      encoder.close();
      output.endLine();
    }

    add(document.header.fields, 1);
    for (var index = 0; index < document.messages.length; index++) {
      add(document.messages[index].fields, index + 2);
    }
    return output.bytes.takeBytes();
  }

  /// Count containers before jsonDecode can recurse. Braces in strings and
  /// escaped quotes do not affect depth. jsonDecode validates the grammar.
  static void _checkDepth(String source, int lineNumber) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (final unit in source.codeUnits) {
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (unit == 92) {
          escaped = true;
        } else if (unit == 34) {
          inString = false;
        }
      } else if (unit == 34) {
        inString = true;
      } else if (unit == 123 || unit == 91) {
        if (++depth > StChatWireLimits.maxDepth) {
          _fail(ChatTransferIssue.tooLarge, lineNumber);
        }
      } else if (unit == 125 || unit == 93) {
        if (--depth < 0) {
          _fail(ChatTransferIssue.malformed, lineNumber);
        }
      }
    }
  }

  static Never _fail(ChatTransferIssue issue, [int? lineNumber]) =>
      throw ChatTransferFailure(issue, lineNumber: lineNumber);
}

final class _BoundedJsonlBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  var _lineBytes = 0;
  var _lineNumber = 1;

  void beginLine(int lineNumber) {
    _lineNumber = lineNumber;
    _lineBytes = 0;
  }

  @override
  void add(List<int> data) {
    if (_lineBytes + data.length > StChatWireLimits.maxLineBytes ||
        bytes.length + data.length > StChatWireLimits.maxBytes) {
      throw ChatTransferFailure(ChatTransferIssue.tooLarge, lineNumber: _lineNumber);
    }
    _lineBytes += data.length;
    bytes.add(data);
  }

  void endLine() {
    if (bytes.length >= StChatWireLimits.maxBytes) {
      throw ChatTransferFailure(ChatTransferIssue.tooLarge, lineNumber: _lineNumber);
    }
    bytes.addByte(10);
  }

  @override
  void close() {}
}
