// 组装工坊的人设列表，提供新建、编辑、设为默认与确认删除。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_app_bar_action.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';
import '../../data/repositories/local_persona_avatar_repository.dart';
import '../../domain/repositories/persona_avatar_repository.dart';
import '../../domain/repositories/persona_exchange_repository.dart';
import '../view_models/personas_view_model.dart';
import '../widgets/persona_avatar_image.dart';
import '../widgets/persona_tile.dart';
import 'persona_editor_page.dart';
import 'persona_import_page.dart';

class PersonasPage extends StatefulWidget {
  const PersonasPage({
    super.key,
    required this.repository,
    this.exchange,
    this.avatars = const LocalPersonaAvatarRepository(),
  });

  final PersonaRepository repository;
  final PersonaExchangeRepository? exchange;

  /// Null hides avatar images and the avatar picker.
  final PersonaAvatarRepository? avatars;

  @override
  State<PersonasPage> createState() => _PersonasPageState();
}

class _PersonasPageState extends State<PersonasPage> {
  late PersonasViewModel _model;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _model = PersonasViewModel(widget.repository, exchange: widget.exchange);
    _model.load();
  }

  @override
  void didUpdateWidget(PersonasPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.repository, widget.repository) ||
        !identical(oldWidget.exchange, widget.exchange)) {
      _model.dispose();
      _attach();
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _edit([Persona? persona]) async {
    final model = _model;
    final s = NyxStrings.of(context);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PersonaEditorPage(
          persona: persona,
          avatars: widget.avatars,
          onSave: (value) async => await model.save(value)
              ? null
              : personaIssueMessage(model.failure ?? PersonaIssue.save, s),
        ),
      ),
    );
    // A failed save was shown on the editor, next to the draft it concerns.
    if (mounted && identical(model, _model)) model.acknowledgeFailure();
  }

  Future<void> _delete(Persona persona, {required bool isDefault}) async {
    final model = _model;
    final s = NyxStrings.of(context);
    final confirmed = await confirmDelete(
      context,
      persona.name,
      message: isDefault
          ? s.text(
              '它是默认人设。删除后，未单独选择人设的会话将不带人设。',
              'This is the default persona. Deleting it leaves sessions without a custom persona using none.',
            )
          : s.text('选用它的会话将改用默认人设。', 'Sessions using it will fall back to the default persona.'),
    );
    if (confirmed && mounted && identical(model, _model)) {
      await model.delete(persona.id);
    }
  }

  Future<void> _exchange({required bool importing, Persona? persona}) async {
    final model = _model;
    if (importing) { await model.pickImport(); }
    else { await model.exportPersonas(persona); }
    if (!mounted || !identical(model, _model)) return;
    if (model.exchangeFailure case final failure?) {
      showNyxNotice(context, failure, isError: true);
    }
    if (!importing || model.preview == null) return;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => PersonaImportPage(model: model),
      ));
    } finally {
      if (mounted && identical(model, _model)) model.cancelImport();
    }
  }

  void _act(Persona persona, PersonaAction action, {required bool isDefault}) {
    switch (action) {
      case PersonaAction.edit:
        _edit(persona);
      case PersonaAction.makeDefault:
        _model.setDefault(persona.id);
      case PersonaAction.clearDefault:
        _model.setDefault(null);
      case PersonaAction.delete:
        _delete(persona, isDefault: isDefault);
      case PersonaAction.export:
        _exchange(importing: false, persona: persona);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final s = NyxStrings.of(context);
      final library = _model.library;
      final personas = library?.personas ?? const <Persona>[];
      final usable = library != null && !_model.busy;
      return NyxPageScaffold(
        title: s.chatPersona,
        actions: [
          if (widget.exchange != null)
            IconButton(
              tooltip: s.text('导入与导出人设', 'Import / Export Personas'),
              icon: const Icon(Icons.swap_horiz_rounded),
              onPressed: usable
                  ? () async {
                      final importing = await showNyxActionSheet<bool>(
                        context: context,
                        title: s.text('导入与导出人设', 'Import & Export Personas'),
                        actions: [
                          NyxSheetAction(
                            value: true,
                            label: s.importLabel,
                            icon: Icons.file_download_outlined,
                          ),
                          NyxSheetAction(
                            value: false,
                            label: s.text('导出全部', 'Export All'),
                            icon: Icons.file_upload_outlined,
                            enabled: personas.isNotEmpty,
                          ),
                        ],
                      );
                      if (importing != null && mounted) {
                        await _exchange(importing: importing);
                      }
                    }
                  : null,
            ),
          NyxAppBarPrimaryAction(
            icon: Icons.add_rounded,
            label: s.text('新建', 'New'),
            onPressed: _model.canAdd ? _edit : null,
          ),
        ],
        body: _withAvatars(Column(
          children: [
            if (_model.failure case final issue?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: NyxNoticeBanner(
                  message: personaIssueMessage(issue, s),
                  actions: [
                    TextButton(
                      onPressed: _model.busy ? null : _model.load,
                      child: Text(s.text('重新读取', 'Reload')),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: AnimatedSwitcher(
                duration: NyxMotion.duration(context, NyxMotion.medium),
                switchInCurve: NyxMotion.curve,
                child: library == null
                    ? _model.busy
                          ? const Center(
                              key: ValueKey('loading'),
                              child: CircularProgressIndicator(),
                            )
                          : const SizedBox.expand(key: ValueKey('unread'))
                    : personas.isEmpty
                    ? NyxEmptyStateCard(
                        key: const ValueKey('empty'),
                        icon: Icons.face_outlined,
                        title: s.text('还没有人设', 'No personas yet'),
                        description: s.text('为不同剧情创建你的身份设定', 'Create identities for different stories'),
                        primaryAction: FilledButton.icon(
                          onPressed: _model.canAdd ? _edit : null,
                          icon: const Icon(Icons.add),
                          label: Text(s.text('新建', 'New')),
                        ),
                      )
                    : ListView.separated(
                        key: const ValueKey('list'),
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                        itemCount: personas.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final persona = personas[index];
                          final isDefault =
                              persona.id == library.defaultPersonaId;
                          final nyx = context.nyx;
                          return Material(
                            key: ValueKey(persona.id),
                            color: nyx.surface,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                              side: BorderSide(
                                color: isDefault
                                    ? nyx.accent.withValues(alpha: 0.55)
                                    : nyx.border.withValues(alpha: 0.7),
                                width: isDefault ? 1.1 : 0.75,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: PersonaTile(
                              persona: persona,
                              isDefault: isDefault,
                              canExport: widget.exchange != null,
                              onAction: usable
                                  ? (action) => _act(
                                      persona,
                                      action,
                                      isDefault: isDefault,
                                    )
                                  : null,
                            ),
                          );
                        },
                      ),
              ),
            ),
            if (personas.length >= PersonaLimits.personas)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: NyxNoticeBanner(
                  informational: true,
                  message: s.text(
                    '已达 ${PersonaLimits.personas} 个上限，可编辑或删除现有人设。',
                    'Reached limit of ${PersonaLimits.personas} personas. Edit or delete existing ones.',
                  ),
                ),
              ),
          ],
        )),
      );
    },
  );

  Widget _withAvatars(Widget child) => switch (widget.avatars) {
    final avatars? => PersonaAvatarScope(repository: avatars, child: child),
    null => child,
  };
}
