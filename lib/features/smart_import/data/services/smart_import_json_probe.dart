// 适配公共 JSON 根标记扫描到智能导入异常分类。
import 'dart:typed_data';

import 'package:nyx/core/import/json_format_probe.dart';

import '../../domain/models/smart_import_detection.dart';

typedef SmartJsonMarkers = JsonFormatMarkers;

SmartJsonMarkers probeSmartJson(Uint8List bytes) {
  try {
    return probeJsonFormat(bytes);
  } on JsonFormatProbeException catch (error) {
    throw SmartImportException(
      error.issue == JsonFormatProbeIssue.tooLarge
          ? SmartImportIssue.tooLarge
          : SmartImportIssue.unreadable,
    );
  }
}
