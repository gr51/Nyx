// 将智能导入各层的失败归为简短中文原因，绝不展示文件正文或底层异常。
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';

import '../../domain/models/smart_import_detection.dart';

String smartImportReadFailure(Object failure, {String? fileName}) => switch (failure) {
  LocalDocumentTooLarge() => '文件或图片尺寸超出限制，请选择较小的文件。',
  SmartImportException(:final issue) => switch (issue) {
    SmartImportIssue.unreadable => '无法读取文件，请重新选择。',
    SmartImportIssue.tooLarge => '文件或图片尺寸超出限制，请选择较小的文件。',
    SmartImportIssue.unsupported => _isTpg(fileName)
        ? '不支持 TPG 文件。' : '不是可识别的导入文件。',
    SmartImportIssue.pngWithoutCard => '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。',
    SmartImportIssue.unrelatedZip => '这个 ZIP 不是角色卡包或插件包。',
  },
  CharacterImportException(:final issue) => switch (issue) {
    CharacterImportIssue.unsupported => '请选择 PNG、JSON、CHARX 或 NyxCard 角色卡。',
    CharacterImportIssue.missingCardMetadata => '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。',
    CharacterImportIssue.invalidCard => '角色资料不完整或无法读取，请重新导出角色卡。',
    CharacterImportIssue.invalidPortrait => '图片损坏或不是有效的 PNG，请换一张图片。',
    CharacterImportIssue.fileTooLarge => '文件或图片尺寸超出限制，请选择较小的文件。',
    CharacterImportIssue.unreadableFile => '无法读取文件，请重新选择。',
  },
  ResourceImportException(:final issue) => switch (issue) {
    ResourceImportIssue.unreadable => '无法读取这个文件。',
    ResourceImportIssue.unrecognized => '不是可识别的资源文件。',
    ResourceImportIssue.tooLarge => '资源内容超出限制。',
  },
  QuickPhraseExchangeException(:final issue) => switch (issue) {
    QuickPhraseExchangeIssue.unsafe => '短语含命令、宏或自动执行设置。',
    QuickPhraseExchangeIssue.tooLarge => '短语文件超出限制。',
    QuickPhraseExchangeIssue.invalid || QuickPhraseExchangeIssue.unsupported ||
    QuickPhraseExchangeIssue.unreadable => '不是受支持的纯文本短语文件。',
  },
  ResourceCatalogException(:final issue) => switch (issue) {
    ResourceCatalogIssue.tooLarge => '资源数量或内容超出限制，请减少选择。',
    ResourceCatalogIssue.conflict => '目录已变化，请取消并重新导入。',
    ResourceCatalogIssue.load => '无法读取资源目录，请重试。',
    ResourceCatalogIssue.corrupt || ResourceCatalogIssue.invalid ||
    ResourceCatalogIssue.unsupported => '不是可识别的资源包文件。',
    ResourceCatalogIssue.save => '无法导入，预览已保留，请重试。',
  },
  _ => '无法读取文件，请重新选择。',
};

String smartImportSaveFailure(Object failure, SmartImportKind kind) {
  if (kind == SmartImportKind.character) {
    return '无法保存角色卡，请检查设备存储后重试。';
  }
  return switch (failure) {
    ResourceCatalogException(issue: ResourceCatalogIssue.conflict) =>
      '目录已变化，请取消并重新导入。',
    ResourceCatalogException(issue: ResourceCatalogIssue.tooLarge) =>
      '资源数量或内容超出限制，请减少选择。',
    _ => '无法导入，预览已保留，请重试。',
  };
}

bool _isTpg(String? fileName) => fileName != null && fileName.length >= 4 &&
    fileName.substring(fileName.length - 4).toLowerCase() == '.tpg';
