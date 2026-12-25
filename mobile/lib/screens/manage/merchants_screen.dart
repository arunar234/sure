import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import '../../services/catalog_service.dart';
import '../../theme/sure_colors.dart';
import '../../theme/sure_spacing.dart';
import '../../widgets/sure_list_group.dart';
import '../../v2/motion.dart';
import 'catalog_widgets.dart';
import '../../v2/transitions.dart';

/// Settings › Merchants: yours and the ones your bank named. Rename, set a
/// website (for the logo), remove, and merge duplicates.
class MerchantsScreen extends StatefulWidget {
  const MerchantsScreen({super.key, this.service, this.accessTokenLoader});

  final CatalogService? service;
  final Future<String?> Function()? accessTokenLoader;

  @override
  State<MerchantsScreen> createState() => _MerchantsScreenState();
}

class _MerchantsScreenState extends State<MerchantsScreen> {
  late final CatalogService _service = widget.service ?? CatalogService();
  List<CatalogMerchant>? _merchants;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final token = await (widget.accessTokenLoader ?? context.read<AuthProvider>().getValidAccessToken)();
      if (token == null) return;
      final list = await _service.merchants(token);
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (mounted) setState(() { _merchants = list; _error = null; });
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load merchants. Pull to retry.");
    }
  }

  Future<void> _edit(CatalogMerchant merchant) async {
    final name = TextEditingController(text: merchant.name);
    final website = TextEditingController(text: merchant.websiteUrl ?? '');
    final result = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: v2SheetStyle(context),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        final palette = SureColors.of(ctx).palette;
        return Padding(
          padding: EdgeInsets.fromLTRB(SureSpacing.xl, 0, SureSpacing.xl, MediaQuery.of(ctx).viewInsets.bottom + SureSpacing.xl),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Edit merchant', style: Theme.of(ctx).textTheme.titleLarge),
            if (merchant.fromBank) ...[
              const SizedBox(height: SureSpacing.sm),
              Text('Named by your bank. Changing it keeps your own copy; the bank’s name stays as it is.', style: TextStyle(color: palette.textSecondary)),
            ],
            const SizedBox(height: SureSpacing.lg),
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
            const SizedBox(height: SureSpacing.lg),
            TextField(
              controller: website,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Website', hintText: 'example.com', helperText: 'Used to show the logo', border: OutlineInputBorder()),
            ),
            const SizedBox(height: SureSpacing.xl),
            Row(children: [
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'delete'),
                style: TextButton.styleFrom(foregroundColor: palette.destructive),
                icon: const Icon(Icons.delete_outline),
                label: Text(merchant.fromBank ? 'Remove' : 'Delete'),
              ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
            ]),
          ]),
        );
      },
    );
    if (!mounted || result == null) return;
    if (result == 'delete') {
      final ok = await confirmDestructive(context,
          title: '${merchant.fromBank ? 'Remove' : 'Delete'} “${merchant.name}”?',
          message: 'Its transactions keep their amounts and categories but lose the merchant.',
          action: merchant.fromBank ? 'Remove' : 'Delete');
      if (!ok || !mounted) return;
      await runCatalogAction(context, (t) => _service.deleteMerchant(t, merchant.id), tokenLoader: widget.accessTokenLoader);
    } else if (name.text.trim().isNotEmpty) {
      await runCatalogAction(context, (t) => _service.updateMerchant(t, merchant.id, name: name.text.trim(), websiteUrl: website.text.trim()),
          tokenLoader: widget.accessTokenLoader);
    }
    await _load();
  }

  Future<void> _merge() async {
    final options = [for (final m in _merchants ?? const <CatalogMerchant>[]) PickOption(m.id, m.name, subtitle: m.fromBank ? 'From your bank' : null, color: m.color)];
    final picked = await pickMerge<String>(context, noun: 'merchant', options: options);
    if (picked == null || !mounted) return;
    final count = await runCatalogAction(context, (t) => _service.mergeMerchants(t, targetId: picked.$1, sourceIds: picked.$2),
        tokenLoader: widget.accessTokenLoader);
    if (count != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Merged $count ${count == 1 ? 'merchant' : 'merchants'}')));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final q = _query.toLowerCase();
    final visible = (_merchants ?? const <CatalogMerchant>[]).where((m) => q.isEmpty || m.name.toLowerCase().contains(q)).toList();
    return CatalogListScaffold(
      title: 'Merchants',
      loading: _merchants == null,
      error: _error,
      onRefresh: _load,
      actions: [IconButton(tooltip: 'Merge merchants', icon: const Icon(Icons.call_merge), onPressed: (_merchants?.length ?? 0) < 2 ? null : _merge)],
      header: Padding(
        padding: const EdgeInsets.only(bottom: SureSpacing.md),
        child: V2ExpandingSearch(
          title: Text(_merchants == null ? '' : '${_merchants!.length} merchants', style: TextStyle(color: palette.textSecondary)),
          hint: 'Search merchants',
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      children: [
        if (visible.isEmpty)
          Padding(padding: const EdgeInsets.all(SureSpacing.xl), child: Text('No merchants match.', style: TextStyle(color: palette.textSecondary)))
        else
          SureListGroup(children: [
            for (final m in visible)
              SureListRow(
                title: m.name,
                subtitle: [if (m.fromBank) 'From your bank', if (m.websiteUrl != null) m.websiteUrl!].join(' · ').ifEmpty,
                leading: _MerchantAvatar(m),
                showChevron: true,
                onTap: () => _edit(m),
              ),
          ]),
      ],
    );
  }
}

extension on String {
  String? get ifEmpty => isEmpty ? null : this;
}

class _MerchantAvatar extends StatelessWidget {
  const _MerchantAvatar(this.merchant);
  final CatalogMerchant merchant;

  @override
  Widget build(BuildContext context) {
    final bg = hexColor(merchant.color, fallback: SureColors.of(context).palette.textSubdued);
    final letter = Text(merchant.name.isEmpty ? '?' : merchant.name.characters.first.toUpperCase(),
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600));
    return ClipOval(
      child: Container(
        width: 32,
        height: 32,
        color: bg,
        alignment: Alignment.center,
        child: merchant.logoUrl == null
            ? letter
            : Image.network(merchant.logoUrl!, width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, __, ___) => letter),
      ),
    );
  }
}
