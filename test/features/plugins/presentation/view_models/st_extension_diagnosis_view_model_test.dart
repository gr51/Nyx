// 覆盖 ST 静态诊断 ViewModel 的取消、脱敏错误、重复操作和迟到结果处理。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/models/st_extension_diagnosis.dart';
import 'package:nyx/features/plugins/domain/repositories/st_extension_diagnosis_repository.dart';
import 'package:nyx/features/plugins/presentation/view_models/st_extension_diagnosis_view_model.dart';

StExtensionDiagnosis _diagnosis() => StExtensionDiagnosis(
  manifest: StExtensionManifestSummary(
    displayName: 'synthetic',
    requiredModules: const [],
    optionalModules: const [],
    extensionDependencies: const [],
    minimumClientVersion: null,
    hasScript: true,
    hasStyle: false,
    hasHooks: false,
    hasGenerationInterceptor: false,
    unknownFieldCount: 0,
  ),
  kind: StExtensionKind.service,
  capabilities: const {StExtensionCapability.stContext},
  blockers: const {StExtensionBlocker.unsupportedStHost},
  fileCount: 2,
  uncompressedBytes: 100,
  scannedFileCount: 1,
  scannedBytes: 50,
);

final class _Repository implements StExtensionDiagnosisRepository {
  _Repository(this.action);
  final Future<StExtensionDiagnosis?> Function() action;
  int calls = 0;

  @override
  Future<StExtensionDiagnosis?> pickAndDiagnose() {
    calls++;
    return action();
  }
}

void main() {
  test('初始状态没有摘要、错误或待处理操作', () {
    final repository = _Repository(() async => null);
    final viewModel = StExtensionDiagnosisViewModel(repository: repository);

    expect(viewModel.busy, isFalse);
    expect(viewModel.diagnosis, isNull);
    expect(viewModel.error, isNull);
    expect(repository.calls, 0);
    viewModel.dispose();
  });

  test('首次选择取消后仍没有摘要或错误', () async {
    final viewModel = StExtensionDiagnosisViewModel(
      repository: _Repository(() async => null),
    );

    await viewModel.pick();

    expect(viewModel.busy, isFalse);
    expect(viewModel.diagnosis, isNull);
    expect(viewModel.error, isNull);
    viewModel.dispose();
  });

  test('取消静默保留上次摘要', () async {
    final diagnosis = _diagnosis();
    var calls = 0;
    final viewModel = StExtensionDiagnosisViewModel(
      repository: _Repository(() async => calls++ == 0 ? diagnosis : null),
    );

    await viewModel.pick();
    await viewModel.pick();

    expect(viewModel.diagnosis, same(diagnosis));
    expect(viewModel.error, isNull);
    viewModel.dispose();
  });

  test('领域异常、未知分类和意外异常均脱敏并保留上次摘要', () async {
    for (final failure in <Object>[
      const PluginPackageException('size', 'private source and url'),
      const PluginPackageException('contents', 'private source and url'),
      const PluginPackageException('private-code', 'private source and url'),
      StateError('private source and url'),
    ]) {
      final diagnosis = _diagnosis();
      var calls = 0;
      final repository = _Repository(() async {
        if (calls++ == 0) {
          return diagnosis;
        }
        throw failure;
      });
      final viewModel = StExtensionDiagnosisViewModel(repository: repository);

      await viewModel.pick();
      await viewModel.pick();

      expect(viewModel.busy, isFalse);
      expect(viewModel.diagnosis, same(diagnosis));
      expect(viewModel.error, isNotNull);
      expect(viewModel.error!.length, lessThan(40));
      expect(viewModel.error, isNot(contains('private')));
      expect(viewModel.error, isNot(contains('url')));
      viewModel.dispose();
    }
  });

  test('busy 时拒绝重复按钮操作', () async {
    final completer = Completer<StExtensionDiagnosis?>();
    final repository = _Repository(() => completer.future);
    final viewModel = StExtensionDiagnosisViewModel(repository: repository);
    final busyStates = <bool>[];
    viewModel.addListener(() => busyStates.add(viewModel.busy));

    final first = viewModel.pick();
    await viewModel.pick();

    expect(viewModel.busy, isTrue);
    expect(repository.calls, 1);
    completer.complete(_diagnosis());
    await first;
    expect(viewModel.busy, isFalse);
    expect(busyStates, [true, false]);
    viewModel.dispose();
  });

  test('清除错误保留摘要且仅在错误改变时通知', () async {
    final diagnosis = _diagnosis();
    var calls = 0;
    final viewModel = StExtensionDiagnosisViewModel(
      repository: _Repository(() async {
        if (calls++ == 0) {
          return diagnosis;
        }
        throw const PluginPackageException('manifest', 'private');
      }),
    );
    await viewModel.pick();
    await viewModel.pick();
    var notifications = 0;
    viewModel.addListener(() => notifications++);

    viewModel.clearError();
    viewModel.clearError();

    expect(viewModel.error, isNull);
    expect(viewModel.diagnosis, same(diagnosis));
    expect(notifications, 1);
    viewModel.dispose();
  });

  test('失败后可重试，取消会清除旧错误并保留摘要', () async {
    final diagnosis = _diagnosis();
    final completer = Completer<StExtensionDiagnosis?>();
    var calls = 0;
    final viewModel = StExtensionDiagnosisViewModel(
      repository: _Repository(() async {
        calls++;
        if (calls == 1) {
          return diagnosis;
        }
        if (calls == 2) {
          throw const PluginPackageException('manifest', 'private');
        }
        return completer.future;
      }),
    );
    await viewModel.pick();
    await viewModel.pick();
    expect(viewModel.error, isNotNull);
    final retry = viewModel.pick();
    expect(viewModel.error, isNull);
    expect(viewModel.busy, isTrue);
    expect(viewModel.diagnosis, same(diagnosis));
    completer.complete(null);
    await retry;
    expect(viewModel.error, isNull);
    expect(viewModel.busy, isFalse);
    expect(viewModel.diagnosis, same(diagnosis));
    viewModel.dispose();
  });

  test('dispose 后迟到的成功、取消和失败不通知也不覆盖状态', () async {
    for (final outcome in <Object?>[
      _diagnosis(),
      null,
      const PluginPackageException('manifest', 'private'),
      StateError('private'),
    ]) {
      final diagnosis = _diagnosis();
      final completer = Completer<StExtensionDiagnosis?>();
      var calls = 0;
      final repository = _Repository(() async {
        if (calls++ == 0) {
          return diagnosis;
        }
        return completer.future;
      });
      final viewModel = StExtensionDiagnosisViewModel(repository: repository);
      await viewModel.pick();
      var notifications = 0;
      viewModel.addListener(() => notifications++);
      final pending = viewModel.pick();
      final notificationsAtDispose = notifications;
      viewModel.dispose();
      if (outcome is StExtensionDiagnosis) {
        completer.complete(outcome);
      } else if (outcome == null) {
        completer.complete(null);
      } else {
        completer.completeError(outcome);
      }
      await pending;
      await viewModel.pick();
      viewModel.clearError();

      expect(notifications, notificationsAtDispose);
      expect(repository.calls, 2);
      expect(viewModel.diagnosis, same(diagnosis));
      expect(viewModel.error, isNull);
    }
  });
}
