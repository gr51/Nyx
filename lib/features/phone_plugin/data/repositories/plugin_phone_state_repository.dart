// 把小手机状态存入插件私有会话状态（nyx.storage），按会话租约隔离。
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';

import '../../domain/models/phone_state.dart';
import '../../domain/repositories/phone_state_repository.dart';
import '../../domain/services/phone_state_codec.dart';

final class PluginPhoneStateRepository implements PhoneStateRepository {
  PluginPhoneStateRepository(this._storage);

  final NyxPluginStorage _storage;
  static const storageKey = 'phone.state';

  @override
  Future<PhoneState> load() async =>
      PhoneStateCodec.decode(await _storage.get(storageKey));

  @override
  Future<void> save(PhoneState state) =>
      _storage.set(storageKey, PhoneStateCodec.encode(state));
}
