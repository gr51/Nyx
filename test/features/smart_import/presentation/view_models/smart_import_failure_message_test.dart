// 钉住智能导入各类失败的中文短句，确保后缀提示有界且不泄漏底层异常。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/core/platform/local_documents.dart';
import 'package:nyx/features/chat_resources/domain/models/quick_phrase_exchange.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_import.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/smart_import/domain/models/smart_import_detection.dart';
import 'package:nyx/features/smart_import/presentation/view_models/smart_import_failure_message.dart';

void main() {
  test('智能识别与选择器失败使用固定原因', () {
    const messages = {
      SmartImportIssue.unreadable: '无法读取文件，请重新选择。',
      SmartImportIssue.tooLarge: '文件或图片尺寸超出限制，请选择较小的文件。',
      SmartImportIssue.unsupported: '不是可识别的导入文件。',
      SmartImportIssue.pngWithoutCard: '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。',
      SmartImportIssue.unrelatedZip: '这个 ZIP 不是角色卡包或插件包。',
    };
    expect(messages.keys, unorderedEquals(SmartImportIssue.values));
    for (final entry in messages.entries) {
      expect(smartImportReadFailure(SmartImportException(entry.key)), entry.value);
    }
    expect(smartImportReadFailure(const LocalDocumentTooLarge()),
        '文件或图片尺寸超出限制，请选择较小的文件。');
  });

  test('角色解析失败沿用角色入口的原因', () {
    const messages = {
      CharacterImportIssue.unsupported: '请选择 PNG、JSON 或 CHARX 角色卡。',
      CharacterImportIssue.missingCardMetadata: '这张 PNG 不含角色资料，请选择导出的 PNG 角色卡。',
      CharacterImportIssue.invalidCard: '角色资料不完整或无法读取，请重新导出角色卡。',
      CharacterImportIssue.invalidPortrait: '图片损坏或不是有效的 PNG，请换一张图片。',
      CharacterImportIssue.fileTooLarge: '文件或图片尺寸超出限制，请选择较小的文件。',
      CharacterImportIssue.unreadableFile: '无法读取文件，请重新选择。',
    };
    expect(messages.keys, unorderedEquals(CharacterImportIssue.values));
    for (final entry in messages.entries) {
      expect(smartImportReadFailure(CharacterImportException(entry.key)), entry.value);
    }
  });

  test('资源与纯文本短语失败各自保留分类', () {
    const resources = {
      ResourceImportIssue.unreadable: '无法读取这个文件。',
      ResourceImportIssue.unrecognized: '不是可识别的资源文件。',
      ResourceImportIssue.tooLarge: '资源内容超出限制。',
    };
    expect(resources.keys, unorderedEquals(ResourceImportIssue.values));
    for (final entry in resources.entries) {
      expect(smartImportReadFailure(ResourceImportException(entry.key)), entry.value);
    }
    const phrases = {
      QuickPhraseExchangeIssue.invalid: '不是受支持的纯文本短语文件。',
      QuickPhraseExchangeIssue.unsupported: '不是受支持的纯文本短语文件。',
      QuickPhraseExchangeIssue.tooLarge: '短语文件超出限制。',
      QuickPhraseExchangeIssue.unsafe: '短语含命令、宏或自动执行设置。',
      QuickPhraseExchangeIssue.unreadable: '不是受支持的纯文本短语文件。',
    };
    expect(phrases.keys, unorderedEquals(QuickPhraseExchangeIssue.values));
    for (final entry in phrases.entries) {
      expect(smartImportReadFailure(QuickPhraseExchangeException(entry.key)), entry.value);
    }
  });

  test('目录读取与预检失败保留修复入口', () {
    const messages = {
      ResourceCatalogIssue.load: '无法读取资源目录，请重试。',
      ResourceCatalogIssue.save: '无法导入，预览已保留，请重试。',
      ResourceCatalogIssue.corrupt: '不是可识别的资源包文件。',
      ResourceCatalogIssue.unsupported: '不是可识别的资源包文件。',
      ResourceCatalogIssue.invalid: '不是可识别的资源包文件。',
      ResourceCatalogIssue.tooLarge: '资源数量或内容超出限制，请减少选择。',
      ResourceCatalogIssue.conflict: '目录已变化，请取消并重新导入。',
    };
    expect(messages.keys, unorderedEquals(ResourceCatalogIssue.values));
    for (final entry in messages.entries) {
      expect(smartImportReadFailure(ResourceCatalogException(entry.key)), entry.value);
    }
  });

  test('TPG 仅改变未知格式提示，后缀大小写兼容且只读取有界尾部', () {
    const unsupported = SmartImportException(SmartImportIssue.unsupported);
    for (final name in [null, '', 'tpg', '.json', '角色.tpg.json']) {
      expect(smartImportReadFailure(unsupported, fileName: name),
          '不是可识别的导入文件。');
    }
    for (final name in ['.tpg', '角色.TpG', '${List.filled(4096, '角色').join()}.TPG']) {
      expect(smartImportReadFailure(unsupported, fileName: name), '不支持 TPG 文件。');
    }
    expect(smartImportReadFailure(
      const SmartImportException(SmartImportIssue.unreadable), fileName: '角色.tpg',
    ), '无法读取文件，请重新选择。');
  });

  test('保存阶段仅报告可恢复原因，角色落库失败不暴露异常', () {
    for (final issue in ResourceCatalogIssue.values) {
      final failure = ResourceCatalogException(issue);
      for (final kind in SmartImportKind.values) {
        if (kind == SmartImportKind.character) {
          expect(smartImportSaveFailure(failure, kind),
              '无法保存角色卡，请检查设备存储后重试。');
        } else {
          expect(smartImportSaveFailure(failure, kind), switch (issue) {
            ResourceCatalogIssue.conflict => '目录已变化，请取消并重新导入。',
            ResourceCatalogIssue.tooLarge => '资源数量或内容超出限制，请减少选择。',
            _ => '无法导入，预览已保留，请重试。',
          });
        }
      }
    }
    final secret = StateError('正文与密钥 https://private.invalid/key');
    expect(smartImportReadFailure(secret), '无法读取文件，请重新选择。');
    expect(smartImportSaveFailure(secret, SmartImportKind.character),
        '无法保存角色卡，请检查设备存储后重试。');
    expect(smartImportSaveFailure(secret, SmartImportKind.worldbook),
        '无法导入，预览已保留，请重试。');
  });
}
