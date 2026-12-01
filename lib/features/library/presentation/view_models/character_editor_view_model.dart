// 管理角色卡编辑表单与待保存头像，并在保存失败时保留原草稿。
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/services/opaque_id.dart';

import '../../domain/models/character_card.dart';
import '../../domain/models/character_depth_prompt.dart';
import '../../domain/models/character_import_draft.dart';
import '../../domain/models/character_import_limits.dart';
import '../../domain/repositories/character_repository.dart';

enum CharacterField {
  name('角色名', 1, maxCardNameLength),
  description('描述', 5, maxCardLongFieldLength),
  personality('性格', 4, maxCardLongFieldLength),
  scenario('场景', 4),
  opening('开场白', 5, maxCardLongFieldLength),
  system('系统提示词', 5),
  postHistory('历史后提示词', 4),
  example('示例对话', 5),
  depthPrompt('深度提示词', 4),
  depth('深度', 1, 3),
  notes('创作者备注', 4),
  creator('创作者', 1, maxCardLabelLength),
  version('版本', 1, maxCardLabelLength);

  const CharacterField(this.label, this.lines, [this.limit = maxCardFieldLength]);
  final String label;
  final int lines;
  final int limit;
}

final class CharacterEditorViewModel extends ChangeNotifier {
  CharacterEditorViewModel(
    this.repository,
    CharacterCard? character, {
    Future<Uint8List?> Function()? pickPortrait,
  }) : _pickPortrait = pickPortrait,
       portraitPath = character?.source == TestCharacterSource.imported
           ? character?.portraitPath
           : null,
       original = character?.source == TestCharacterSource.imported ? character?.frozen() : null,
      _template = character?.frozen(),
      _id = character?.source == TestCharacterSource.imported ? character!.id : newOpaqueId(),
      role = character?.depthPrompt?.role ?? PromptRole.system {
    final name = character?.name ?? '';
    const copySuffix = ' 副本';
    final copyNameLength = name.length.clamp(
      0,
      maxCardNameLength - copySuffix.length,
    );
    _initial = [
      if (character?.source == TestCharacterSource.builtIn)
        '${name.substring(0, copyNameLength)}$copySuffix'
      else
        name,
      character?.description ?? '', character?.personality ?? '', character?.scenario ?? '',
      character?.openingMessage ?? '', character?.systemPrompt ?? '', character?.postHistoryInstructions ?? '',
      character?.messageExample ?? '', character?.depthPrompt?.prompt ?? '',
      '${character?.depthPrompt?.depth ?? CharacterDepthPrompt.defaultDepth}',
      character?.creatorNotes ?? '', character?.creator ?? '', character?.characterVersion ?? '',
    ];
    fields = { for (final field in CharacterField.values) field : _controller(_initial[field.index]) };
    greetings = [ for (final text in character?.alternateGreetings ?? const <String>[]) _controller(text) ];
  }

  final CharacterRepository repository;
  final Future<Uint8List?> Function()? _pickPortrait;
  final CharacterCard? original;

  /// 已保存的托管头像；副本不继承内置卡图片。
  final String? portraitPath;

  /// 本次编辑选中、尚未保存的头像。
  Uint8List? portrait;
  bool pickingPortrait = false;
  String? portraitError;

  /// 最近一次成功保存后仓库返回的角色。
  CharacterCard? saved;
  final CharacterCard? _template;
  final String _id;
  late final List<String> _initial;
  late final Map<CharacterField, TextEditingController> fields;
  late final List<TextEditingController> greetings;
  final _retired = <TextEditingController>[];
  PromptRole role;
  bool saving = false;
  bool _disposed = false;
  String? error;

  TextEditingController _controller(String text) => TextEditingController(text: text)..addListener(_changed);
  void _changed() { if (!_disposed) notifyListeners(); }
  String text(CharacterField field) => fields[field]!.text;
  bool get canEditPortrait =>
      _pickPortrait != null && repository is CharacterPortraitEditRepository;

  Future<void> choosePortrait() async {
    final pick = _pickPortrait;
    if (_disposed || saving || pickingPortrait || pick == null) return;
    pickingPortrait = true;
    portraitError = null;
    _changed();
    try {
      final bytes = await pick();
      if (_disposed) return;
      if (bytes != null) portrait = bytes;
    } on CharacterImportException catch (failure) {
      if (_disposed) return;
      portraitError = switch (failure.issue) {
        CharacterImportIssue.fileTooLarge => '图片尺寸超出限制，请选择较小的图片。',
        CharacterImportIssue.unreadableFile => '无法读取图片，请重新选择。',
        _ => '图片损坏或格式不受支持，请换一张图片。',
      };
    } on Exception {
      if (_disposed) return;
      portraitError = '无法读取图片，请重新选择。';
    } finally {
      if (!_disposed) {
        pickingPortrait = false;
        _changed();
      }
    }
  }

  bool get supportsDepthPrompt => original?.format != CharacterCardFormat.nyxCard;

  bool get hasChanges {
    final initialGreetings = _template?.alternateGreetings ?? const <String>[];
    return portrait != null ||
        CharacterField.values.any((field) => text(field) != _initial[field.index]) ||
        role != (_template?.depthPrompt?.role ?? PromptRole.system) ||
        greetings.length != initialGreetings.length ||
        Iterable<int>.generate(greetings.length).any((index) => greetings[index].text != initialGreetings[index]);
  }

  void addGreeting() {
    if (saving || greetings.length >= maxCardAlternateGreetings) return;
    greetings.add(_controller(''));
    _changed();
  }

  void removeGreeting(TextEditingController greeting) {
    if (saving || !greetings.remove(greeting)) return;
    greeting.removeListener(_changed);
    _retired.add(greeting);
    _changed();
  }

  void changeRole(PromptRole value) {
    if (_disposed || saving || role == value) return;
    role = value;
    _changed();
  }

  CharacterCard get value => CharacterCard(
    id: _id, name: text(CharacterField.name).trim(),
    description: text(CharacterField.description), personality: text(CharacterField.personality),
    scenario: text(CharacterField.scenario), openingMessage: text(CharacterField.opening),
    alternateGreetings: List.unmodifiable(greetings.map((item) => item.text)),
    systemPrompt: text(CharacterField.system), postHistoryInstructions: text(CharacterField.postHistory),
    messageExample: text(CharacterField.example), creatorNotes: text(CharacterField.notes),
    creator: text(CharacterField.creator).trim(), characterVersion: text(CharacterField.version).trim(),
    depthPrompt: text(CharacterField.depthPrompt).trim().isEmpty ? null : CharacterDepthPrompt(
      prompt: text(CharacterField.depthPrompt),
      depth: int.tryParse(text(CharacterField.depth).trim()) ?? -1,
      role: role,
    ),
    tags: _template?.tags ?? const [], source: TestCharacterSource.imported,
    format: original?.format ?? CharacterCardFormat.v3,
    hasLorebook: original?.hasLorebook ?? false,
  );

  Future<bool> save() async {
    if (_disposed || saving) return false;
    saving = true;
    error = null;
    _changed();
    try {
      final picked = portrait;
      final repository = this.repository;
      final result = picked != null &&
              repository is CharacterPortraitEditRepository
          ? await (repository as CharacterPortraitEditRepository)
              .saveCardWithPortrait(value, original: original, portrait: picked)
          : await repository.saveCard(value, original: original);
      saved = result.card;
      return !_disposed;
    } on CharacterSaveException catch (failure) {
      if (_disposed) return false;
      error = switch (failure.issue) {
        CharacterSaveIssue.conflict => '角色卡已更改。请重新打开后编辑。',
        CharacterSaveIssue.readOnly => '该角色卡为只读。',
        CharacterSaveIssue.invalidDraft => '角色卡字段无效或内容超出限制。',
        CharacterSaveIssue.unavailable => '无法读取原始角色卡。',
      };
    } on Exception {
      if (_disposed) return false;
      error = '无法保存角色卡，草稿仍保留。';
    } finally {
      if (!_disposed) {
        saving = false;
        _changed();
      }
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final controller in [...fields.values, ...greetings, ..._retired]) {
      controller.dispose();
    }
    super.dispose();
  }
}
