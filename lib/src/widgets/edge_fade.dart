import 'package:flutter/material.dart';

/// Fades out the sides of a sideways list where there's more to scroll to, so
/// an item cut off there reads as more to come. At either end that side is
/// clear.
class EdgeFade extends StatefulWidget {
  const EdgeFade({super.key, required this.margin, required this.child});

  /// The list's own padding at its sides: gone by there, in line with what's
  /// above and below.
  final double margin;
  final Widget child;

  @override
  State<EdgeFade> createState() => _EdgeFadeState();
}

class _EdgeFadeState extends State<EdgeFade> {
  static const double _width = 32;
  bool _before = false;
  bool _after = false;

  bool _see(ScrollMetrics m) {
    final bool before = m.extentBefore > 1;
    final bool after = m.extentAfter > 1;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (ScrollMetricsNotification n) => _see(n.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (ScrollUpdateNotification n) => _see(n.metrics),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (Rect r) {
            final double m = widget.margin / r.width;
            final double w = _width / r.width;
            const Color on = Colors.black;
            const Color off = Colors.transparent;
            return LinearGradient(
              colors: <Color>[_before ? off : on, _before ? off : on, on, on, _after ? off : on, _after ? off : on],
              stops: <double>[0, m, m + w, 1 - m - w, 1 - m, 1],
            ).createShader(r);
          },
          child: widget.child,
        ),
      ),
    );
  }
}
