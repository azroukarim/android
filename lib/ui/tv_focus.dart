import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

bool isTvActivateKey(KeyEvent event) {
  if (event is! KeyDownEvent) return false;
  final key = event.logicalKey;
  return key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;
}

/// Focusable wrapper that lets the TV remote "OK" button activate [child].
///
/// Set [underline] on header actions to draw a thin accent line under the
/// button that currently has the focus. The line is invisible when unfocused
/// so the header stays clean until the cursor actually lands on a button.
class TvFocus extends StatefulWidget {
  final Widget child;
  final VoidCallback? onActivate;
  final ValueChanged<bool>? onFocusChange;

  /// Extra key handling for the focused widget, for example LEFT/RIGHT
  /// navigation between columns. The callback runs before the default OK
  /// handling; return [KeyEventResult.ignored] to let OK activation continue.
  final FocusOnKeyEventCallback? onKeyEvent;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool underline;
  final Color underlineColor;
  final double underlineThickness;

  const TvFocus({
    super.key,
    required this.child,
    this.onActivate,
    this.onFocusChange,
    this.onKeyEvent,
    this.autofocus = false,
    this.focusNode,
    this.underline = false,
    this.underlineColor = kAccent,
    this.underlineThickness = 3,
  });

  @override
  State<TvFocus> createState() => _TvFocusState();
}

class _TvFocusState extends State<TvFocus> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final focus = Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (mounted) setState(() => _focused = focused);
        widget.onFocusChange?.call(focused);
      },
      onKeyEvent: (node, event) {
        final custom = widget.onKeyEvent;
        if (custom != null) {
          final result = custom(node, event);
          if (result != KeyEventResult.ignored) return result;
        }
        if (widget.onActivate != null && isTvActivateKey(event)) {
          widget.onActivate!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: widget.child,
    );
    if (!widget.underline) return focus;
    // Draw the indicator as a bottom border *on* the focused widget. A Column
    // with a separate underline would stretch inside Row/Wrap parents and push
    // the other header items (search box, logo, mode buttons) off screen.
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: _focused ? widget.underlineColor : Colors.transparent,
            width: widget.underlineThickness,
          ),
        ),
      ),
      child: focus,
    );
  }
}
