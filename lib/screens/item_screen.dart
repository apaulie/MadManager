import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../data/changes.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/repo.dart';
import '../widgets/common.dart';
import '../widgets/movement_sheet.dart';
import 'home_screen.dart';

class ItemScreen extends StatefulWidget {
  const ItemScreen({super.key, required this.itemId});
  final String itemId;
  @override
  State<ItemScreen> createState() => _ItemScreenState();
}

class _ItemData {
  _ItemData(this.item, this.stock, this.history, this.photoUrl);
  final Item? item;
  final List<StockRow> stock;
  final List<MovementRow> history;
  final String? photoUrl;
  int get total => stock.fold(0, (a, s) => a + s.qty);
}

class _ItemScreenState extends State<ItemScreen> with ReloadOnChange {
  late Future<_ItemData> data = _load();

  Future<_ItemData> _load() async {
    final item = await Repo.item(widget.itemId);
    if (item == null) return _ItemData(null, [], [], null);
    final r = await Future.wait([
      Repo.stockForItem(item.id),
      Repo.movements(itemId: item.id, limit: 50),
      Repo.photoUrl(item.photoPath),
    ]);
    return _ItemData(item, r[0] as List<StockRow>, r[1] as List<MovementRow>, r[2] as String?);
  }

  @override
  void reload() {
    setState(() {
      data = _load();
    });
  }

  Future<void> _photo(Item item, ImageSource src) async {
    try {
      final f = await ImagePicker().pickImage(source: src, maxWidth: 1600, imageQuality: 80);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      final ext = (f.name.contains('.') ? f.name.split('.').last : 'jpg').toLowerCase();
      await Repo.setItemPhoto(item.id, bytes, ext == 'jpeg' ? 'jpg' : ext, f.mimeType);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ItemData>(
      future: data,
      builder: (context, snap) {
        final item = snap.data?.item;
        return Scaffold(
          appBar: AppBar(title: Text(item?.name ?? 'Item')),
          floatingActionButton: item == null || !session.current!.canWrite
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => showMovementSheet(context, item: item),
                  icon: const Icon(Icons.swap_vert),
                  label: const Text('Record'),
                ),
          body: Loader<_ItemData>(
            future: data,
            onRefresh: () async => reload(),
            builder: (context, d) {
              if (d.item == null) return const EmptyState(Icons.link_off, 'Item not found.');
              final i = d.item!;
              final t = Theme.of(context).textTheme;
              final low = i.reorderPoint != null && d.total <= i.reorderPoint!;
              return ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  if (d.photoUrl != null)
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Image.network(d.photoUrl!, fit: BoxFit.cover),
                    ),
                  ListTile(
                    title: Text('${d.total} ${i.unit} total', style: t.headlineSmall),
                    subtitle: Text(
                      [
                        'ID ${i.id}',
                        if (i.sku != null) 'SKU ${i.sku}',
                        if (i.reorderPoint != null) 'reorder at ${i.reorderPoint}',
                        if (i.description != null) i.description!,
                      ].join(' · '),
                    ),
                    trailing: low
                        ? Chip(label: const Text('Low'), backgroundColor: Theme.of(context).colorScheme.errorContainer)
                        : null,
                  ),
                  if (session.current!.canWrite)
                    OverflowBar(
                      alignment: MainAxisAlignment.start,
                      children: [
                        TextButton.icon(
                          onPressed: () => _photo(i, ImageSource.camera),
                          icon: const Icon(Icons.photo_camera_outlined),
                          label: const Text('Take photo'),
                        ),
                        TextButton.icon(
                          onPressed: () => _photo(i, ImageSource.gallery),
                          icon: const Icon(Icons.image_outlined),
                          label: const Text('Upload photo'),
                        ),
                      ],
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Text('Where it is', style: t.titleSmall),
                  ),
                  if (d.stock.isEmpty) const ListTile(dense: true, title: Text('Not stocked anywhere')),
                  for (final s in d.stock)
                    ListTile(
                      leading: const Icon(Icons.place_outlined),
                      title: Text(s.locationPath),
                      trailing: Text('${s.qty} ${s.unit}', style: t.titleMedium),
                      onTap: () => context.push('/l/${s.locationId}'),
                    ),
                  if (d.history.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: Text('History', style: t.titleSmall),
                    ),
                    MovementList(d.history, showItem: false, shrink: true),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }
}
