import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import 'common.dart';

/// Lower-case storage-level words for sentences, from the business's own labels.
class _StorageWords {
  static String get area => session.current!.areaLabel.toLowerCase();

  static String get spot => session.current!.spotLabel.toLowerCase();

  static String get spots => session.current!.spotsLabel.toLowerCase();
}

const kindLabels = {
  'receive': 'Add',
  'remove': 'Remove',
  'move': 'Move',
  'adjust': 'Count',
};

/// Bottom sheet for every stock change. Pre-fill [item] and/or [location] from context
/// (opened from a spot page → that spot and its area are preselected).
Future<bool> showMovementSheet(
  BuildContext context, {
  Item? item,
  String? itemId,
  Loc? location,
  String kind = 'receive',
}) async {
  final recorded = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MovementSheet(
      initialItemId: item?.id ?? itemId,
      location: location,
      kind: kind,
    ),
  );
  return recorded ?? false;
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

  /// The chosen item; null until one is picked.
  String? itemId;

  // The chosen places. Each is null until the user (or the page we came from) picks one.
  Loc? fromArea;
  Loc? fromSpot;
  Loc? toArea;
  Loc? toSpot;

  final quantityController = TextEditingController();
  final noteController = TextEditingController();
  bool isSaving = false;

  // `late` because it is started in initState, after itemId is set from the widget.
  late Future<void> loadingFuture;

  List<Item> items = [];
  List<Loc> locations = [];
  Map<String, Loc> locationsById = {};

  /// locationId → stock of the chosen item.
  Map<String, StockRow> itemStock = {};

  @override
  void initState() {
    super.initState();
    itemId = widget.initialItemId;
    loadingFuture = _load();
  }

  Future<void> _load() async {
    final results = await Future.wait([Repo.items(), Repo.allLocations()]);
    items = results[0] as List<Item>;
    locations = results[1] as List<Loc>;
    locationsById = {for (final location in locations) location.id: location};

    await _loadItemStock();
    _applyContextLocation();
  }

  Future<void> _loadItemStock() async {
    final chosenItemId = itemId;
    if (chosenItemId == null) {
      itemStock = {};
      return;
    }

    final stockRows = await Repo.stockForItem(chosenItemId);
    itemStock = {for (final row in stockRows) row.locationId: row};
  }

  // ---------------------------------------------------------------- tree helpers

  Loc areaOf(Loc location) {
    var current = location;
    while (current.parentId != null && locationsById[current.parentId] != null) {
      current = locationsById[current.parentId]!;
    }
    return current;
  }

  bool get multiSite {
    final siteIds = locations.map((location) => location.siteId).toSet();
    return siteIds.length > 1;
  }

  String areaText(Loc area) {
    if (multiSite) {
      return '${area.siteName} › ${area.label}';
    }
    return area.label;
  }

  String spotText(Loc spot, Loc area) {
    final areaPrefix = '${area.path} › ';

    final String pathInArea;
    if (spot.path.startsWith(areaPrefix)) {
      pathInArea = spot.path.substring(area.path.length + 3);
    } else {
      pathInArea = spot.name;
    }

    final hasCode = spot.code != null && spot.code!.isNotEmpty;
    final codePrefix = hasCode ? '${spot.code} · ' : '';
    return '$codePrefix$pathInArea';
  }

  List<Loc> get allAreas => locations.where((location) => location.isArea).toList();

  List<Loc> spotsIn(Loc area) {
    return locations
        .where((location) => !location.isArea && areaOf(location).id == area.id)
        .toList();
  }

  /// "Take from" only offers places that actually hold the chosen item.
  List<Loc> get stockedAreas {
    final seenAreaIds = <String>{};
    final areas = <Loc>[];

    for (final locationId in itemStock.keys) {
      final location = locationsById[locationId];
      if (location == null) {
        continue;
      }

      final area = areaOf(location);
      final isNewArea = seenAreaIds.add(area.id);
      if (isNewArea) {
        areas.add(area);
      }
    }

    areas.sort((first, second) => first.fullPath.compareTo(second.fullPath));
    return areas;
  }

  List<Loc> stockedSpotsIn(Loc area) {
    final spots = <Loc>[];

    for (final locationId in itemStock.keys) {
      final location = locationsById[locationId];
      if (location != null && areaOf(location).id == area.id) {
        spots.add(location);
      }
    }

    spots.sort((first, second) => first.path.compareTo(second.path));
    return spots;
  }

  bool get needsFrom => kind == 'remove' || kind == 'move';

  bool get needsTo => kind != 'remove';

  /// The spot/area we came from fills whichever slot makes sense for the chosen action.
  void _applyContextLocation() {
    fromArea = null;
    fromSpot = null;
    toArea = null;
    toSpot = null;

    final contextLocation = widget.location;
    if (contextLocation == null) {
      return;
    }

    final location = locationsById[contextLocation.id];
    if (location == null) {
      return;
    }

    final area = areaOf(location);
    final Loc? spot = location.isArea ? null : location;

    if (needsFrom) {
      fromArea = area;
      fromSpot = spot;
    } else {
      toArea = area;
      toSpot = spot;
    }
  }

  /// What went wrong with the form, or null when it is ready to save.
  String? _formProblem(int? quantity) {
    if (itemId == null) {
      return 'Pick an item';
    }

    final area = _StorageWords.area;
    final spot = _StorageWords.spot;

    if (needsFrom && fromSpot == null) {
      return 'Pick the $area and $spot it comes from';
    }

    if (needsTo && toSpot == null) {
      if (kind == 'adjust') {
        return 'Pick the $area and $spot you counted';
      }
      return 'Pick the $area and $spot it goes in';
    }

    final zeroNotAllowed = kind != 'adjust' && quantity == 0;
    if (quantity == null || quantity < 0 || zeroNotAllowed) {
      return 'Enter a quantity';
    }

    final noteRequired = kind == 'adjust' && !session.current!.canManage;
    if (noteRequired && noteController.text.trim().isEmpty) {
      return 'Add a note saying why the count changed';
    }

    return null;
  }

  Future<void> _submit() async {
    final quantity = int.tryParse(quantityController.text.trim());

    final problem = _formProblem(quantity);
    if (problem != null) {
      toast(context, problem);
      return;
    }

    setState(() {
      isSaving = true;
    });

    try {
      await Repo.recordMovement(
        itemId: itemId!,
        kind: kind,
        qty: quantity!,
        fromId: needsFrom ? fromSpot!.id : null,
        toId: needsTo ? toSpot!.id : null,
        note: noteController.text,
      );
      if (mounted) {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          isSaving = false;
        });
        showError(context, e);
      }
    }
  }

  // ---------------------------------------------------------------- UI

  /// Title over the "where it goes" picker.
  String get _destinationTitle => switch (kind) {
    'adjust' => 'Counted at',
    'move' => 'Move to',
    _ => 'Put on',
  };

  /// Helper text under the spot dropdown, or null when the choice is clear.
  String? _spotHelperText(Loc? area, List<Loc> spots) {
    if (area == null) {
      return 'Pick the ${_StorageWords.area} first';
    }

    if (spots.isEmpty) {
      return 'No ${_StorageWords.spots} in ${area.name} yet. Add one under Places.';
    }

    return null;
  }

  /// When counting, show what the system thinks is in each spot now.
  String Function(Loc)? _currentCountHint(String unit) {
    if (kind != 'adjust' || itemStock.isEmpty) {
      return null;
    }
    return (spot) => '  (${itemStock[spot.id]?.qty ?? 0} $unit now)';
  }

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
        child: Text(
          '$title: $noAreas',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }

    final List<Loc> spots;
    if (area == null) {
      spots = <Loc>[];
    } else {
      spots = spotsOf(area);
    }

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
          dropdownMenuEntries: [
            for (final areaOption in areas)
              DropdownMenuEntry(value: areaOption.id, label: areaText(areaOption)),
          ],
          onSelected: (id) => onArea(id == null ? null : locationsById[id]),
        ),
        const SizedBox(height: 10),
        DropdownMenu<String>(
          key: ValueKey('$title-spot-${area?.id}-${spot?.id}-$kind-$itemId'),
          expandedInsets: EdgeInsets.zero,
          enabled: area != null && spots.isNotEmpty,
          label: Text(session.current!.spotLabel),
          leadingIcon: const Icon(Icons.shelves),
          helperText: _spotHelperText(area, spots),
          initialSelection: spot?.id,
          dropdownMenuEntries: [
            for (final spotOption in spots)
              DropdownMenuEntry(
                value: spotOption.id,
                label: '${spotText(spotOption, area!)}${qtyHint?.call(spotOption) ?? ''}',
              ),
          ],
          onSelected: (id) => onSpot(id == null ? null : locationsById[id]),
        ),
      ],
    );
  }

  Widget _takeFromPicker(String unit) {
    final String noAreasText;
    if (itemId == null) {
      noAreasText = 'pick an item first';
    } else {
      noAreasText = 'this item isn\'t stocked anywhere yet';
    }

    return _placePicker(
      title: 'Take from',
      areas: itemId == null ? [] : stockedAreas,
      spotsOf: stockedSpotsIn,
      area: fromArea,
      spot: fromSpot,
      qtyHint: (spot) => '  (${itemStock[spot.id]?.qty ?? 0} $unit)',
      noAreas: noAreasText,
      onArea: (area) => setState(() {
        fromArea = area;
        // If the item sits in only one spot of that area, pick it straight away.
        final stockedSpots = area == null ? <Loc>[] : stockedSpotsIn(area);
        fromSpot = stockedSpots.length == 1 ? stockedSpots.first : null;
      }),
      onSpot: (spot) => setState(() {
        fromSpot = spot;
      }),
    );
  }

  Widget _destinationPicker(String unit) {
    return _placePicker(
      title: _destinationTitle,
      areas: allAreas,
      spotsOf: spotsIn,
      area: toArea,
      spot: toSpot,
      qtyHint: _currentCountHint(unit),
      noAreas: 'add a site, a ${_StorageWords.area} and a ${_StorageWords.spot} under Places first',
      onArea: (area) => setState(() {
        toArea = area;
        toSpot = null;
      }),
      onSpot: (spot) => setState(() {
        toSpot = spot;
      }),
    );
  }

  Future<void> _onItemSelected(String? selectedItemId) async {
    itemId = selectedItemId;
    await _loadItemStock();
    if (!mounted) {
      return;
    }
    setState(() {
      _applyContextLocation();
    });
  }

  @override
  Widget build(BuildContext context) {
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + keyboardHeight),
      child: FutureBuilder(
        future: loadingFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(
              height: 240,
              child: Center(child: CircularProgressIndicator()),
            );
          }

          if (snapshot.hasError) {
            return SizedBox(
              height: 240,
              child: Center(child: Text(friendlyError(snapshot.error!))),
            );
          }

          return _buildForm(context);
        },
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final chosenItem = items.where((item) => item.id == itemId).firstOrNull;
    final unit = chosenItem?.unit ?? '';

    final isCounting = kind == 'adjust';
    final noteRequired = isCounting && !session.current!.canManage;

    final showsAvailable = needsFrom && fromSpot != null;
    final String? availableText = showsAvailable
        ? '${itemStock[fromSpot!.id]?.qty ?? 0} $unit available'
        : null;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Record a change', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              for (final entry in kindLabels.entries)
                ButtonSegment(value: entry.key, label: Text(entry.value)),
            ],
            selected: {kind},
            onSelectionChanged: (selection) => setState(() {
              kind = selection.first;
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
              for (final item in items)
                DropdownMenuEntry(
                  value: item.id,
                  label: item.sku == null ? item.name : '${item.name} (${item.sku})',
                ),
            ],
            onSelected: _onItemSelected,
          ),
          const SizedBox(height: 16),
          if (needsFrom) ...[
            _takeFromPicker(unit),
            const SizedBox(height: 16),
          ],
          if (needsTo) ...[
            _destinationPicker(unit),
            const SizedBox(height: 16),
          ],
          TextField(
            controller: quantityController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: isCounting ? 'Actual count in the ${_StorageWords.spot}' : 'Quantity',
              helperText: availableText,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: noteController,
            decoration: InputDecoration(
              labelText: noteRequired ? 'Why did the count change? (required)' : 'Note (optional)',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: isSaving ? null : _submit,
            icon: isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(kindLabels[kind]!),
          ),
        ],
      ),
    );
  }
}
