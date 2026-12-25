import 'dart:async';

import 'package:flutter/material.dart';

import 'ui.dart';

/// The tabs, all kept alive. Switching fades the old one out and the new one
/// in with a small slide the way you're going. Tabs you haven't opened are
/// built one at a time once the first has settled, so opening the app only
/// pays for the screen you see.
class V2TabStack extends StatefulWidget {
  const V2TabStack({super.key, required this.index, required this.children, this.settle = const Duration(milliseconds: 1500), this.between = const Duration(milliseconds: 400)});
  final int index;
  final List<Widget> children;
  final Duration settle;
  final Duration between;

  @override
  State<V2TabStack> createState() => _V2TabStackState();
}

class _V2TabStackState extends State<V2TabStack> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && mounted) setState(() => _leaving = null);
    });
  late final Set<int> _built = {widget.index};
  int? _leaving;
  double _way = 1;
  Timer? _next;

  @override
  void initState() {
    super.initState();
    _warm(widget.settle);
  }

  void _warm(Duration wait) {
    _next = Timer(wait, () {
      final next = [for (var i = 0; i < widget.children.length; i++) i].where((i) => !_built.contains(i)).firstOrNull;
      if (next == null) return;
      setState(() => _built.add(next));
      _warm(widget.between);
    });
  }

  @override
  void didUpdateWidget(V2TabStack old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    _built.add(widget.index);
    if (V2Motion.reduced(context)) {
      _leaving = null;
      _c.value = 1;
      return;
    }
    _leaving = old.index;
    _way = widget.index > old.index ? 1 : -1;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _next?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        for (final (i, child) in widget.children.indexed)
          Offstage(
            offstage: i != widget.index && i != _leaving,
            child: TickerMode(
              enabled: i == widget.index,
              child: IgnorePointer(
                ignoring: i != widget.index,
                child: AnimatedBuilder(
                  animation: _c,
                  child: RepaintBoundary(child: _built.contains(i) ? child : const SizedBox.expand()),
                  builder: (context, child) {
                    final (opacity, shift) = i == widget.index
                        ? (const Interval(0.2, 1, curve: Curves.easeOut).transform(_c.value), (1 - V2.ease.transform(_c.value)) * 18 * _way)
                        : (1 - const Interval(0, 0.35, curve: Curves.easeIn).transform(_c.value), -V2.ease.transform(_c.value) * 10 * _way);
                    return Opacity(opacity: opacity, child: Transform.translate(offset: Offset(shift, 0), child: child));
                  },
                ),
              ),
            ),
          ),
      ]);
}

/// Content that opens and closes in place, fading as it does. Closed, it
/// isn't built at all.
class V2Expand extends StatefulWidget {
  const V2Expand({super.key, required this.open, required this.builder});
  final bool open;
  final WidgetBuilder builder;

  @override
  State<V2Expand> createState() => _V2ExpandState();
}

class _V2ExpandState extends State<V2Expand> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: V2.medium, reverseDuration: const Duration(milliseconds: 240), value: widget.open ? 1 : 0)
    ..addStatusListener((s) {
      if (s == AnimationStatus.dismissed && mounted) setState(() {});
    });
  late final CurvedAnimation _size = CurvedAnimation(parent: _c, curve: V2.ease, reverseCurve: Curves.easeInCubic);
  late final CurvedAnimation _fade = CurvedAnimation(parent: _c, curve: const Interval(0.25, 1, curve: Curves.easeOut), reverseCurve: const Interval(0.3, 1));

  @override
  void didUpdateWidget(V2Expand old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    if (V2Motion.reduced(context)) {
      _c.value = widget.open ? 1 : 0;
    } else {
      widget.open ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !widget.open && _c.isDismissed
      ? const SizedBox(width: double.infinity)
      : SizeTransition(sizeFactor: _size, axisAlignment: -1, child: FadeTransition(opacity: _fade, child: widget.builder(context)));
}

/// A tab's icon, which gives a small bounce when its tab is picked.
class V2TabIcon extends StatelessWidget {
  const V2TabIcon(this.icon, {super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: V2Motion.reduced(context) ? 1 : 0.78, end: 1),
        duration: V2.medium,
        curve: Curves.easeOutBack,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: Icon(icon),
      );
}

/// Bottom sheets rise fast and settle slowly, as they do elsewhere on iPhone.
AnimationStyle v2SheetStyle(BuildContext context) => V2Motion.reduced(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(duration: Duration(milliseconds: 460), reverseDuration: Duration(milliseconds: 260), curve: Cubic(0.32, 0.72, 0, 1), reverseCurve: Curves.easeInCubic);
