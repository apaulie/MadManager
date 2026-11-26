import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../data/changes.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/repo.dart';
import '../theme.dart';
import '../widgets/actions.dart';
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
    final me = session.current!;
    return FutureBuilder<_ItemData>(
      future: data,
      builder: (context, snap) {
        final item = snap.data?.item;
        return Scaffold(
          appBar: AppBar(
            title: Text(item?.name ?? 'Item'),
            actions: [
              if (item != null)
                RowMenu(itemActions(context, id: item.id, name: item.name, onDeleted: popAfterDelete(context))),
            ],
          ),
          floatingActionButton: item == null || !me.canWrite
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
              final low = i.reorderPoint != null && d.total <= i.reorderPoint!;
              final details = [
                'ID ${i.id}',
                if (i.sku != null) 'SKU ${i.sku}',
                if (i.reorderPoint != null) 'reorder at ${i.reorderPoint}',
              ].join('  ·  ');
              return ListView(
                padding: const EdgeInsets.only(bottom: 110),
                children: [
                  if (d.photoUrl != null)
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Image.network(d.photoUrl!, fit: BoxFit.cover),
                    ),
                  // total on hand, big and unmissable
                  Container(
                    width: double.infinity,
                    color: low ? MM.remove : MM.safety,
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                    child: Row(
                      children: [
                        Text(
                          '${d.total}',
                          style: TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w900,
                            color: low ? Colors.white : MM.ink,
                            height: 1,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${i.unit} on hand${low ? '  ·  LOW STOCK' : ''}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: low ? Colors.white : MM.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
                    child: Text(details, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  if (i.description != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                      child: Text(i.description!, style: const TextStyle(fontSize: 16)),
                    ),
                  if (me.canWrite)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _photo(i, ImageSource.camera),
                            icon: const Icon(Icons.photo_camera_outlined),
                            label: const Text('Take photo'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _photo(i, ImageSource.gallery),
                            icon: const Icon(Icons.image_outlined),
                            label: const Text('Upload photo'),
                          ),
                        ],
                      ),
                    ),
                  SectionHeader('Where it is (${d.stock.length})'),
                  if (d.stock.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: EmptyState(Icons.inbox_outlined, 'Not stocked anywhere'),
                    ),
                  for (final s in d.stock)
                    RowCard(
                      icon: Icons.place_outlined,
                      title: s.locationPath,
                      subtitle: s.locationId,
                      trailing: QtyBadge(s.qty, s.unit),
                      actions: [
                        if (me.canWrite) ...[
                          RowAction(
                            'Remove some',
                            Icons.remove_circle_outline,
                            () => showMovementSheet(context, item: i, kind: 'remove', location: _loc(s)),
                          ),
                          RowAction(
                            'Move elsewhere',
                            Icons.swap_horiz,
                            () => showMovementSheet(context, item: i, kind: 'move', location: _loc(s)),
                          ),
                          RowAction(
                            'Correct the count',
                            Icons.fact_check_outlined,
                            () => showMovementSheet(context, item: i, kind: 'adjust', location: _loc(s)),
                          ),
                        ],
                      ],
                      onTap: () => context.push('/l/${s.locationId}'),
                    ),
                  if (d.history.isNotEmpty) ...[
                    const SectionHeader('History'),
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

  /// Minimal Loc for preselecting a spot in the movement sheet (it looks the spot up by id).
  Loc _loc(StockRow s) =>
      Loc.fromJson({'id': s.locationId, 'site_id': '', 'parent_id': 'x', 'name': s.locationPath, 'depth': 1});
}
