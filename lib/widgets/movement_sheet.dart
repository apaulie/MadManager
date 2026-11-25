import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

const kindLabels = {
  'receive': 'Add',
  'remove': 'Remove',
  'move': 'Move',
  'adjust': 'Count',
};

/// Bottom sheet for every stock change. Pre-fill [item] and/or [location] from context
/// (opened from a shelf page → that shelf and its aisle are preselected).
Future<bool> showMovementSheet(
  BuildContext context, {
  Item? item,
  String? itemId,
  Loc? location,
  String kind = 'receive',
}) async {
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MovementSheet(initialItemId: item?.id ?? itemId, location: location, kind: kind),
  );
  return done ?? false;
}

class _MovementSheet extends StatefulWidget {
  const _MovementSheet({this.initialItemId, this.location, required this.kind});
  final String? initialItemId;
  final Loc? location;
  final String kind;

  @override
  State<_MovementSheet> createState() => _MovementSheetState();
}

class _MovementSheetState extends State<_MovementSheet> {
  late String kind = widget.kind;
  String? itemId;
  Loc? fromAisle, fromShelf, toAisle, toShelf;
  final qty = TextEditingController();
  final note = TextEditingController();
  bool busy = false;

  late Future<void> loading;
  List<Item> items = [];
  List<Loc> locs = [];
  Map<String, Loc> byId = {};
  Map<String, StockRow> itemStock = {}; // locationId → stock of the chosen item

  @override
  void initState() {
    super.initState();
    itemId = widget.initialItemId;
    loading = _load();
  }

  Future<void> _load() async {
    final r = await Future.wait([Repo.items(), Repo.allLocations()]);
    items = r[0] as List<Item>;
    locs = r[1] as List<Loc>;
    byId = {for (final l in locs) l.id: l};
    await _loadItemStock();
    _applyContextLocation();
  }

  Future<void> _loadItemStock() async {
    itemStock = itemId == null ? {} : {for (final s in await Repo.stockForItem(itemId!)) s.locationId: s};
  }

  // ---------------------------------------------------------------- tree helpers
  Loc aisleOf(Loc l) {
    var cur = l;
    while (cur.parentId != null && byId[cur.parentId] != null) {
      cur = byId[cur.parentId]!;
    }
    return cur;
  }

  bool get multiSite => locs.map((l) => l.siteId).toSet().length > 1;
  String aisleLabel(Loc a) => multiSite ? '${a.siteName} › ${a.label}' : a.label;

  String shelfLabel(Loc s, Loc aisle) {
    if (s.id == aisle.id) return '(loose in the aisle)';
    final rel = s.path.startsWith('${aisle.path} › ') ? s.path.substring(aisle.path.length + 3) : s.name;
    final code = s.code == null || s.code!.isEmpty ? '' : '${s.code} · ';
    return '$code$rel';
  }

  List<Loc> get allAisles => locs.where((l) => l.isAisle).toList();
  List<Loc> shelvesIn(Loc aisle) => locs.where((l) => !l.isAisle && aisleOf(l).id == aisle.id).toList();

  // "Take from" only offers places that actually hold the chosen item.
  List<Loc> get stockedAisles {
    final seen = <String>{};
    return [
      for (final id in itemStock.keys)
        if (byId[id] != null && seen.add(aisleOf(byId[id]!).id)) aisleOf(byId[id]!),
    ]..sort((a, b) => a.fullPath.compareTo(b.fullPath));
  }

  List<Loc> stockedShelvesIn(Loc aisle) => [
        for (final id in itemStock.keys)
          if (byId[id] != null && aisleOf(byId[id]!).id == aisle.id) byId[id]!,
      ]..sort((a, b) => a.path.compareTo(b.path));

  bool get needsFrom => kind == 'remove' || kind == 'move';
  bool get needsTo => kind != 'remove';

  /// The shelf/aisle we came from fills whichever slot makes sense for the chosen action.
  void _applyContextLocation() {
    fromAisle = fromShelf = toAisle = toShelf = null;
    final l = widget.location == null ? null : byId[widget.location!.id];
    if (l == null) return;
    final aisle = aisleOf(l);
    final shelf = l.isAisle ? null : l;
    if (needsFrom) {
      fromAisle = aisle;
      fromShelf = shelf ?? (itemStock.containsKey(aisle.id) ? aisle : null);
    } else {
      toAisle = aisle;
      toShelf = shelf;
    }
  }

  Future<void> _submit() async {
    final n = int.tryParse(qty.text.trim());
    if (itemId == null) return toast(context, 'Pick an item');
    if (needsFrom && fromShelf == null) return toast(context, 'Pick the aisle and shelf it comes from');
    if (needsTo && toShelf == null) {
      return toast(context, kind == 'adjust' ? 'Pick the aisle and shelf you counted' : 'Pick the aisle and shelf it goes on');
    }
    if (n == null || n < 0 || (kind != 'adjust' && n == 0)) return toast(context, 'Enter a quantity');
    setState(() {
      busy = true;
    });
    try {
      await Repo.recordMovement(
        itemId: itemId!,
        kind: kind,
        qty: n,
        fromId: needsFrom ? fromShelf!.id : null,
        toId: needsTo ? toShelf!.id : null,
        note: note.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
        });
        showError(context, e);
      }
    }
  }

  // ---------------------------------------------------------------- UI
  Widget _placePicker({
    required String title,
    required List<Loc> aisles,
    required List<Loc> Function(Loc) shelvesOf,
    required Loc? aisle,
    required Loc? shelf,
    required void Function(Loc?) onAisle,
    required void Function(Loc?) onShelf,
    String Function(Loc)? qtyHint,
    required String noAisles,
  }) {
    if (aisles.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('$title: $noAisles', style: TextStyle(color: Theme.of(context).colorScheme.error)),
      );
    }
    final shelves = aisle == null ? <Loc>[] : shelvesOf(aisle);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(title, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 6),
      DropdownMenu<String>(
        key: ValueKey('$title-aisle-${aisle?.id}-$kind-$itemId'),
        expandedInsets: EdgeInsets.zero,
        label: const Text('Aisle'),
        leadingIcon: const Icon(Icons.grid_view),
        initialSelection: aisle?.id,
        dropdownMenuEntries: [for (final a in aisles) DropdownMenuEntry(value: a.id, label: aisleLabel(a))],
        onSelected: (id) => onAisle(id == null ? null : byId[id]),
      ),
      const SizedBox(height: 10),
      DropdownMenu<String>(
        key: ValueKey('$title-shelf-${aisle?.id}-${shelf?.id}-$kind-$itemId'),
        expandedInsets: EdgeInsets.zero,
        enabled: aisle != null && shelves.isNotEmpty,
        label: const Text('Shelf'),
        leadingIcon: const Icon(Icons.shelves),
        helperText: aisle == null
            ? 'Pick an aisle first'
            : shelves.isEmpty
                ? 'No shelves in ${aisle.name} yet. Add one under Places.'
                : null,
        initialSelection: shelf?.id,
        dropdownMenuEntries: [
          for (final s in shelves)
            DropdownMenuEntry(value: s.id, label: '${shelfLabel(s, aisle!)}${qtyHint?.call(s) ?? ''}'),
        ],
        onSelected: (id) => onShelf(id == null ? null : byId[id]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottom),
      child: FutureBuilder(
        future: loading,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 240, child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) return SizedBox(height: 240, child: Center(child: Text(friendlyError(snap.error!))));
          final unit = items.where((i) => i.id == itemId).firstOrNull?.unit ?? '';
          return SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Text('Record a change', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [for (final e in kindLabels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
                selected: {kind},
                onSelectionChanged: (s) => setState(() {
                  kind = s.first;
                  _applyContextLocation();
                }),
              ),
              const SizedBox(height: 16),
              DropdownMenu<String>(
                key: ValueKey('item-$itemId'),
                expandedInsets: EdgeInsets.zero,
                label: const Text('Item'),
                leadingIcon: const Icon(Icons.inventory_2_outlined),
                enableFilter: true,
                requestFocusOnTap: true,
                menuHeight: 320,
                helperText: items.isEmpty ? 'No items yet. Add them on the Items tab.' : null,
                initialSelection: itemId,
                dropdownMenuEntries: [
                  for (final i in items) DropdownMenuEntry(value: i.id, label: i.sku == null ? i.name : '${i.name} (${i.sku})'),
                ],
                onSelected: (id) async {
                  itemId = id;
                  await _loadItemStock();
                  if (!mounted) return;
                  setState(() {
                    _applyContextLocation();
                  });
                },
              ),
              const SizedBox(height: 16),
              if (needsFrom) ...[
                _placePicker(
                  title: 'Take from',
                  aisles: itemId == null ? [] : stockedAisles,
                  shelvesOf: stockedShelvesIn,
                  aisle: fromAisle,
                  shelf: fromShelf,
                  qtyHint: (s) => '  (${itemStock[s.id]?.qty ?? 0} $unit)',
                  noAisles: itemId == null ? 'pick an item first' : 'this item isn\'t stocked anywhere yet',
                  onAisle: (a) => setState(() {
                    fromAisle = a;
                    final only = a == null ? <Loc>[] : stockedShelvesIn(a);
                    fromShelf = only.length == 1 ? only.first : null;
                  }),
                  onShelf: (s) => setState(() {
                    fromShelf = s;
                  }),
                ),
                const SizedBox(height: 16),
              ],
              if (needsTo) ...[
                _placePicker(
                  title: kind == 'adjust' ? 'Counted at' : (kind == 'move' ? 'Move to' : 'Put on'),
                  aisles: allAisles,
                  shelvesOf: shelvesIn,
                  aisle: toAisle,
                  shelf: toShelf,
                  qtyHint: kind == 'adjust' && itemStock.isNotEmpty ? (s) => '  (${itemStock[s.id]?.qty ?? 0} $unit now)' : null,
                  noAisles: 'add a site, an aisle and a shelf under Places first',
                  onAisle: (a) => setState(() {
                    toAisle = a;
                    toShelf = null;
                  }),
                  onShelf: (s) => setState(() {
                    toShelf = s;
                  }),
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: qty,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: kind == 'adjust' ? 'Actual count on the shelf' : 'Quantity',
                  helperText: needsFrom && fromShelf != null ? '${itemStock[fromShelf!.id]?.qty ?? 0} $unit available' : null,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: note,
                decoration: const InputDecoration(labelText: 'Note (optional)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: busy ? null : _submit,
                icon: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check),
                label: Text(kindLabels[kind]!),
              ),
            ]),
          );
        },
      ),
    );
  }
}
