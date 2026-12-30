// 在外壳停止新增写入后排空既有串行队列，为整分区恢复建立静默屏障。
import 'package:nyx/core/platform/secure_value_store.dart';
import 'package:nyx/core/storage/atomic_document_file.dart';
import 'package:nyx/features/chat_resources/data/repositories/local_resource_catalog_repository.dart';
import 'package:nyx/features/model_settings/data/services/model_configuration_write_queue.dart';
import 'package:nyx/features/plugins/data/repositories/local_plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/data/repositories/builtin_plugin_preferences.dart';
import 'package:nyx/features/plugins/data/services/plugin_bundled_bootstrap.dart';
import 'package:nyx/features/plugins/data/services/plugin_package_storage.dart';
import 'package:nyx/features/stories/data/repositories/local_chat_session_repository.dart';
import 'package:nyx/features/stories/data/services/variable_file_store.dart';

abstract final class BackupWriteBarrier {
  /// First stop chat generation, autosave timers, imports, background imports,
  /// plugin runtimes and appearance writes, and await their outstanding work.
  /// This only drains queues; it does not stop their producers.
  static Future<void> drain({
    SecureValueStore secureStore = const FlutterSecureValueStore(),
  }) async {
    await Future.wait([
      AtomicDocumentFile.drainWrites(),
      VariableFileStore.drainWrites(),
      LocalChatSessionRepository.drainWrites(),
      LocalResourceCatalogRepository.drainWrites(),
      PluginPackageStorage.drainWrites(),
      PluginBundledBootstrap.drainWrites(),
      LocalBuiltinPluginPreferencesRepository.drainWrites(),
      LocalPluginSessionStateRepository.drainWrites(),
      ModelConfigurationWriteQueue.drainWrites(secureStore),
    ]);
  }
}
