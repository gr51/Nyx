// 展示扩展包的只读兼容性摘要与阻塞原因，不提供安装、授权或执行动作。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';

import '../../domain/models/st_extension_diagnosis.dart';

class StExtensionDiagnosisReport extends StatefulWidget {
  const StExtensionDiagnosisReport({super.key, required this.diagnosis});

  final StExtensionDiagnosis diagnosis;

  @override
  State<StExtensionDiagnosisReport> createState() =>
      _StExtensionDiagnosisReportState();
}

class _StExtensionDiagnosisReportState
    extends State<StExtensionDiagnosisReport> {
  bool _detailsOpen = false;

  @override
  Widget build(BuildContext context) {
    final diagnosis = widget.diagnosis;
    final manifest = diagnosis.manifest;
    final theme = Theme.of(context);
    final nyx = context.nyx;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(manifest.displayName, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text('暂不能在 Nyx 中运行', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          '仅检查本地文件，不安装或执行。静态检查不代表安全认证。',
          style: theme.textTheme.bodySmall?.copyWith(color: nyx.muted),
        ),
        const SizedBox(height: 24),
        for (final blocker in diagnosis.blockers)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: nyx.muted),
                const SizedBox(width: 10),
                Expanded(child: Text(_blocker(blocker))),
              ],
            ),
          ),
        if (diagnosis.capabilities.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('检测到的依赖', style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final capability in diagnosis.capabilities)
                Chip(
                  label: Text(_capability(capability)),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        FoldedFields(
          title: '包信息',
          open: _detailsOpen,
          onToggle: () => setState(() => _detailsOpen = !_detailsOpen),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Detail(
                label: '类型',
                value: switch (diagnosis.kind) {
                  StExtensionKind.page => '页面扩展',
                  StExtensionKind.service => '服务扩展',
                  StExtensionKind.data => '数据扩展',
                  StExtensionKind.unknown => '未能识别',
                },
              ),
              _Detail(
                label: '文件',
                value:
                    '${diagnosis.fileCount} 个，扫描 ${diagnosis.scannedFileCount} 个',
              ),
              if (manifest.minimumClientVersion case final version?)
                _Detail(label: '要求的 ST 版本', value: version),
              if (manifest.requiredModules.isNotEmpty)
                _Detail(
                  label: '必需模块',
                  value: manifest.requiredModules.join('、'),
                ),
              if (manifest.optionalModules.isNotEmpty)
                _Detail(
                  label: '可选模块',
                  value: manifest.optionalModules.join('、'),
                ),
              if (manifest.extensionDependencies.isNotEmpty)
                _Detail(
                  label: '扩展依赖',
                  value: manifest.extensionDependencies.join('、'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: context.nyx.muted),
        ),
        const SizedBox(height: 4),
        Text(value),
      ],
    ),
  );
}

String _blocker(StExtensionBlocker blocker) => switch (blocker) {
  StExtensionBlocker.unsupportedStHost => '需要 SillyTavern 扩展宿主',
  StExtensionBlocker.pageHostRequired => '依赖酒馆页面结构或 jQuery',
  StExtensionBlocker.networkUnavailable => '需要当前未开放的网络访问',
  StExtensionBlocker.nodeBackendRequired => '需要配套 Node 服务端',
  StExtensionBlocker.dependenciesUnresolved => '依赖的模块或扩展尚未解析',
  StExtensionBlocker.clientVersionUnverified => '尚未验证要求的酒馆版本',
  StExtensionBlocker.dynamicCodeNotInspected => '包含无法静态检查的动态代码',
};

String _capability(StExtensionCapability capability) => switch (capability) {
  StExtensionCapability.dom => '页面 DOM',
  StExtensionCapability.jquery => 'jQuery',
  StExtensionCapability.network => '网络',
  StExtensionCapability.nodeEndpoint => 'Node 接口',
  StExtensionCapability.stContext => '酒馆上下文',
  StExtensionCapability.events => '事件',
  StExtensionCapability.generation => '模型生成',
  StExtensionCapability.promptInjection => '提示词注入',
  StExtensionCapability.slashCommands => '斜杠命令',
  StExtensionCapability.settings => '扩展设置',
  StExtensionCapability.worldInfo => '世界书',
  StExtensionCapability.chatAccess => '消息读写',
  StExtensionCapability.macros => '宏',
  StExtensionCapability.templates => '模板',
  StExtensionCapability.tokenizers => '分词器',
  StExtensionCapability.dynamicCode => '动态代码',
};
