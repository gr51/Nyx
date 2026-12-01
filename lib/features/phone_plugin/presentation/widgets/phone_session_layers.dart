// 会话层扩展点：小手机的浮动入口与全屏页，以原生控件内容交给宿主挂载。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';

import '../../domain/services/phone_session.dart';
import '../pages/phone_page.dart';
import '../view_models/phone_view_model.dart';
import 'phone_floating_entry.dart';

final class PhoneSessionLayer implements NyxSessionLayer {
  PhoneSessionLayer(this._session, this.kind);

  final PhoneSession _session;

  @override
  final NyxSessionLayerKind kind;

  @override
  String get id => kind == NyxSessionLayerKind.floating ? 'phone' : 'phone-full';

  /// 宿主把标签用作入口按钮的提示与读屏文字，未读数随标签一起播报。
  @override
  String get label {
    final title = _session.config.title;
    final unread = _session.state.totalUnread;
    final base = kind == NyxSessionLayerKind.floating ? title : '$title全屏';
    return unread > 0 ? '$base，$unread 条未读' : base;
  }

  @override
  String get iconName => 'chat';

  @override
  NyxRenderedContent build() => NyxWidgetContent(
    (_) => kind == NyxSessionLayerKind.floating
        ? PhoneFloatingEntry(create: _create)
        : PhonePage(create: _create),
  );

  PhoneViewModel _create() => PhoneViewModel(_session);
}
