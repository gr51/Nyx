// 按持久授权、全局启用、保留摘要和依赖闭包统一解析会话插件准入。
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';

import '../models/chat_plugin_grant.dart';

enum ChatPluginAuthorizationIssue {
  notInstalled,
  globallyDisabled,
  versionUnavailable,
  capabilitiesChanged,
  dependencyUnavailable,
}

final class ChatPluginAuthorization {
  ChatPluginAuthorization._(this.grants, this.installations, this.issues);

  factory ChatPluginAuthorization.resolve({
    required Iterable<ChatPluginGrant> grants,
    required Iterable<PluginInstallation> installed,
    required Iterable<PluginInstallation> enabled,
    required Map<String, Map<String, PluginInstallation>> retained,
  }) {
    final installedIds = {for (final item in installed) item.manifest.id};
    final enabledIds = {for (final item in enabled) item.manifest.id};
    final candidates = <ChatPluginGrant>[];
    final versions = <String, PluginInstallation>{};
    final issues = <String, ChatPluginAuthorizationIssue>{};
    final seen = <String>{};
    for (final grant in grants) {
      if (!seen.add(grant.id)) {
        throw const FormatException('Duplicate session plugin grant');
      }
      // 原生卡规则与卡内脚本有自己的文档摘要授权，不依赖脚本包安装。
      if (grant.isNativeCardGrant) continue;
      final installation = retained[grant.id]?[grant.digest];
      if (!installedIds.contains(grant.id)) {
        issues[grant.id] = ChatPluginAuthorizationIssue.notInstalled;
      } else if (!enabledIds.contains(grant.id)) {
        issues[grant.id] = ChatPluginAuthorizationIssue.globallyDisabled;
      } else if (installation == null ||
          installation.manifest.id != grant.id ||
          installation.digest != grant.digest) {
        issues[grant.id] = ChatPluginAuthorizationIssue.versionUnavailable;
      } else {
        final approved = {
          for (final capability in installation.grantedCapabilities)
            if (installation.manifest.capabilities.contains(capability))
              capability.id,
        };
        if (!approved.containsAll(grant.capabilities)) {
          issues[grant.id] = ChatPluginAuthorizationIssue.capabilitiesChanged;
          continue;
        }
        candidates.add(grant);
        versions[grant.id] = installation;
      }
    }
    final ordered = runnableInDependencyOrder(
      candidates,
      idOf: (grant) => grant.id,
      dependenciesOf: (grant) =>
          installationDependencyIds(versions[grant.id]!.manifest.contributions),
      dependencyAllowed: (grant, dependency) =>
          installationDependencyAcceptsVersion(
            versions[grant.id]!.manifest.contributions,
            dependency.id,
            versions[dependency.id]!.manifest.version,
          ),
    );
    final runnableIds = {for (final grant in ordered) grant.id};
    for (final grant in candidates) {
      if (!runnableIds.contains(grant.id)) {
        issues[grant.id] = ChatPluginAuthorizationIssue.dependencyUnavailable;
      }
    }
    return ChatPluginAuthorization._(
      List.unmodifiable(ordered),
      Map.unmodifiable(versions),
      Map.unmodifiable(issues),
    );
  }

  factory ChatPluginAuthorization.fromRepository(
    Iterable<ChatPluginGrant> grants,
    PluginInstallationRepository repository,
  ) => ChatPluginAuthorization.resolve(
    grants: grants,
    installed: repository.installedSnapshot,
    enabled: repository.enabledInstallations,
    retained: repository.retainedInstallations,
  );

  final List<ChatPluginGrant> grants;
  final Map<String, PluginInstallation> installations;
  final Map<String, ChatPluginAuthorizationIssue> issues;

  bool allows(ChatPluginGrant grant) => grants.contains(grant);

  static ChatPluginGrant grantFor(PluginInstallation installation) =>
      ChatPluginGrant(
        id: installation.manifest.id,
        digest: installation.digest,
        capabilities: [
          for (final capability in installation.grantedCapabilities)
            if (installation.manifest.capabilities.contains(capability))
              capability.id,
        ],
      );

  /// 将仍引用旧预装摘要的持久授权升级到当前预装版本；非预装或摘要不在升级链内保持原样。
  static List<ChatPluginGrant> migrateBundledGrants(
    Iterable<ChatPluginGrant> grants,
    PluginInstallationRepository repository,
  ) {
    final enabledById = {
      for (final item in repository.enabledInstallations) item.manifest.id: item,
    };
    final catalog = repository.bundledCatalog;
    final result = <ChatPluginGrant>[];
    for (final grant in grants) {
      if (grant.isNativeCardGrant) {
        result.add(grant);
        continue;
      }
      final current = enabledById[grant.id];
      final entry = catalog.byId(grant.id);
      if (current != null &&
          current.source == PluginSource.appProvided &&
          current.digest != grant.digest &&
          entry != null &&
          entry.previousDigests.contains(grant.digest)) {
        result.add(grantFor(current));
      } else {
        result.add(grant);
      }
    }
    return List.unmodifiable(result);
  }

  /// 只生成待持久化的候选，不在运行时替会话补权或截断超限集合。
  static List<ChatPluginGrant> defaultCandidates(
    PluginInstallationRepository repository,
  ) => List.unmodifiable([
    for (final installation in repository.enabledInstallations)
      grantFor(installation),
  ]);
}
