// 有界选择本地 ST 扩展包并在后台隔离区静态诊断，不接触安装注册表或保留源包。
import 'package:flutter/foundation.dart';

import '../../domain/models/plugin_package.dart';
import '../../domain/models/st_extension_diagnosis.dart';
import '../../domain/repositories/st_extension_diagnosis_repository.dart';
import '../services/plugin_package_limits.dart';
import '../services/plugin_package_picker.dart';
import '../services/static_st_extension_diagnostics.dart';

typedef DiagnoseStExtension = Future<StExtensionDiagnosis> Function(
  List<int> archiveBytes,
);

final class LocalStExtensionDiagnosisRepository
    implements StExtensionDiagnosisRepository {
  const LocalStExtensionDiagnosisRepository({
    this._picker = pickPluginPackage,
    this._diagnose = _diagnoseInBackground,
  });

  final PickPluginPackage _picker;
  final DiagnoseStExtension _diagnose;

  @override
  Future<StExtensionDiagnosis?> pickAndDiagnose() async {
    try {
      final bytes = await _picker();
      if (bytes == null) {
        return null;
      }
      // 注入的选择器同样受此限制，避免把超大输入复制到后台隔离区。
      if (bytes.length > const PluginPackageLimits().archiveBytes ||
          bytes.length < 22) {
        throw const PluginPackageException('size', '扩展包大小无效');
      }
      return await _diagnose(bytes);
    } on PluginPackageException catch (error) {
      // 只信任现有分类，不传播选择器或自定义扫描器携带的底层异常文本。
      throw _safeFailure(error.code);
    } catch (_) {
      throw const PluginPackageException('archive', '无法读取或诊断扩展包');
    }
  }
}

Future<StExtensionDiagnosis> _diagnoseInBackground(List<int> archiveBytes) =>
    compute<List<int>, StExtensionDiagnosis>(
      _diagnoseArchive,
      archiveBytes,
    );

// 顶层入口不捕获仓库或平台对象；输入字节、结果纯 Dart 值和领域异常均可跨隔离区传递。
StExtensionDiagnosis _diagnoseArchive(List<int> archiveBytes) =>
    const StaticStExtensionDiagnostics().diagnose(archiveBytes);

PluginPackageException _safeFailure(String code) => switch (code) {
  'size' => const PluginPackageException('size', '扩展包超过安全限制'),
  'manifest' || 'entry' || 'contents' =>
    PluginPackageException(code, '扩展包内容无法识别'),
  'path' || 'link' || 'duplicate' || 'integrity' || 'archive' =>
    PluginPackageException(code, '扩展包不是受支持的安全 ZIP'),
  _ => const PluginPackageException('archive', '无法读取或诊断扩展包'),
};
