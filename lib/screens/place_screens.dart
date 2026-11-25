import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../data/changes.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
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
            ],
          ),
          floatingActionButton: !m.canManage
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => _addLocation(context, siteId: widget.siteId),
                  icon: const Icon(Icons.add),
                  label: Text('Add ${m.areaLabel.toLowerCase()}'),
                ),
          body: Loader<(Site?, List<Loc>)>(
            future: data,
            onRefresh: () async => reload(),
            isEmpty: (d) => d.$2.isEmpty,
            empty: EmptyState(
              Icons.grid_view,
              'Add ${m.areasLabel.toLowerCase()} first. Then open each one and add its ${m.spotsLabel.toLowerCase()}. '
              'Stock always goes in a ${m.spotLabel.toLowerCase()}.',
            ),
            builder: (context, d) => ListView(
              children: [
                if (site != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('ID ${site.id}', style: Theme.of(context).textTheme.bodySmall),
                  ),
                for (final l in d.$2)
                  ListTile(
                    leading: const Icon(Icons.grid_view),
                    title: Text(l.label),
                    subtitle: Text(l.id),
                    trailing: const Icon(Icons.chevron_right),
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

  Future<void> _record(Loc loc, {String kind = 'receive', StockRow? row}) =>
      showMovementSheet(context, location: loc, kind: kind, itemId: row?.itemId);

  Future<void> _delete(Loc loc) async {
    final m = session.current!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${loc.label}?'),
        content: Text(
          loc.isArea
              ? 'Deletes its empty ${m.spotsLabel.toLowerCase()} too. Not possible while any of them holds stock.'
              : 'Only possible when it is empty. History is kept.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Repo.deleteLocation(loc.id);
      if (mounted) context.pop();
    } catch (e) {
      if (mounted) showError(context, e);
    }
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
              if (loc != null) ...[
                if (!loc.isArea)
                  IconButton(
                    tooltip: 'QR label',
                    icon: const Icon(Icons.qr_code_2),
                    onPressed: () => _showLabel(context, loc),
                  ),
                if (m.canManage)
                  IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(loc)),
              ],
            ],
          ),
          floatingActionButton: loc == null || (loc.isArea ? !m.canManage : !m.canWrite)
              ? null
              : loc.isArea
              ? FloatingActionButton.extended(
                  onPressed: () => _addLocation(context, siteId: loc.siteId, parent: loc),
                  icon: const Icon(Icons.add),
                  label: Text('Add ${m.spotLabel.toLowerCase()}'),
                )
              : FloatingActionButton.extended(
                  onPressed: () => _record(loc),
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
              final t = Theme.of(context).textTheme;
              return ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('${l.fullPath}  ·  ID ${l.id}', style: t.bodySmall),
                  ),
                  if (l.isArea) ...[
                    _Header('${m.spotsLabel} in ${l.name} (${d.children.length})'),
                    if (d.children.isEmpty)
                      ListTile(
                        dense: true,
                        title: Text('No ${m.spotsLabel.toLowerCase()} yet. Add one to start putting stock here.'),
                      ),
                    for (final c in d.children)
                      ListTile(
                        leading: const Icon(Icons.shelves),
                        title: Text(c.label),
                        subtitle: Text(c.id),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/l/${c.id}'),
                      ),
                  ] else ...[
                    _Header('In this ${m.spotLabel.toLowerCase()} (${d.stock.length})'),
                    if (d.stock.isEmpty) const ListTile(dense: true, title: Text('Empty')),
                    for (final s in d.stock)
                      ListTile(
                        title: Text(s.itemName),
                        subtitle: Text('${s.itemId} · updated ${ago(s.updatedAt)}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${s.qty} ${s.unit}', style: t.titleMedium),
                            if (m.canWrite)
                              PopupMenuButton<String>(
                                onSelected: (k) => _record(l, kind: k, row: s),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'remove', child: Text('Remove some')),
                                  PopupMenuItem(value: 'move', child: Text('Move elsewhere')),
                                  PopupMenuItem(value: 'adjust', child: Text('Correct the count')),
                                ],
                              ),
                          ],
                        ),
                        onTap: () => context.push('/item/${s.itemId}'),
                      ),
                    if (d.history.isNotEmpty) ...[
                      const _Header('Recent activity'),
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

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}
