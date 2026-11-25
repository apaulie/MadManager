import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../widgets/common.dart';
import '../widgets/movement_sheet.dart';
import 'home_screen.dart';
import 'labels.dart';

Future<bool> _addLocation(BuildContext context, {required String siteId, String? parentId, String? parentName}) async {
  final v = await promptFields(context,
      title: parentName == null ? 'New area' : 'New spot inside $parentName',
      fields: ['Name', 'Label code'],
      required: {'Name'},
      hints: {'Name': 'Aisle B, Shelf 3, Walk-in cooler…', 'Label code': 'Short code printed on the bin, e.g. B-03'});
  if (v == null) return false;
  try {
    await Repo.createLocation(siteId: siteId, parentId: parentId, name: v['Name']!, code: v['Label code']);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

// ------------------------------------------------------------------ Site: top-level areas
class SiteScreen extends StatefulWidget {
  const SiteScreen({super.key, required this.siteId});
  final String siteId;
  @override
  State<SiteScreen> createState() => _SiteScreenState();
}

class _SiteScreenState extends State<SiteScreen> {
  late Future<(Site?, List<Loc>)> data = _load();

  Future<(Site?, List<Loc>)> _load() async {
    final sites = await Repo.sites();
    final site = sites.where((s) => s.id == widget.siteId).firstOrNull;
    return (site, await Repo.children(siteId: widget.siteId));
  }

  void reload() => setState(() => data = _load());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: data,
      builder: (context, snap) {
        final site = snap.data?.$1;
        return Scaffold(
          appBar: AppBar(title: Text(site?.name ?? 'Site'), actions: [
            if (site != null)
              IconButton(
                tooltip: 'Print QR labels for every spot',
                icon: const Icon(Icons.print_outlined),
                onPressed: () => printSiteLabels(context, site),
              ),
          ]),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () async {
              if (await _addLocation(context, siteId: widget.siteId)) reload();
            },
            icon: const Icon(Icons.add),
            label: const Text('Add area'),
          ),
          body: Loader<(Site?, List<Loc>)>(
            future: data,
            onRefresh: () async => reload(),
            isEmpty: (d) => d.$2.isEmpty,
            empty: const EmptyState(Icons.grid_view, 'Add the big areas first (aisles, rooms, coolers). You can nest shelves and bins inside each one.'),
            builder: (context, d) => ListView(children: [
              for (final l in d.$2)
                ListTile(
                  leading: const Icon(Icons.grid_view),
                  title: Text(l.label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await context.push('/l/${l.id}');
                    reload();
                  },
                ),
            ]),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ Location / bin: what's here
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

class _LocationScreenState extends State<LocationScreen> with LiveReload {
  late Future<_LocData> data = _load();

  Future<_LocData> _load() async {
    final loc = await Repo.location(widget.locationId);
    if (loc == null) return _LocData(null, [], [], []);
    final r = await Future.wait([
      Repo.children(siteId: loc.siteId, parentId: loc.id),
      Repo.stockAt(loc.id),
      Repo.movements(locationId: loc.id, limit: 20),
    ]);
    return _LocData(loc, r[0] as List<Loc>, r[1] as List<StockRow>, r[2] as List<MovementRow>);
  }

  @override
  void reload() => setState(() => data = _load());

  Future<void> _record(Loc loc, {String kind = 'receive', StockRow? row}) async {
    if (await showMovementSheet(context, location: loc, kind: kind, itemId: row?.itemId, itemName: row?.itemName)) reload();
  }

  Future<void> _delete(Loc loc) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${loc.label}?'),
        content: const Text('Only possible when it is empty and has nothing nested inside. History is kept.'),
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
    return FutureBuilder<_LocData>(
      future: data,
      builder: (context, snap) {
        final loc = snap.data?.loc;
        return Scaffold(
          appBar: AppBar(
            title: Text(loc?.label ?? 'Location'),
            actions: [
              if (loc != null) ...[
                IconButton(
                  tooltip: 'QR label',
                  icon: const Icon(Icons.qr_code_2),
                  onPressed: () => _showLabel(context, loc),
                ),
                if (session.current!.isAdmin)
                  IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(loc)),
              ],
            ],
          ),
          floatingActionButton: loc == null
              ? null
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
              return ListView(padding: const EdgeInsets.only(bottom: 96), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(l.fullPath, style: t.bodySmall),
                ),
                _Header('In this spot (${d.stock.length})'),
                if (d.stock.isEmpty)
                  const ListTile(dense: true, title: Text('Empty')),
                for (final s in d.stock)
                  ListTile(
                    title: Text(s.itemName),
                    subtitle: Text('updated ${ago(s.updatedAt)}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('${s.qty} ${s.unit}', style: t.titleMedium),
                      PopupMenuButton<String>(
                        onSelected: (k) => _record(l, kind: k, row: s),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'remove', child: Text('Remove some')),
                          PopupMenuItem(value: 'move', child: Text('Move elsewhere')),
                          PopupMenuItem(value: 'adjust', child: Text('Correct the count')),
                        ],
                      ),
                    ]),
                    onTap: () => context.push('/item/${s.itemId}'),
                  ),
                _Header('Inside ${l.name} (${d.children.length})', action: TextButton.icon(
                  onPressed: () async {
                    if (await _addLocation(context, siteId: l.siteId, parentId: l.id, parentName: l.name)) reload();
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add'),
                )),
                for (final c in d.children)
                  ListTile(
                    leading: const Icon(Icons.subdirectory_arrow_right),
                    title: Text(c.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/l/${c.id}'),
                  ),
                if (d.history.isNotEmpty) ...[
                  const _Header('Recent activity'),
                  MovementList(d.history, shrink: true),
                ],
              ]);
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
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            QrImageView(data: Config.locationLink(loc.id), size: 220, backgroundColor: Colors.white),
            const SizedBox(height: 8),
            Text(loc.fullPath, textAlign: TextAlign.center),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => printLocationLabels(context, [loc], title: loc.label), child: const Text('Print')),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text, {this.action});
  final String text;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleSmall)),
          ?action,
        ]),
      );
}
