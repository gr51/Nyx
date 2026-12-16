// 为流式文本提供独立节拍的渐显队列、缓存化行内排版与呼吸光标，吸收上游突发抖动并保持顺滑阅读节奏。
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class NyxStreamingFadeText extends StatefulWidget {
  const NyxStreamingFadeText(
    this.text, {
    super.key,
    this.style,
    this.fadeDuration = const Duration(milliseconds: 180),
    this.showCursorDot = true,
  });

  final String text;
  final TextStyle? style;
  final Duration fadeDuration;
  final bool showCursorDot;

  @override
  State<NyxStreamingFadeText> createState() => _NyxStreamingFadeTextState();
}

final class _FadeChunk {
  _FadeChunk(this.text, this.startMicros);

  final String text;
  final int startMicros;
}

final _inlineMarkdownPattern = RegExp(
  r'(\*\*[^*\n]+?\*\*|\*[^*\n]+?\*|`[^`\n]+?`)',
);

class _NyxStreamingFadeTextState extends State<NyxStreamingFadeText>
    with SingleTickerProviderStateMixin {
  static const _dripIntervalMicros = 24000;

  late final Ticker _ticker;
  final List<String> _pending = [];
  int _pendingHead = 0;
  final List<_FadeChunk> _active = [];
  String _settled = '';
  String _lastText = '';
  int _nowMicros = 0;
  int _lastDripMicros = 0;

  String? _cachedSettledKey;
  TextStyle? _cachedBaseStyle;
  Color? _cachedCodeBg;
  Color? _cachedMuted;
  List<InlineSpan> _cachedSettledSpans = const [];

  int get _pendingRemaining => _pending.length - _pendingHead;

  @override
  void initState() {
    super.initState();
    _settled = widget.text;
    _lastText = widget.text;
    _nowMicros = DateTime.now().microsecondsSinceEpoch;
    _lastDripMicros = _nowMicros;
    _ticker = createTicker(_onTick);
  }

  void _clearPending() {
    _pending.clear();
    _pendingHead = 0;
  }

  String _takePending(int count) {
    final end = math.min(_pendingHead + count, _pending.length);
    final buffer = StringBuffer();
    for (var i = _pendingHead; i < end; i++) {
      buffer.write(_pending[i]);
    }
    _pendingHead = end;
    if (_pendingHead >= _pending.length) {
      _clearPending();
    } else if (_pendingHead >= 128) {
      _pending.removeRange(0, _pendingHead);
      _pendingHead = 0;
    }
    return buffer.toString();
  }

  void _drainPending(int now, {required bool flushAll}) {
    final remaining = _pendingRemaining;
    if (remaining <= 0) return;
    if (flushAll) {
      _active.add(_FadeChunk(_takePending(remaining), now));
      _lastDripMicros = now;
      return;
    }
    if (now - _lastDripMicros < _dripIntervalMicros) return;
    // 按积压量自适应释放字素：低积压时 1~2 字素/拍，突发大块时平滑加速追赶。
    final batch = math.max(1, (remaining / 8).ceil());
    _active.add(_FadeChunk(_takePending(batch), now));
    _lastDripMicros = now;
  }

  void _onTick(Duration elapsed) {
    final now = DateTime.now().microsecondsSinceEpoch;
    final durationMicros = widget.fadeDuration.inMicroseconds;
    _drainPending(now, flushAll: !widget.showCursorDot);
    if (_active.isNotEmpty) {
      final merged = StringBuffer(_settled);
      var changed = false;
      while (_active.isNotEmpty &&
          now - _active.first.startMicros >= durationMicros) {
        merged.write(_active.removeAt(0).text);
        changed = true;
      }
      if (changed) {
        _settled = merged.toString();
      }
    }
    _nowMicros = now;
    if (_pendingRemaining == 0 && _active.isEmpty && _ticker.isActive) {
      _ticker.stop();
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant NyxStreamingFadeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    final now = DateTime.now().microsecondsSinceEpoch;
    if (widget.text != _lastText) {
      if (widget.text.startsWith(_lastText) && _lastText.isNotEmpty) {
        final delta = widget.text.substring(_lastText.length);
        _nowMicros = now;
        for (final grapheme in delta.characters) {
          _pending.add(grapheme);
        }
        // 首次入队时立即释放第一拍，避免首字延迟。
        if (_active.isEmpty && _pendingRemaining > 0) {
          _lastDripMicros = now - _dripIntervalMicros;
          _drainPending(now, flushAll: !widget.showCursorDot);
        }
        if (!_ticker.isActive) {
          _ticker.start();
        }
      } else {
        _clearPending();
        _active.clear();
        _settled = widget.text;
        _nowMicros = now;
        _lastDripMicros = now;
        if (_ticker.isActive) {
          _ticker.stop();
        }
      }
      _lastText = widget.text;
    } else if (oldWidget.showCursorDot &&
        !widget.showCursorDot &&
        _pendingRemaining > 0) {
      _nowMicros = now;
      _drainPending(now, flushAll: true);
      if (!_ticker.isActive) {
        _ticker.start();
      }
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  List<InlineSpan> _settledSpans(
    TextStyle baseStyle,
    Color codeBg,
    Color mutedColor,
  ) {
    if (_cachedSettledKey == _settled &&
        _cachedBaseStyle == baseStyle &&
        _cachedCodeBg == codeBg &&
        _cachedMuted == mutedColor) {
      return _cachedSettledSpans;
    }
    _cachedSettledKey = _settled;
    _cachedBaseStyle = baseStyle;
    _cachedCodeBg = codeBg;
    _cachedMuted = mutedColor;
    if (_settled.isEmpty) {
      return _cachedSettledSpans = const [];
    }
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _inlineMarkdownPattern.allMatches(_settled)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(
            text: _settled.substring(cursor, match.start),
            style: baseStyle,
          ),
        );
      }
      final raw = match.group(0)!;
      if (raw.startsWith('**') && raw.endsWith('**') && raw.length > 4) {
        spans.add(
          TextSpan(
            text: raw.substring(2, raw.length - 2),
            style: baseStyle.copyWith(fontWeight: FontWeight.w600),
          ),
        );
      } else if (raw.startsWith('*') && raw.endsWith('*') && raw.length > 2) {
        spans.add(
          TextSpan(
            text: raw.substring(1, raw.length - 1),
            style: baseStyle.copyWith(
              fontStyle: FontStyle.italic,
              color: mutedColor,
            ),
          ),
        );
      } else if (raw.startsWith('`') && raw.endsWith('`') && raw.length > 2) {
        spans.add(
          TextSpan(
            text: raw.substring(1, raw.length - 1),
            style: baseStyle.copyWith(
              fontFamily: 'monospace',
              fontSize: (baseStyle.fontSize ?? 14.5) * 0.9,
              backgroundColor: codeBg,
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: raw, style: baseStyle));
      }
      cursor = match.end;
    }
    if (cursor < _settled.length) {
      spans.add(TextSpan(text: _settled.substring(cursor), style: baseStyle));
    }
    return _cachedSettledSpans = spans;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = NyxMotion.reduced(context);
    final nyx = context.nyx;
    final defaultStyle = DefaultTextStyle.of(context).style;
    final baseStyle = defaultStyle.merge(widget.style);
    final baseColor =
        baseStyle.color ?? Theme.of(context).colorScheme.onSurface;
    if (reduced) {
      return Text(widget.text, style: baseStyle);
    }

    final durationMicros = widget.fadeDuration.inMicroseconds.toDouble();
    final spans = <InlineSpan>[
      ..._settledSpans(baseStyle, nyx.surfaceAlt, nyx.muted),
    ];
    for (final chunk in _active) {
      final progress = ((_nowMicros - chunk.startMicros) / durationMicros)
          .clamp(0.0, 1.0);
      final opacity = Curves.easeOutCubic.transform(progress);
      spans.add(
        TextSpan(
          text: chunk.text,
          style: baseStyle.copyWith(
            color: baseColor.withValues(alpha: baseColor.a * opacity),
          ),
        ),
      );
    }
    if (widget.showCursorDot) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.only(left: 5, bottom: 1),
            child: _StreamingCursorDot(color: nyx.accent),
          ),
        ),
      );
    }
    return Text.rich(TextSpan(children: spans));
  }
}

class _StreamingCursorDot extends StatefulWidget {
  const _StreamingCursorDot({required this.color});

  final Color color;

  @override
  State<_StreamingCursorDot> createState() => _StreamingCursorDotState();
}

class _StreamingCursorDotState extends State<_StreamingCursorDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final Animation<double> _opacity = Tween<double>(
    begin: 0.28,
    end: 0.9,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void initState() {
    super.initState();
    _controller.repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _opacity,
    child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
      child: const SizedBox(width: 7, height: 7),
    ),
  );
}
