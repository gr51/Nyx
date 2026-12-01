// 在业务外壳挂载前等待备份恢复，并独立显示恢复进度与重试入口。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class StartupRecoveryGate extends StatefulWidget {
  const StartupRecoveryGate({
    super.key,
    required this.recover,
    required this.buildApp,
  });

  final Future<void> Function() recover;
  final WidgetBuilder buildApp;

  @override
  State<StartupRecoveryGate> createState() => _StartupRecoveryGateState();
}

class _StartupRecoveryGateState extends State<StartupRecoveryGate> {
  late Future<void> _recovery;

  @override
  void initState() {
    super.initState();
    _recovery = Future<void>.sync(widget.recover);
  }

  void _retry(Future<void> failedAttempt) {
    if (!identical(_recovery, failedAttempt)) return;
    setState(() => _recovery = Future<void>.sync(widget.recover));
  }

  @override
  Widget build(BuildContext context) {
    final attempt = _recovery;
    return FutureBuilder<void>(
      future: attempt,
      builder: (context, snapshot) {
        final finished = snapshot.connectionState == ConnectionState.done;
        if (finished && !snapshot.hasError) return widget.buildApp(context);
        return _RecoveryScreen(
          onRetry: finished ? () => _retry(attempt) : null,
        );
      },
    );
  }
}

class _RecoveryScreen extends StatelessWidget {
  const _RecoveryScreen({required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Nyx',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        // 与 Android 启动画面使用相同背景和居中的圆形头像。
        backgroundColor: const Color(0xFF0C1628),
        body: onRetry == null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: ClipOval(
                      child: Image.asset(
                        'assets/brand/nyx_static_icon.png',
                        width: 192,
                        height: 192,
                        fit: BoxFit.cover,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      minimum: const EdgeInsets.all(24),
                      child: Semantics(
                        liveRegion: true,
                        child: const Text(
                          '正在检查备份恢复状态',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Center(
                child: SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: const Text(
                            '无法完成备份恢复',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: onRetry,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    ),
  );
}
