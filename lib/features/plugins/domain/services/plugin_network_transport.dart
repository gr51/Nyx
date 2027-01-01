// 定义插件网络传输端口，由会话宿主完成授权校验并传入撤销信号。
import 'nyx_plugin_sdk.dart';

abstract interface class PluginNetworkTransport {
  /// 发送已获宿主许可的请求，取消信号触发时释放本次请求的连接。
  Future<NyxPluginNetworkResponse> send(
    NyxPluginNetworkRequest request, {
    required Future<void> cancelled,
  });
}
