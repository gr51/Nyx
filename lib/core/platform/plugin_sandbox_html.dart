// 封装 Android 只读 HTML 展示面；不启动插件执行，也不授予脚本、网络或宿主访问。
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class PluginSandboxHtml extends StatefulWidget {
  const PluginSandboxHtml({super.key, required this.html});
  final String html;
  @override
  State<PluginSandboxHtml> createState() => _PluginSandboxHtmlState();
}

class _PluginSandboxHtmlState extends State<PluginSandboxHtml> {
  MethodChannel? _channel;
  double _height = 180;
  bool _unavailable = false;
  int _generation = 0;

  @override
  void didUpdateWidget(covariant PluginSandboxHtml oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html == widget.html) return;
    _generation++;
    _height = 180;
    _unavailable = false;
    _channel?.setMethodCallHandler(null);
    _channel = null;
  }

  void _created(int viewId) {
    if (!mounted) return;
    final generation = _generation;
    _channel?.setMethodCallHandler(null);
    final channel = MethodChannel('app.nyx/plugin_html/$viewId');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted ||
          generation != _generation ||
          !identical(channel, _channel)) {
        return;
      }
      if (call.method == 'height' && call.arguments is num) {
        setState(
          () => _height = (call.arguments as num).toDouble().clamp(40, 960),
        );
      } else if (call.method == 'unavailable') {
        setState(() => _unavailable = true);
      }
    });
  }

  @override
  void dispose() {
    _generation++;
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        _unavailable) {
      return const Text('HTML 展示面不可用');
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: _height,
      child: AndroidView(
        key: ValueKey((widget.html, dark)),
        viewType: 'app.nyx/plugin_html',
        creationParams: {'html': widget.html, 'dark': dark},
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _created,
      ),
    );
  }
}
