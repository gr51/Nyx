// 弹出翻译目标语言选择，默认项跟随上次选择或系统语言区域，并给出翻译失败的提示文案。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';

import '../../domain/models/translation_language.dart';

/// 本次运行内记住上次选择；首次按系统语言区域推断。
TranslationLanguage? _lastLanguage;

TranslationLanguage defaultTranslationLanguage() {
  final remembered = _lastLanguage;
  if (remembered != null) return remembered;
  final locale = WidgetsBinding.instance.platformDispatcher.locale;
  return TranslationLanguages.fromLocale(
    languageCode: locale.languageCode,
    scriptCode: locale.scriptCode,
    countryCode: locale.countryCode,
  );
}

Future<TranslationLanguage?> pickTranslationLanguage(
  BuildContext context,
) async {
  final selected = defaultTranslationLanguage();
  final picked = await showModalBottomSheet<TranslationLanguage>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, controller) => RadioGroup<TranslationLanguage>(
        groupValue: selected,
        onChanged: (value) => Navigator.of(context).pop(value),
        child: ListView(
          controller: controller,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Semantics(
                header: true,
                child: Text(
                  '翻译为',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            for (final language in TranslationLanguages.all)
              RadioListTile<TranslationLanguage>(
                key: Key('translation-language-${language.code}'),
                value: language,
                controlAffinity: ListTileControlAffinity.trailing,
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(language.label),
              ),
            SizedBox(height: MediaQuery.paddingOf(context).bottom + 12),
          ],
        ),
      ),
    ),
  );
  if (picked != null) _lastLanguage = picked;
  return picked;
}

String translationFailureText(ChatFailureKind kind) => switch (kind) {
  ChatFailureKind.notConfigured => '尚未选择模型，无法翻译。请先在模型配置中选择模型。',
  ChatFailureKind.connectionLoad => '无法读取模型配置，请重试。',
  ChatFailureKind.invalidConnection => '模型连接无效。检查接口地址、密钥和模型 ID。',
  ChatFailureKind.authentication => '模型服务拒绝了密钥，请检查连接配置。',
  ChatFailureKind.rateLimited => '请求过于频繁，请稍后再翻译。',
  ChatFailureKind.timeout => '翻译超时，请重试。',
  ChatFailureKind.requestTooLarge => '内容过长，超出模型可处理的范围。',
  ChatFailureKind.length || ChatFailureKind.responseTooLarge => '译文过长被截断，未插入。',
  ChatFailureKind.contentFilter => '模型拦截了这段内容，未能翻译。',
  ChatFailureKind.emptyResponse => '模型没有返回译文，请重试。',
  _ => '翻译失败，请重试。',
};
