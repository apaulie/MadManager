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
/// (e.g. opened from a bin page → that bin is the source/destination).
Future<bool> showMovementSheet(
  BuildContext context, {
  Item? item,
  String? itemId,
  String? itemName,
  Loc? location,
  String kind = 'receive',
}) async {
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _MovementSheet(
      initialItemId: item?.id ?? itemId,
      initialItemName: item?.name ?? itemName,
      location: location,
      kind: kind,
    ),
  );
  return done ?? false;
}

class _MovementSheet extends StatefulWidget {
  const _MovementSheet({this.initialItemId, this.initialItemName, this.location, required this.kind});
  final String? initialItemId;
  final String? initialItemName;
  final Loc? location;
  final String kind;

  @override
  State<_MovementSheet> createState() => _MovementSheetState();
}

class _MovementSheetState extends State<_MovementSheet> {
  late String kind = widget.kind;
  String? itemId;
  String? itemName;
  Loc? from;
  Loc? to;
  final qty = TextEditingController();
  final note = TextEditingController();
  bool busy = false;

  List<Loc>? _locs;
  List<Item>? _items;

  @override
  void initState() {
    super.initState();
    itemId = widget.initialItemId;
    itemName = widget.initialItemName;
    _applyContextLocation();
  }

  /// The bin we came from fills whichever slot makes sense for the chosen action.
  void _applyContextLocation() {
    final l = widget.location;
    if (l == null) return;
    from = (kind == 'remove' || kind == 'move') ? l : null;
    to = (kind == 'receive' || kind == 'adjust') ? l : null;
  }

  bool get needsFrom => kind == 'remove' || kind == 'move';
  bool get needsTo => kind != 'remove';

  Future<void> _pickItem() async {
    try {
      _items ??= await Repo.items();
      if (!mounted) return;
      final picked = await pickFrom<Item>(context,
          title: 'Which item?', options: _items!, label: (i) => i.name, subtitle: (i) => i.sku ?? '');
      if (picked != null) {
        setState(() {
          itemId = picked.id;
          itemName = picked.name;
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<Loc?> _pickLoc(String title) async {
    try {
      _locs ??= await Repo.allLocations();
      if (!mounted) return null;
      if (_locs!.isEmpty) {
        toast(context, 'Create a site and some locations first (Places tab).');
        return null;
      }
      return await pickFrom<Loc>(context, title: title, options: _locs!, label: (l) => l.fullPath, subtitle: (l) => l.code ?? '');
    } catch (e) {
      if (mounted) showError(context, e);
      return null;
    }
  }

  Future<void> _submit() async {
    final n = int.tryParse(qty.text.trim());
    if (itemId == null) return toast(context, 'Pick an item');
    if (needsFrom && from == null) return toast(context, 'Pick where it comes from');
    if (needsTo && to == null) return toast(context, kind == 'adjust' ? 'Pick the location you counted' : 'Pick where it goes');
    if (n == null || n < 0 || (kind != 'adjust' && n == 0)) return toast(context, 'Enter a quantity');
    setState(() => busy = true);
    try {
      await Repo.recordMovement(
        itemId: itemId!,
        kind: kind,
        qty: n,
        fromId: needsFrom ? from!.id : null,
        toId: needsTo ? to!.id : null,
        note: note.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottom),
      child: SingleChildScrollView(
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
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: Text(itemName ?? 'Choose item'),
            subtitle: const Text('Item'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickItem,
          ),
          if (needsFrom)
            ListTile(
              leading: const Icon(Icons.logout),
              title: Text(from?.fullPath ?? 'Choose location'),
              subtitle: const Text('From'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final l = await _pickLoc('Take from…');
                if (l != null) setState(() => from = l);
              },
            ),
          if (needsTo)
            ListTile(
              leading: Icon(kind == 'adjust' ? Icons.fact_check_outlined : Icons.login),
              title: Text(to?.fullPath ?? 'Choose location'),
              subtitle: Text(kind == 'adjust' ? 'Counted at' : 'To'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final l = await _pickLoc(kind == 'adjust' ? 'Where did you count?' : 'Put into…');
                if (l != null) setState(() => to = l);
              },
            ),
          TextField(
            controller: qty,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: kind == 'adjust' ? 'Actual count on the shelf' : 'Quantity',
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
      ),
    );
  }
}
