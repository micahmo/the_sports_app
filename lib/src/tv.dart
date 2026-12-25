import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether this is an Android TV (or Google TV) device: used from the couch
/// with a remote, so everything takes focus, shows it, and keeps clear of the
/// screen's edges. The same APK as the phone's. Set once, at startup.
bool onTv = false;

Future<void> loadTv() async {
  if (!Platform.isAndroid) return;
  try {
    onTv = await const MethodChannel('tv').invokeMethod<bool>('isTv') ?? false;
  } catch (_) {
    // No channel: not a TV.
  }
  if (onTv) FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
}

/// The corners of a TV's cards, and of the ring around the focused one: the
/// same, so the ring follows the card's edge.
const double kTvCardRadius = 14;

/// How far what's over the video keeps from the screen's sides: less than the
/// screens' margins, as it has the picture around it, not an empty edge.
const double kTvOverlaySide = 24;

/// The space TVs may cut off, as the screen's padding: everything that already
/// keeps clear of a phone's cutout and bars keeps clear of it too, while
/// backgrounds and the video still reach the edges. The sides are the Roku's
/// margin less the 16 the screens add themselves.
class TvMargins extends StatelessWidget {
  const TvMargins({super.key, required this.child});
  final Widget child;

  static const EdgeInsets _margins = EdgeInsets.fromLTRB(32, 14, 32, 24);

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(padding: _margins, viewPadding: _margins),
      child: child,
    );
  }
}

/// Lets the remote's Up and Down leave a text field, which otherwise keeps the
/// arrows for its cursor.
class TvTextField extends StatelessWidget {
  const TvTextField({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!onTv) return child;
    void go(TraversalDirection d) => FocusManager.instance.primaryFocus?.focusInDirection(d);
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => go(TraversalDirection.up),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => go(TraversalDirection.down),
      },
      child: child,
    );
  }
}

/// The leftmost of a title bar's buttons: the remote's Left stops there, rather
/// than jumping to whatever is nearest below.
class TvLeftmost extends StatelessWidget {
  const TvLeftmost({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      onTv ? CallbackShortcuts(bindings: <ShortcutActivator, VoidCallback>{const SingleActivator(LogicalKeyboardKey.arrowLeft): () {}}, child: child) : child;
}
