// 声明回复变量投影的插件挂载点：核心只维护契约与注册表，具体投影语义由启用的插件安装。
import '../models/chat_message_stream.dart';
import '../models/chat_reply.dart';
import '../models/chat_turn.dart';

/// 回复变量投影：从会话基础变量与已授权的选中回复重放，得到只读的会话变量。
/// 实现由插件提供；核心只在读取与授权时调用，不识别任何具体指令格式。
abstract interface class ReplyVariableProjector {
  /// [endBefore] 是不包含的物理回合索引；为 null 时重放到全部回合。
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  });

  /// 用包含本候选旧授权的 [variables] 验证本轮新片段；失败则整段不发布。
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  });
}

/// 只读候选视图。没有增量时引用快照中的来源候选，避免重复传输变量树。
typedef MessageVariableView = ({
  int target,
  int source,
  String key,
  Map<String, Object?>? value,
});

abstract interface class MessageVariableProjector
    implements ReplyVariableProjector {
  MessageVariableView? latestView(
    ChatMessageStream stream,
    List<ChatTurn> turns,
  );
}

/// 每个会话各自的投影实例，插件以闭包形式提供。
typedef ReplyVariableProjectorFactory = ReplyVariableProjector Function();

/// 剥离助手正文中不展示的插件指令块；未安装实现时原样返回。
typedef ReplyDirectiveStripper = String Function(String text);

typedef _ProjectionOwner = ({
  String sessionId,
  Object registration,
  ReplyVariableProjectorFactory create,
  ReplyDirectiveStripper strip,
});

/// 进程级挂载点：插件启动时按会话安装，租约撤销时卸载；
/// 同一会话内安装顺序靠后者生效，不同会话互不可见。
final class ReplyVariableProjection {
  ReplyVariableProjection._();

  static final _owners = <String, _ProjectionOwner>{};
  static var _generation = 0;

  /// 安装或替换 [owner] 在 [sessionId] 会话内声明的投影与指令剥离实现。
  /// 替换视为最新登记；返回的撤销句柄只移除本次登记，不影响后续替换。
  static void Function() install({
    required String owner,
    required String sessionId,
    required ReplyVariableProjectorFactory create,
    required ReplyDirectiveStripper strip,
  }) {
    final registration = Object();
    // Map 覆盖旧值不会移动顺序，先移除才能让替换后的提供者取得最后优先级。
    _owners.remove(owner);
    _owners[owner] = (
      sessionId: sessionId,
      registration: registration,
      create: create,
      strip: strip,
    );
    _generation++;
    return () {
      if (!identical(_owners[owner]?.registration, registration)) return;
      uninstall(owner);
    };
  }

  /// 撤销 [owner] 当前登记；租约回收使用 [install] 返回的句柄，避免误撤销新登记。
  /// 同一会话的其余提供者按登记顺序最后一个生效，其他会话保持不变。
  static void uninstall(String owner) {
    if (_owners.remove(owner) == null) return;
    _generation++;
  }

  /// 每次安装或卸载都会递增，持有投影缓存的调用方据此重建。
  static int get generation => _generation;

  /// 任意会话存在投影提供者；具体会话是否启用使用 [isInstalledFor]。
  static bool get isInstalled => _owners.isNotEmpty;

  /// 指定会话是否安装了投影提供者。
  static bool isInstalledFor(String sessionId) => _ownerFor(sessionId) != null;

  /// 为单个会话新建投影实例；该会话未安装插件时返回 null，核心按无投影处理。
  static ReplyVariableProjector? createProjector({required String sessionId}) =>
      _ownerFor(sessionId)?.create();

  /// 按正文所属会话剥离插件指令；缺少身份或该会话无提供者时原样返回。
  static String stripDirectives(String text, {String? sessionId}) =>
      sessionId == null ? text : _ownerFor(sessionId)?.strip(text) ?? text;

  static _ProjectionOwner? _ownerFor(String sessionId) {
    if (sessionId.isEmpty) return null;
    _ProjectionOwner? active;
    for (final owner in _owners.values) {
      if (owner.sessionId == sessionId) active = owner;
    }
    return active;
  }
}
