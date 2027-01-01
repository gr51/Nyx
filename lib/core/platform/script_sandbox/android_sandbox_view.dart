// 创建 Android 卡片平台视图，协调指针手势识别器与可见区域采样，并将宿主端口交付调用方。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../web_host_port.dart';
import 'android_sandbox_web_host.dart';
import 'sandbox_visible_bounds.dart';

export 'android_sandbox_web_host.dart';

const sandboxSurfaceViewType = 'app.nyx/sandbox_surface';

class AndroidSandboxView extends StatefulWidget {
  const AndroidSandboxView({
    super.key,
    this.interactiveScroll = false,
    required this.onHostCreated,
  });

  /// 帧内存在滚动容器时由卡文档接管指针序列，避免竖向拖动先被聊天列表消费。
  final bool interactiveScroll;
  final ValueChanged<WebHostPort> onHostCreated;

  @override
  State<AndroidSandboxView> createState() => _AndroidSandboxViewState();
}

class _AndroidSandboxViewState extends State<AndroidSandboxView> {
  AndroidSandboxWebHost? _host;
  late final ValueNotifier<bool> _interactiveScroll = ValueNotifier(
    widget.interactiveScroll,
  );
  final Set<int> _activePointers = <int>{};
  bool? _pendingInteractiveScroll;
  Timer? _boundsTimer;
  Rect? _lastBounds;
  WebHostInstance? _lastBoundsInstance;
  bool _samplingBounds = false;
  bool _boundsActive = true;
  int _boundsEpoch = 0;

  @override
  void initState() {
    super.initState();
    _startBoundsSampling();
  }

  @override
  void didUpdateWidget(AndroidSandboxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // PlatformViewLink 只创建一次表面，识别器更新要经平台视图自身的通道下发。
    // 手指仍在屏幕上时延后切换 gestureRecognizers，避免手势序列中途被销毁导致 WebView 丢 ACTION_UP。
    if (oldWidget.interactiveScroll != widget.interactiveScroll) {
      if (_activePointers.isEmpty) {
        _pendingInteractiveScroll = null;
        _interactiveScroll.value = widget.interactiveScroll;
      } else {
        _pendingInteractiveScroll = widget.interactiveScroll;
      }
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
  }

  void _onPointerEnd(int pointer) {
    _activePointers.remove(pointer);
    if (_activePointers.isEmpty && _pendingInteractiveScroll != null) {
      final next = _pendingInteractiveScroll!;
      _pendingInteractiveScroll = null;
      if (_interactiveScroll.value != next) {
        _interactiveScroll.value = next;
      }
    }
  }

  void _startBoundsSampling() {
    // Flutter 的列表裁剪不一定进入 Android getLocalVisibleRect；只在矩形或宿主身份变化后提交。
    _boundsTimer ??= Timer.periodic(const Duration(milliseconds: 250), (_) {
      unawaited(_syncVisibleBounds());
    });
  }

  void _stopBoundsSampling() {
    _boundsActive = false;
    _boundsEpoch++;
    _boundsTimer?.cancel();
    _boundsTimer = null;
    _samplingBounds = false;
  }

  @override
  void deactivate() {
    // GlobalKey 搬移期间 mounted 仍为 true，但 inactive 元素不能读取 renderObject。
    _stopBoundsSampling();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _boundsActive = true;
    _lastBounds = null;
    _lastBoundsInstance = null;
    _startBoundsSampling();
  }

  Future<void> _syncVisibleBounds() async {
    if (!mounted || !_boundsActive || _samplingBounds) return;
    final host = _host;
    if (host == null) return;
    final instance = host.activeInstance;
    if (instance == null) return;
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.attached) return;
    final bounds = compatibilityVisibleBounds(render);
    if (bounds == null ||
        bounds.isEmpty ||
        (bounds == _lastBounds && instance == _lastBoundsInstance)) {
      return;
    }
    final epoch = _boundsEpoch;
    _samplingBounds = true;
    try {
      if (await host.setVisibleBounds(bounds) &&
          mounted &&
          _boundsActive &&
          epoch == _boundsEpoch &&
          identical(host, _host) &&
          instance == host.activeInstance) {
        _lastBounds = bounds;
        _lastBoundsInstance = instance;
      }
    } on WebHostException {
      // 宿主尚未 ready 或旧 scope 已撤销，下次采样只重试布局而不重试业务。
    } finally {
      if (epoch == _boundsEpoch) _samplingBounds = false;
    }
  }

  @override
  void dispose() {
    _stopBoundsSampling();
    _host = null;
    _interactiveScroll.dispose();
    super.dispose();
  }

  static const _baseRecognizers = <Factory<OneSequenceGestureRecognizer>>{
    Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(
      HorizontalDragGestureRecognizer.new,
    ),
  };
  static const _scrollRecognizers = <Factory<OneSequenceGestureRecognizer>>{
    Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
    Factory<HorizontalDragGestureRecognizer>(
      HorizontalDragGestureRecognizer.new,
    ),
    // 帧内存在滚动容器时由卡文档接管全部指针序列；只声明拖动识别器会让
    // 原生滚动收到缺少按下阶段的事件而无法滚动。
    Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
  };

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerUp: (event) => _onPointerEnd(event.pointer),
    onPointerCancel: (event) => _onPointerEnd(event.pointer),
    child: PlatformViewLink(
      viewType: sandboxSurfaceViewType,
      surfaceFactory: (context, controller) => ValueListenableBuilder<bool>(
        valueListenable: _interactiveScroll,
        builder: (context, interactiveScroll, _) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          gestureRecognizers: interactiveScroll
              ? _scrollRecognizers
              : _baseRecognizers,
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        ),
      ),
      onCreatePlatformView: (params) {
        final controller =
            PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: sandboxSurfaceViewType,
                layoutDirection: TextDirection.ltr,
                creationParamsCodec: const StandardMessageCodec(),
                onFocus: () => params.onFocusChanged(true),
              )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..addOnPlatformViewCreatedListener((id) {
                if (context.mounted) {
                  final host = AndroidSandboxWebHost(id);
                  _host = host;
                  _lastBounds = null;
                  widget.onHostCreated(host);
                }
              })
              ..create();
        return controller;
      },
    ),
  );
}
