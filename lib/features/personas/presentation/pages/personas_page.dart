// 组装工坊的人设列表，提供新建、编辑、设为默认与确认删除。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/confirm_delete.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/persona.dart';
import '../../domain/models/persona_limits.dart';
import '../../domain/repositories/persona_repository.dart';
import '../../domain/repositories/persona_exchange_repository.dart';
import '../view_models/personas_view_model.dart';
import '../widgets/persona_tile.dart';
import 'persona_editor_page.dart';
import 'persona_import_page.dart';

class PersonasPage extends StatefulWidget {
  const PersonasPage({super.key, required this.repository, this.exchange});

  final PersonaRepository repository;
  final PersonaExchangeRepository? exchange;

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
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PersonaEditorPage(
          persona: persona,
          onSave: (value) async => await model.save(value)
              ? null
              : personaIssueMessage(model.failure ?? PersonaIssue.save),
        ),
      ),
    );
    // A failed save was shown on the editor, next to the draft it concerns.
    if (mounted && identical(model, _model)) model.acknowledgeFailure();
  }

  Future<void> _delete(Persona persona, {required bool isDefault}) async {
    final model = _model;
    final confirmed = await confirmDelete(
      context,
      persona.name,
      message: isDefault ? '它是默认人设。删除后，未单独选择人设的会话将不带人设。' : '选用它的会话将改用默认人设。',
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(failure)));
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
      final library = _model.library;
      final personas = library?.personas ?? const <Persona>[];
      final usable = library != null && !_model.busy;
      return NyxPageScaffold(
        title: '人设',
        actions: [
          if (widget.exchange != null)
            PopupMenuButton<bool>(
              tooltip: '交换人设', enabled: usable,
              icon: const Icon(Icons.import_export),
              onSelected: (value) => _exchange(importing: value),
              itemBuilder: (_) => [
                const PopupMenuItem(value: true, child: Text('导入')),
                PopupMenuItem(value: false, enabled: personas.isNotEmpty, child: const Text('导出全部')),
              ],
            ),
          TextButton.icon(
            onPressed: _model.canAdd ? _edit : null,
            icon: const Icon(Icons.add),
            label: const Text('新建'),
          ),
        ],
        body: Column(
          children: [
            if (_model.failure case final issue?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        personaIssueMessage(issue),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: _model.busy ? null : _model.load,
                        child: const Text('重新读取'),
                      ),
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
                    ? Center(
                        key: const ValueKey('empty'),
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '还没有人设',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _model.canAdd ? _edit : null,
                                icon: const Icon(Icons.add),
                                label: const Text('新建'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        key: const ValueKey('list'),
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
                        itemCount: personas.length,
                        separatorBuilder: (_, _) =>
                            const Divider(height: 1, indent: 72, endIndent: 12),
                        itemBuilder: (context, index) {
                          final persona = personas[index];
                          final isDefault =
                              persona.id == library.defaultPersonaId;
                          return PersonaTile(
                            key: ValueKey(persona.id),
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
                          );
                        },
                      ),
              ),
            ),
            if (personas.length >= PersonaLimits.personas)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Text('已达 ${PersonaLimits.personas} 个上限，可编辑或删除现有人设。'),
              ),
          ],
        ),
      );
    },
  );
}
