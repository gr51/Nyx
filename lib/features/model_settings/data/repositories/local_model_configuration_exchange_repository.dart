// 经平台文档接口导入和导出无密钥模型配置，取消另存不视为失败。
import 'dart:convert';
import 'dart:typed_data';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/core/platform/local_document_save.dart';
import '../../domain/models/model_configuration.dart';
import '../../domain/repositories/model_configuration_exchange_repository.dart';
import '../services/model_configuration_exchange.dart';

final class LocalModelConfigurationExchangeRepository implements ModelConfigurationExchangeRepository {
  const LocalModelConfigurationExchangeRepository({this.pickFile = pickLocalFile, this.saveFile = saveLocalDocument});
  final PickLocalFile pickFile;
  final SaveLocalDocument saveFile;
  @override
  Future<ModelConfiguration?> pick() async {
    try {
      final file = await pickFile(extensions: const ['json'], maxBytes: ModelConfigurationExchange.maxBytes);
      return file == null ? null : ModelConfigurationExchange.parse(file.bytes);
    } on Exception {
      throw const ModelConfigurationExchangeException('无法导入。请检查文件格式、凭据字段或地址。');
    }
  }
  @override
  Future<void> export(ModelConfiguration configuration) async {
    try {
      final text = ModelConfigurationExchange.encode(configuration);
      await saveFile(suggestedName: 'nyx-model-configuration.json', mimeType: 'application/json', bytes: Uint8List.fromList(utf8.encode(text)));
    } on Exception {
      throw const ModelConfigurationExchangeException('无法导出。请检查配置地址或重试。');
    }
  }
}
