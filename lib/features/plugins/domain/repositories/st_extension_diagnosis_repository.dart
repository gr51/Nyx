// 声明本地 ST 扩展包的静态诊断仓库，不提供安装、执行或文件访问能力。
import '../models/st_extension_diagnosis.dart';

abstract interface class StExtensionDiagnosisRepository {
  /// 选择本地包并返回只读摘要；取消返回 null，失败抛出 PluginPackageException。
  Future<StExtensionDiagnosis?> pickAndDiagnose();
}
