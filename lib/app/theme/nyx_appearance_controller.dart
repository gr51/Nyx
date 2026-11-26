// 管理全局外观的串行保存，并支持备份冻结、排空及恢复后旧实例退役。
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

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
  double bubbleRadius,
  double bubbleBlur,
  double bubbleMaxWidth,
  double messageSpacing,
  BubbleAlignment bubbleAlignment,
  bool showAvatar,
  bool showName,
  double? lineHeight,
  ReadingFont readingFont,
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
      bubbleRadius: bubbleRadius,
      bubbleBlur: bubbleBlur,
      bubbleMaxWidth: bubbleMaxWidth,
      messageSpacing: messageSpacing,
      bubbleAlignment: bubbleAlignment,
      showAvatar: showAvatar,
      showName: showName,
      lineHeight: lineHeight,
      clearLineHeight: lineHeight == null,
      readingFont: readingFont,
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
  bubbleRadius,
  bubbleBlur,
  bubbleMaxWidth,
  messageSpacing,
  bubbleAlignment,
  showAvatar,
  showName,
  lineHeight,
  readingFont,
}

/// 应用级外观默认值，由抽屉与各页面共享；不保存会话覆盖。
class NyxAppearanceController extends ValueNotifier<NyxAppearance>
    implements BackupWriterLifecycleOwner {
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
        bubbleRadius: 18.0,
        bubbleBlur: 0.0,
        bubbleMaxWidth: 310.0,
        messageSpacing: 12.0,
        bubbleAlignment: BubbleAlignment.bySpeaker,
        showAvatar: false,
        showName: true,
        lineHeight: null,
        readingFont: ReadingFont.system,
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
  bool _pausedForBackup = false;
  bool _retiredAfterRestore = false;
  NyxAppearance? _pending;
  Future<void>? _loading;
  Future<bool>? _saving;

  void _report(AppearancePersistenceFailure? reason) {
    if (!_disposed) {
      _failure.value = reason;
    }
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
              bubbleRadius: _edited.contains(_Field.bubbleRadius)
                  ? local.bubbleRadius
                  : stored.bubbleRadius,
              bubbleBlur: _edited.contains(_Field.bubbleBlur)
                  ? local.bubbleBlur
                  : stored.bubbleBlur,
              bubbleMaxWidth: _edited.contains(_Field.bubbleMaxWidth)
                  ? local.bubbleMaxWidth
                  : stored.bubbleMaxWidth,
              messageSpacing: _edited.contains(_Field.messageSpacing)
                  ? local.messageSpacing
                  : stored.messageSpacing,
              bubbleAlignment: _edited.contains(_Field.bubbleAlignment)
                  ? local.bubbleAlignment
                  : stored.bubbleAlignment,
              showAvatar: _edited.contains(_Field.showAvatar)
                  ? local.showAvatar
                  : stored.showAvatar,
              showName: _edited.contains(_Field.showName)
                  ? local.showName
                  : stored.showName,
              lineHeight: _edited.contains(_Field.lineHeight)
                  ? local.lineHeight
                  : stored.lineHeight,
              readingFont: _edited.contains(_Field.readingFont)
                  ? local.readingFont
                  : stored.readingFont,
            );
      if (_pending != null) {
        _pending = restored;
      }
      _edited.clear();
      _loaded = true;
      if (!_disposed) {
        value = restored;
      }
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
    if (!isValidBackgroundDim(dim)) {
      throw RangeError.range(dim, 0, 75);
    }
    _update(backgroundDim: dim);
  }

  void setBackgroundBlur(double blur) {
    if (!isValidBackgroundBlur(blur)) {
      throw RangeError.range(blur, 0, 20);
    }
    _update(backgroundBlur: blur);
  }

  void setBubbleRadius(double value) {
    if (!value.isFinite || value < 4 || value > 26) {
      throw RangeError.range(value, 4, 26);
    }
    _update(bubbleRadius: value);
  }

  void setBubbleBlur(double value) {
    if (!value.isFinite || value < 0 || value > 24) {
      throw RangeError.range(value, 0, 24);
    }
    _update(bubbleBlur: value);
  }

  void setBubbleMaxWidth(double value) {
    if (!value.isFinite || value < 160 || value > 420) {
      throw RangeError.range(value, 160, 420);
    }
    _update(bubbleMaxWidth: value);
  }

  void setMessageSpacing(double value) {
    if (!value.isFinite || value < 0 || value > 32) {
      throw RangeError.range(value, 0, 32);
    }
    _update(messageSpacing: value);
  }

  void setBubbleAlignment(BubbleAlignment value) =>
      _update(bubbleAlignment: value);
  void setShowAvatar(bool value) => _update(showAvatar: value);
  void setShowName(bool value) => _update(showName: value);

  void setLineHeight(double height) {
    if (!height.isFinite || height < 1.35 || height > 2.1) {
      throw RangeError.value(height, 'lineHeight', '必须在 1.35 至 2.1 之间');
    }
    _update(lineHeight: height);
  }

  void resetLineHeight() => _update(clearLineHeight: true);
  void setReadingFont(ReadingFont font) => _update(readingFont: font);

  void _update({
    ThemeMode? mode,
    NyxTheme? lightPreset,
    NyxTheme? darkPreset,
    NyxLayoutMode? layout,
    double? readingSize,
    AppearanceBackground? background,
    double? backgroundDim,
    double? backgroundBlur,
    double? bubbleRadius,
    double? bubbleBlur,
    double? bubbleMaxWidth,
    double? messageSpacing,
    BubbleAlignment? bubbleAlignment,
    bool? showAvatar,
    bool? showName,
    double? lineHeight,
    bool clearLineHeight = false,
    ReadingFont? readingFont,
  }) {
    if (_pausedForBackup || _retiredAfterRestore || _disposed) {
      return;
    }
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
      bubbleRadius: bubbleRadius ?? current.bubbleRadius,
      bubbleBlur: bubbleBlur ?? current.bubbleBlur,
      bubbleMaxWidth: bubbleMaxWidth ?? current.bubbleMaxWidth,
      messageSpacing: messageSpacing ?? current.messageSpacing,
      bubbleAlignment: bubbleAlignment ?? current.bubbleAlignment,
      showAvatar: showAvatar ?? current.showAvatar,
      showName: showName ?? current.showName,
      lineHeight: clearLineHeight ? null : lineHeight ?? current.lineHeight,
      readingFont: readingFont ?? current.readingFont,
    );
    if (_repository != null) {
      if (!_loaded) {
        // 即使所选值等于启动占位值，也不能被迟到的旧值覆盖。
        if (mode != null) {
          _edited.add(_Field.mode);
        }
        if (lightPreset != null) {
          _edited.add(_Field.lightPreset);
        }
        if (darkPreset != null) {
          _edited.add(_Field.darkPreset);
        }
        if (layout != null) {
          _edited.add(_Field.layout);
        }
        if (readingSize != null) {
          _edited.add(_Field.readingSize);
        }
        if (background != null) {
          _edited.add(_Field.background);
        }
        if (backgroundDim != null) {
          _edited.add(_Field.backgroundDim);
        }
        if (backgroundBlur != null) {
          _edited.add(_Field.backgroundBlur);
        }
        if (bubbleRadius != null) {
          _edited.add(_Field.bubbleRadius);
        }
        if (bubbleBlur != null) {
          _edited.add(_Field.bubbleBlur);
        }
        if (bubbleMaxWidth != null) {
          _edited.add(_Field.bubbleMaxWidth);
        }
        if (messageSpacing != null) {
          _edited.add(_Field.messageSpacing);
        }
        if (bubbleAlignment != null) {
          _edited.add(_Field.bubbleAlignment);
        }
        if (showAvatar != null) {
          _edited.add(_Field.showAvatar);
        }
        if (showName != null) {
          _edited.add(_Field.showName);
        }
        if (lineHeight != null || clearLineHeight) {
          _edited.add(_Field.lineHeight);
        }
        if (readingFont != null) {
          _edited.add(_Field.readingFont);
        }
      } else if (next == current) {
        return;
      }
      _pending = next;
      _scheduleSave();
    }
    value = next;
  }

  Future<bool>? _scheduleSave({bool retry = false, bool allowPaused = false}) {
    if ((_pausedForBackup && !allowPaused) ||
        _retiredAfterRestore ||
        !_loaded ||
        _pending == null ||
        (!retry && _failure.value != null)) {
      return _saving;
    }
    return _saving ??= Future.microtask(() async {
      try {
        while (_pending != null) {
          if ((_pausedForBackup && !allowPaused) ||
              _retiredAfterRestore ||
              _disposed) {
            break;
          }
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
              bubbleRadius: snapshot.bubbleRadius,
              bubbleBlur: snapshot.bubbleBlur,
              bubbleMaxWidth: snapshot.bubbleMaxWidth,
              messageSpacing: snapshot.messageSpacing,
              bubbleAlignment: snapshot.bubbleAlignment,
              showAvatar: snapshot.showAvatar,
              showName: snapshot.showName,
              lineHeight: snapshot.lineHeight,
              readingFont: snapshot.readingFont,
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

  /// 等待已有操作；冻结、退役或保存失败时返回 false，不会隐式重试。
  Future<bool> flush() => _flush();

  Future<bool> _flush({bool forBackup = false}) async {
    if (_retiredAfterRestore || (_pausedForBackup && !forBackup)) {
      return false;
    }
    if (_repository == null) {
      return true;
    }
    await _loading;
    final existingSave = _saving;
    if (existingSave != null) {
      await existingSave;
    }
    if (_retiredAfterRestore || (_pausedForBackup && !forBackup)) {
      return false;
    }
    if (_pending != null && _pausedForBackup && forBackup) {
      await _scheduleSave(allowPaused: true);
    }
    final saved = await _saving ?? (_loaded && _pending == null);
    return saved && _pending == null;
  }

  @override
  void pauseForBackup() {
    if (_retiredAfterRestore) {
      return;
    }
    _pausedForBackup = true;
  }

  @override
  Future<void> drainForBackup() async {
    if (!_pausedForBackup || _retiredAfterRestore) {
      return;
    }
    await ready;
    // A retry may still own a newer load after ready has completed with failure.
    // Always join that load and every accepted save before reporting failure.
    final saved = await _flush(forBackup: true);
    if (!saved) {
      throw StateError('Appearance writes did not reach a stable state');
    }
  }

  @override
  Future<void> resumeAfterBackup() async {
    if (_disposed || _retiredAfterRestore) {
      return;
    }
    _pausedForBackup = false;
    final saved = await _scheduleSave();
    if (saved == false) {
      throw StateError('Appearance save did not resume');
    }
  }

  @override
  void retireAfterRestore() {
    _pausedForBackup = true;
    _retiredAfterRestore = true;
  }

  /// 加载失败时先安全重读并合并本地操作；保存失败时只重试最新快照。
  Future<bool> retrySave() async {
    if (_repository == null) {
      return true;
    }
    if (_pausedForBackup || _retiredAfterRestore || _disposed) {
      return false;
    }
    if (!_loaded) {
      await _startLoad();
    }
    if (!_loaded) {
      return false;
    }
    return await _scheduleSave(retry: true) ?? true;
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _failure.dispose();
    super.dispose();
  }
}
