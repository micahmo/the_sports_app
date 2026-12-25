import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../generated/app_data.dart' show AppPalette;
import '../tv.dart';

/// An InkWell that, on a TV, shows it has the remote's focus the way the
/// Roku's cards do (the accent ring, the lighter fill) and scrolls itself
/// toward the middle. Anywhere else, a plain InkWell.
class FocusInk extends StatefulWidget {
  const FocusInk({
    super.key,
    required this.onTap,
    required this.child,
    this.radius = 14,
    this.fill = true,
    this.autofocus = false,
    this.focusNode,
    this.onFocused,
    this.onLeft,
    this.onRight,
  });
  final VoidCallback onTap;
  final Widget child;
  final double radius;

  /// The lighter fill with the ring; off for things with a colour of their own.
  final bool fill;

  /// Focused when its screen opens (TV only).
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onFocused;

  /// The remote's Left and Right here, instead of the nearest thing that way.
  final VoidCallback? onLeft;
  final VoidCallback? onRight;

  @override
  State<FocusInk> createState() => _FocusInkState();
}

class _FocusInkState extends State<FocusInk> {
  bool _focused = false;

  void _onFocus(bool on) {
    setState(() => _focused = on);
    if (!on) return;
    widget.onFocused?.call();
    Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 150));
  }

  @override
  Widget build(BuildContext context) {
    if (!onTv) return InkWell(onTap: widget.onTap, child: widget.child);
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        if (widget.onLeft != null) const SingleActivator(LogicalKeyboardKey.arrowLeft): widget.onLeft!,
        if (widget.onRight != null) const SingleActivator(LogicalKeyboardKey.arrowRight): widget.onRight!,
      },
      child: InkWell(
        onTap: widget.onTap,
        focusNode: widget.focusNode,
        // Not while something's over its screen (the update offer, on Home still
        // loading): it took the remote from it, and OK opened what was behind.
        // Taken once that's gone.
        autofocus: widget.autofocus && (ModalRoute.isCurrentOf(context) ?? true),
        focusColor: Colors.transparent,
        onFocusChange: _onFocus,
        child: Container(
          decoration: _focused && widget.fill ? BoxDecoration(color: AppPalette.cardHighest, borderRadius: BorderRadius.circular(widget.radius)) : null,
          foregroundDecoration: _focused
              ? BoxDecoration(
                  border: Border.all(color: AppPalette.primary, width: 2.5),
                  borderRadius: BorderRadius.circular(widget.radius),
                )
              : null,
          child: widget.child,
        ),
      ),
    );
  }
}
