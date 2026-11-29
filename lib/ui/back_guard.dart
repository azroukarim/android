import 'package:flutter/widgets.dart';

/// Filters duplicate Android back events.
///
/// Some Android TV boxes deliver a single BACK press twice: once to the
/// focused route and once to the route below it. That popped the player *and*
/// the Live screen in one press (closing the app). Routes call [allow] before
/// acting on a back event and ignore anything that arrives within [window].
class BackGuard {
  BackGuard._();

  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  /// Marks that a route has just been popped, so the duplicate BACK event
  /// that may follow is ignored.
  static void note() {
    _last = DateTime.now();
  }

  static bool allow({int windowMs = 700}) {
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < windowMs) return false;
    _last = now;
    return true;
  }
}

/// Keeps the timestamp up to date for every route pop, including the ones
/// performed by the system Navigator (not only by [GuardedBack]).
class BackGuardObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    BackGuard.note();
  }
}

/// Lets the system BACK pop the current screen while swallowing the duplicate
/// event some TV boxes send right after the previous screen was popped.
class GuardedBack extends StatelessWidget {
  final Widget child;

  const GuardedBack({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (!BackGuard.allow()) return;
        Navigator.of(context).pop();
      },
      child: child,
    );
  }
}
