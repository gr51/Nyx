// 协调聊天页左右抽屉的可见状态、关闭动画等待、返回键拦截与关闭后导航串行化。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

final class ChatDrawerCoordinator {
  ChatDrawerCoordinator({
    required this.scaffoldKey,
    required this.historyKey,
    required this.sessionDrawerKey,
    required this.isMounted,
    required this.isRouteCurrent,
    required this.onStateChanged,
    this.onHistoryOpened,
  });

  final GlobalKey<ScaffoldState> scaffoldKey;
  final GlobalKey historyKey;
  final GlobalKey sessionDrawerKey;
  final bool Function() isMounted;
  final bool Function() isRouteCurrent;
  final VoidCallback onStateChanged;
  final VoidCallback? onHistoryOpened;

  bool _historyVisible = false;
  bool _sessionDrawerVisible = false;
  bool _navigating = false;
  int _navigationRevision = 0;

  bool get isNavigating => _navigating;
  bool get isActive => _historyVisible || _sessionDrawerVisible || _navigating;

  Future<void> _waitForDismissal(GlobalKey key) async {
    while (isMounted() && key.currentContext != null) {
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  void onDrawerChanged(bool open, {bool end = false}) {
    if (open) {
      if (end) {
        _sessionDrawerVisible = true;
      } else {
        _historyVisible = true;
      }
      onStateChanged();
      if (!end && isRouteCurrent()) onHistoryOpened?.call();
      return;
    }
    final key = end ? sessionDrawerKey : historyKey;
    unawaited(
      _waitForDismissal(key).then((_) {
        if (!isMounted() || key.currentContext != null) return;
        final scaffold = scaffoldKey.currentState;
        if ((end ? scaffold?.isEndDrawerOpen : scaffold?.isDrawerOpen) ==
            true) {
          return;
        }
        if (end) {
          _sessionDrawerVisible = false;
        } else {
          _historyVisible = false;
        }
        onStateChanged();
      }),
    );
  }

  /// 返回 true 表示本次返回已被抽屉消化。
  bool handleBack() {
    if (!isActive) return false;
    _navigationRevision++;
    closeBoth();
    return true;
  }

  void closeBoth() {
    scaffoldKey.currentState?.closeEndDrawer();
    scaffoldKey.currentState?.closeDrawer();
  }

  Future<void> runAfterDrawer(
    FutureOr<void> Function() action, {
    bool end = false,
  }) async {
    if (!isRouteCurrent()) return;
    if (_navigating) {
      // 重复按下会令 Drawer 的拖动识别器暂停关闭动画；继续关闭但不再导航。
      closeBoth();
      return;
    }
    _navigating = true;
    onStateChanged();
    final revision = _navigationRevision;
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      final key = end ? sessionDrawerKey : historyKey;
      if (key.currentContext != null) {
        if (end) {
          scaffoldKey.currentState?.closeEndDrawer();
        } else {
          scaffoldKey.currentState?.closeDrawer();
        }
        await _waitForDismissal(key);
      }
      if (!isMounted() ||
          !isRouteCurrent() ||
          revision != _navigationRevision) {
        return;
      }
      await action();
    } finally {
      if (isMounted()) {
        _navigating = false;
        onStateChanged();
      }
    }
  }
}
