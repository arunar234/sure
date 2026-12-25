import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'ui.dart';

/// The app's motion pieces. Each one explains a change (where a pill went,
/// that a hold is being counted, that work finished) and becomes an instant
/// change when Reduce Motion is on.
class V2Motion {
  V2Motion._();

  /// iOS reports Reduce Motion separately from [MediaQueryData.disableAnimations].
  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) || View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

  static Duration of(BuildContext context, Duration d) => reduced(context) ? Duration.zero : d;
}

/// A switch whose thumb squashes wide while it travels and settles round.
class V2Switch extends StatefulWidget {
  const V2Switch({super.key, required this.value, required this.onChanged});
  final bool value;

  /// Null shows the switch as disabled.
  final ValueChanged<bool>? onChanged;

  @override
  State<V2Switch> createState() => _V2SwitchState();
}

class _V2SwitchState extends State<V2Switch> with SingleTickerProviderStateMixin {
  static const _width = 51.0, _height = 31.0, _thumb = 27.0, _stretch = 9.0;
  late final AnimationController _c = AnimationController(vsync: this, duration: V2.medium, value: widget.value ? 1 : 0);
  bool _pressed = false;

  @override
  void didUpdateWidget(V2Switch old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    final target = widget.value ? 1.0 : 0.0;
    if (V2Motion.reduced(context)) {
      _c.value = target;
    } else {
      _c.animateTo(target, curve: Curves.easeInOutCubic);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _toggle() {
    HapticFeedback.lightImpact();
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final off = Color.alphaBlend(V2.subtle(context).withValues(alpha: 0.35), V2.card(context));
    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      onTap: enabled ? _toggle : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
        onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onTap: enabled ? _toggle : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          // 44pt tall target around the 31pt track.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6.5),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: _pressed ? 1 : 0),
              duration: V2Motion.of(context, V2.fast),
              builder: (context, press, _) => AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  final t = _c.value;
                  // Widest mid-way across, and a little while held.
                  final squash = math.max(math.sin(t * math.pi), press * 0.6);
                  final w = _thumb + _stretch * squash;
                  return Container(
                    width: _width,
                    height: _height,
                    decoration: BoxDecoration(color: Color.lerp(off, V2.accent(context), t), borderRadius: BorderRadius.circular(_height / 2)),
                    child: Stack(children: [
                      Positioned(
                        left: 2 + (_width - 4 - w) * t,
                        top: 2 + squash * 1.2,
                        child: Container(
                          width: w,
                          height: _thumb - squash * 2.4,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(_thumb / 2),
                            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 4, offset: Offset(0, 1.5))],
                          ),
                        ),
                      ),
                    ]),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [SwitchListTile] with a [V2Switch]; the whole row toggles.
class V2SwitchTile extends StatelessWidget {
  const V2SwitchTile({super.key, required this.title, this.subtitle, this.secondary, required this.value, required this.onChanged, this.contentPadding});
  final Widget title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: ListTile(
          contentPadding: contentPadding,
          leading: secondary,
          title: title,
          subtitle: subtitle,
          enabled: onChanged != null,
          onTap: onChanged == null ? null : () => onChanged!(!value),
          trailing: V2Switch(value: value, onChanged: onChanged),
        ),
      );
}

/// Press and hold to confirm something that can't be undone: the button fills
/// while held and drains back if let go early. With VoiceOver, where holding
/// isn't practical, a double-tap confirms.
class V2HoldButton extends StatefulWidget {
  const V2HoldButton({super.key, required this.label, required this.onConfirmed, this.duration = const Duration(milliseconds: 1100)});
  final String label;
  final VoidCallback onConfirmed;
  final Duration duration;

  @override
  State<V2HoldButton> createState() => _V2HoldButtonState();
}

class _V2HoldButtonState extends State<V2HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration, reverseDuration: V2.medium)
    ..addStatusListener((s) {
      if (s != AnimationStatus.completed || _done) return;
      _done = true;
      _ticks?.cancel();
      HapticFeedback.heavyImpact();
      widget.onConfirmed();
    });
  Timer? _ticks;
  bool _done = false;

  void _down() {
    if (_done) return;
    HapticFeedback.selectionClick();
    // The fill is feedback for a timed action, so it stays on under Reduce Motion.
    _c.animateTo(1, duration: widget.duration * (1 - _c.value));
    _ticks?.cancel();
    _ticks = Timer.periodic(widget.duration ~/ 4, (_) => HapticFeedback.selectionClick());
  }

  void _up() {
    _ticks?.cancel();
    if (!_done) _c.reverse();
  }

  @override
  void dispose() {
    _ticks?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final red = V2.red(context);
    // The label is drawn twice: red on the empty button, and white inside the
    // fill, so it stays legible as the fill passes under it.
    final fill = V2.readable(const Color(0xFFD70015), Colors.white);
    Widget text(Color color) => Center(
          child: Text('Hold to ${widget.label.toLowerCase()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: color)),
        );
    return Semantics(
      button: true,
      label: widget.label,
      onTap: () {
        if (_done) return;
        _done = true;
        widget.onConfirmed();
      },
      child: ExcludeSemantics(
        // A tap recognizer, so starting to scroll cancels the hold.
        child: GestureDetector(
          onTapDown: (_) => _down(),
          onTapUp: (_) => _up(),
          onTapCancel: _up,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Transform.scale(
              scale: V2Motion.reduced(context) ? 1 : 1 - 0.02 * _c.value,
              child: Container(
                height: 48,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: red.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                child: Stack(fit: StackFit.expand, children: [
                  text(red),
                  ClipRect(
                    clipper: _FillClipper(_c.value),
                    child: ColoredBox(color: fill, child: text(Colors.white)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FillClipper extends CustomClipper<Rect> {
  const _FillClipper(this.fraction);
  final double fraction;
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);
  @override
  bool shouldReclip(_FillClipper old) => old.fraction != fraction;
}

/// Choices in a row with one pill that glides to the selected one. Scrolls
/// sideways when they don't fit.
class V2Chips<T> extends StatefulWidget {
  const V2Chips({super.key, required this.options, required this.selected, required this.onSelected});
  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  State<V2Chips<T>> createState() => _V2ChipsState<T>();
}

class _V2ChipsState<T> extends State<V2Chips<T>> {
  final _rowKey = GlobalKey();
  final Map<T, GlobalKey> _keys = {};
  Rect? _pill;

  GlobalKey _keyFor(T value) => _keys.putIfAbsent(value, GlobalKey.new);

  /// Chips size to their labels, so where the pill goes is known only after layout.
  void _measure() {
    if (!mounted) return;
    final row = _rowKey.currentContext?.findRenderObject() as RenderBox?;
    final chip = _keys[widget.selected]?.currentContext?.findRenderObject() as RenderBox?;
    final rect = row == null || chip == null || !row.hasSize || !chip.hasSize ? null : chip.localToGlobal(Offset.zero, ancestor: row) & chip.size;
    if (rect != _pill) setState(() => _pill = rect);
  }

  void _select(T value) {
    if (value == widget.selected) return;
    HapticFeedback.selectionClick();
    widget.onSelected(value);
    final chip = _keys[value]?.currentContext;
    if (chip != null) Scrollable.maybeOf(chip)?.position.ensureVisible(chip.findRenderObject()!, alignment: 0.5, duration: V2Motion.of(context, V2.medium), curve: V2.ease);
  }

  @override
  Widget build(BuildContext context) {
    SchedulerBinding.instance.addPostFrameCallback((_) => _measure());
    final pill = _pill;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Stack(key: _rowKey, children: [
        if (pill != null)
          AnimatedPositioned.fromRect(
            rect: pill,
            duration: V2Motion.of(context, V2.medium),
            curve: V2.ease,
            child: DecoratedBox(decoration: BoxDecoration(color: V2.accent(context), borderRadius: BorderRadius.circular(16))),
          ),
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, (value, label)) in widget.options.indexed)
            Padding(
              padding: EdgeInsets.only(right: i == widget.options.length - 1 ? 0 : 6),
              child: Semantics(
                button: true,
                selected: value == widget.selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _select(value),
                  child: Padding(
                    // Taller to touch than to look at.
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Container(
                      key: _keyFor(value),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        // Until the pill is measured, the selected chip paints itself.
                        color: value == widget.selected ? (pill == null ? V2.accent(context) : Colors.transparent) : V2.card(context).withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: AnimatedDefaultTextStyle(
                        duration: V2Motion.of(context, V2.medium),
                        // One weight for both states, so labels don't change width as the pill moves.
                        style: DefaultTextStyle.of(context).style.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: value == widget.selected ? V2.onAccent(context) : DefaultTextStyle.of(context).style.color,
                            ),
                        child: Text(label),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Equal-width tabs with a gliding pill.
class V2Segmented<T> extends StatelessWidget {
  const V2Segmented({super.key, required this.segments, required this.selected, required this.onChanged});

  /// Value, label, and an icon to show in place of the label.
  final List<(T, String, IconData?)> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final n = segments.length;
    final index = segments.indexWhere((s) => s.$1 == selected).clamp(0, n - 1);
    final style = DefaultTextStyle.of(context).style;
    return Container(
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(12)),
      child: Stack(children: [
        AnimatedAlign(
          alignment: Alignment(n == 1 ? 0 : -1 + 2 * index / (n - 1), 0),
          duration: V2Motion.of(context, V2.medium),
          curve: V2.ease,
          child: FractionallySizedBox(
            widthFactor: 1 / n,
            heightFactor: 1,
            child: DecoratedBox(decoration: BoxDecoration(color: V2.accent(context), borderRadius: BorderRadius.circular(9))),
          ),
        ),
        Row(children: [
          for (final (value, label, icon) in segments)
            Expanded(
              child: Semantics(
                button: true,
                selected: value == selected,
                label: icon == null ? null : label,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: value == selected
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onChanged(value);
                        },
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: V2Motion.of(context, V2.medium),
                      style: style.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: value == selected ? V2.onAccent(context) : style.color),
                      child: icon == null
                          ? Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)
                          : Icon(icon, size: 18, color: value == selected ? V2.onAccent(context) : style.color),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Swaps a placeholder for the real content in place: the placeholder fades
/// out where it stands while the content settles over it and the height
/// follows, so the page doesn't jump.
class V2Handoff extends StatelessWidget {
  const V2Handoff({super.key, required this.ready, required this.placeholder, required this.child});
  final bool ready;
  final Widget placeholder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = V2Motion.of(context, V2.medium);
    return AnimatedSize(
      duration: duration,
      curve: V2.ease,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: V2.ease,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [
          // Out of layout, so the height is the content's from the first frame.
          for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: IgnorePointer(child: p)),
          if (current != null) current,
        ]),
        transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
        child: KeyedSubtree(key: ValueKey(ready), child: SizedBox(width: double.infinity, child: ready ? child : placeholder)),
      ),
    );
  }
}

/// A button that becomes its own progress bar, then a checkmark. [onPressed]
/// returns whether it worked; on false the button simply comes back.
class V2ProgressButton extends StatefulWidget {
  const V2ProgressButton({super.key, required this.label, required this.onPressed, this.icon, this.doneLabel = 'Done', this.outlined = false, this.expand = true});
  final String label;
  final Future<bool> Function()? onPressed;
  final IconData? icon;
  final String doneLabel;
  final bool outlined;

  /// Fill the width available; otherwise size to the label.
  final bool expand;

  @override
  State<V2ProgressButton> createState() => _V2ProgressButtonState();
}

enum _Work { idle, busy, done }

class _V2ProgressButtonState extends State<V2ProgressButton> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  _Work _work = _Work.idle;
  Offset _lean = Offset.zero;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    _sweep.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    if (_work != _Work.idle || widget.onPressed == null) return;
    HapticFeedback.lightImpact();
    setState(() => _work = _Work.busy);
    if (!V2Motion.reduced(context)) _sweep.repeat();
    var ok = false;
    try {
      ok = await widget.onPressed!();
    } finally {
      _sweep.stop();
      if (mounted) setState(() => _work = ok ? _Work.done : _Work.idle);
    }
    if (!ok || !mounted) return;
    HapticFeedback.mediumImpact();
    _reset = Timer(const Duration(milliseconds: 1400), () => setState(() => _work = _Work.idle));
  }

  /// The button leans a few points toward the finger holding it.
  void _pull(Offset local) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || V2Motion.reduced(context)) return;
    final c = box.size.center(Offset.zero);
    setState(() => _lean = Offset(((local.dx - c.dx) / c.dx).clamp(-1.0, 1.0) * 4, ((local.dy - c.dy) / c.dy).clamp(-1.0, 1.0) * 2.5));
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final fg = !enabled ? V2.subtle(context) : (widget.outlined ? V2.accent(context) : V2.onAccent(context));
    final bg = !enabled ? V2.separator(context) : (widget.outlined ? V2.accent(context).withValues(alpha: 0.14) : V2.accent(context));
    final label = TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: fg);
    final content = switch (_work) {
      _Work.idle => Row(key: const ValueKey('idle'), mainAxisSize: MainAxisSize.min, children: [
          if (widget.icon != null) ...[Icon(widget.icon, size: 19, color: fg), const SizedBox(width: 7)],
          Flexible(child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: label)),
        ]),
      _Work.busy => SizedBox(
          key: const ValueKey('busy'),
          width: 110,
          height: 5,
          child: AnimatedBuilder(
            animation: _sweep,
            builder: (context, _) => CustomPaint(painter: _SweepPainter(_sweep.isAnimating ? _sweep.value : null, fg)),
          ),
        ),
      _Work.done => Row(key: const ValueKey('done'), mainAxisSize: MainAxisSize.min, children: [
          V2Check(color: fg, size: 19),
          const SizedBox(width: 7),
          Flexible(child: Text(widget.doneLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: label)),
        ]),
    };
    return Semantics(
      button: true,
      enabled: enabled && _work == _Work.idle,
      liveRegion: _work != _Work.idle,
      label: switch (_work) { _Work.idle => widget.label, _Work.busy => '${widget.label}, in progress', _Work.done => widget.doneLabel },
      onTap: enabled ? _run : null,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: enabled ? (e) => _pull(e.localPosition) : null,
          onPointerMove: enabled ? (e) => _pull(e.localPosition) : null,
          onPointerUp: (_) => setState(() => _lean = Offset.zero),
          onPointerCancel: (_) => setState(() => _lean = Offset.zero),
          child: GestureDetector(
            onTap: enabled ? _run : null,
            child: AnimatedContainer(
              duration: V2Motion.of(context, V2.fast),
              curve: V2.ease,
              transform: Matrix4.translationValues(_lean.dx, _lean.dy, 0),
              height: 48,
              width: widget.expand ? double.infinity : null,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Center(
                widthFactor: widget.expand ? null : 1,
                child: AnimatedSwitcher(
                  duration: V2Motion.of(context, V2.fast),
                  transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(anim), child: child)),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SweepPainter extends CustomPainter {
  const _SweepPainter(this.t, this.color);

  /// Null draws a still bar (Reduce Motion).
  final double? t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final track = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    canvas.drawRRect(track, Paint()..color = color.withValues(alpha: 0.28));
    canvas.clipRRect(track);
    final w = size.width * 0.42;
    final x = t == null ? 0.0 : -w + (size.width + w) * Curves.easeInOut.transform(t!);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, t == null ? size.width : w, size.height), Radius.circular(size.height / 2)), Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SweepPainter old) => old.t != t || old.color != color;
}

/// A checkmark that draws itself.
class V2Check extends StatelessWidget {
  const V2Check({super.key, required this.color, this.size = 22});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: V2Motion.reduced(context) ? 1 : 0, end: 1),
        duration: V2.medium,
        curve: V2.ease,
        builder: (context, t, _) => CustomPaint(size: Size.square(size), painter: _CheckPainter(t, color)),
      );
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.18, size.height * 0.54)
      ..lineTo(size.width * 0.42, size.height * 0.76)
      ..lineTo(size.width * 0.84, size.height * 0.27);
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * t),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.12
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.t != t || old.color != color;
}

/// Rises through a card like liquid and leaves a checkmark: something was
/// settled. Lay it over the card once [show] is true.
class V2ConfirmFill extends StatefulWidget {
  const V2ConfirmFill({super.key, required this.show, required this.child, this.label = 'Confirmed'});
  final bool show;
  final Widget child;
  final String label;

  /// How long the fill takes, for callers that remove the card afterwards.
  static const Duration duration = Duration(milliseconds: 900);

  @override
  State<V2ConfirmFill> createState() => _V2ConfirmFillState();
}

class _V2ConfirmFillState extends State<V2ConfirmFill> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: V2ConfirmFill.duration);

  @override
  void didUpdateWidget(V2ConfirmFill old) {
    super.didUpdateWidget(old);
    if (widget.show && !old.show) V2Motion.reduced(context) ? _c.value = 1 : _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final green = V2.readable(const Color(0xFF248A3D), Colors.white);
    return Stack(children: [
      widget.child,
      if (widget.show)
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(V2.radius),
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => CustomPaint(
                painter: _LiquidPainter(_c.value, green),
                child: _c.value < 0.55
                    ? null
                    : Center(
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const V2Check(color: Colors.white, size: 26),
                          const SizedBox(width: 8),
                          Text(widget.label, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                        ]),
                      ),
              ),
            ),
          ),
        ),
    ]);
  }
}

class _LiquidPainter extends CustomPainter {
  const _LiquidPainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rise = Curves.easeOutCubic.transform((t / 0.75).clamp(0.0, 1.0));
    final wave = 7 * (1 - rise);
    final top = size.height * (1 - rise) - wave;
    final path = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += 6) {
      path.lineTo(x, top + wave * math.sin(x / size.width * 2 * math.pi + t * 9));
    }
    path
      ..lineTo(size.width, top)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LiquidPainter old) => old.t != t || old.color != color;
}

class V2MenuItem<T> {
  const V2MenuItem(this.value, this.label, {this.icon, this.selected = false});
  final T value;
  final String label;
  final IconData? icon;
  final bool selected;
}

/// An icon button whose menu grows out of the button itself.
class V2MenuButton<T> extends StatelessWidget {
  const V2MenuButton({super.key, required this.items, required this.onSelected, this.icon = Icons.more_horiz, this.tooltip = 'More'});
  final List<V2MenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final IconData icon;
  final String tooltip;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    HapticFeedback.selectionClick();
    final picked = await Navigator.of(context).push(_MenuRoute<T>(anchor: anchor, items: items, reduced: V2Motion.reduced(context)));
    if (picked != null) onSelected(picked.value);
  }

  @override
  Widget build(BuildContext context) => Builder(builder: (context) => IconButton(icon: Icon(icon), tooltip: tooltip, onPressed: () => _open(context)));
}

class _MenuRoute<T> extends PopupRoute<V2MenuItem<T>> {
  _MenuRoute({required this.anchor, required this.items, required this.reduced});
  final Rect anchor;
  final List<V2MenuItem<T>> items;
  final bool reduced;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => 'Close menu';
  @override
  Duration get transitionDuration => reduced ? Duration.zero : const Duration(milliseconds: 260);
  @override
  Duration get reverseTransitionDuration => reduced ? Duration.zero : V2.fast;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondary) {
    return CustomSingleChildLayout(
      delegate: _MenuLayout(anchor, MediaQuery.paddingOf(context)),
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final t = animation.status == AnimationStatus.reverse ? Curves.easeIn.transform(animation.value) : Curves.easeOutBack.transform(animation.value);
          final screen = MediaQuery.sizeOf(context);
          // Grow from the corner nearest the button.
          final corner = Alignment(anchor.center.dx > screen.width / 2 ? 1 : -1, anchor.center.dy > screen.height * 0.6 ? 1 : -1);
          return Opacity(
            opacity: animation.value.clamp(0.0, 1.0),
            child: Transform.scale(scale: 0.2 + 0.8 * t, alignment: corner, child: child),
          );
        },
        child: Material(
          color: V2.card(context),
          elevation: 10,
          shadowColor: Colors.black54,
          borderRadius: BorderRadius.circular(V2.radius),
          clipBehavior: Clip.antiAlias,
          child: IntrinsicWidth(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final item in items)
                InkWell(
                  onTap: () => Navigator.pop(context, item),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    child: Row(children: [
                      Expanded(child: Text(item.label, style: const TextStyle(fontSize: 15.5))),
                      if (item.selected || item.icon != null) ...[
                        const SizedBox(width: 20),
                        Icon(item.selected ? Icons.check : item.icon, size: 19, color: item.selected ? V2.accent(context) : V2.subtle(context)),
                      ],
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MenuLayout extends SingleChildLayoutDelegate {
  const _MenuLayout(this.anchor, this.safe);
  final Rect anchor;
  final EdgeInsets safe;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(minWidth: 180, maxWidth: c.maxWidth - 24, maxHeight: c.maxHeight - safe.vertical - 24);

  @override
  Offset getPositionForChild(Size size, Size child) {
    final right = anchor.center.dx > size.width / 2;
    final above = anchor.center.dy > size.height * 0.6;
    final x = right ? anchor.right - child.width : anchor.left;
    final y = above ? anchor.top - child.height - 4 : anchor.bottom + 4;
    return Offset(x.clamp(12.0, math.max(12.0, size.width - child.width - 12)), y.clamp(safe.top + 8, math.max(safe.top + 8, size.height - safe.bottom - child.height - 8)));
  }

  @override
  bool shouldRelayout(_MenuLayout old) => old.anchor != anchor || old.safe != safe;
}

/// A title row whose search icon widens into a search field, and folds back
/// when closed. [title] shows while it's closed.
class V2ExpandingSearch extends StatefulWidget {
  const V2ExpandingSearch({super.key, required this.title, required this.hint, required this.onChanged});
  final Widget title;
  final String hint;
  final ValueChanged<String> onChanged;

  @override
  State<V2ExpandingSearch> createState() => _V2ExpandingSearchState();
}

class _V2ExpandingSearchState extends State<V2ExpandingSearch> {
  static const _closed = 44.0;
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _open = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _expand() {
    HapticFeedback.selectionClick();
    setState(() => _open = true);
    _focus.requestFocus();
  }

  void _collapse() {
    if (_text.text.isNotEmpty) {
      _text.clear();
      widget.onChanged('');
    }
    _focus.unfocus();
    setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final duration = V2Motion.of(context, V2.medium);
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        height: 48,
        child: Stack(alignment: Alignment.centerRight, children: [
          Positioned.fill(
            right: _closed,
            child: IgnorePointer(
              ignoring: _open,
              child: ExcludeSemantics(
                excluding: _open,
                child: AnimatedOpacity(opacity: _open ? 0 : 1, duration: duration, curve: V2.ease, child: Align(alignment: Alignment.centerLeft, child: widget.title)),
              ),
            ),
          ),
          AnimatedContainer(
            duration: duration,
            curve: V2.ease,
            width: _open ? box.maxWidth : _closed,
            height: _closed,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: V2.card(context), borderRadius: BorderRadius.circular(_open ? 12 : _closed / 2)),
            child: _open
                // Laid out at full width from the start and revealed as the box widens.
                ? OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: box.maxWidth,
                    maxWidth: box.maxWidth,
                    child: Row(children: [
                      SizedBox(width: _closed, child: Icon(Icons.search, size: 21, color: V2.subtle(context))),
                      Expanded(
                        child: TextField(
                          controller: _text,
                          focusNode: _focus,
                          onChanged: widget.onChanged,
                          textInputAction: TextInputAction.search,
                          decoration: V2.bareField(context, widget.hint),
                        ),
                      ),
                      SizedBox(
                        width: _closed,
                        child: IconButton(tooltip: 'Close search', padding: EdgeInsets.zero, icon: const Icon(Icons.close, size: 20), onPressed: _collapse),
                      ),
                    ]),
                  )
                : IconButton(tooltip: 'Search', padding: EdgeInsets.zero, icon: const Icon(Icons.search, size: 21), onPressed: _expand),
          ),
        ]),
      ),
    );
  }
}

/// A pill that can be picked, on its own or as one of several. A dot in
/// [color] marks what it stands for, such as a category.
class V2ChoicePill extends StatelessWidget {
  const V2ChoicePill({super.key, required this.label, required this.onTap, this.selected = false, this.color, this.icon});
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final accent = V2.accent(context);
    final ink = selected ? V2.onAccent(context) : null;
    return Semantics(
      button: true,
      selected: selected,
      child: V2Pressable(
        scale: 0.94,
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        child: AnimatedContainer(
          duration: V2Motion.of(context, V2.fast),
          curve: V2.ease,
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(color: selected ? accent : V2.card(context), borderRadius: BorderRadius.circular(20), border: Border.all(color: selected ? accent : V2.separator(context))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 17, color: ink ?? V2.subtle(context)), const SizedBox(width: 7)],
            if (icon == null && color != null) ...[Container(width: 9, height: 9, decoration: BoxDecoration(color: selected ? ink : color, shape: BoxShape.circle)), const SizedBox(width: 7)],
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: ink))),
          ]),
        ),
      ),
    );
  }
}

/// A labelled slider with its value beside it, and a tick felt at each step.
class V2ValueSlider extends StatelessWidget {
  const V2ValueSlider({super.key, required this.label, required this.value, this.min = 0, required this.max, required this.step, required this.format, required this.onChanged, this.onSettled});
  final String label;
  final double value;
  final double min;
  final double max;
  final double step;
  final String Function(double) format;
  final ValueChanged<double> onChanged;

  /// Called once when the finger lifts, for saving.
  final ValueChanged<double>? onSettled;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: ExcludeSemantics(child: Text(label, style: TextStyle(fontSize: 14.5, color: V2.subtle(context))))),
          ExcludeSemantics(child: Text(format(value), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: V2.tabular))),
        ]),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 4,
            activeTrackColor: V2.accent(context),
            inactiveTrackColor: V2.separator(context),
            thumbColor: V2.accent(context),
            overlayColor: V2.accent(context).withValues(alpha: 0.14),
            activeTickMarkColor: Colors.transparent,
            inactiveTickMarkColor: Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          ),
          child: MergeSemantics(
            child: Semantics(
              label: label,
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                divisions: ((max - min) / step).round(),
                semanticFormatterCallback: format,
                onChanged: (v) {
                  if (v == value) return;
                  HapticFeedback.selectionClick();
                  onChanged(v);
                },
                onChangeEnd: onSettled,
              ),
            ),
          ),
        ),
      ]);
}
