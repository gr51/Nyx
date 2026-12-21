// 统一全应用核心语义图标映射，保持线性圆角风格一致并消除不同入口重复使用同一图标的问题。
import 'package:material_ui/material_ui.dart';

abstract final class NyxIcons {
  // 导航与核心模块
  static const IconData drawer = Icons.menu_rounded;
  static const IconData sessionPanel = Icons.tune_rounded;
  static const IconData characters = Icons.people_outline_rounded;
  static const IconData studio = Icons.dashboard_customize_outlined;
  static const IconData plugins = Icons.extension_outlined;
  static const IconData presets = Icons.auto_fix_high_outlined;
  static const IconData worldbook = Icons.menu_book_outlined;
  static const IconData storyScript = Icons.auto_stories_outlined;
  static const IconData models = Icons.hub_outlined;
  static const IconData appearance = Icons.brush_outlined;
  static const IconData memory = Icons.psychology_alt_outlined;
  static const IconData personas = Icons.badge_outlined;
  static const IconData characterOverrides = Icons.manage_accounts_outlined;
  static const IconData promptPreview = Icons.article_outlined;
  static const IconData notes = Icons.sticky_note_2_outlined;
  static const IconData tables = Icons.table_chart_outlined;
  static const IconData rules = Icons.rule_rounded;
  static const IconData sampling = Icons.equalizer_rounded;
  static const IconData regex = Icons.code_rounded;
  static const IconData quickPhrases = Icons.bolt_outlined;
  static const IconData group = Icons.group_outlined;
  static const IconData moreResources = Icons.widgets_outlined;
  static const IconData backup = Icons.cloud_sync_outlined;
  static const IconData settings = Icons.settings_outlined;
  static const IconData bookmarks = Icons.bookmark_border_rounded;
  static const IconData search = Icons.search_rounded;
  static const IconData restart = Icons.add_comment_outlined;
  static const IconData stats = Icons.insights_outlined;

  // 对话输入与通用操作
  static const IconData addAction = Icons.add_rounded;
  static const IconData expand = Icons.open_in_full_rounded;
  static const IconData send = Icons.arrow_upward_rounded;
  static const IconData stop = Icons.stop_rounded;
  static const IconData copy = Icons.content_copy_rounded;
  static const IconData regenerate = Icons.refresh_rounded;
  static const IconData more = Icons.more_horiz_rounded;
  static const IconData check = Icons.check_rounded;
  static const IconData selectChevron = Icons.unfold_more_rounded;
  static const IconData chevronRight = Icons.chevron_right_rounded;
  static const IconData chevronDown = Icons.expand_more_rounded;
  static const IconData chevronUp = Icons.expand_less_rounded;
  static const IconData filter = Icons.filter_list_rounded;
  static const IconData sort = Icons.swap_vert_rounded;
  static const IconData tag = Icons.sell_outlined;
  static const IconData close = Icons.close_rounded;
}
