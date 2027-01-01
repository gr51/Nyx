// 核对会话身份和已启用的快捷短语后，把短语插入草稿选区或末尾，绝不发送。
import 'package:material_ui/material_ui.dart';

import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';

abstract final class ChatQuickPhraseDraftActions {
  static Future<bool> insert({
    required ChatViewModel model,
    required ChatSessionSettingsToken token,
    required TextEditingController controller,
    required String phraseId,
  }) async {
    bool current() =>
        model.isSettingsCurrent(token) &&
        !model.loading &&
        !model.loadFailed &&
        model.currentSession!.resources.quickPhraseIds.contains(phraseId);
    final repository = model.resources;
    if (repository == null || !current()) return false;
    try {
      final catalog = await repository.load();
      if (!current()) return false;
      for (final plugin in catalog.quickPhrases) {
        if (plugin.id != phraseId) continue;
        final value = controller.value;
        final selection = value.selection;
        final valid = selection.isValid && selection.end <= value.text.length;
        final start = valid ? selection.start : value.text.length;
        final end = valid ? selection.end : value.text.length;
        controller.value = TextEditingValue(
          text: value.text.replaceRange(start, end, plugin.text),
          selection: TextSelection.collapsed(
            offset: start + plugin.text.length,
          ),
        );
        // The real page listener follows the same path as typing. Keep the
        // explicit sync for callers whose controller has no listener.
        if (current()) model.setDraft(controller.text);
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }
}
