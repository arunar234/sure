import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../screens/manage/catalog_widgets.dart';
import '../services/native_bridge.dart';
import 'api.dart';
import 'api_access.dart';
import 'ui.dart';

/// What was in the Amazon order behind a charge, and the receipts kept with
/// it. Loaded on its own so the rest of the sheet shows at once.
class TransactionExtrasView extends StatefulWidget {
  const TransactionExtrasView({super.key, required this.transactionId, required this.hidden, required this.color, this.canAdd = true, this.api, this.pick});
  final String transactionId;
  final bool hidden;

  /// The background of the sheet's own groups.
  final Color color;
  final bool canAdd;
  final AuditorApi? api;

  /// Asks for a photo or PDF; replaced in tests.
  final Future<String?> Function(String source)? pick;

  @override
  State<TransactionExtrasView> createState() => _TransactionExtrasViewState();
}

class _TransactionExtrasViewState extends State<TransactionExtrasView> with ApiAccess {
  static const _most = 10;

  TransactionExtras? _extras;
  final Map<String, Future<Uint8List>> _thumbnails = {};
  bool _adding = false;

  @override
  AuditorApi? get givenApi => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final extras = await (await api())?.transactionExtras(widget.transactionId);
      if (mounted && extras != null) setState(() => _extras = extras);
    } catch (_) {
      // The sheet works without these.
    }
  }

  Future<Uint8List> _bytes(Receipt r, {bool thumbnail = false}) async {
    final client = await api();
    if (client == null) throw ApiException(401);
    return client.receiptBytes(widget.transactionId, r.id, thumbnail: thumbnail);
  }

  Future<void> _add(String source) async {
    String? path;
    try {
      path = await (widget.pick ?? NativeBridge.instance.pickFile)(source);
    } on PlatformException catch (e) {
      if (mounted) say(e.message ?? "Couldn't open that.");
    }
    if (path == null || !mounted) return;
    setState(() => _adding = true);
    await change((api) async {
      await api.addReceipt(widget.transactionId, path!);
      final extras = await api.transactionExtras(widget.transactionId);
      if (mounted) setState(() => _extras = extras);
    }, failure: "Couldn't upload that. Check your connection and try again.");
    // The picker made this copy only for the upload.
    try {
      await File(path).delete();
    } catch (_) {}
    if (mounted) setState(() => _adding = false);
  }

  Future<void> _open(Receipt r) async {
    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ReceiptScreen(receipt: r, load: () => _bytes(r), onDelete: widget.canAdd ? () => change((api) => api.deleteReceipt(widget.transactionId, r.id)) : null)),
    );
    if (deleted == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final extras = _extras;
    final order = extras?.order;
    final receipts = extras?.receipts ?? const <Receipt>[];
    return AnimatedSize(
      duration: V2Motion.of(context, V2.medium),
      curve: V2.ease,
      alignment: Alignment.topCenter,
      child: extras == null
          ? const SizedBox(width: double.infinity)
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (order != null && order.items.isNotEmpty) ...[
                _title(order.wholeFoods ? 'From Whole Foods' : 'From Amazon', [
                  if (order.orderedOn != null) 'ordered ${DateFormat.MMMd().format(order.orderedOn!)}',
                  if (order.total != null) V2.money(order.total!, hidden: widget.hidden),
                ].join(' · ')),
                _box(Column(children: [for (final (i, item) in order.items.indexed) ...[if (i > 0) Divider(height: 0.5, thickness: 0.5, color: V2.separator(context)), _item(item)]])),
              ],
              if (receipts.isNotEmpty || widget.canAdd) ...[
                _title('Receipts', ''),
                _box(Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(spacing: 10, runSpacing: 10, children: [
                    for (final r in receipts) _thumbnail(r),
                    if (widget.canAdd && receipts.length < _most) _addTile(),
                  ]),
                )),
              ],
            ]),
    );
  }

  Widget _title(String text, String detail) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
          Text(detail, style: TextStyle(fontSize: 13, color: V2.subtle(context), fontFeatures: V2.tabular)),
        ]),
      );

  Widget _box(Widget child) => Material(color: widget.color, borderRadius: BorderRadius.circular(V2.radius), clipBehavior: Clip.antiAlias, child: child);

  Widget _item(({String title, String? imageUrl, double? price, String? status}) item) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          V2Avatar(label: item.title, logoUrl: item.imageUrl, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.25)),
              if (item.status?.isNotEmpty ?? false) Text(item.status!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: V2.subtle(context))),
            ]),
          ),
          if (item.price != null) ...[
            const SizedBox(width: 10),
            Text(V2.money(item.price!, hidden: widget.hidden), style: const TextStyle(fontSize: 14, fontFeatures: V2.tabular)),
          ],
        ]),
      );

  Widget _thumbnail(Receipt r) => Semantics(
        button: true,
        label: 'Receipt ${r.filename}',
        child: V2Pressable(
          onTap: () => _open(r),
          child: _tile(
            r.isPdf
                ? Icon(Icons.picture_as_pdf_outlined, color: V2.subtle(context))
                : FutureBuilder<Uint8List>(
                    future: _thumbnails[r.id] ??= _bytes(r, thumbnail: true),
                    builder: (context, s) => s.hasData
                        ? Image.memory(s.data!, width: 72, height: 72, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Icon(Icons.receipt_long_outlined, color: V2.subtle(context)))
                        : Icon(s.hasError ? Icons.receipt_long_outlined : Icons.image_outlined, color: V2.subtle(context)),
                  ),
          ),
        ),
      );

  Widget _tile(Widget child) => Container(
        width: 72,
        height: 72,
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: V2.separator(context), borderRadius: BorderRadius.circular(12)),
        child: child,
      );

  Widget _addTile() => _tile(_adding
      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
      : V2MenuButton<String>(
          icon: Icons.add_a_photo_outlined,
          tooltip: 'Add a receipt',
          items: const [
            V2MenuItem('camera', 'Take a photo', icon: Icons.photo_camera_outlined),
            V2MenuItem('photos', 'Choose a photo', icon: Icons.photo_library_outlined),
            V2MenuItem('files', 'Choose a file', icon: Icons.folder_open),
          ],
          onSelected: _add,
        ));
}

/// One receipt, full screen: pinch to zoom, share or delete.
class ReceiptScreen extends StatefulWidget {
  const ReceiptScreen({super.key, required this.receipt, required this.load, this.onDelete});
  final Receipt receipt;
  final Future<Uint8List> Function() load;
  final Future<bool> Function()? onDelete;

  @override
  State<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends State<ReceiptScreen> {
  late final Future<Uint8List> _bytes = widget.load();

  Future<void> _share() async {
    // Only the last part, so a name can't point outside the folder.
    final name = widget.receipt.filename.split(RegExp(r'[/\\]')).last;
    final messenger = ScaffoldMessenger.of(context);
    final file = File('${Directory.systemTemp.path}/${name.isEmpty || name.startsWith('.') ? 'receipt' : name}');
    try {
      await file.writeAsBytes(await _bytes, flush: true);
      await NativeBridge.instance.share(file.path);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't share that receipt.")));
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  Future<void> _delete() async {
    if (!await confirmDestructive(context, title: 'Delete this receipt?', message: 'The transaction stays; only the ${widget.receipt.isPdf ? 'file' : 'photo'} goes.')) return;
    if (await widget.onDelete!() && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.receipt.filename, maxLines: 1, overflow: TextOverflow.ellipsis), actions: [
          IconButton(icon: const Icon(Icons.ios_share), tooltip: 'Share', onPressed: _share),
          if (widget.onDelete != null) IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete', onPressed: _delete),
        ]),
        body: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, s) {
            if (s.hasError) return const Center(child: V2Message("Couldn't load this receipt.", isError: true));
            if (!s.hasData) return const Center(child: CircularProgressIndicator());
            if (widget.receipt.isPdf) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.picture_as_pdf_outlined, size: 64, color: V2.subtle(context)),
                    const SizedBox(height: 16),
                    V2ProgressButton(label: 'Open or share', icon: Icons.ios_share, expand: false, onPressed: () async {
                      await _share();
                      return false;
                    }),
                  ]),
                ),
              );
            }
            return InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(s.data!, errorBuilder: (_, __, ___) => const V2Message("This photo can't be shown."))));
          },
        ),
      );
}
