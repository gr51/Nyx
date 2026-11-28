// 汇总当前卡片的静态依赖与后台脚本元信息，只返回有界脱敏诊断，不加载或执行脚本。
import 'dart:async';
import 'dart:convert';

import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_dependency_inventory.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';

const chatCardDependencyMaxScanBytes = 1024 * 1024;
const chatCardDependencyMaxSources = 48;
const chatCardDependencyMaxEntries = 512;
const chatCardDependencyMetadataTimeout = Duration(seconds: 3);

enum ChatCardScriptInventoryStatus {
  read,
  notAvailable,
  invalid,
  limited,
  notApplicable,
}

enum ChatCardDependencyNotice {
  staticInspectionOnly,
  backgroundScriptsNotExecuted,
  relativeBaseRequired,
  incompleteScan,
  sourceLimit,
  dependencyLimit,
  scriptInventoryUnavailable,
  invalidScriptInventory,
  scriptInventoryLimit;

  String get label => switch (this) {
    staticInspectionOnly => '仅检查静态依赖，不代表卡片或脚本能够运行。',
    backgroundScriptsNotExecuted => '卡内后台脚本仅作清点，未执行。',
    relativeBaseRequired => '相对依赖缺少实际文档地址，未猜测资源位置。',
    incompleteScan => '静态依赖诊断不完整，未确认部分依赖。',
    sourceLimit => '部分内容超出静态扫描预算。',
    dependencyLimit => '依赖数量超过诊断上限，仅显示已检查部分。',
    scriptInventoryUnavailable => '暂时无法读取后台脚本清单。',
    invalidScriptInventory => '后台脚本清单格式无法识别。',
    scriptInventoryLimit => '后台脚本清单超出检查上限。',
  };
}

/// Counts describe inspected declarations, not unique files or runtime support.
/// Zero script counts are not proof of absence unless the inventory was read or
/// was not applicable. Names, identities, URLs and source text are never retained.
final class ChatCardDependencies {
  ChatCardDependencies._(_ChatCardDependencyScan scan)
    : frameCount = scan.frameCount,
      scannedFrameCount = scan.scannedFrameCount,
      backgroundScriptCount = scan.backgroundScriptCount,
      enabledScriptCount = scan.enabledScriptCount,
      scannedBackgroundScriptCount = scan.scannedBackgroundScriptCount,
      registeredCount = scan.registeredCount,
      missingCount = scan.missingCount,
      blockedCount = scan.blockedCount,
      rejectedCount = scan.rejectedCount,
      relativeBaseRequiredCount = scan.relativeBaseRequiredCount,
      incomplete = scan.incomplete,
      scriptInventoryStatus = scan.scriptInventoryStatus,
      notices = List.unmodifiable(scan.notices);

  final int frameCount;
  final int scannedFrameCount;
  final int backgroundScriptCount;

  /// Card-declared effective setting, including the containing folder's flag.
  /// It does not indicate user authorization or execution.
  final int enabledScriptCount;
  final int scannedBackgroundScriptCount;
  final int registeredCount;
  final int missingCount;
  final int blockedCount;
  final int rejectedCount;
  final int relativeBaseRequiredCount;
  final bool incomplete;
  final ChatCardScriptInventoryStatus scriptInventoryStatus;
  final List<ChatCardDependencyNotice> notices;

  int get dependencyCount =>
      registeredCount + missingCount + blockedCount + rejectedCount;
  bool get hasUnavailableDependencies =>
      missingCount + blockedCount + rejectedCount > 0;

  Map<String, Object> toJson() => {
    'frameCount': frameCount,
    'scannedFrameCount': scannedFrameCount,
    'backgroundScriptCount': backgroundScriptCount,
    'enabledScriptCount': enabledScriptCount,
    'scannedBackgroundScriptCount': scannedBackgroundScriptCount,
    'registeredCount': registeredCount,
    'missingCount': missingCount,
    'blockedCount': blockedCount,
    'rejectedCount': rejectedCount,
    'relativeBaseRequiredCount': relativeBaseRequiredCount,
    'incomplete': incomplete,
    'scriptInventoryStatus': scriptInventoryStatus.name,
    'notices': [for (final notice in notices) notice.name],
  };

  @override
  String toString() => 'ChatCardDependencies(${jsonEncode(toJson())})';
}

/// Call when document/asset inputs change, not for every renderer status update.
/// The optional repository is only queried through its bounded public-data read.
/// No document URL is available here: relative references remain base-required.
Future<ChatCardDependencies> inspectChatCardDependencies({
  required CompatibilityProjection projection,
  required CompatibilityAssets assets,
  required CharacterCard character,
  CharacterRepository? repository,
}) async {
  final scan = _ChatCardDependencyScan(assets);
  try {
    final frames = projection.frames;
    scan.frameCount = frames.length;
    for (final frame in frames) {
      scan.inspect(frame.document, isHtml: true);
    }
  } catch (_) {
    // Diagnostic rejection must not become a card-rendering failure.
    scan.markIncomplete();
  }

  final metadataExpected =
      character.isLibraryManaged || character.hasEmbeddedScripts;
  if (repository is! CharacterPublicDataRepository) {
    if (metadataExpected) scan.inventoryUnavailable();
  } else {
    try {
      final data = await (repository as CharacterPublicDataRepository)
          .loadPublicData(character.id)
          .timeout(chatCardDependencyMetadataTimeout);
      if (data == null) {
        if (metadataExpected) scan.inventoryUnavailable();
      } else {
        // Public fields only. Do not interpret other fields as alternate code,
        // URLs, dependency lists or permissions.
        final inventory = CharacterScriptInventory.extract({
          if (data.containsKey('extensions')) 'extensions': data['extensions'],
        }, cardId: character.id);
        scan.scriptInventoryStatus = ChatCardScriptInventoryStatus.read;
        scan.backgroundScriptCount = inventory.scripts.length;
        scan.enabledScriptCount = inventory.scripts
            .where((script) => script.effectivelyEnabled)
            .length;
        if (inventory.scripts.isNotEmpty) {
          scan.notices.add(
            ChatCardDependencyNotice.backgroundScriptsNotExecuted,
          );
        }
        for (final script in inventory.scripts) {
          scan.inspect(script.content, isHtml: false);
        }
      }
    } on CharacterScriptInventoryException catch (error) {
      final limited =
          error.issue == CharacterScriptInventoryIssue.limitExceeded;
      scan.scriptInventoryStatus = limited
          ? ChatCardScriptInventoryStatus.limited
          : ChatCardScriptInventoryStatus.invalid;
      scan.notices.add(
        limited
            ? ChatCardDependencyNotice.scriptInventoryLimit
            : ChatCardDependencyNotice.invalidScriptInventory,
      );
      scan.markIncomplete();
    } catch (_) {
      scan.inventoryUnavailable();
    }
  }
  return ChatCardDependencies._(scan);
}

final class _ChatCardDependencyScan {
  _ChatCardDependencyScan(this.assets);

  final CompatibilityAssets assets;
  final notices = <ChatCardDependencyNotice>{
    ChatCardDependencyNotice.staticInspectionOnly,
  };
  var frameCount = 0;
  var scannedFrameCount = 0;
  var backgroundScriptCount = 0;
  var enabledScriptCount = 0;
  var scannedBackgroundScriptCount = 0;
  var registeredCount = 0;
  var missingCount = 0;
  var blockedCount = 0;
  var rejectedCount = 0;
  var relativeBaseRequiredCount = 0;
  var incomplete = false;
  var scriptInventoryStatus = ChatCardScriptInventoryStatus.notApplicable;
  var _bytes = 0;
  var _sources = 0;
  var _entries = 0;

  void markIncomplete() {
    incomplete = true;
    notices.add(ChatCardDependencyNotice.incompleteScan);
  }

  void inventoryUnavailable() {
    scriptInventoryStatus = ChatCardScriptInventoryStatus.notAvailable;
    notices.add(ChatCardDependencyNotice.scriptInventoryUnavailable);
    markIncomplete();
  }

  void inspect(String source, {required bool isHtml}) {
    if (_sources >= chatCardDependencyMaxSources ||
        source.length > compatibilityDependencyMaxSourceBytes ||
        source.length > chatCardDependencyMaxScanBytes - _bytes) {
      notices.add(ChatCardDependencyNotice.sourceLimit);
      markIncomplete();
      return;
    }
    if (_entries >= chatCardDependencyMaxEntries) {
      notices.add(ChatCardDependencyNotice.dependencyLimit);
      markIncomplete();
      return;
    }
    // length first prevents encoding an arbitrarily large source allocation.
    final bytes = utf8.encode(source).length;
    if (bytes > compatibilityDependencyMaxSourceBytes ||
        bytes > chatCardDependencyMaxScanBytes - _bytes) {
      notices.add(ChatCardDependencyNotice.sourceLimit);
      markIncomplete();
      return;
    }
    _bytes += bytes;
    _sources++;
    if (isHtml) {
      scannedFrameCount++;
    } else {
      scannedBackgroundScriptCount++;
    }
    try {
      final report = isHtml
          ? CompatibilityDependencyInventory.inspectHtml(source, assets: assets)
          : CompatibilityDependencyInventory.inspectScript(
              source,
              assets: assets,
            );
      if (!report.isComplete) markIncomplete();
      for (final dependency in report.dependencies) {
        if (_entries >= chatCardDependencyMaxEntries) {
          notices.add(ChatCardDependencyNotice.dependencyLimit);
          markIncomplete();
          break;
        }
        _entries++;
        switch (dependency.status) {
          case CompatibilityDependencyStatus.registeredOffline:
            registeredCount++;
          case CompatibilityDependencyStatus.missingOffline:
            missingCount++;
          case CompatibilityDependencyStatus.blockedNetwork:
            blockedCount++;
          case CompatibilityDependencyStatus.rejectedReference:
            rejectedCount++;
        }
        if (dependency.reason ==
            CompatibilityDependencyReason.relativeBaseRequired) {
          relativeBaseRequiredCount++;
          notices.add(ChatCardDependencyNotice.relativeBaseRequired);
        }
      }
    } catch (_) {
      markIncomplete();
    }
  }
}
