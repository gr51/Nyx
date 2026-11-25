// 严格映射独立背景默认文档与会话引用，拒绝重复键、路径和未知版本。
import 'dart:convert';
import 'dart:typed_data';

import '../../domain/models/background_image.dart';

abstract final class BackgroundImageMapper {
  static const maxDocumentBytes = 1024;
  static Map<String, Object?> encodeSelection(
    BackgroundImageSelection selection,
  ) => {'assetId': selection.asset?.id};
  static BackgroundImageSelection readSelection(Object? value) {
    if (value is! Map || value.length != 1 || !value.containsKey('assetId')) {
      throw const FormatException('Invalid background selection');
    }
    final id = value['assetId'];
    if (id == null) return const BackgroundImageSelection.none();
    if (id is! String) {
      throw const FormatException('Invalid background identity');
    }
    return BackgroundImageSelection.image(BackgroundImageRef(id));
  }

  static Uint8List encodeDefault(BackgroundImageSelection selection) =>
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({'version': 1, 'selection': encodeSelection(selection)}),
        ),
      );
  static BackgroundImageSelection decodeDefault(Uint8List? bytes) {
    if (bytes == null) return const BackgroundImageSelection.none();
    if (bytes.length > maxDocumentBytes) {
      throw const FormatException('Oversized background document');
    }
    final seen = <String>{};
    final value = jsonDecode(
      utf8.decode(bytes),
      reviver: (key, value) {
        if (key != null &&
            (key is! String ||
                !const {'version', 'selection', 'assetId'}.contains(key) ||
                !seen.add(key))) {
          throw const FormatException('Unknown or duplicate background field');
        }
        return value;
      },
    );
    if (value is! Map ||
        value.length != 2 ||
        value['version'] is! int ||
        value['version'] != 1 ||
        !value.containsKey('selection')) {
      throw const FormatException('Unsupported background document');
    }
    return readSelection(value['selection']);
  }
}
