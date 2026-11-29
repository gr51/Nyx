// 在应用私有支持目录内读取并原子替换已保存的气泡规则。
import 'dart:convert';

import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/custom_bubble_style.dart';
import '../../domain/repositories/custom_style_repository.dart';

final class LocalCustomStyleRepository implements CustomStyleRepository {
  const LocalCustomStyleRepository({
    this.file = const AtomicDocumentFile(
      fileName: fileName,
      maxBytes: CustomStyleDocument.maxSourceLength,
      documentsDirectory: getApplicationSupportDirectory,
    ),
  });

  static const fileName = 'nyx-custom-bubble-v1.css';
  final AtomicDocumentFile file;

  @override
  Future<CustomStyleDocument> load() async {
    final bytes = await file.read();
    return bytes == null
        ? CustomStyleDocument.empty
        : CustomStyleDocument.parse(ascii.decode(bytes));
  }

  @override
  Future<void> save(CustomStyleDocument document) => file.exclusive(() async {
    // 空源文档同样走原子替换，不会在写入前删除已有样式。
    await file.replace(
      expected: await file.read(),
      next: ascii.encode(document.source),
    );
  });
}
