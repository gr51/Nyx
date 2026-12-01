// 小手机会话状态仓库接口：读取与写入当前会话的小手机状态。
import '../models/phone_state.dart';

abstract interface class PhoneStateRepository {
  /// 无记录或记录损坏时返回空状态。
  Future<PhoneState> load();

  Future<void> save(PhoneState state);
}
