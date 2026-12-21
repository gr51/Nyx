// 为原生卡状态栏声明外部来源挂载点：核心不识别具体变量宏，解析由启用的插件提供。
import 'package:nyx/domain/models/status_hud_item.dart';

/// 某个插件负责的状态栏来源；[ownsReplacement] 判断正则替换文本是否属于本来源。
abstract interface class NativeStatusHudSource {
  String get id;

  bool ownsReplacement(String text);

  /// 从静态替换文本解析状态栏项；含动态模板或无法解析时返回 null。
  List<NyxCardStatusHudItem>? parse(String source);
}

/// 进程级登记表：插件启动时登记，租约撤销时移除。
final class NativeStatusHudSources {
  NativeStatusHudSources._();

  static final instance = NativeStatusHudSources._();

  final _items = <String, NativeStatusHudSource>{};

  List<NativeStatusHudSource> get sources => List.unmodifiable(_items.values);

  void register(String owner, NativeStatusHudSource source) =>
      _items[owner] = source;

  void unregister(String owner) => _items.remove(owner);

  void clear() => _items.clear();
}
