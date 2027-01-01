// 管理当前会话备注的独立草稿和显式保存，不在输入时修改会话。
import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import '../../domain/models/chat_session_note.dart';

final class ChatSessionNoteViewModel extends ChangeNotifier {
  ChatSessionNoteViewModel(this.initial)
      : enabled = initial.enabled, text = initial.text,
        depthText = '${initial.depth}', role = initial.role;
  final ChatSessionNote initial;
  bool enabled;
  String text;
  String depthText;
  PromptRole role;
  bool _saving = false;
  String? error;
  bool _disposed = false;
  ChatSessionNote? _saved;

  /// 仅在草稿通过校验且保存 I/O 进行期间为 true。
  bool get saving => _saving;

  bool get hasChanges => enabled != (_saved ?? initial).enabled ||
      text != (_saved ?? initial).text || depthText != '${(_saved ?? initial).depth}' ||
      role != (_saved ?? initial).role;

  void update({bool? enabled, String? text, String? depth, PromptRole? role}) {
    if (saving) return;
    this.enabled = enabled ?? this.enabled;
    this.text = text ?? this.text;
    depthText = depth ?? depthText;
    this.role = role ?? this.role;
    error = null;
    notifyListeners();
  }

  Future<bool> save(Future<String?> Function(ChatSessionNote) store) async {
    if (saving) return false;
    final depth = int.tryParse(depthText);
    final note = ChatSessionNote(enabled: enabled, text: text,
        depth: depth ?? -1, role: role);
    if (!note.valid) {
      error = '备注最多4096字，深度需为0–999的整数';
      notifyListeners();
      return false;
    }
    _saving = true;
    error = null;
    notifyListeners();
    String? failure;
    try {
      failure = await store(note);
    } catch (_) {
      failure = '备注未能保存，请重试';
    } finally {
      _saving = false;
    }
    if (_disposed) return false;
    error = failure;
    if (failure == null) _saved = note;
    notifyListeners();
    return failure == null;
  }

  @override
  void dispose() { _disposed = true; super.dispose(); }
}
