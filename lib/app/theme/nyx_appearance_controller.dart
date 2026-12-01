// 管理全局外观与输入区设置，串行保存并协调备份冻结与恢复。
import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../../features/appearance/domain/models/appearance_defaults.dart';
import '../../features/appearance/domain/repositories/appearance_repository.dart';
import '../../features/appearance/domain/services/theme_token_exchange.dart'
    show NyxThemeTokens;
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
  NyxTheme tokensFor(Brightness brightness, {ComposerAppearance? composer}) {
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
      composerStyle: composer?.composerStyle,
      glassDegradeOnLowPerf: composer?.glassDegradeOnLowPerf,
    );
  }

  AppearanceDefaults _toDefaults() => (
    mode: AppearanceMode.values.byName(mode.name),
    lightPreset: LightPresetId.values.byName(lightPreset.presetId.name),
    darkPreset: DarkPresetId.values.byName(darkPreset.presetId.name),
    layout: AppearanceLayout.values.byName(layout.name),
    readingSize: readingSize,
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
    readingFont: readingFont,
  );
}

NyxTheme _lightPreset(LightPresetId id) => switch (id) {
  LightPresetId.paperInk => NyxTheme.paperInk,
  LightPresetId.parchment => NyxTheme.parchment,
};

NyxTheme _darkPreset(DarkPresetId id) => switch (id) {
  DarkPresetId.darkStar => NyxTheme.darkStar,
  DarkPresetId.indigoMist => NyxTheme.indigoMist,
};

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
  composerStyle,
  glassDegradeOnLowPerf,
  sendKey,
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
        bubbleMaxWidth: 380.0,
        messageSpacing: 12.0,
        bubbleAlignment: BubbleAlignment.bySpeaker,
        showAvatar: true,
        showName: true,
        lineHeight: null,
        readingFont: ReadingFont.system,
      )) {
    ready = repository == null ? Future<void>.value() : _startLoad();
  }

  final AppearanceRepository? _repository;
  ComposerAppearance _composer = defaultComposerAppearance;
  ChatSendKey _sendKey = defaultChatSendKey;

  /// 聊天输入框的回车键行为，随外观文档一并保存。
  ChatSendKey get sendKey => _sendKey;

  ComposerStyle get composerStyle => _composer.composerStyle;
  bool get glassDegradeOnLowPerf => _composer.glassDegradeOnLowPerf;

  AppearanceSettings get settings =>
      (defaults: value._toDefaults(), composer: _composer, sendKey: _sendKey);

  NyxTheme tokensFor(Brightness brightness) =>
      value.tokensFor(brightness, composer: _composer);

  /// 首次读取已结束（不等待保存）；失败原因见 failure。
  late final Future<void> ready;
  final _failure = ValueNotifier<AppearancePersistenceFailure?>(null);
  ValueListenable<AppearancePersistenceFailure?> get failure => _failure;

  final _edited = <_Field>{};
  bool _loaded = false;
  bool _disposed = false;
  bool _pausedForBackup = false;
  bool _retiredAfterRestore = false;
  ({
    NyxAppearance appearance,
    ComposerAppearance composer,
    ChatSendKey sendKey,
  })?
  _pending;
  Future<void>? _loading;
  Future<bool>? _saving;

  void _report(AppearancePersistenceFailure? reason) {
    if (!_disposed) {
      _failure.value = reason;
    }
  }

  Future<void> _startLoad() => _loading ??= Future.microtask(() async {
    try {
      final repository = _repository!;
      final storedSettings = repository is AppearanceSettingsRepository
          ? await repository.loadSettings()
          : null;
      final stored = repository is AppearanceSettingsRepository
          ? storedSettings?.defaults
          : await repository.load();
      final local = _pending?.appearance ?? value;
      final localComposer = _pending?.composer ?? _composer;
      final storedComposer = storedSettings?.composer;
      final ComposerAppearance restoredComposer = (
        composerStyle: _edited.contains(_Field.composerStyle)
            ? localComposer.composerStyle
            : storedComposer?.composerStyle ?? localComposer.composerStyle,
        glassDegradeOnLowPerf: _edited.contains(_Field.glassDegradeOnLowPerf)
            ? localComposer.glassDegradeOnLowPerf
            : storedComposer?.glassDegradeOnLowPerf ??
                  localComposer.glassDegradeOnLowPerf,
      );
      final restoredSendKey = _edited.contains(_Field.sendKey)
          ? _pending?.sendKey ?? _sendKey
          : storedSettings?.sendKey ?? _pending?.sendKey ?? _sendKey;
      final restored = stored == null
          ? local
          : (
              mode: _edited.contains(_Field.mode)
                  ? local.mode
                  : ThemeMode.values.byName(stored.mode.name),
              lightPreset: _edited.contains(_Field.lightPreset)
                  ? local.lightPreset
                  : _lightPreset(stored.lightPreset),
              darkPreset: _edited.contains(_Field.darkPreset)
                  ? local.darkPreset
                  : _darkPreset(stored.darkPreset),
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
        _pending = (
          appearance: restored,
          composer: restoredComposer,
          sendKey: restoredSendKey,
        );
      }
      _edited.clear();
      _loaded = true;
      if (!_disposed) {
        _publish(restored, restoredComposer, restoredSendKey);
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
    if (!value.isFinite || value < 160 || value > 560) {
      throw RangeError.range(value, 160, 560);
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
  void setComposerStyle(ComposerStyle style) => _update(composerStyle: style);
  void setGlassDegradeOnLowPerf(bool enabled) =>
      _update(glassDegradeOnLowPerf: enabled);
  void setSendKey(ChatSendKey key) => _update(sendKey: key);

  void applyThemeTokens(NyxThemeTokens tokens) {
    final settings = tokens.clamped().toAppearanceSettings();
    final defaults = settings.defaults;
    _update(
      mode: ThemeMode.values.byName(defaults.mode.name),
      lightPreset: _lightPreset(defaults.lightPreset),
      darkPreset: _darkPreset(defaults.darkPreset),
      layout: NyxLayoutMode.values.byName(defaults.layout.name),
      readingSize: defaults.readingSize,
      background: defaults.background,
      backgroundDim: defaults.backgroundDim,
      backgroundBlur: defaults.backgroundBlur,
      bubbleRadius: defaults.bubbleRadius,
      bubbleBlur: defaults.bubbleBlur,
      bubbleMaxWidth: defaults.bubbleMaxWidth,
      messageSpacing: defaults.messageSpacing,
      bubbleAlignment: defaults.bubbleAlignment,
      showAvatar: defaults.showAvatar,
      showName: defaults.showName,
      lineHeight: defaults.lineHeight,
      clearLineHeight: defaults.lineHeight == null,
      readingFont: defaults.readingFont,
      composerStyle: settings.composer.composerStyle,
      glassDegradeOnLowPerf: settings.composer.glassDegradeOnLowPerf,
    );
  }

  void _publish(
    NyxAppearance next,
    ComposerAppearance composer, [
    ChatSendKey? sendKey,
  ]) {
    final composerChanged =
        _composer != composer || (sendKey != null && sendKey != _sendKey);
    _composer = composer;
    if (sendKey != null) _sendKey = sendKey;
    if (next != value) {
      value = next;
    } else if (composerChanged) {
      notifyListeners();
    }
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
    ComposerStyle? composerStyle,
    bool? glassDegradeOnLowPerf,
    ChatSendKey? sendKey,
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
    final ComposerAppearance nextComposer = (
      composerStyle: composerStyle ?? _composer.composerStyle,
      glassDegradeOnLowPerf:
          glassDegradeOnLowPerf ?? _composer.glassDegradeOnLowPerf,
    );
    final nextSendKey = sendKey ?? _sendKey;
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
        if (composerStyle != null) {
          _edited.add(_Field.composerStyle);
        }
        if (glassDegradeOnLowPerf != null) {
          _edited.add(_Field.glassDegradeOnLowPerf);
        }
        if (sendKey != null) {
          _edited.add(_Field.sendKey);
        }
      } else if (next == current &&
          nextComposer == _composer &&
          nextSendKey == _sendKey) {
        return;
      }
      _pending = (
        appearance: next,
        composer: nextComposer,
        sendKey: nextSendKey,
      );
      _scheduleSave();
    }
    _publish(next, nextComposer, nextSendKey);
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
            final repository = _repository!;
            final defaults = snapshot.appearance._toDefaults();
            if (repository is AppearanceSettingsRepository) {
              await repository.saveSettings((
                defaults: defaults,
                composer: snapshot.composer,
                sendKey: snapshot.sendKey,
              ));
            } else {
              await repository.save(defaults);
            }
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
