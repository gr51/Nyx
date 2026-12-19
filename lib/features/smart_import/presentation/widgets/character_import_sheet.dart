// 组装角色卡导入弹层，连接文件选择、草稿预览与确认保存流程。
import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/features/library/domain/models/character_import_draft.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';

import '../view_models/character_import_view_model.dart';
import 'character_import_preview.dart';
import 'smart_import_feedback.dart';
import 'smart_import_header.dart';
import 'smart_import_layout.dart';
import 'smart_import_preview.dart';
import 'smart_import_source.dart';

class CharacterImportSheet extends StatefulWidget {
  const CharacterImportSheet({
    super.key,
    required this.pickCard,
    required this.pickPortrait,
    required this.repository,
    this.afterSave,
  });

  final Future<CharacterImportDraft?> Function() pickCard;
  final Future<Uint8List?> Function() pickPortrait;
  final CharacterRepository repository;
  final Future<void> Function(CharacterImportDraft draft)? afterSave;

  @override
  State<CharacterImportSheet> createState() => _CharacterImportSheetState();
}

class _CharacterImportSheetState extends State<CharacterImportSheet> {
  late final _model = CharacterImportViewModel(
    pickCard: widget.pickCard,
    pickPortrait: widget.pickPortrait,
    repository: widget.repository,
    afterSave: widget.afterSave,
  );

  @override
  void initState() {
    super.initState();
    if (kDebugMode) {
      unawaited(Future<void>.microtask(_model.chooseCard));
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  Future<void> _confirm() async {
    final saved = await _model.confirm();
    if (mounted && saved != null && ModalRoute.isCurrentOf(context) == true) {
      Navigator.of(context).pop(saved);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      final draft = _model.draft;
      final saving = _model.phase == CharacterImportPhase.saving;
      return PopScope<SavedCharacter>(
        canPop: !saving,
        child: SmartImportLayout(
          footer: OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                onPressed: saving ? null : _close,
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: draft == null || _model.busy ? null : _confirm,
                child: Text(saving
                    ? s.text('正在保存…', 'Saving…')
                    : s.text('确认导入', 'Import')),
              ),
            ],
          ),
          children: [
            SmartImportHeader(
              title: s.text('导入角色卡', 'Import Character Card'),
              formats: s.text(
                '支持格式：PNG 角色卡、JSON、CHARX、NyxCard',
                'Supported formats: PNG character cards, JSON, CHARX, NyxCard',
              ),
              onClose: saving ? null : _close,
            ),
            const SizedBox(height: 16),
            SmartImportSource(
              action: OutlinedButton.icon(
                onPressed: _model.busy ? null : _model.chooseCard,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(draft == null
                    ? s.text('选择文件', 'Choose File')
                    : s.text('换一张角色卡', 'Choose Another Character Card')),
              ),
            ),
            const SizedBox(height: 16),
            if (_model.phase == CharacterImportPhase.reading) ...[
              LinearProgressIndicator(
                semanticsLabel: s.text('正在读取文件', 'Reading file'),
              ),
              const SizedBox(height: 12),
            ],
            if (_model.error case final error?) ...[
              NyxStatusBanner(message: smartImportErrorLabel(error, s)),
              const SizedBox(height: 12),
            ],
            if (draft == null)
              SmartImportPreview(
                emptyHint: s.text('选择角色卡后查看预览。', 'Choose a character card to preview it.'),
              )
            else
              CharacterImportPreview(
                draft: draft,
                onChoosePortrait: _model.busy ? null : _model.choosePortrait,
                allowViewingPortrait: !saving,
              ),
          ],
        ),
      );
    },
  );
}
