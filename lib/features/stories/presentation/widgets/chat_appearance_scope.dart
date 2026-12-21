// 将会话外观应用到当前子树，缓存主题以免流式更新扰动阅读位置。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';

import '../../domain/models/chat_appearance_overrides.dart';
import 'chat_appearance_adapter.dart';

import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';

export 'chat_appearance_adapter.dart' show ChatAppearanceAdapter;

class ChatAppearanceScope extends StatefulWidget {
  const ChatAppearanceScope({
    super.key,
    required this.overrides,
    required this.defaults,
    required this.child,
    this.layoutOverride,
  });

  final ChatAppearanceOverrides? overrides;
  final NyxAppearance defaults;
  final Widget child;
  final NyxLayoutMode? layoutOverride;

  static ChatAppearanceOverrides? overridesOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_ChatAppearanceSelection>()
      ?.overrides;

  @override
  State<ChatAppearanceScope> createState() => _ChatAppearanceScopeState();
}

class _ChatAppearanceScopeState extends State<ChatAppearanceScope> {
  ChatAppearanceOverrides? _overrides;
  NyxAppearance? _defaults;
  NyxLayoutMode? _layoutOverride;
  Brightness? _brightness;
  ComposerAppearance? _composer;
  bool? _smoothPriority;
  ThemeData? _theme;

  @override
  Widget build(BuildContext context) {
    final appearance = ChatAppearanceAdapter.resolve(
      widget.overrides,
      widget.defaults,
      layoutOverride: widget.layoutOverride,
    );
    final brightness = ChatAppearanceAdapter.brightnessFor(
      appearance.mode,
      MediaQuery.platformBrightnessOf(context),
    );
    final globalTheme = context.nyx;
    final smoothPriority = globalTheme.smoothPriority;
    final ComposerAppearance composer = (
      composerStyle:
          widget.overrides?.composerStyle ?? globalTheme.composerStyle,
      glassDegradeOnLowPerf:
          widget.overrides?.glassDegradeOnLowPerf ??
          globalTheme.glassDegradeOnLowPerf,
    );
    if (_theme == null ||
        _overrides != widget.overrides ||
        _defaults != widget.defaults ||
        _layoutOverride != widget.layoutOverride ||
        _brightness != brightness ||
        _composer != composer ||
        _smoothPriority != smoothPriority) {
      _overrides = widget.overrides;
      _defaults = widget.defaults;
      _layoutOverride = widget.layoutOverride;
      _brightness = brightness;
      _composer = composer;
      _smoothPriority = smoothPriority;
      _theme = buildNyxTheme(
        appearance.tokensFor(
          brightness,
          composer: composer,
          smoothPriority: smoothPriority,
        ),
      );
    }
    final overlay =
        (brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark)
            .copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
            );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: BackgroundImageSelectionScope(
        selection: widget.overrides?.backgroundImage,
        child: _ChatAppearanceSelection(
          overrides: widget.overrides,
          child: Theme(data: _theme!, child: widget.child),
        ),
      ),
    );
  }
}

class _ChatAppearanceSelection extends InheritedWidget {
  const _ChatAppearanceSelection({
    required this.overrides,
    required super.child,
  });

  final ChatAppearanceOverrides? overrides;

  @override
  bool updateShouldNotify(_ChatAppearanceSelection oldWidget) =>
      overrides != oldWidget.overrides;
}
