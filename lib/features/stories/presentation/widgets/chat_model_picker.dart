// 展示当前会话的本地模型单选目录，区分取消与确认沿用全局。

import 'dart:async';



import 'package:material_ui/material_ui.dart';

import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import 'package:nyx/features/model_settings/domain/models/model_target.dart';

import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';

import 'package:nyx/features/model_settings/presentation/widgets/model_choices.dart';

import 'package:nyx/features/model_settings/presentation/widgets/model_picker_scaffold.dart';



import '../view_models/chat_model_selection_view_model.dart';



final class ChatModelSelectionResult {

  const ChatModelSelectionResult(this.target);

  final ModelTarget? target;

}



class ChatModelPicker extends StatefulWidget {

  const ChatModelPicker({

    super.key,

    required this.repository,

    required this.initialTarget,

  });

  final ModelConnectionRepository repository;

  final ModelTarget? initialTarget;



  @override

  State<ChatModelPicker> createState() => _ChatModelPickerState();

}



class _ChatModelPickerState extends State<ChatModelPicker> {

  late final _model = ChatModelSelectionViewModel(widget.repository);

  late ModelTarget? _selected = widget.initialTarget;

  final _searchController = TextEditingController();

  String _query = '';



  @override

  void initState() {

    super.initState();

    unawaited(_model.load());

  }



  @override

  void dispose() {

    _searchController.dispose();

    _model.dispose();

    super.dispose();

  }



  @override

  Widget build(BuildContext context) => ListenableBuilder(

    listenable: _model,

    builder: (context, _) {

      final configuration = _model.configuration;

      final choices = configuration == null

          ? const <ModelChoice<ModelTarget>>[]

          : configuredTargets(configuration)

                .where((choice) => choice.matches(_query))

                .toList();

      final canConfirm =

          !_model.loading && !_model.loadFailed && _model.available(_selected);

      final s = NyxStrings.of(context);
      return ModelPickerScaffold(

        title: s.text('会话模型', 'Session model'),

        search: NyxSearchCapsule(

          controller: _searchController,

          compact: true,

          hintText: s.text('搜索模型或路由组', 'Search models or route groups'),

          hasQuery: _query.isNotEmpty,

          onChanged: (value) => setState(() => _query = value),

          onClear: () {

            _searchController.clear();

            setState(() => _query = '');

          },

        ),

        selectedCount: _selected == null ? 0 : 1,

        confirmLabel: s.text('使用此选择', 'Apply selection'),

        onCancel: () => Navigator.of(context).pop(),

        onConfirm: canConfirm

            ? () =>

                  Navigator.of(context).pop(ChatModelSelectionResult(_selected))

            : null,

        body: _model.loading

            ? const Center(child: CircularProgressIndicator())

            : _model.loadFailed

            ? Center(

                child: TextButton(

                  onPressed: _model.load,

                  child: Text(s.text('重新读取模型配置', 'Reload model settings')),

                ),

              )

            : ListView.builder(

                itemCount: choices.length + 1,

                itemBuilder: (context, index) {

                  if (index == 0) {

                    return ListTile(

                      key: const Key('chat-model-use-global'),

                      title: Text(s.text('沿用全局', 'Use global')),

                      subtitle: Text(

                        _model.label(null),

                        maxLines: 2,

                        overflow: TextOverflow.ellipsis,

                      ),

                      selected: _selected == null,

                      trailing: _selected == null

                          ? Icon(

                              Icons.check_rounded,

                              semanticLabel: s.text('当前选择', 'Selected'),

                            )

                          : null,

                      onTap: () => setState(() => _selected = null),

                    );

                  }

                  final choice = choices[index - 1];

                  return ModelChoiceTile(

                    choice: choice,

                    selected: choice.value == _selected,

                    onTap: _model.available(choice.value)

                        ? () => setState(() => _selected = choice.value)

                        : null,

                  );

                },

              ),

      );

    },

  );

}
