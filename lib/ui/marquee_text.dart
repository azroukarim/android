import 'dart:async';

import 'package:flutter/material.dart';

/// Single-line text that scrolls horizontally only when it does not fit.
///
/// The motion rests briefly, eases in and out, and holds for a moment at the
/// end of every cycle. The text is duplicated with a gap so the loop stays
/// seamless, and both edges are softly faded. Short texts stay static, which
/// keeps dense TV layouts calm.
class MarqueeText extends StatefulWidget {
  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.gap = 48,
    this.speed = 38,
    this.startDelay = const Duration(milliseconds: 1200),
  });

  final String text;
  final TextStyle style;

  /// Space between the two copies of the text.
  final double gap;

  /// Scroll speed in logical pixels per second.
  final double speed;

  /// How long the text rests before the first scroll.
  final Duration startDelay;

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);

  /// The interval leaves a soft hold at both ends of every cycle; because the
  /// text is duplicated, that hold happens between two identical frames and
  /// the loop stays visually seamless.
  late final Animation<double> _motion = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.07, 0.93, curve: Curves.easeInOutSine),
  );

  Timer? _startTimer;
  double _distance = 0;
  double _textHeight = 0;
  bool _overflow = false;

  @override
  void didUpdateWidget(covariant MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _reset();
    } else if (oldWidget.speed != widget.speed && _overflow) {
      _controller.duration = _duration;
      _restart();
    }
  }

  @override
  void dispose() {
    _startTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Duration get _duration {
    final ms = ((_distance / widget.speed) * 1000).clamp(3500, 60000).round();
    return Duration(milliseconds: ms);
  }

  void _reset() {
    _startTimer?.cancel();
    _controller.stop();
    _controller.value = 0;
    _overflow = false;
    _distance = 0;
    _textHeight = 0;
  }

  void _restart() {
    _startTimer?.cancel();
    _controller.stop();
    _controller.value = 0;
    _startTimer = Timer(widget.startDelay, () {
      if (mounted && _overflow) _controller.repeat();
    });
  }

  void _applyLayout(double viewWidth) {
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      textScaler: TextScaler.noScaling,
    )..layout();
    final textWidth = painter.width;
    final textHeight = painter.height;
    painter.dispose();

    final overflow = textWidth > viewWidth + 0.5;
    final distance = textWidth + widget.gap;
    final changed =
        overflow != _overflow ||
        (distance - _distance).abs() > 0.5 ||
        (textHeight - _textHeight).abs() > 0.5;
    if (!changed) return;

    setState(() {
      _overflow = overflow;
      _distance = distance;
      _textHeight = textHeight;
    });

    if (!overflow) {
      _startTimer?.cancel();
      _controller.stop();
      _controller.value = 0;
      return;
    }
    _controller.duration = _duration;
    if (!_controller.isAnimating) _restart();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewWidth = constraints.maxWidth;
        if (viewWidth.isFinite && viewWidth > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _applyLayout(viewWidth);
          });
        }
        if (!_overflow) {
          return Text(
            widget.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: widget.style,
          );
        }
        return RepaintBoundary(
          child: SizedBox(
            height: _textHeight,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [0.0, 0.045, 0.955, 1.0],
              ).createShader(rect),
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: _motion,
                  builder: (context, _) {
                    return Transform.translate(
                      offset: Offset(-_motion.value * _distance, 0),
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        maxWidth: double.infinity,
                        maxHeight: _textHeight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.text,
                              maxLines: 1,
                              softWrap: false,
                              textScaler: TextScaler.noScaling,
                              style: widget.style,
                            ),
                            SizedBox(width: widget.gap),
                            ExcludeSemantics(
                              child: Text(
                                widget.text,
                                maxLines: 1,
                                softWrap: false,
                                textScaler: TextScaler.noScaling,
                                style: widget.style,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
