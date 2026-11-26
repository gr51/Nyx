// 声明只接收本地包字节并返回摘要的 ST 静态诊断接口，不提供执行或安装入口。
import '../models/st_extension_diagnosis.dart';

abstract interface class StExtensionDiagnostics {
  /// 畸形或超限输入抛出 PluginPackageException，正常诊断不返回 null。
  StExtensionDiagnosis diagnose(List<int> archiveBytes);
}
