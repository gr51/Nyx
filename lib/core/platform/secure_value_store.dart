// 定义加密键值存储边界，并封装安全存储插件供业务与测试使用。
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Platform boundary for encrypted values; tests can supply an in-memory store.
abstract interface class SecureValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

final class FlutterSecureValueStore implements SecureValueStore {
  const FlutterSecureValueStore({
    this._storage = const FlutterSecureStorage(
      aOptions: AndroidOptions(resetOnError: false),
    ),
  });

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}
