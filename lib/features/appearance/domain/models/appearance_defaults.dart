// 定义全局外观和输入区设置的持久值，不依赖界面主题或会话覆盖。
enum AppearanceMode { light, dark, system }

enum LightPresetId { paperInk, parchment }

enum DarkPresetId { darkStar, indigoMist }

enum AppearanceLayout { bubble, novel, galgame }

enum ReadingFont { system, sansSerif, serif, monospace }

enum BubbleAlignment { bySpeaker, start, end }

enum AppearanceBackground { plain, mist, paper }

enum ComposerStyle { floating, standard, toolbar }

/// 输入框回车键行为：换行时由发送按钮发送，发送时回车直接提交。
enum ChatSendKey { newline, enter }

const defaultChatSendKey = ChatSendKey.newline;
const defaultImmersiveMode = false;
const defaultSmoothPriority = false;
const defaultCharacterExpressions = true;
const defaultAppearanceLayout = AppearanceLayout.bubble;
const defaultBubbleRadius = 18.0;
const defaultBubbleBlur = 0.0;
const minBubbleMaxWidth = 160.0;
const maxBubbleMaxWidth = 1200.0;
const defaultBubbleMaxWidth = maxBubbleMaxWidth;
const defaultMessageSpacing = 12.0;
const defaultBubbleAlignment = BubbleAlignment.bySpeaker;
const defaultShowAvatar = true;
const defaultShowName = true;

/// 聊天高影响操作的二次确认开关。
typedef ChatConfirmationSettings = ({
  bool confirmBeforeSend,
  bool confirmBeforeRegenerate,
  bool confirmBeforeDelete,
});

const ChatConfirmationSettings defaultChatConfirmations = (
  confirmBeforeSend: false,
  confirmBeforeRegenerate: false,
  confirmBeforeDelete: true,
);

typedef ComposerAppearance = ({
  ComposerStyle composerStyle,
  bool glassDegradeOnLowPerf,
});

const defaultComposerStyle = ComposerStyle.floating;
const defaultGlassDegradeOnLowPerf = true;
const ComposerAppearance defaultComposerAppearance = (
  composerStyle: defaultComposerStyle,
  glassDegradeOnLowPerf: defaultGlassDegradeOnLowPerf,
);

bool isValidBackgroundDim(num value) =>
    value.isFinite && value >= 0 && value <= 75;
bool isValidBackgroundBlur(num value) =>
    value.isFinite && value >= 0 && value <= 20;

typedef AppearanceDefaults = ({
  AppearanceMode mode,
  LightPresetId lightPreset,
  DarkPresetId darkPreset,
  AppearanceLayout layout,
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

/// 完整的外观快照；基础记录保留原有字段结构。
typedef AppearanceSettings = ({
  AppearanceDefaults defaults,
  ComposerAppearance composer,
  ChatSendKey sendKey,
  bool immersiveMode,
  ChatConfirmationSettings confirmations,
  bool smoothPriority,
  bool characterExpressions,
});
