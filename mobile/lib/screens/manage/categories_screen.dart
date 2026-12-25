import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/catalog_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../widgets/sure_list_group.dart';
import 'catalog_widgets.dart';
import '../../v2/transitions.dart';

/// Settings › Categories: parents with their subcategories. Add, edit,
/// delete (moving transactions elsewhere) and merge.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key, this.service, this.accessTokenLoader});

  final CatalogService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  late final CatalogService _service = widget.service ?? CatalogService();
  List<CatalogCategory>? _categories;
  String? _error;

  Future<String?> Function() get _tokenLoader => widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final token = await _tokenLoader();
      if (token == null) return;
      final list = await _service.categories(token);
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (mounted) setState(() { _categories = list; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load categories. Pull to retry.");
    }
  }

  List<PickOption<String>> _options({String? excluding}) => [
        for (final c in _categories ?? const <CatalogCategory>[])
          if (c.id != excluding) PickOption(c.id, c.name, subtitle: c.parentName, color: c.color),
      ];

  Future<void> _edit([CatalogCategory? category]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _CategoryEditor(
        category: category,
        parents: [for (final c in _categories ?? const <CatalogCategory>[]) if (c.parentId == null && c.id != category?.id) c],
        onSave: (name, color, parentId) => runCatalogAction(context,
            (t) => _service.saveCategory(t, id: category?.id, name: name, color: color, parentId: parentId),
            tokenLoader: widget.accessTokenLoader),
        onDelete: category == null ? null : () => _delete(category),
      ),
    );
    if (saved == true) await _load();
  }

  Future<bool> _delete(CatalogCategory category) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('Delete “${category.name}”?'), subtitle: const Text('What should happen to its transactions?')),
          ListTile(leading: const Icon(Icons.drive_file_move_outline), title: const Text('Move them to another category'), onTap: () => Navigator.pop(ctx, 'move')),
          ListTile(leading: const Icon(Icons.layers_clear_outlined), title: const Text('Leave them uncategorized'), onTap: () => Navigator.pop(ctx, 'clear')),
        ]),
      ),
    );
    if (choice == null || !mounted) return false;
    String? replacement;
    if (choice == 'move') {
      final picked = await pickFromList<String>(context, title: 'Move transactions to', options: _options(excluding: category.id));
      if (picked == null || picked.isEmpty) return false;
      replacement = picked.first;
    }
    if (!mounted) return false;
    final done = await runCatalogAction(context, (t) async {
      await _service.deleteCategory(t, category.id, replacementId: replacement);
      return true;
    }, tokenLoader: widget.accessTokenLoader);
    return done == true;
  }

  Future<void> _merge() async {
    final picked = await pickMerge<String>(context, noun: 'category', options: _options());
    if (picked == null || !mounted) return;
    final count = await runCatalogAction(context, (t) => _service.mergeCategories(t, targetId: picked.$1, sourceIds: picked.$2),
        tokenLoader: widget.accessTokenLoader);
    if (count != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Merged $count ${count == 1 ? 'category' : 'categories'}')));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final all = _categories ?? const <CatalogCategory>[];
    final parents = all.where((c) => c.parentId == null).toList();
    final childrenOf = <String, List<CatalogCategory>>{};
    for (final c in all.where((c) => c.parentId != null)) {
      childrenOf.putIfAbsent(c.parentId!, () => []).add(c);
    }

    return CatalogListScaffold(
      title: 'Categories',
      loading: _categories == null,
      error: _error,
      onRefresh: _load,
      onAdd: () => _edit(),
      actions: [IconButton(tooltip: 'Merge categories', icon: const Icon(Icons.call_merge), onPressed: all.length < 2 ? null : _merge)],
      children: [
        if (all.isEmpty) Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text('No categories yet.', style: TextStyle(color: palette.textSecondary))),
        SureListGroup(children: [
          for (final p in parents) ...[
            SureListRow(title: p.name, leading: ColorDot(p.color), showChevron: true, onTap: () => _edit(p)),
            for (final c in childrenOf[p.id] ?? const <CatalogCategory>[])
              SureListRow(
                title: c.name,
                leading: Padding(padding: const EdgeInsets.only(left: 22), child: ColorDot(c.color, size: 10)),
                showChevron: true,
                onTap: () => _edit(c),
              ),
          ],
        ]),
      ],
    );
  }
}

class _CategoryEditor extends StatefulWidget {
  const _CategoryEditor({required this.category, required this.parents, required this.onSave, this.onDelete});

  final CatalogCategory? category;
  final List<CatalogCategory> parents;
  final Future<CatalogCategory?> Function(String name, String color, String? parentId) onSave;
  final Future<bool> Function()? onDelete;

  @override
  State<_CategoryEditor> createState() => _CategoryEditorState();
}

class _CategoryEditorState extends State<_CategoryEditor> {
  late final _name = TextEditingController(text: widget.category?.name ?? '');
  late String _color = widget.category?.color ?? catalogColors.first;
  late String? _parentId = widget.category?.parentId;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final saved = await widget.onSave(_name.text.trim(), _color, _parentId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved != null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final hasChildren = (widget.category?.subcategoriesCount ?? 0) > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, MediaQuery.of(context).viewInsets.bottom + SureSpacing.xl),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.category == null ? 'New category' : 'Edit category', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: SureSpacing.lg),
          TextField(controller: _name, autofocus: widget.category == null, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
          const SizedBox(height: SureSpacing.lg),
          if (_parentId == null) ...[
            Text('Color', style: TextStyle(color: palette.textSecondary)),
            const SizedBox(height: SureSpacing.sm),
            ColorChooser(value: _color, onChanged: (c) => setState(() => _color = c)),
            const SizedBox(height: SureSpacing.lg),
          ],
          if (!hasChildren)
            DropdownButtonFormField<String?>(
              initialValue: _parentId,
              decoration: const InputDecoration(labelText: 'Inside', border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('None (top level)')),
                for (final p in widget.parents) DropdownMenuItem<String?>(value: p.id, child: Text(p.name)),
              ],
              onChanged: (v) => setState(() => _parentId = v),
            )
          else
            Text('Has subcategories, so it stays top level.', style: TextStyle(color: palette.textSecondary)),
          const SizedBox(height: SureSpacing.xl),
          Row(children: [
            if (widget.onDelete != null)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final deleted = await widget.onDelete!();
                        if (deleted && context.mounted) Navigator.pop(context, true);
                      },
                style: TextButton.styleFrom(foregroundColor: palette.destructive),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete'),
              ),
            const Spacer(),
            FilledButton(onPressed: _busy ? null : _save, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save')),
          ]),
        ]),
      ),
    );
  }
}

/// Settings › Tags.
class TagsScreen extends StatefulWidget {
  const TagsScreen({super.key, this.service, this.accessTokenLoader});

  final CatalogService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends State<TagsScreen> {
  late final CatalogService _service = widget.service ?? CatalogService();
  List<CatalogTag>? _tags;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final token = await (widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken)();
      if (token == null) return;
      final list = await _service.tags(token);
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (mounted) setState(() { _tags = list; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load tags. Pull to retry.");
    }
  }

  Future<void> _edit([CatalogTag? tag]) async {
    final name = TextEditingController(text: tag?.name ?? '');
    var color = tag?.color ?? catalogColors[(_tags?.length ?? 0) % catalogColors.length];
    final result = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final palette = SureColors.of(ctx).palette;
          return Padding(
            padding: EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, MediaQuery.of(ctx).viewInsets.bottom + SureSpacing.xl),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(tag == null ? 'New tag' : 'Edit tag', style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: SureSpacing.lg),
              TextField(controller: name, autofocus: tag == null, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
              const SizedBox(height: SureSpacing.lg),
              ColorChooser(value: color, onChanged: (c) => setSheet(() => color = c)),
              const SizedBox(height: SureSpacing.xl),
              Row(children: [
                if (tag != null)
                  TextButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'delete'),
                    style: TextButton.styleFrom(foregroundColor: palette.destructive),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete'),
                  ),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
              ]),
            ]),
          );
        },
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'delete') {
      final ok = await confirmDestructive(context, title: 'Delete “${tag!.name}”?', message: 'It comes off every transaction that has it.');
      if (!ok || !mounted) return;
      await runCatalogAction(context, (t) => _service.deleteTag(t, tag.id), tokenLoader: widget.accessTokenLoader);
    } else if (name.text.trim().isNotEmpty) {
      await runCatalogAction(context, (t) => _service.saveTag(t, id: tag?.id, name: name.text.trim(), color: color), tokenLoader: widget.accessTokenLoader);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final tags = _tags ?? const <CatalogTag>[];
    return CatalogListScaffold(
      title: 'Tags',
      loading: _tags == null,
      error: _error,
      onRefresh: _load,
      onAdd: () => _edit(),
      children: [
        if (tags.isEmpty)
          Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text('No tags yet. Tap + to add one.', style: TextStyle(color: palette.textSecondary)))
        else
          SureListGroup(children: [
            for (final t in tags) SureListRow(title: t.name, leading: ColorDot(t.color), showChevron: true, onTap: () => _edit(t)),
          ]),
      ],
    );
  }
}
