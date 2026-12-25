import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/catalog_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../theme/sure_tokens.dart';
import '../../v2/ui.dart';

/// The colors the server offers for categories, tags and merchants.
const catalogColors = ['#e99537', '#4da568', '#6471eb', '#db5a54', '#df4e92', '#c44fe9', '#eb5429', '#61c9ea', '#805dee', '#6ad28a'];

Color hexColor(String? hex, {Color fallback = const Color(0xFF737373)}) {
  final h = (hex ?? '').replaceFirst('#', '');
  if (h.length != 6) return fallback;
  final v = int.tryParse(h, radix: 16);
  return v == null ? fallback : Color(0xFF000000 | v);
}

class ColorDot extends StatelessWidget {
  const ColorDot(this.hex, {super.key, this.size = 14});
  final String? hex;
  final double size;

  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: hexColor(hex), shape: BoxShape.circle));
}

class ColorChooser extends StatelessWidget {
  const ColorChooser({super.key, required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final c in catalogColors)
          Semantics(
            label: 'Color $c',
            selected: c == value,
            button: true,
            child: GestureDetector(
              onTap: () => onChanged(c),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: hexColor(c),
                  shape: BoxShape.circle,
                  border: Border.all(color: c == value ? palette.textPrimary : Colors.transparent, width: 2.5),
                ),
                child: c == value ? const Icon(Icons.check, size: 18, color: Colors.white) : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// Loads a token, runs [action], and shows the server's message on failure.
Future<T?> runCatalogAction<T>(BuildContext context, Future<T> Function(String token) action, {Future<String?> Function()? tokenLoader}) async {
  final messenger = ScaffoldMessenger.of(context);
  final loader = tokenLoader ?? context.read<AuthProvider>().getValidAccessToken;
  try {
    final token = await loader();
    if (token == null) return null;
    return await action(token);
  } on CatalogException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (e) {
    messenger.showSnackBar(const SnackBar(content: Text("Couldn't reach the server. Try again.")));
  }
  return null;
}

/// Asks before something that can't be undone. Confirming takes a hold, so a
/// stray tap can't delete anything.
Future<bool> confirmDestructive(BuildContext context, {required String title, required String message, String action = 'Delete'}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: v2SheetStyle(context),
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(SureSpacing.xxl, 0, SureSpacing.xxl, SureSpacing.xl),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: SureSpacing.md),
          Text(message, style: TextStyle(fontSize: 15, height: 1.4, color: SureColors.of(ctx).palette.textSecondary)),
          const SizedBox(height: SureSpacing.xxl),
          V2HoldButton(label: action, onConfirmed: () => Navigator.pop(ctx, true)),
          const SizedBox(height: SureSpacing.sm),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ]),
      ),
    ),
  );
  return ok == true;
}

class PickOption<T> {
  const PickOption(this.value, this.label, {this.subtitle, this.color});
  final T value;
  final String label;
  final String? subtitle;
  final String? color;
}

/// A searchable list in a sheet. Returns the chosen values, or null if
/// dismissed. With [multiple] false it returns as soon as one is tapped.
Future<List<T>?> pickFromList<T>(BuildContext context,
    {required String title, required List<PickOption<T>> options, bool multiple = false, List<T> selected = const [], String? confirmLabel}) {
  return showModalBottomSheet<List<T>>(
    context: context,
    sheetAnimationStyle: v2SheetStyle(context),
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _PickSheet<T>(title: title, options: options, multiple: multiple, selected: selected, confirmLabel: confirmLabel),
  );
}

class _PickSheet<T> extends StatefulWidget {
  const _PickSheet({required this.title, required this.options, required this.multiple, required this.selected, this.confirmLabel});
  final String title;
  final List<PickOption<T>> options;
  final bool multiple;
  final List<T> selected;
  final String? confirmLabel;

  @override
  State<_PickSheet<T>> createState() => _PickSheetState<T>();
}

class _PickSheetState<T> extends State<_PickSheet<T>> {
  late final Set<T> _chosen = {...widget.selected};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final q = _query.toLowerCase();
    final visible = widget.options.where((o) => q.isEmpty || o.label.toLowerCase().contains(q)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.md, SureSpacing.sm),
            child: Row(children: [
              Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: SureTokens.weightSemibold))),
              if (widget.multiple)
                FilledButton(
                  onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, _chosen.toList()),
                  child: Text(widget.confirmLabel ?? 'Done'),
                ),
            ]),
          ),
          if (widget.options.length > 8)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SureSpacing.xl, vertical: SureSpacing.sm),
              child: TextField(
                autofocus: false,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search', isDense: true, border: OutlineInputBorder()),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: visible.length,
              itemBuilder: (ctx, i) {
                final o = visible[i];
                final on = _chosen.contains(o.value);
                return ListTile(
                  leading: o.color != null ? ColorDot(o.color) : null,
                  title: Text(o.label),
                  subtitle: o.subtitle == null ? null : Text(o.subtitle!, style: TextStyle(color: palette.textSecondary)),
                  trailing: widget.multiple ? Checkbox(value: on, onChanged: (_) => _toggle(o.value)) : (on ? const Icon(Icons.check) : null),
                  onTap: () => widget.multiple ? _toggle(o.value) : Navigator.pop(context, [o.value]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _toggle(T v) => setState(() => _chosen.contains(v) ? _chosen.remove(v) : _chosen.add(v));
}

/// Pick a target, then the items to fold into it. Returns (target, sources).
Future<(T, List<T>)?> pickMerge<T>(BuildContext context, {required String noun, required List<PickOption<T>> options}) async {
  final target = await pickFromList<T>(context, title: 'Merge into which $noun?', options: options);
  if (target == null || target.isEmpty || !context.mounted) return null;
  final sources = await pickFromList<T>(context,
      title: 'Which ones go into it?', options: options.where((o) => o.value != target.first).toList(), multiple: true, confirmLabel: 'Merge');
  if (sources == null || sources.isEmpty) return null;
  return (target.first, sources);
}

/// Shared list scaffold: pull to refresh, loading and error states, and an
/// add button.
class CatalogListScaffold extends StatelessWidget {
  const CatalogListScaffold({super.key, required this.title, required this.loading, required this.error, required this.onRefresh, required this.children, this.onAdd, this.actions = const [], this.header});

  final String title;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;
  final List<Widget> children;
  final VoidCallback? onAdd;
  final List<Widget> actions;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      floatingActionButton: onAdd == null ? null : FloatingActionButton(onPressed: onAdd, tooltip: 'Add', child: const Icon(Icons.add)),
      body: RefreshIndicator.adaptive(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(SureSpacing.xl, SureSpacing.md, SureSpacing.xl, 120),
          children: [
            if (header != null) header!,
            if (error != null)
              Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text(error!, style: TextStyle(color: palette.destructive)))
            else
              V2Handoff(
                ready: !loading,
                placeholder: const V2Skeleton(rows: 7),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: loading ? const [] : children),
              ),
          ],
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(SureSpacing.xs, SureSpacing.xl, 0, SureSpacing.sm),
        child: Text(text, style: TextStyle(fontWeight: SureTokens.weightSemibold, color: SureColors.of(context).palette.textSecondary)),
      );
}
