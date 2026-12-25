import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/privacy_provider.dart';
import '../screens/manage/catalog_widgets.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

const _colors = ['#0A84FF', '#30A46C', '#FF9500', '#5E5CE6', '#FF375F', '#0E7490', '#BF5AF2', '#8B6F47'];

/// How a goal is going, in words and a color.
(String, Color) goalStatus(BuildContext context, Goal g) => switch (g.status) {
      'reached' || 'completed' || 'funded' => (g.completed ? 'Done' : 'Reached', V2.green(context)),
      'on_track' => ('On track', V2.green(context)),
      'behind' || 'depleted' => ('Behind', V2.amber(context)),
      'paused' => ('Paused', V2.subtle(context)),
      _ => ('Open-ended', V2.subtle(context)),
    };

/// "by Mar 2027 · needs $400 a month", as much as is known.
String goalPlan(Goal g, {bool hidden = false}) => [
      if (g.targetDate != null) 'by ${DateFormat.yMMM().format(g.targetDate!)}',
      if (!g.completed && g.remaining > 0 && (g.monthlyNeeded ?? 0) > 0) 'needs ${V2.money(g.monthlyNeeded!, currency: g.currency, hidden: hidden, decimals: 0)} a month',
    ].join(' · ');

class GoalsScreen extends StatefulWidget {
  const GoalsScreen({super.key, this.api});
  final AuditorApi? api;

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> with ApiAccess {
  List<Goal>? _goals;
  List<GoalAccount> _accounts = const [];
  String? _error;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final reply = await (await api())?.goals();
      if (!mounted || reply == null) return;
      setState(() {
        _goals = reply.goals;
        _accounts = reply.accounts;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load goals. Check Tailscale and pull to retry.");
    }
  }

  Future<void> _edit([Goal? goal]) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => GoalEditor(goal: goal, accounts: _accounts, api: widget.api)));
    if (saved == true && mounted) await _load();
  }

  Future<void> _act(Goal goal, String action) async {
    if (action == 'edit') return _edit(goal);
    if (action == 'delete' &&
        !await confirmDestructive(context, title: 'Delete “${goal.name}”?', message: 'The goal goes away. Your accounts and their money stay as they are.')) {
      return;
    }
    if (!mounted) return;
    final ok = await change((api) => action == 'delete' ? api.deleteGoal(goal.id) : api.changeGoal(goal.id, action));
    if (ok && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    final goals = _goals ?? const <Goal>[];
    final active = goals.where((g) => !g.completed).toList();
    final done = goals.where((g) => g.completed).toList();
    Widget card(Goal g) => Padding(
          key: ValueKey(g.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _GoalCard(goal: g, hidden: hidden, onTap: () => _edit(g), onAction: (a) => _act(g, a)),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Goals'), actions: [
        IconButton(icon: const Icon(Icons.add), tooltip: 'Add a goal', onPressed: _goals == null ? null : _edit),
      ]),
      body: RefreshIndicator.adaptive(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(V2.pad, 8, V2.pad, 40),
          children: [
            if (_error != null) V2Message(_error!, isError: true),
            V2Handoff(
              ready: _goals != null || _error != null,
              placeholder: const V2Skeleton(rows: 3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_goals != null && goals.isEmpty) ...[
                  const V2Message('Save toward something: a trip, a car, an emergency fund. Pick the account the money sits in and progress keeps itself up to date.'),
                  V2ProgressButton(
                    label: 'Add a goal',
                    icon: Icons.add,
                    onPressed: () async {
                      await _edit();
                      return false;
                    },
                  ),
                ],
                for (final g in active) card(g),
                if (done.isNotEmpty) ...[const V2Section('Done'), for (final g in done) card(g)],
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.goal, required this.hidden, required this.onTap, required this.onAction});
  final Goal goal;
  final bool hidden;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final g = goal;
    final color = V2.hexColor(g.color, V2.accent(context));
    final (label, tone) = goalStatus(context, g);
    final plan = goalPlan(g, hidden: hidden);
    return V2Card(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
          const SizedBox(width: 8),
          V2Pill(text: label, color: tone),
          V2MenuButton<String>(
            tooltip: 'Options for ${g.name}',
            items: [
              const V2MenuItem('edit', 'Edit', icon: Icons.edit_outlined),
              if (g.completed)
                const V2MenuItem('reopen', 'Reopen', icon: Icons.undo)
              else ...[
                g.paused ? const V2MenuItem('resume', 'Resume', icon: Icons.play_arrow) : const V2MenuItem('pause', 'Pause', icon: Icons.pause),
                const V2MenuItem('complete', 'Mark done', icon: Icons.check),
              ],
              const V2MenuItem('delete', 'Delete', icon: Icons.delete_outline),
            ],
            onSelected: onAction,
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              V2AnimatedText(V2.money(g.saved, currency: g.currency, hidden: hidden, decimals: 0), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, fontFeatures: V2.tabular)),
              Expanded(child: Text('  of ${V2.money(g.target, currency: g.currency, hidden: hidden, decimals: 0)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: V2.subtle(context)))),
              Text('${g.percent}%', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: V2.readable(color, V2.card(context)), fontFeatures: V2.tabular)),
            ]),
            const SizedBox(height: 8),
            ExcludeSemantics(child: GoalBar(fraction: g.target <= 0 ? 0 : g.saved / g.target, color: color)),
            if (plan.isNotEmpty || g.accounts.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text([if (plan.isNotEmpty) plan, if (g.accounts.isNotEmpty) g.accounts.map((a) => a.name).join(', ')].join('\n'),
                  maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, height: 1.35, color: V2.subtle(context))),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// A bar that fills to [fraction].
class GoalBar extends StatelessWidget {
  const GoalBar({super.key, required this.fraction, required this.color, this.height = 8});
  final double fraction;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: ColoredBox(
          color: V2.separator(context),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
            duration: V2Motion.of(context, V2.slow),
            curve: V2.ease,
            builder: (context, t, _) => Align(
              alignment: Alignment.centerLeft,
              heightFactor: 1,
              child: FractionallySizedBox(widthFactor: t, child: Container(height: height, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2)))),
            ),
          ),
        ),
      );
}

class GoalEditor extends StatefulWidget {
  const GoalEditor({super.key, this.goal, required this.accounts, this.api});
  final Goal? goal;
  final List<GoalAccount> accounts;
  final AuditorApi? api;

  @override
  State<GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<GoalEditor> with ApiAccess {
  late final _name = TextEditingController(text: widget.goal?.name);
  late final _target = TextEditingController(text: _plain(widget.goal?.target));
  late final _notes = TextEditingController(text: widget.goal?.notes);
  late DateTime? _date = widget.goal?.targetDate;
  late String _color = widget.goal?.color ?? _colors.first;
  late final Map<String, TextEditingController> _parts = {
    for (final a in widget.goal?.accounts ?? const <GoalAccount>[]) a.id: TextEditingController(text: _plain(a.allocated)),
  };
  String? _problem;

  @override
  AuditorApi? get givenApi => widget.api;

  static String _plain(double? v) => v == null ? '' : v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2);
  static double? _amount(String text) => double.tryParse(text.replaceAll(RegExp(r'[,\s$]'), ''));

  @override
  void dispose() {
    for (final c in [_name, _target, _notes, ..._parts.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<bool> _save() async {
    final target = _amount(_target.text);
    final badPart = _parts.values.any((c) => c.text.trim().isNotEmpty && (_amount(c.text) ?? 0) <= 0);
    final problem = _name.text.trim().isEmpty
        ? 'Give it a name.'
        : target == null || target <= 0
            ? 'Enter how much you want to save.'
            : _parts.isEmpty
                ? 'Pick at least one account.'
                : badPart
                    ? 'An amount set aside has to be more than zero, or empty for the whole balance.'
                    : null;
    setState(() => _problem = problem);
    if (problem != null) return false;

    final ok = await change((api) => api.saveGoal(
          id: widget.goal?.id,
          name: _name.text.trim(),
          target: target!,
          targetDate: _date,
          color: _color,
          notes: _notes.text.trim(),
          accounts: {for (final e in _parts.entries) e.key: _amount(e.value.text)},
        ));
    if (ok && mounted) {
      final navigator = Navigator.of(context);
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        if (mounted) navigator.pop(true);
      });
    }
    return ok;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date != null && _date!.isAfter(now) ? _date! : DateTime(now.year + 1, now.month, now.day),
      firstDate: now,
      lastDate: DateTime(now.year + 40),
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.watch<PrivacyProvider>().hidden;
    // An account already in the goal stays listed even if it's hidden now.
    final accounts = [
      ...widget.accounts,
      for (final a in widget.goal?.accounts ?? const <GoalAccount>[])
        if (!widget.accounts.any((x) => x.id == a.id)) a,
    ];
    Widget field(TextEditingController c, String label, {String? hint, bool money = false, int lines = 1}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            minLines: 1,
            maxLines: lines,
            textCapitalization: money ? TextCapitalization.none : TextCapitalization.sentences,
            keyboardType: money ? const TextInputType.numberWithOptions(decimal: true) : null,
            decoration: InputDecoration(labelText: label, hintText: hint, prefixText: money ? '\$ ' : null, border: const OutlineInputBorder()),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(widget.goal == null ? 'New goal' : 'Edit goal')),
      body: ListView(padding: const EdgeInsets.fromLTRB(V2.pad, 12, V2.pad, 40), children: [
        field(_name, 'Name', hint: 'Emergency fund, Japan trip…'),
        field(_target, 'Target', money: true),
        V2Group(indent: V2Group.plain, children: [
          V2Row(
            onTap: _pickDate,
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Row(children: [
              const Expanded(child: Text('Finish by', style: TextStyle(fontSize: 15.5))),
              Text(_date == null ? 'No date' : DateFormat.yMMMd().format(_date!), style: TextStyle(fontSize: 15, color: V2.accent(context))),
              _date == null
                  ? const SizedBox(width: 12, height: 44)
                  : IconButton(icon: const Icon(Icons.close, size: 18), tooltip: 'Remove the date', onPressed: () => setState(() => _date = null)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final (i, hex) in _colors.indexed)
                Semantics(
                  button: true,
                  selected: _color.toUpperCase() == hex,
                  label: 'Color ${i + 1}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _color = hex),
                    child: SizedBox(
                      width: 36,
                      height: 44,
                      child: Center(
                        child: AnimatedContainer(
                          duration: V2Motion.of(context, V2.fast),
                          width: _color.toUpperCase() == hex ? 30 : 22,
                          height: _color.toUpperCase() == hex ? 30 : 22,
                          decoration: BoxDecoration(color: V2.hexColor(hex, Colors.grey), shape: BoxShape.circle),
                          child: _color.toUpperCase() == hex ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
        const V2Section('Where the money is'),
        V2Group(indent: V2Group.plain, children: [
          for (final a in accounts)
            Column(children: [
              V2SwitchTile(
                title: Text(a.name),
                subtitle: a.balance == null ? null : Text(V2.money(a.balance!, hidden: hidden), style: TextStyle(color: V2.subtle(context), fontFeatures: V2.tabular)),
                value: _parts.containsKey(a.id),
                onChanged: (on) => setState(() => on ? _parts[a.id] = TextEditingController() : _parts.remove(a.id)?.dispose()),
              ),
              if (_parts[a.id] case final part?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(children: [
                    Text('Counts', style: TextStyle(fontSize: 14, color: V2.subtle(context))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: part,
                        textAlign: TextAlign.right,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: V2.bareField(context, 'All of it'),
                      ),
                    ),
                  ]),
                ),
            ]),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
          child: Text('Leave an amount empty to count the whole balance, or enter how much of it is for this goal.', style: TextStyle(fontSize: 13, color: V2.subtle(context))),
        ),
        field(_notes, 'Note', lines: 4),
        if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_problem!, style: TextStyle(color: V2.red(context)))),
        V2ProgressButton(label: widget.goal == null ? 'Add goal' : 'Save', doneLabel: 'Saved', onPressed: _save),
      ]),
    );
  }
}
