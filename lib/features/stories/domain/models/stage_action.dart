// 通用舞台协议动作与统一舞台状态快照：供视觉小说、小说与气泡三种布局共享舞台调度语义。

enum StageActionKind {
  background,
  sprite,
  expression,
  camera,
  bgm,
  sfx,
  transition,
  speakerFocus,
}

enum StageCameraPreset {
  normal,
  closeUp,
  wide,
  panLeft,
  panRight,
  shake,
}

enum StageTransitionKind {
  fade,
  cut,
  dissolve,
  slide,
}

/// 单条结构化舞台动作指令（由模型输出、插件脚本或规则统一产生）。
final class StageAction {
  const StageAction({
    required this.kind,
    this.target = '',
    this.value = '',
    this.params = const {},
  });

  final StageActionKind kind;
  final String target;
  final String value;
  final Map<String, String> params;

  @override
  bool operator ==(Object other) {
    if (other is! StageAction) return false;
    if (other.kind != kind || other.target != target || other.value != value) {
      return false;
    }
    if (other.params.length != params.length) return false;
    for (final entry in params.entries) {
      if (other.params[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(kind, target, value, Object.hashAll(params.entries));
}

/// 聚合单条或多条舞台动作后的当前舞台状态快照。
final class StageSnapshot {
  const StageSnapshot({
    this.backgroundId,
    this.spriteId,
    this.expression,
    this.speakerFocus,
    this.camera = StageCameraPreset.normal,
    this.transition = StageTransitionKind.fade,
    this.bgm,
    this.lastSfx,
  });

  const StageSnapshot.initial()
    : backgroundId = null,
      spriteId = null,
      expression = null,
      speakerFocus = null,
      camera = StageCameraPreset.normal,
      transition = StageTransitionKind.fade,
      bgm = null,
      lastSfx = null;

  final String? backgroundId;
  final String? spriteId;
  final String? expression;
  final String? speakerFocus;
  final StageCameraPreset camera;
  final StageTransitionKind transition;
  final String? bgm;
  final String? lastSfx;

  bool get hasAnyDirective =>
      backgroundId != null ||
      spriteId != null ||
      expression != null ||
      speakerFocus != null ||
      camera != StageCameraPreset.normal ||
      transition != StageTransitionKind.fade ||
      bgm != null ||
      lastSfx != null;

  StageSnapshot apply(Iterable<StageAction> actions) {
    var nextBg = backgroundId;
    var nextSprite = spriteId;
    var nextExpr = expression;
    var nextFocus = speakerFocus;
    var nextCamera = camera;
    var nextTransition = transition;
    var nextBgm = bgm;
    var nextSfx = lastSfx;

    for (final action in actions) {
      final val = action.value.trim();
      switch (action.kind) {
        case StageActionKind.background:
          nextBg = val.isEmpty || val == 'none' ? null : val;
        case StageActionKind.sprite:
          nextSprite = val.isEmpty || val == 'none' ? null : val;
        case StageActionKind.expression:
          nextExpr = val.isEmpty || val == 'none' ? null : val;
        case StageActionKind.speakerFocus:
          nextFocus = val.isEmpty || val == 'none' ? null : val;
        case StageActionKind.camera:
          nextCamera = _parseCamera(val);
        case StageActionKind.transition:
          nextTransition = _parseTransition(val);
        case StageActionKind.bgm:
          nextBgm = val.isEmpty || val == 'stop' || val == 'none' ? null : val;
        case StageActionKind.sfx:
          nextSfx = val.isEmpty ? null : val;
      }
    }

    return StageSnapshot(
      backgroundId: nextBg,
      spriteId: nextSprite,
      expression: nextExpr,
      speakerFocus: nextFocus,
      camera: nextCamera,
      transition: nextTransition,
      bgm: nextBgm,
      lastSfx: nextSfx,
    );
  }

  static StageCameraPreset _parseCamera(String value) => switch (value.toLowerCase()) {
    'closeup' || 'close_up' || 'close' || 'zoom' => StageCameraPreset.closeUp,
    'wide' || 'out' => StageCameraPreset.wide,
    'left' || 'pan_left' || 'panleft' => StageCameraPreset.panLeft,
    'right' || 'pan_right' || 'panright' => StageCameraPreset.panRight,
    'shake' => StageCameraPreset.shake,
    _ => StageCameraPreset.normal,
  };

  static StageTransitionKind _parseTransition(String value) => switch (value.toLowerCase()) {
    'cut' || 'instant' => StageTransitionKind.cut,
    'dissolve' => StageTransitionKind.dissolve,
    'slide' => StageTransitionKind.slide,
    _ => StageTransitionKind.fade,
  };

  @override
  bool operator ==(Object other) =>
      other is StageSnapshot &&
      other.backgroundId == backgroundId &&
      other.spriteId == spriteId &&
      other.expression == expression &&
      other.speakerFocus == speakerFocus &&
      other.camera == camera &&
      other.transition == transition &&
      other.bgm == bgm &&
      other.lastSfx == lastSfx;

  @override
  int get hashCode => Object.hash(
    backgroundId,
    spriteId,
    expression,
    speakerFocus,
    camera,
    transition,
    bgm,
    lastSfx,
  );
}
