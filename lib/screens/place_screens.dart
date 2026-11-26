import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../data/changes.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';
import '../widgets/actions.dart';
import '../widgets/common.dart';
import '../widgets/movement_sheet.dart';
import 'home_screen.dart';
import 'labels.dart';

/// Add an area to a site (parent == null) or a spot to an area.
/// Wording follows the business's own labels (e.g. Aisle / Shelf).
Future<bool> _addLocation(BuildContext context, {required String siteId, Loc? parent}) async {
  final m = session.current!;
  final what = parent == null ? m.areaLabel : m.spotLabel;
  final v = await promptFields(
    context,
    title: parent == null ? 'New ${what.toLowerCase()}' : 'New ${what.toLowerCase()} in ${parent.name}',
    fields: ['Name', 'Label code'],
    required: {'Name'},
    hints: {
      'Name': parent == null ? '${m.areaLabel} B, Walk-in cooler, Back room…' : '${m.spotLabel} 3, Top rack, Bin 1…',
      'Label code': 'Short code printed on the label, e.g. ${parent == null ? 'B' : 'B-03'}',
    },
  );
  if (v == null) return false;
  try {
    await Repo.createLocation(siteId: siteId, parentId: parent?.id, name: v['Name']!, code: v['Label code']);
    if (context.mounted) toast(context, '$what added');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

// ------------------------------------------------------------------ Site: its areas
class SiteScreen extends StatefulWidget {
  const SiteScreen({super.key, required this.siteId});
  final String siteId;
  @override
  State<SiteScreen> createState() => _SiteScreenState();
}

class _SiteScreenState extends State<SiteScreen> with ReloadOnChange {
  late Future<(Site?, List<Loc>)> data = _load();

  Future<(Site?, List<Loc>)> _load() async {
    final sites = await Repo.sites();
    final site = sites.where((s) => s.id == widget.siteId).firstOrNull;
    return (site, await Repo.children(siteId: widget.siteId));
  }

  @override
  void reload() {
    setState(() {
      data = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = session.current!;
    return FutureBuilder(
      future: data,
      builder: (context, snap) {
        final site = snap.data?.$1;
        return Scaffold(
          appBar: AppBar(
            title: Text(site?.name ?? 'Site'),
            actions: [
              if (site != null && m.canWrite)
                IconButton(
                  tooltip: 'Print QR labels for every ${m.spotLabel.toLowerCase()}',
                  icon: const Icon(Icons.print_outlined),
                  onPressed: () => printSiteLabels(context, site),
                ),
              if (site != null) RowMenu(siteActions(context, site, onDeleted: popAfterDelete(context))),
            ],
          ),
          body: Loader<(Site?, List<Loc>)>(
            future: data,
            onRefresh: () async => reload(),
            builder: (context, d) => ListView(
              padding: const EdgeInsets.only(bottom: 110),
              children: [
                if (d.$1 != null) ...[
                  _PathBanner(
                    path: [d.$1!.name, if (d.$1!.address != null) d.$1!.address!].join('  ·  '),
                    id: d.$1!.id,
                  ),
                  if (d.$1!.contactName != null || d.$1!.contactPhone != null)
                    Card(
                      child: Column(
                        children: [
                          if (d.$1!.contactName != null)
                            ContactLine(icon: Icons.person, label: 'Site manager', value: d.$1!.contactName!),
                          if (d.$1!.contactPhone != null)
                            ContactLine(
                              icon: Icons.phone,
                              label: 'Site phone',
                              value: d.$1!.contactPhone!,
                              kind: 'tel',
                            ),
                        ],
                      ),
                    ),
                ],
                SectionHeader(
                  '${m.areasLabel} (${d.$2.length})',
                  trailing: m.canManage
                      ? AddButton(
                          tooltip: 'Add ${m.areaLabel.toLowerCase()}',
                          onPressed: () => _addLocation(context, siteId: widget.siteId),
                        )
                      : null,
                ),
                if (d.$2.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: EmptyState(
                      Icons.grid_view,
                      'No ${m.areasLabel.toLowerCase()} yet. Add them, then open each one and add its '
                      '${m.spotsLabel.toLowerCase()}. Stock always goes in a ${m.spotLabel.toLowerCase()}.',
                    ),
                  ),
                for (final l in d.$2)
                  RowCard(
                    icon: Icons.grid_view,
                    title: l.label,
                    subtitle: l.id,
                    actions: locationActions(context, l),
                    onTap: () => context.push('/l/${l.id}'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ Area (its spots) or Spot (its stock)
class LocationScreen extends StatefulWidget {
  const LocationScreen({super.key, required this.locationId});
  final String locationId;
  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

class _LocData {
  _LocData(this.loc, this.children, this.stock, this.history);
  final Loc? loc;
  final List<Loc> children;
  final List<StockRow> stock;
  final List<MovementRow> history;
}

class _LocationScreenState extends State<LocationScreen> with ReloadOnChange {
  late Future<_LocData> data = _load();

  Future<_LocData> _load() async {
    final loc = await Repo.location(widget.locationId);
    if (loc == null) return _LocData(null, [], [], []);
    if (loc.isArea) {
      return _LocData(loc, await Repo.children(siteId: loc.siteId, parentId: loc.id), [], []);
    }
    final r = await Future.wait([Repo.stockAt(loc.id), Repo.movements(locationId: loc.id, limit: 20)]);
    return _LocData(loc, [], r[0] as List<StockRow>, r[1] as List<MovementRow>);
  }

  @override
  void reload() {
    setState(() {
      data = _load();
    });
  }

  /// Quick stock actions on a row in this spot.
  List<RowAction> _stockActions(Loc l, StockRow s) {
    final me = session.current!;
    if (!me.canWrite) return [];
    Future<void> rec(String kind) => showMovementSheet(context, location: l, kind: kind, itemId: s.itemId);
    return [
      RowAction('Add more', Icons.add_circle_outline, () => rec('receive')),
      RowAction('Remove some', Icons.remove_circle_outline, () => rec('remove')),
      RowAction('Move elsewhere', Icons.swap_horiz, () => rec('move')),
      RowAction('Correct the count', Icons.fact_check_outlined, () => rec('adjust')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = session.current!;
    return FutureBuilder<_LocData>(
      future: data,
      builder: (context, snap) {
        final loc = snap.data?.loc;
        return Scaffold(
          appBar: AppBar(
            title: Text(loc?.label ?? 'Location'),
            actions: [
              if (loc != null && !loc.isArea)
                IconButton(
                  tooltip: 'QR label',
                  icon: const Icon(Icons.qr_code_2),
                  onPressed: () => _showLabel(context, loc),
                ),
              if (loc != null) RowMenu(locationActions(context, loc, onDeleted: popAfterDelete(context))),
            ],
          ),
          // floating button = the main stock action only; "add a spot" lives in the list header
          floatingActionButton: loc == null || loc.isArea || !m.canWrite
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => showMovementSheet(context, location: loc),
                  icon: const Icon(Icons.add),
                  label: const Text('Put item here'),
                ),
          body: Loader<_LocData>(
            future: data,
            onRefresh: () async => reload(),
            builder: (context, d) {
              if (d.loc == null) {
                return const EmptyState(Icons.link_off, 'This location doesn\'t exist or belongs to another business.');
              }
              final l = d.loc!;
              return ListView(
                padding: const EdgeInsets.only(bottom: 110),
                children: [
                  _PathBanner(path: l.fullPath, id: l.id),
                  if (l.isArea) ...[
                    SectionHeader(
                      '${m.spotsLabel} in ${l.name} (${d.children.length})',
                      trailing: m.canManage
                          ? AddButton(
                              tooltip: 'Add ${m.spotLabel.toLowerCase()}',
                              onPressed: () => _addLocation(context, siteId: l.siteId, parent: l),
                            )
                          : null,
                    ),
                    if (d.children.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: EmptyState(
                          Icons.shelves,
                          'No ${m.spotsLabel.toLowerCase()} yet. Add one to start putting stock here.',
                        ),
                      ),
                    for (final c in d.children)
                      RowCard(
                        icon: Icons.shelves,
                        title: c.label,
                        subtitle: c.id,
                        actions: locationActions(context, c),
                        onTap: () => context.push('/l/${c.id}'),
                      ),
                  ] else ...[
                    SectionHeader('In this ${m.spotLabel.toLowerCase()} (${d.stock.length})'),
                    if (d.stock.isEmpty)
                      const Padding(padding: EdgeInsets.all(24), child: EmptyState(Icons.inbox_outlined, 'Empty')),
                    for (final s in d.stock)
                      RowCard(
                        icon: Icons.inventory_2_outlined,
                        title: s.itemName,
                        subtitle: '${s.itemId}  ·  updated ${ago(s.updatedAt)}',
                        trailing: QtyBadge(s.qty, s.unit),
                        actions: _stockActions(l, s),
                        onTap: () => context.push('/item/${s.itemId}'),
                      ),
                    if (d.history.isNotEmpty) ...[
                      const SectionHeader('Recent activity'),
                      MovementList(d.history, shrink: true),
                    ],
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }

  void _showLabel(BuildContext context, Loc loc) {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(loc.label),
        content: SizedBox(
          width: 260,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(data: Config.locationLink(loc.id), size: 220, backgroundColor: Colors.white),
              const SizedBox(height: 8),
              Text(loc.fullPath, textAlign: TextAlign.center),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => printLocationLabels(context, [loc], title: loc.label),
            child: const Text('Print'),
          ),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ],
      ),
    );
  }
}

/// Where am I: full path + ID, in a bold strip under the app bar.
class _PathBanner extends StatelessWidget {
  const _PathBanner({required this.path, required this.id});
  final String path;
  final String id;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: MM.safety,
    padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
    child: Row(
      children: [
        const Icon(Icons.place, color: MM.ink),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            path,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: MM.ink),
          ),
        ),
        _IdChip(id, dark: true),
      ],
    ),
  );
}

class _IdChip extends StatelessWidget {
  const _IdChip(this.id, {this.dark = false});
  final String id;
  final bool dark;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: dark ? MM.ink : Theme.of(context).colorScheme.primary,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      id,
      style: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.5,
        color: dark ? Colors.white : Theme.of(context).colorScheme.onPrimary,
      ),
    ),
  );
}
