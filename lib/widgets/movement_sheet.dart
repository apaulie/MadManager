import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import 'common.dart';

/// Lower-case storage-level words for sentences, from the business's own labels.
class L {
  static String get area => session.current!.areaLabel.toLowerCase();
  static String get spot => session.current!.spotLabel.toLowerCase();
  static String get spots => session.current!.spotsLabel.toLowerCase();
}

const kindLabels = {'receive': 'Add', 'remove': 'Remove', 'move': 'Move', 'adjust': 'Count'};

/// Bottom sheet for every stock change. Pre-fill [item] and/or [location] from context
/// (opened from a spot page → that spot and its area are preselected).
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
  Loc? fromArea, fromSpot, toArea, toSpot;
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
  Loc areaOf(Loc l) {
    var cur = l;
    while (cur.parentId != null && byId[cur.parentId] != null) {
      cur = byId[cur.parentId]!;
    }
    return cur;
  }

  bool get multiSite => locs.map((l) => l.siteId).toSet().length > 1;
  String areaText(Loc a) => multiSite ? '${a.siteName} › ${a.label}' : a.label;

  String spotText(Loc s, Loc area) {
    final rel = s.path.startsWith('${area.path} › ') ? s.path.substring(area.path.length + 3) : s.name;
    final code = s.code == null || s.code!.isEmpty ? '' : '${s.code} · ';
    return '$code$rel';
  }

  List<Loc> get allAreas => locs.where((l) => l.isArea).toList();
  List<Loc> spotsIn(Loc area) => locs.where((l) => !l.isArea && areaOf(l).id == area.id).toList();

  // "Take from" only offers places that actually hold the chosen item.
  List<Loc> get stockedAreas {
    final seen = <String>{};
    return [
      for (final id in itemStock.keys)
        if (byId[id] != null && seen.add(areaOf(byId[id]!).id)) areaOf(byId[id]!),
    ]..sort((a, b) => a.fullPath.compareTo(b.fullPath));
  }

  List<Loc> stockedSpotsIn(Loc area) => [
    for (final id in itemStock.keys)
      if (byId[id] != null && areaOf(byId[id]!).id == area.id) byId[id]!,
  ]..sort((a, b) => a.path.compareTo(b.path));

  bool get needsFrom => kind == 'remove' || kind == 'move';
  bool get needsTo => kind != 'remove';

  /// The spot/area we came from fills whichever slot makes sense for the chosen action.
  void _applyContextLocation() {
    fromArea = fromSpot = toArea = toSpot = null;
    final l = widget.location == null ? null : byId[widget.location!.id];
    if (l == null) return;
    final area = areaOf(l);
    final spot = l.isArea ? null : l;
    if (needsFrom) {
      fromArea = area;
      fromSpot = spot;
    } else {
      toArea = area;
      toSpot = spot;
    }
  }

  Future<void> _submit() async {
    final n = int.tryParse(qty.text.trim());
    if (itemId == null) return toast(context, 'Pick an item');
    if (needsFrom && fromSpot == null) return toast(context, 'Pick the ${L.area} and ${L.spot} it comes from');
    if (needsTo && toSpot == null) {
      return toast(
        context,
        kind == 'adjust'
            ? 'Pick the ${L.area} and ${L.spot} you counted'
            : 'Pick the ${L.area} and ${L.spot} it goes in',
      );
    }
    if (n == null || n < 0 || (kind != 'adjust' && n == 0)) return toast(context, 'Enter a quantity');
    if (kind == 'adjust' && !session.current!.canManage && note.text.trim().isEmpty) {
      return toast(context, 'Add a note saying why the count changed');
    }
    setState(() {
      busy = true;
    });
    try {
      await Repo.recordMovement(
        itemId: itemId!,
        kind: kind,
        qty: n,
        fromId: needsFrom ? fromSpot!.id : null,
        toId: needsTo ? toSpot!.id : null,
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
    required List<Loc> areas,
    required List<Loc> Function(Loc) spotsOf,
    required Loc? area,
    required Loc? spot,
    required void Function(Loc?) onArea,
    required void Function(Loc?) onSpot,
    String Function(Loc)? qtyHint,
    required String noAreas,
  }) {
    if (areas.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('$title: $noAreas', style: TextStyle(color: Theme.of(context).colorScheme.error)),
      );
    }
    final spots = area == null ? <Loc>[] : spotsOf(area);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 6),
        DropdownMenu<String>(
          key: ValueKey('$title-area-${area?.id}-$kind-$itemId'),
          expandedInsets: EdgeInsets.zero,
          label: Text(session.current!.areaLabel),
          leadingIcon: const Icon(Icons.grid_view),
          initialSelection: area?.id,
          dropdownMenuEntries: [for (final a in areas) DropdownMenuEntry(value: a.id, label: areaText(a))],
          onSelected: (id) => onArea(id == null ? null : byId[id]),
        ),
        const SizedBox(height: 10),
        DropdownMenu<String>(
          key: ValueKey('$title-spot-${area?.id}-${spot?.id}-$kind-$itemId'),
          expandedInsets: EdgeInsets.zero,
          enabled: area != null && spots.isNotEmpty,
          label: Text(session.current!.spotLabel),
          leadingIcon: const Icon(Icons.shelves),
          helperText: area == null
              ? 'Pick the ${L.area} first'
              : spots.isEmpty
              ? 'No ${L.spots} in ${area.name} yet. Add one under Places.'
              : null,
          initialSelection: spot?.id,
          dropdownMenuEntries: [
            for (final s in spots)
              DropdownMenuEntry(value: s.id, label: '${spotText(s, area!)}${qtyHint?.call(s) ?? ''}'),
          ],
          onSelected: (id) => onSpot(id == null ? null : byId[id]),
        ),
      ],
    );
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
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
                    for (final i in items)
                      DropdownMenuEntry(value: i.id, label: i.sku == null ? i.name : '${i.name} (${i.sku})'),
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
                    areas: itemId == null ? [] : stockedAreas,
                    spotsOf: stockedSpotsIn,
                    area: fromArea,
                    spot: fromSpot,
                    qtyHint: (s) => '  (${itemStock[s.id]?.qty ?? 0} $unit)',
                    noAreas: itemId == null ? 'pick an item first' : 'this item isn\'t stocked anywhere yet',
                    onArea: (a) => setState(() {
                      fromArea = a;
                      final only = a == null ? <Loc>[] : stockedSpotsIn(a);
                      fromSpot = only.length == 1 ? only.first : null;
                    }),
                    onSpot: (s) => setState(() {
                      fromSpot = s;
                    }),
                  ),
                  const SizedBox(height: 16),
                ],
                if (needsTo) ...[
                  _placePicker(
                    title: kind == 'adjust' ? 'Counted at' : (kind == 'move' ? 'Move to' : 'Put on'),
                    areas: allAreas,
                    spotsOf: spotsIn,
                    area: toArea,
                    spot: toSpot,
                    qtyHint: kind == 'adjust' && itemStock.isNotEmpty
                        ? (s) => '  (${itemStock[s.id]?.qty ?? 0} $unit now)'
                        : null,
                    noAreas: 'add a site, a ${L.area} and a ${L.spot} under Places first',
                    onArea: (a) => setState(() {
                      toArea = a;
                      toSpot = null;
                    }),
                    onSpot: (s) => setState(() {
                      toSpot = s;
                    }),
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: qty,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: kind == 'adjust' ? 'Actual count in the ${L.spot}' : 'Quantity',
                    helperText: needsFrom && fromSpot != null
                        ? '${itemStock[fromSpot!.id]?.qty ?? 0} $unit available'
                        : null,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  decoration: InputDecoration(
                    labelText: kind == 'adjust' && !session.current!.canManage
                        ? 'Why did the count change? (required)'
                        : 'Note (optional)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: busy ? null : _submit,
                  icon: busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check),
                  label: Text(kindLabels[kind]!),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
