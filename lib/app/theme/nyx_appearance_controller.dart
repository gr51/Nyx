// 管理全局主题与阅读默认值，合并冷恢复期间的操作并串行保存最新选择。
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../features/appearance/domain/models/appearance_defaults.dart';
import '../../features/appearance/domain/repositories/appearance_repository.dart';
import 'nyx_theme.dart';

typedef NyxAppearance = ({
  ThemeMode mode,
  NyxTheme lightPreset,
  NyxTheme darkPreset,
  NyxLayoutMode layout,
  double readingSize,
  AppearanceBackground background,
  double backgroundDim,
  double backgroundBlur,
});

extension NyxAppearanceThemes on NyxAppearance {
  NyxTheme tokensFor(Brightness brightness) {
    final preset = brightness == Brightness.light ? lightPreset : darkPreset;
    return preset.copyWith(
      layoutMode: layout,
      fontScale: readingSize / nyxDefaultReadingSize,
      background: background,
      backgroundDim: backgroundDim,
      backgroundBlur: backgroundBlur,
    );
  }
}

enum AppearancePersistenceFailure { load, invalidDocument, save }

enum _Field {
  mode,
  lightPreset,
  darkPreset,
  layout,
  readingSize,
  background,
  backgroundDim,
  backgroundBlur,
}

/// 应用级外观默认值，由抽屉与各页面共享；不保存会话覆盖。
class NyxAppearanceController extends ValueNotifier<NyxAppearance> {
  NyxAppearanceController({AppearanceRepository? repository})
    : _repository = repository,
      super((
        mode: ThemeMode.light,
        lightPreset: NyxTheme.paperInk,
        darkPreset: NyxTheme.darkStar,
        layout: NyxLayoutMode.bubble,
        readingSize: nyxDefaultReadingSize,
        background: AppearanceBackground.plain,
        backgroundDim: 0.0,
        backgroundBlur: 0.0,
      )) {
    ready = repository == null ? Future<void>.value() : _startLoad();
  }

  final AppearanceRepository? _repository;

  /// 首次读取已结束（不等待保存）；失败原因见 failure。
  late final Future<void> ready;
  final _failure = ValueNotifier<AppearancePersistenceFailure?>(null);
  ValueListenable<AppearancePersistenceFailure?> get failure => _failure;

  final _edited = <_Field>{};
  bool _loaded = false;
  bool _disposed = false;
  NyxAppearance? _pending;
  Future<void>? _loading;
  Future<bool>? _saving;

  void _report(AppearancePersistenceFailure? reason) {
    if (!_disposed) _failure.value = reason;
  }

  Future<void> _startLoad() => _loading ??= Future.microtask(() async {
    try {
      final stored = await _repository!.load();
      final local = _pending ?? value;
      final restored = stored == null
          ? local
          : (
              mode: _edited.contains(_Field.mode)
                  ? local.mode
                  : ThemeMode.values.byName(stored.mode.name),
              lightPreset: _edited.contains(_Field.lightPreset)
                  ? local.lightPreset
                  : switch (stored.lightPreset) {
                      LightPresetId.paperInk => NyxTheme.paperInk,
                      LightPresetId.parchment => NyxTheme.parchment,
                    },
              darkPreset: _edited.contains(_Field.darkPreset)
                  ? local.darkPreset
                  : switch (stored.darkPreset) {
                      DarkPresetId.darkStar => NyxTheme.darkStar,
                      DarkPresetId.indigoMist => NyxTheme.indigoMist,
                    },
              layout: _edited.contains(_Field.layout)
                  ? local.layout
                  : NyxLayoutMode.values.byName(stored.layout.name),
              readingSize: _edited.contains(_Field.readingSize)
                  ? local.readingSize
                  : stored.readingSize,
              background: _edited.contains(_Field.background)
                  ? local.background
                  : stored.background,
              backgroundDim: _edited.contains(_Field.backgroundDim)
                  ? local.backgroundDim
                  : stored.backgroundDim,
              backgroundBlur: _edited.contains(_Field.backgroundBlur)
                  ? local.backgroundBlur
                  : stored.backgroundBlur,
            );
      if (_pending != null) _pending = restored;
      _edited.clear();
      _loaded = true;
      if (!_disposed) value = restored;
      _report(null);
      _scheduleSave();
    } on FormatException {
      _report(AppearancePersistenceFailure.invalidDocument);
    } catch (_) {
      _report(AppearancePersistenceFailure.load);
    } finally {
      _loading = null;
    }
  });

  void setMode(ThemeMode mode) => _update(mode: mode);

  void selectPreset(NyxTheme preset, Brightness platformBrightness) {
    final activeBrightness = switch (value.mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => platformBrightness,
    };
    final isLight = preset.brightness == Brightness.light;
    final mode = activeBrightness == preset.brightness
        ? value.mode
        : (isLight ? ThemeMode.light : ThemeMode.dark);
    _update(
      mode: mode,
      lightPreset: isLight ? preset : null,
      darkPreset: isLight ? null : preset,
    );
  }

  void setLayout(NyxLayoutMode layout) => _update(layout: layout);

  void setReadingSize(double size) =>
      _update(readingSize: size.clamp(nyxMinReadingSize, nyxMaxReadingSize));

  void setBackground(AppearanceBackground background) =>
      _update(background: background);
  void setBackgroundDim(double dim) {
    if (!isValidBackgroundDim(dim)) throw RangeError.range(dim, 0, 75);
    _update(backgroundDim: dim);
  }

  void setBackgroundBlur(double blur) {
    if (!isValidBackgroundBlur(blur)) throw RangeError.range(blur, 0, 20);
    _update(backgroundBlur: blur);
  }

  void _update({
    ThemeMode? mode,
    NyxTheme? lightPreset,
    NyxTheme? darkPreset,
    NyxLayoutMode? layout,
    double? readingSize,
    AppearanceBackground? background,
    double? backgroundDim,
    double? backgroundBlur,
  }) {
    final current = value;
    final next = (
      mode: mode ?? current.mode,
      lightPreset: lightPreset ?? current.lightPreset,
      darkPreset: darkPreset ?? current.darkPreset,
      layout: layout ?? current.layout,
      readingSize: readingSize ?? current.readingSize,
      background: background ?? current.background,
      backgroundDim: backgroundDim ?? current.backgroundDim,
      backgroundBlur: backgroundBlur ?? current.backgroundBlur,
    );
    if (_repository != null) {
      if (!_loaded) {
        // 即使所选值等于启动占位值，也不能被迟到的旧值覆盖。
        if (mode != null) _edited.add(_Field.mode);
        if (lightPreset != null) _edited.add(_Field.lightPreset);
        if (darkPreset != null) _edited.add(_Field.darkPreset);
        if (layout != null) _edited.add(_Field.layout);
        if (readingSize != null) _edited.add(_Field.readingSize);
        if (background != null) _edited.add(_Field.background);
        if (backgroundDim != null) _edited.add(_Field.backgroundDim);
        if (backgroundBlur != null) _edited.add(_Field.backgroundBlur);
      } else if (next == current) {
        return;
      }
      _pending = next;
      _scheduleSave();
    }
    value = next;
  }

  Future<bool>? _scheduleSave({bool retry = false}) {
    if (!_loaded || _pending == null || (!retry && _failure.value != null)) {
      return _saving;
    }
    return _saving ??= Future.microtask(() async {
      try {
        while (_pending != null) {
          final snapshot = _pending!;
          _pending = null;
          try {
            await _repository!.save((
              mode: AppearanceMode.values.byName(snapshot.mode.name),
              lightPreset: LightPresetId.values.byName(
                snapshot.lightPreset.presetId.name,
              ),
              darkPreset: DarkPresetId.values.byName(
                snapshot.darkPreset.presetId.name,
              ),
              layout: AppearanceLayout.values.byName(snapshot.layout.name),
              readingSize: snapshot.readingSize,
              background: snapshot.background,
              backgroundDim: snapshot.backgroundDim,
              backgroundBlur: snapshot.backgroundBlur,
            ));
          } catch (_) {
            _pending ??= snapshot;
            rethrow;
          }
          _report(null);
        }
        return true;
      } on FormatException {
        _report(AppearancePersistenceFailure.invalidDocument);
        return false;
      } catch (_) {
        _report(AppearancePersistenceFailure.save);
        return false;
      } finally {
        _saving = null;
      }
    });
  }

  /// 等待已有操作；返回 false 表示仍有失败，不会隐式重试。
  Future<bool> flush() async {
    if (_repository == null) return true;
    await _loading;
    return await _saving ?? (_loaded && _pending == null);
  }

  /// 加载失败时先安全重读并合并本地操作；保存失败时只重试最新快照。
  Future<bool> retrySave() async {
    if (_repository == null) return true;
    if (!_loaded) await _startLoad();
    if (!_loaded) return false;
    return await _scheduleSave(retry: true) ?? true;
  }

  @override
  void dispose() {
    _disposed = true;
    _failure.dispose();
    super.dispose();
  }
}
