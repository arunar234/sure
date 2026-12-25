import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/privacy_provider.dart';
import 'api.dart';
import 'api_access.dart';
import 'transaction_sheet.dart';
import 'ui.dart';

/// Uncategorized transactions as a deck of cards, one per place. Pick a
/// category and the whole card is filed; swipe it away to leave it for later.
class SortScreen extends StatefulWidget {
  const SortScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<SortScreen> createState() => _SortScreenState();
}

/// A card that was filed, and what is needed to take that back.
class _Filed {
  _Filed(this.group, this.label);
  final SortGroup group;
  final String label;

  /// Whether the server took it; completes with the id of the rule it made.
  late final Future<({bool ok, String? rule})> sent;
  bool refused = false;
}

class _SortScreenState extends State<SortScreen> with ApiAccess, SingleTickerProviderStateMixin {
  late final AnimationController _fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
  final _at = ValueNotifier(Offset.zero);

  List<SortGroup>? _deck;
  final List<SortGroup> _later = [];
  final List<_Filed> _filed = [];
  Map<String, CategoryOption> _categories = const {};
  List<String> _frequent = const [];
  int _remaining = 0;
  int _started = 0;
  bool _remember = true;
  bool _moving = false;
  String? _stamp;
  Color? _stampColor;
  String? _error;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _fly.dispose();
    _at.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final client = await api();
      if (client == null) return;
      final (queue, categories) = await (client.sortQueue(), client.categories()).wait;
      if (!mounted) return;
      setState(() {
        _deck = queue.groups;
        _remaining = queue.remaining;
        _started = math.max(_started, queue.remaining);
        _categories = {for (final c in categories) c.id: c};
        _frequent = queue.frequent.where(_categories.containsKey).take(7).toList();
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load. Check Tailscale and pull to retry.");
    }
  }

  Future<void> _move(Offset to, {Curve curve = V2.ease}) async {
    if (V2Motion.reduced(context)) {
      _at.value = to;
      return;
    }
    final path = Tween(begin: _at.value, end: to).chain(CurveTween(curve: curve));
    void step() => _at.value = path.evaluate(_fly);
    _fly.addListener(step);
    await _fly.forward(from: 0).orCancel.catchError((_) {});
    _fly.removeListener(step);
  }

  /// Sends the top card off toward [to], then shows the next one.
  Future<void> _leave(Offset to, VoidCallback then) async {
    _moving = true;
    await _move(to, curve: Curves.easeInCubic);
    if (!mounted) return;
    setState(() {
      _deck!.removeAt(0);
      _stamp = null;
      _moving = false;
      then();
    });
    _at.value = Offset.zero;
  }

  void _skip([double way = -1]) {
    if (_moving || (_deck?.isEmpty ?? true)) return;
    final group = _deck!.first;
    _leave(Offset(way * 480, _at.value.dy + 30), () => _later.add(group));
  }

  /// Files the top card under [category], or as moved money when it is null.
  void _file(CategoryOption? category) {
    if (_moving || (_deck?.isEmpty ?? true)) return;
    HapticFeedback.mediumImpact();
    final group = _deck!.first;
    final label = category?.name ?? 'Moved money';
    setState(() {
      _stamp = label;
      _stampColor = V2.hexColor(category?.color, V2.accent(context));
    });
    final filed = _Filed(group, label);
    filed.sent = _send(filed, category?.id, _remember);
    _leave(const Offset(0, -520), () {
      if (filed.refused) return _deck!.insert(math.min(1, _deck!.length), group);
      _filed.add(filed);
      _remaining = math.max(0, _remaining - group.count);
    });
  }

  Future<({bool ok, String? rule})> _send(_Filed filed, String? categoryId, bool remember) async {
    String? rule;
    final ok = await change((client) async => rule = await client.sort(filed.group, categoryId: categoryId, remember: remember));
    filed.refused = !ok;
    // It never got filed, so the card comes back.
    if (!ok && mounted && _filed.remove(filed)) {
      setState(() {
        _remaining += filed.group.count;
        _deck!.insert(math.min(1, _deck!.length), filed.group);
      });
    }
    return (ok: ok, rule: rule);
  }

  Future<void> _undo() async {
    if (_moving || _filed.isEmpty) return;
    final last = _filed.removeLast();
    HapticFeedback.selectionClick();
    setState(() {
      _deck!.insert(0, last.group);
      _remaining += last.group.count;
    });
    _at.value = const Offset(0, -520);
    _moving = true;
    await _move(Offset.zero);
    _moving = false;
    final sent = await last.sent;
    if (sent.ok && mounted) await change((client) => client.unsort(last.group, ruleId: sent.rule), failure: "Couldn't undo. Check your connection and try again.");
  }

  Future<void> _more() async {
    final client = await api();
    if (client == null || !mounted) return;
    final picked = await pickCategory(context, client);
    if (picked != null) _file(picked);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final deck = _deck;
    return Scaffold(
      appBar: AppBar(title: const Text('Sort transactions')),
      body: SafeArea(
        child: RefreshIndicator.adaptive(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(V2.pad, 0, V2.pad, 24),
            children: [
              if (_error != null) V2Message(_error!, isError: true),
              if (_error == null || deck != null)
                V2Handoff(
                  ready: deck != null,
                  placeholder: const V2Skeleton(rows: 5),
                  child: deck == null ? const SizedBox() : (deck.isEmpty ? _finished() : _sorting(deck, hidden)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sorting(List<SortGroup> deck, bool hidden) {
    final group = deck.first;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Progress(remaining: _remaining, of: _started),
      const SizedBox(height: 14),
      SizedBox(
        height: 296 + 40 * (MediaQuery.textScalerOf(context).scale(10) / 10 - 1).clamp(0, 2),
        child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
          if (deck.length > 1)
            ValueListenableBuilder(
              valueListenable: _at,
              child: RepaintBoundary(child: _GroupCard(group: deck[1], hidden: hidden)),
              builder: (context, at, child) {
                final near = (at.distance / 260).clamp(0.0, 1.0);
                return Transform.translate(offset: Offset(0, 12 * (1 - near)), child: Transform.scale(scale: 0.94 + 0.06 * near, child: Opacity(opacity: 0.55 + 0.45 * near, child: child)));
              },
            ),
          GestureDetector(
            onHorizontalDragStart: (_) => _fly.stop(),
            onHorizontalDragUpdate: (d) {
              if (!_moving) _at.value += Offset(d.delta.dx, 0);
            },
            onHorizontalDragEnd: (d) {
              if (_moving) return;
              final speed = d.velocity.pixelsPerSecond.dx, dx = _at.value.dx;
              // A flick back toward the middle means they changed their mind.
              final goes = (dx.abs() > 110 && speed * dx >= 0) || (speed.abs() > 700 && speed * dx > 0);
              goes ? _skip(dx.sign) : _move(Offset.zero);
            },
            onHorizontalDragCancel: () {
              if (!_moving) _move(Offset.zero);
            },
            child: ValueListenableBuilder(
              valueListenable: _at,
              child: RepaintBoundary(key: ValueKey(group.ids.firstOrNull ?? group.name), child: _GroupCard(group: group, hidden: hidden, stamp: _stamp, stampColor: _stampColor)),
              builder: (context, at, child) => Transform.translate(
                offset: at,
                child: Transform.rotate(angle: at.dx / 2600, child: Stack(fit: StackFit.expand, children: [
                  child!,
                  if (at.dx != 0) Positioned(top: 18, right: 18, child: Opacity(opacity: (at.dx.abs() / 110).clamp(0.0, 1.0), child: V2Pill(text: 'Later', color: V2.subtle(context)))),
                ])),
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 26),
      Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
        for (final id in _frequent) V2ChoicePill(label: _categories[id]!.name, color: V2.hexColor(_categories[id]!.color, V2.subtle(context)), onTap: () => _file(_categories[id])),
        V2ChoicePill(label: 'More…', icon: Icons.search, onTap: _more),
        V2ChoicePill(label: 'Just moved money', icon: Icons.swap_horiz, onTap: () => _file(null)),
      ]),
      const SizedBox(height: 14),
      V2Card(
        child: V2SwitchTile(
          title: Text('Always do this for ${group.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
          subtitle: const Text('New ones get filed the same way'),
          value: _remember,
          onChanged: (v) => setState(() => _remember = v),
        ),
      ),
      const SizedBox(height: 10),
      _bar(TextButton(style: V2.textButton(context), onPressed: _skip, child: const Text('Later'))),
    ]);
  }

  /// What was just filed, with a way back, beside [action].
  Widget _bar(Widget? action) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: V2Motion.of(context, V2.medium),
              switchInCurve: V2.ease,
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, if (current != null) current]),
              child: _filed.isEmpty
                  ? const SizedBox()
                  : Row(key: ObjectKey(_filed.last), mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text('${_filed.last.group.name} → ${_filed.last.label}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: V2.subtle(context)))),
                      TextButton.icon(style: V2.textButton(context), onPressed: _undo, icon: const Icon(Icons.undo, size: 17), label: const Text('Undo')),
                    ]),
            ),
          ),
          if (action != null) action,
        ]),
      );

  Widget _finished() {
    final sorted = _filed.fold<int>(0, (s, f) => s + f.group.count);
    final left = _remaining;
    return Column(children: [
      const SizedBox(height: 56),
      TweenAnimationBuilder<double>(
        tween: Tween(begin: V2Motion.reduced(context) ? 1 : 0.7, end: 1),
        duration: V2.medium,
        curve: Curves.easeOutBack,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: Container(width: 84, height: 84, alignment: Alignment.center, decoration: BoxDecoration(color: V2.accent(context), shape: BoxShape.circle), child: V2Check(color: V2.onAccent(context), size: 44)),
      ),
      const SizedBox(height: 20),
      Text(left == 0 ? 'All sorted' : 'That’s it for now', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(
        [
          if (sorted > 0) '$sorted transaction${sorted == 1 ? '' : 's'} filed.',
          if (left > 0) '$left still without a category.',
          if (sorted == 0 && left == 0) 'Every transaction has a category.',
        ].join(' '),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 15, color: V2.subtle(context)),
      ),
      const SizedBox(height: 22),
      if (left > 0)
        FilledButton(
          style: V2.solidButton(context),
          onPressed: () {
            if (_later.isEmpty) {
              setState(() => _deck = null);
              _load();
            } else {
              setState(() {
                _deck!.addAll(_later);
                _later.clear();
              });
            }
          },
          child: Text(_later.isEmpty ? 'Show more' : 'Go through the ones you skipped'),
        ),
      const SizedBox(height: 10),
      _bar(null),
    ]);
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.remaining, required this.of});
  final int remaining;
  final int of;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$remaining left to sort',
        excludeSemantics: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            V2RollingText('$remaining', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, fontFeatures: V2.tabular)),
            Text(' left to sort', style: TextStyle(fontSize: 15, color: V2.subtle(context))),
          ]),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) => Stack(children: [
              Container(height: 4, decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(2))),
              AnimatedContainer(
                duration: V2Motion.of(context, V2.slow),
                curve: V2.ease,
                height: 4,
                width: of == 0 ? 0 : box.maxWidth * (1 - remaining / of).clamp(0.0, 1.0),
                decoration: BoxDecoration(color: V2.accent(context), borderRadius: BorderRadius.circular(2)),
              ),
            ]),
          ),
        ]),
      );
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.hidden, this.stamp, this.stampColor});
  final SortGroup group;
  final bool hidden;

  /// Where it was just filed.
  final String? stamp;
  final Color? stampColor;

  @override
  Widget build(BuildContext context) {
    final g = group;
    final color = V2.readable(stampColor ?? V2.accent(context), V2.card(context), ratio: 4.5);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      decoration: BoxDecoration(
        color: V2.card(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: stamp == null ? V2.separator(context) : color, width: stamp == null ? 1 : 2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          V2Avatar(label: g.name, logoUrl: g.logoUrl, size: 46),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, height: 1.2)),
              Text('${g.count == 1 ? 'Once' : '${g.count} times'}${g.income ? ', money in' : ''}', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        if (stamp != null)
          Row(children: [
            V2Check(color: color, size: 24),
            const SizedBox(width: 8),
            Expanded(child: Text(stamp!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color))),
          ])
        else
          Text(V2.money(g.total.abs(), currency: g.currency, hidden: hidden), style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.5, fontFeatures: V2.tabular, height: 1.15, color: g.income ? V2.green(context) : null)),
        const SizedBox(height: 10),
        Expanded(
          child: ClipRect(
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              children: [
                for (final t in g.latest.take(3))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                          Text('${V2.dayLabel(t.date)} · ${t.account}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: V2.subtle(context))),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      Text(V2.money(t.amount.abs(), currency: g.currency, hidden: hidden), style: const TextStyle(fontSize: 13.5, fontFeatures: V2.tabular)),
                    ]),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}
