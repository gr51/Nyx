// 弹出翻译目标语言选择，默认项跟随上次选择或系统语言区域，并给出翻译失败的提示文案。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/models/chat_failure.dart';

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
                  NyxStrings.tr(context, '翻译为', 'Translate into'),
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

String translationFailureText(ChatFailureKind kind, [NyxStrings? s]) {
  String tr(String zh, String en) => s?.text(zh, en) ?? zh;
  return switch (kind) {
    ChatFailureKind.notConfigured => tr(
      '尚未选择模型，无法翻译。请先在模型配置中选择模型。',
      'No model selected. Choose a model in Model Settings before translating.',
    ),
    ChatFailureKind.connectionLoad => tr(
      '无法读取模型配置，请重试。',
      'Could not load model settings. Please try again.',
    ),
    ChatFailureKind.invalidConnection => tr(
      '模型连接无效。检查接口地址、密钥和模型 ID。',
      'Invalid model connection. Check the endpoint, API key, and model ID.',
    ),
    ChatFailureKind.authentication => tr(
      '模型服务拒绝了密钥，请检查连接配置。',
      'The model service rejected the API key. Check your connection settings.',
    ),
    ChatFailureKind.rateLimited => tr(
      '请求过于频繁，请稍后再翻译。',
      'Too many requests. Please try translating again later.',
    ),
    ChatFailureKind.timeout => tr('翻译超时，请重试。', 'Translation timed out. Please try again.'),
    ChatFailureKind.requestTooLarge => tr(
      '内容过长，超出模型可处理的范围。',
      'The content is too long for the model to process.',
    ),
    ChatFailureKind.length || ChatFailureKind.responseTooLarge => tr(
      '译文过长被截断，未插入。',
      'The translation was too long and was truncated, so it was not inserted.',
    ),
    ChatFailureKind.contentFilter => tr(
      '模型拦截了这段内容，未能翻译。',
      'The model blocked this content and could not translate it.',
    ),
    ChatFailureKind.emptyResponse => tr(
      '模型没有返回译文，请重试。',
      'The model returned no translation. Please try again.',
    ),
    _ => tr('翻译失败，请重试。', 'Translation failed. Please try again.'),
  };
}
