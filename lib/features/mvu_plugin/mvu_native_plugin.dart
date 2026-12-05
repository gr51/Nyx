// MVU 第一方原生插件：托管会话变量投影与 <UpdateVariable> 规则导入，核心只看到普通变量。
import 'dart:async';

import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/smart_import/domain/services/native_status_hud_source.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart';

import 'domain/mvu_plugin_ids.dart';
import 'domain/mvu_reply_projection.dart';
import 'domain/mvu_status_hud_source.dart';
import 'domain/mvu_rule_import_interpreter.dart';

/// 内置目录的组合点与插件运行时共用同一实现；每个租约按会话登记，撤销时只移除自己。
abstract final class MvuNativePlugin {
  static const id = MvuPluginIds.manifestId;
  static int _leaseSerial = 0;

  static PluginManifestV2 manifest() => PluginManifestV2(
    id: id,
    name: 'MVU 变量更新',
    version: MvuPluginIds.version,
    minAppVersion: '1.0.0',
    contributions: PluginContributionManifest(
      dependencies: MvuPluginIds.dependencies,
    ),
  );

  /// 会话租约启动时才挂载核心投影与导入解释器；禁用插件后核心按普通变量聊天。
  static Future<void> start(
    NyxPluginRelease release,
    NyxPluginHostContext nyx,
  ) async {
    final owner = '$id@${nyx.sessionId}#${++_leaseSerial}';
    final revokeProjection = _install(owner, nyx.sessionId);
    unawaited(
      nyx.revoked.then((_) {
        revokeProjection();
        RuleImportInterpreters.instance.unregister(owner);
        NativeStatusHudSources.instance.unregister(owner);
      }),
    );
  }

  static void Function() _install(String owner, String sessionId) {
    final revokeProjection = ReplyVariableProjection.install(
      owner: owner,
      sessionId: sessionId,
      create: MvuReplyProjector.new,
      strip: stripMvuDirectives,
    );
    RuleImportInterpreters.instance.register(
      owner,
      const MvuUpdateVariableInterpreter(),
    );
    NativeStatusHudSources.instance.register(owner, const MvuStatusHudSource());
    return revokeProjection;
  }
}
