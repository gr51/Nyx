// 编排内存 ZIP、ST 清单与有限源码扫描，仅返回不可直接运行的兼容性诊断。
import 'dart:convert';

import '../../domain/models/plugin_package.dart';
import '../../domain/models/st_extension_diagnosis.dart';
import '../../domain/services/st_extension_diagnostics.dart';
import 'plugin_package_limits.dart';
import 'plugin_zip_reader.dart';
import 'st_extension_manifest_reader.dart';
import 'st_extension_source_scanner.dart';

final class StaticStExtensionDiagnostics implements StExtensionDiagnostics {
  const StaticStExtensionDiagnostics({this.limits = const PluginPackageLimits()});
  final PluginPackageLimits limits;

  @override
  StExtensionDiagnosis diagnose(List<int> archiveBytes) {
    final files = PluginZipReader(limits: limits).read(archiveBytes);
    final manifest = StExtensionManifestReader.read(files);
    final found = <StExtensionCapability>{
      if (manifest.hasStyle) StExtensionCapability.dom,
      if (manifest.hasGenerationInterceptor) StExtensionCapability.generation,
    };
    var total = 0;
    var scanned = 0;
    var scannedBytes = 0;
    var scriptBytes = 0;
    var htmlBytes = 0;
    var hasData = false;
    for (final entry in files.entries) {
      total += entry.value.length;
      if (entry.key == 'manifest.json') {
        continue;
      }
      final dot = entry.key.lastIndexOf('.');
      final suffix = dot < 0 ? '' : entry.key.substring(dot + 1).toLowerCase();
      if (suffix == 'json' || suffix == 'jsonl') {
        hasData = true;
      }
      if (!const {'js', 'mjs', 'cjs', 'css', 'htm', 'html'}.contains(suffix)) {
        continue;
      }
      if (suffix == 'js' || suffix == 'mjs' || suffix == 'cjs') {
        scriptBytes += entry.value.length;
        if (scriptBytes > limits.jsBytes) {
          throw const PluginPackageException('size', '扩展脚本扫描大小超限');
        }
      }
      if (suffix == 'html' || suffix == 'htm') {
        htmlBytes += entry.value.length;
        if (htmlBytes > limits.jsBytes) {
          throw const PluginPackageException('size', '扩展页面扫描大小超限');
        }
      }
      try {
        found.addAll(
          StExtensionSourceScanner.scan(utf8.decode(entry.value), suffix),
        );
      } on FormatException {
        throw const PluginPackageException('contents', '扩展源码不是有效的 UTF-8');
      }
      scanned++;
      scannedBytes += entry.value.length;
    }
    if (found.contains(StExtensionCapability.nodeEndpoint)) {
      found.add(StExtensionCapability.network);
    }

    final page =
        found.contains(StExtensionCapability.dom) ||
        found.contains(StExtensionCapability.jquery);
    final service =
        manifest.hasHooks ||
        found.any(const {
          StExtensionCapability.network,
          StExtensionCapability.nodeEndpoint,
          StExtensionCapability.generation,
          StExtensionCapability.promptInjection,
          StExtensionCapability.events,
          StExtensionCapability.slashCommands,
          StExtensionCapability.chatAccess,
          StExtensionCapability.macros,
          StExtensionCapability.templates,
          StExtensionCapability.tokenizers,
        }.contains);
    final data =
        found.contains(StExtensionCapability.settings) ||
        found.contains(StExtensionCapability.worldInfo);
    final StExtensionKind kind;
    if (page) {
      kind = StExtensionKind.page;
    } else if (service) {
      kind = StExtensionKind.service;
    } else if (data) {
      kind = StExtensionKind.data;
    } else if (found.contains(StExtensionCapability.stContext)) {
      kind = StExtensionKind.service;
    } else if (scanned == 0 && hasData) {
      kind = StExtensionKind.data;
    } else {
      kind = StExtensionKind.unknown;
    }
    return StExtensionDiagnosis(
      manifest: manifest,
      kind: kind,
      capabilities: found,
      blockers: {
        StExtensionBlocker.unsupportedStHost,
        if (page) StExtensionBlocker.pageHostRequired,
        if (found.contains(StExtensionCapability.network))
          StExtensionBlocker.networkUnavailable,
        if (found.contains(StExtensionCapability.nodeEndpoint))
          StExtensionBlocker.nodeBackendRequired,
        if (manifest.requiredModules.isNotEmpty ||
            manifest.extensionDependencies.isNotEmpty)
          StExtensionBlocker.dependenciesUnresolved,
        if (manifest.minimumClientVersion != null)
          StExtensionBlocker.clientVersionUnverified,
        if (found.contains(StExtensionCapability.dynamicCode))
          StExtensionBlocker.dynamicCodeNotInspected,
      },
      fileCount: files.length,
      uncompressedBytes: total,
      scannedFileCount: scanned,
      scannedBytes: scannedBytes,
    );
  }
}
