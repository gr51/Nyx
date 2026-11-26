// 管理本地 ST 扩展静态诊断的只读界面状态，处理取消、脱敏失败和释放后的迟到结果。
import 'package:flutter/foundation.dart';

import '../../domain/models/plugin_package.dart';
import '../../domain/models/st_extension_diagnosis.dart';
import '../../domain/repositories/st_extension_diagnosis_repository.dart';

final class StExtensionDiagnosisViewModel extends ChangeNotifier {
  StExtensionDiagnosisViewModel({required this._repository});

  final StExtensionDiagnosisRepository _repository;
  bool _busy = false;
  bool _disposed = false;
  String? _error;
  StExtensionDiagnosis? _diagnosis;

  bool get busy => _busy;
  String? get error => _error;
  StExtensionDiagnosis? get diagnosis => _diagnosis;

  Future<void> pick() async {
    if (_busy || _disposed) {
      return;
    }
    _busy = true;
    _error = null;
    _notify();
    try {
      final result = await _repository.pickAndDiagnose();
      if (!_disposed && result != null) {
        _diagnosis = result;
      }
    } on PluginPackageException catch (error) {
      if (!_disposed) {
        _error = _safeError(error.code);
      }
    } catch (_) {
      if (!_disposed) {
        _error = '扩展包诊断失败，请重试';
      }
    } finally {
      _busy = false;
      _notify();
    }
  }

  void clearError() {
    if (_disposed || _error == null) {
      return;
    }
    _error = null;
    _notify();
  }

  String _safeError(String code) => switch (code) {
    'size' => '扩展包超过安全限制',
    'manifest' || 'entry' || 'contents' => '扩展包内容无法识别',
    'path' || 'link' || 'duplicate' || 'integrity' || 'archive' =>
      '扩展包不是受支持的安全 ZIP',
    _ => '扩展包诊断失败，请重试',
  };

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
