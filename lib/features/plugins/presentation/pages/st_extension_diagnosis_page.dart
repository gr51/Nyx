// 组装工坊的本地扩展检查页，仅展示静态结果，不连接安装或会话授权。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/repositories/st_extension_diagnosis_repository.dart';
import '../view_models/st_extension_diagnosis_view_model.dart';
import '../widgets/st_extension_diagnosis_report.dart';

class StExtensionDiagnosisPage extends StatefulWidget {
  const StExtensionDiagnosisPage({super.key, required this.repository});

  final StExtensionDiagnosisRepository repository;

  @override
  State<StExtensionDiagnosisPage> createState() =>
      _StExtensionDiagnosisPageState();
}

class _StExtensionDiagnosisPageState extends State<StExtensionDiagnosisPage> {
  late final _model = StExtensionDiagnosisViewModel(
    repository: widget.repository,
  );

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: 'ST 扩展检查',
    body: ListenableBuilder(
      listenable: _model,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        children: [
          if (_model.diagnosis == null) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Icon(
                Icons.extension_outlined,
                size: 32,
                color: context.nyx.muted,
              ),
            ),
            const SizedBox(height: 16),
            const Text('选择扩展 ZIP，查看运行所需的能力。'),
            const SizedBox(height: 20),
          ],
          if (_model.error case final error?)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              onPressed: _model.busy ? null : _model.pick,
              icon: _model.busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.folder_open_rounded),
              label: Text(
                _model.busy
                    ? '检查中…'
                    : _model.error != null
                    ? '重试'
                    : _model.diagnosis == null
                    ? '选择扩展包'
                    : '重新选择',
              ),
            ),
          ),
          if (_model.diagnosis case final diagnosis?) ...[
            const SizedBox(height: 28),
            StExtensionDiagnosisReport(
              key: ObjectKey(diagnosis),
              diagnosis: diagnosis,
            ),
          ],
        ],
      ),
    ),
  );
}
