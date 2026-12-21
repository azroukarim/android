import 'package:flutter/material.dart';

/// Shared motion helpers for the whole app: page transitions between screens
/// and lightweight entrance animations inside the screens and panels.
///
/// Motion stays subtle on Android TV / Google TV boxes (short logical
/// viewport such as 960x540 on a 1080p panel) so low-power TV SoCs keep the
/// same fluidity as the rest of the app. The system "remove animations"
/// accessibility setting is honoured everywhere.

/// True on TV-like layouts: wide enough to be a television while the logical
/// height is short (540 / 720 px on a 1080p panel). Mirrors the layout
/// heuristic used by the player info bar.
bool isTvMotion(BuildContext context) {
  final size = MediaQuery.maybeSizeOf(context);
  if (size == null) return false;
  return size.shortestSide >= 500 && size.height < 800;
}

/// True when the platform asks to reduce or remove animations.
bool reduceMotion(BuildContext context) {
  final mq = MediaQuery.maybeOf(context);
  return mq?.disableAnimations ?? false;
}

/// Page transition shared by every [MaterialPageRoute] and named route:
/// the new screen fades in while sliding a few pixels up and scaling in very
/// slightly, and the screen underneath eases back to give it depth.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 230);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 190);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion(context)) return child;
    final tv = isTvMotion(context);

    final enterCurve = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    final fade = animation.drive(
      Tween<double>(begin: 0.0, end: 1.0).chain(
        CurveTween(curve: const Interval(0.0, 0.8, curve: Curves.easeOut)),
      ),
    );
    final slide = animation.drive(
      Tween<Offset>(
        begin: Offset(0.0, tv ? 0.012 : 0.028),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
    );
    final covered = secondaryAnimation.drive(
      Tween<Offset>(
        begin: Offset.zero,
        end: Offset(tv ? -0.010 : -0.022, 0.0),
      ).chain(CurveTween(curve: Curves.easeOutCubic)),
    );

    Widget page = FadeTransition(
      opacity: fade,
      child: SlideTransition(position: slide, child: child),
    );
    if (!tv) {
      page = ScaleTransition(
        scale: Tween<double>(begin: 0.988, end: 1.0).animate(enterCurve),
        child: page,
      );
    }
    return SlideTransition(position: covered, child: page);
  }
}

/// Fades [child] in while sliding it by [begin] logical pixels. Give it a
/// [ValueKey] that changes when new content should animate in: the old child
/// is replaced immediately (no dual subtree), so a shared [ScrollController]
/// or a TV focus node never ends up attached twice.
class FadeSlideIn extends StatefulWidget {
  final Widget child;

  /// Distance in logical pixels travelled while fading in. Positive Y rises
  /// from below, positive X enters from the right.
  final Offset begin;
  final Duration duration;
  final Curve curve;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.begin = const Offset(0, 14),
    this.duration = const Duration(milliseconds: 230),
    this.curve = Curves.easeOutCubic,
  });

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (isTvMotion(context)) {
      _controller.duration = widget.duration * 0.75;
    }
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant FadeSlideIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration && !isTvMotion(context)) {
      _controller.duration = widget.duration;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (reduceMotion(context)) return widget.child;
    final begin = isTvMotion(context) ? widget.begin * 0.6 : widget.begin;
    final curve = _controller.drive(CurveTween(curve: widget.curve));
    final fade = _controller.drive(
      CurveTween(curve: const Interval(0.0, 0.8, curve: Curves.easeOut)),
    );
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = curve.value;
        return Opacity(
          opacity: fade.value,
          child: Transform.translate(
            offset: Offset(begin.dx * (1 - t), begin.dy * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}
