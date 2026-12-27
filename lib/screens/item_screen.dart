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

/// Everything the item page shows, loaded together.
class _ItemData {
  _ItemData(this.item, this.stock, this.history, this.photoUrl);

  /// Null when the item was not found.
  final Item? item;

  final List<StockRow> stock;
  final List<MovementRow> history;

  /// Null when the item has no photo (or its link could not be made).
  final String? photoUrl;

  int get total => stock.fold(0, (sum, row) => sum + row.qty);
}

class _ItemScreenState extends State<ItemScreen> with ReloadOnChange {
  late Future<_ItemData> _dataFuture = _load();

  Future<_ItemData> _load() async {
    final item = await Repo.item(widget.itemId);
    if (item == null) {
      return _ItemData(null, [], [], null);
    }

    final results = await Future.wait([
      Repo.stockForItem(item.id),
      Repo.movements(itemId: item.id, limit: 50),
      Repo.photoUrl(item.photoPath),
    ]);

    return _ItemData(
      item,
      results[0] as List<StockRow>,
      results[1] as List<MovementRow>,
      results[2] as String?,
    );
  }

  @override
  void reload() {
    setState(() {
      _dataFuture = _load();
    });
  }

  Future<void> _pickAndUploadPhoto(Item item, ImageSource source) async {
    try {
      final pickedFile = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 80,
      );
      if (pickedFile == null) {
        return;
      }

      final bytes = await pickedFile.readAsBytes();

      var fileExtension = 'jpg';
      if (pickedFile.name.contains('.')) {
        fileExtension = pickedFile.name.split('.').last;
      }
      fileExtension = fileExtension.toLowerCase();
      if (fileExtension == 'jpeg') {
        fileExtension = 'jpg';
      }

      await Repo.setItemPhoto(item.id, bytes, fileExtension, pickedFile.mimeType);
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  /// Minimal Loc for preselecting a spot in the movement sheet (it looks the spot up by id).
  Loc _locationStub(StockRow row) {
    return Loc.fromJson({
      'id': row.locationId,
      'site_id': '',
      'parent_id': 'x',
      'name': row.locationPath,
      'depth': 1,
    });
  }

  /// Quick stock actions on one "where it is" row.
  List<RowAction> _stockRowActions(Item item, StockRow row, Membership membership) {
    if (!membership.canWrite) {
      return [];
    }

    Future<void> recordChange(String kind) {
      return showMovementSheet(
        context,
        item: item,
        kind: kind,
        location: _locationStub(row),
      );
    }

    return [
      RowAction(
        'Remove some',
        Icons.remove_circle_outline,
        () => recordChange('remove'),
      ),
      RowAction(
        'Move elsewhere',
        Icons.swap_horiz,
        () => recordChange('move'),
      ),
      RowAction(
        'Correct the count',
        Icons.fact_check_outlined,
        () => recordChange('adjust'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final membership = session.current!;

    return FutureBuilder<_ItemData>(
      future: _dataFuture,
      builder: (context, snapshot) {
        final item = snapshot.data?.item;

        return Scaffold(
          appBar: AppBar(
            title: Text(item?.name ?? 'Item'),
            actions: [
              if (item != null)
                RowMenu(
                  itemActions(
                    context,
                    id: item.id,
                    name: item.name,
                    onDeleted: popAfterDelete(context),
                  ),
                ),
            ],
          ),
          floatingActionButton: item == null || !membership.canWrite
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => showMovementSheet(context, item: item),
                  icon: const Icon(Icons.swap_vert),
                  label: const Text('Record'),
                ),
          body: Loader<_ItemData>(
            future: _dataFuture,
            onRefresh: () async => reload(),
            builder: (context, itemData) => _buildBody(context, itemData, membership),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, _ItemData itemData, Membership membership) {
    final item = itemData.item;
    if (item == null) {
      return const EmptyState(Icons.link_off, 'Item not found.');
    }

    final isLow = item.reorderPoint != null && itemData.total <= item.reorderPoint!;
    final details = [
      'ID ${item.id}',
      if (item.sku != null) 'SKU ${item.sku}',
      if (item.reorderPoint != null) 'reorder at ${item.reorderPoint}',
    ].join('  ·  ');

    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        if (itemData.photoUrl != null)
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Image.network(itemData.photoUrl!, fit: BoxFit.cover),
          ),
        _TotalBanner(total: itemData.total, unit: item.unit, isLow: isLow),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: Text(
            details,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
        if (item.description != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
            child: Text(item.description!, style: const TextStyle(fontSize: 16)),
          ),
        if (membership.canWrite)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _pickAndUploadPhoto(item, ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take photo'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _pickAndUploadPhoto(item, ImageSource.gallery),
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Upload photo'),
                ),
              ],
            ),
          ),
        SectionHeader('Where it is (${itemData.stock.length})'),
        if (itemData.stock.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: EmptyState(Icons.inbox_outlined, 'Not stocked anywhere'),
          ),
        for (final row in itemData.stock)
          RowCard(
            icon: Icons.place_outlined,
            title: row.locationPath,
            subtitle: row.locationId,
            trailing: QtyBadge(row.qty, row.unit),
            actions: _stockRowActions(item, row, membership),
            onTap: () => context.push('/l/${row.locationId}'),
          ),
        if (itemData.history.isNotEmpty) ...[
          const SectionHeader('History'),
          MovementList(itemData.history, showItem: false, shrink: true),
        ],
      ],
    );
  }
}

/// Total on hand, big and unmissable. Red when stock is low.
class _TotalBanner extends StatelessWidget {
  const _TotalBanner({required this.total, required this.unit, required this.isLow});

  final int total;
  final String unit;
  final bool isLow;

  @override
  Widget build(BuildContext context) {
    final backgroundColor = isLow ? MM.remove : MM.safety;
    final textColor = isLow ? Colors.white : MM.ink;
    final lowSuffix = isLow ? '  ·  LOW STOCK' : '';

    return Container(
      width: double.infinity,
      color: backgroundColor,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Row(
        children: [
          Text(
            '$total',
            style: TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w900,
              color: textColor,
              height: 1,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$unit on hand$lowSuffix',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
