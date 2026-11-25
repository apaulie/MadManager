import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/changes.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../widgets/common.dart';
import '../widgets/movement_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final m = session.current!;
    return Scaffold(
      appBar: AppBar(
        title: Text(m.orgName),
        actions: [
          IconButton(
            tooltip: 'Scan a label',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => context.push('/scan'),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'team') context.push('/team');
              if (v == 'newbiz' && context.mounted) await _newBusiness(context);
              if (v == 'labels' && context.mounted) await _editLabels(context);
              if (v == 'out') await supa.auth.signOut();
              if (v.startsWith('org:')) {
                session.switchTo(session.memberships.firstWhere((x) => x.orgId == v.substring(4)));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'team', child: Text('Team')),
              if (m.canManage) const PopupMenuItem(value: 'labels', child: Text('Storage names')),
              if (session.isPlatformAdmin) const PopupMenuItem(value: 'newbiz', child: Text('New business (vendor)')),
              for (final o in session.memberships.where((x) => x.orgId != m.orgId))
                PopupMenuItem(value: 'org:${o.orgId}', child: Text('Switch to ${o.orgName}')),
              PopupMenuItem(value: 'out', child: Text('Sign out (${session.user?.email ?? ''})')),
            ],
          ),
        ],
      ),
      // keyed by org so switching orgs rebuilds every tab
      body: KeyedSubtree(
        key: ValueKey(m.orgId),
        child: IndexedStack(index: tab, children: const [FindTab(), PlacesTab(), ItemsTab(), ActivityTab()]),
      ),
      floatingActionButton: !m.canWrite
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showMovementSheet(context),
              icon: const Icon(Icons.swap_vert),
              label: const Text('Record'),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() {
          tab = i;
        }),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: 'Find'),
          NavigationDestination(icon: Icon(Icons.warehouse_outlined), label: 'Places'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Items'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Activity'),
        ],
      ),
    );
  }
}

/// Vendor: create another business (name + its admin).
Future<void> _newBusiness(BuildContext context) async {
  final v = await promptFields(
    context,
    title: 'New business',
    fields: ['Business name', "Admin's email"],
    required: {'Business name'},
    hints: {"Admin's email": 'Blank = you. They must have signed up first.'},
    submit: 'Create',
  );
  if (v == null) return;
  try {
    final id = await Repo.createOrg(v['Business name']!, adminEmail: v["Admin's email"]);
    final mine = session.memberships.where((x) => x.orgId == id);
    if (mine.isNotEmpty) session.switchTo(mine.first);
    if (context.mounted) toast(context, 'Created ${v['Business name']} ($id)');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Managers/admins choose what their business calls the two storage levels.
Future<void> _editLabels(BuildContext context) async {
  final m = session.current!;
  final c = {
    'area': TextEditingController(text: m.areaLabel),
    'areas': TextEditingController(text: m.areasLabel),
    'spot': TextEditingController(text: m.spotLabel),
    'spots': TextEditingController(text: m.spotsLabel),
  };
  Widget field(String k, String label) => TextField(
    controller: c[k],
    decoration: InputDecoration(labelText: label),
  );
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Storage names'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'What does your business call the parts of a site, and the places stock sits in them? '
              'e.g. Aisle / Shelf, Station / Rack, Room / Bin.',
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: field('area', 'Area (one)')),
                const SizedBox(width: 12),
                Expanded(child: field('areas', 'Areas (many)')),
              ],
            ),
            Row(
              children: [
                Expanded(child: field('spot', 'Spot (one)')),
                const SizedBox(width: 12),
                Expanded(child: field('spots', 'Spots (many)')),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
      ],
    ),
  );
  if (ok != true) return;
  if (c.values.any((x) => x.text.trim().isEmpty)) {
    if (context.mounted) toast(context, 'All four names are needed');
    return;
  }
  try {
    await Repo.updateLabels(
      area: c['area']!.text,
      areas: c['areas']!.text,
      spot: c['spot']!.text,
      spots: c['spots']!.text,
    );
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// ------------------------------------------------------------------ Find: "where is X?"
class FindTab extends StatefulWidget {
  const FindTab({super.key});
  @override
  State<FindTab> createState() => _FindTabState();
}

class _FindTabState extends State<FindTab> with ReloadOnChange {
  late Future<List<ItemSummary>> items = Repo.itemSummaries();

  @override
  void reload() {
    setState(() {
      items = Repo.itemSummaries();
    });
  }

  Future<Iterable<Widget>> _suggestions(BuildContext _, SearchController c) async {
    final q = c.text.trim();
    final r = await Future.wait([Repo.itemSummaries(query: q, limit: 8), Repo.searchLocations(q)]);
    final found = r[0] as List<ItemSummary>;
    final places = r[1] as List<Loc>;
    void open(String path) {
      c.closeView('');
      context.push(path);
    }

    if (found.isEmpty && places.isEmpty) {
      return [ListTile(title: Text(q.isEmpty ? 'Start typing an item, SKU or bin code' : 'Nothing matches "$q"'))];
    }
    return [
      if (found.isNotEmpty) const _SectionLabel('Matching items'),
      for (final i in found)
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined),
          title: Text(i.name),
          subtitle: Text(
            i.locations.isEmpty ? 'Not stocked anywhere' : i.locations.map((l) => l.path).join('  ·  '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Text('${i.totalQty} ${i.unit}'),
          onTap: () => open('/item/${i.itemId}'),
        ),
      if (places.isNotEmpty) const _SectionLabel('Matching places'),
      for (final l in places)
        ListTile(
          leading: Icon(l.isArea ? Icons.grid_view : Icons.shelves),
          title: Text(l.label),
          subtitle: Text(l.fullPath),
          onTap: () => open('/l/${l.id}'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SearchAnchor.bar(
            isFullScreen: false,
            barHintText: 'Where is… (item, SKU, bin code)',
            viewHintText: 'Item, SKU or bin code',
            viewConstraints: const BoxConstraints(maxHeight: 440),
            suggestionsBuilder: _suggestions,
          ),
        ),
        Expanded(
          child: Loader<List<ItemSummary>>(
            future: items,
            onRefresh: () async => reload(),
            isEmpty: (r) => r.isEmpty,
            empty: EmptyState(
              Icons.inventory_2_outlined,
              'No items yet. Add them on the Items tab, then tap Record → Add to put them in a ${session.current!.spotLabel.toLowerCase()}.',
            ),
            builder: (context, r) => ListView.separated(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: r.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) => ListTile(
                title: Row(
                  children: [
                    Flexible(child: Text(r[i].name)),
                    if (r[i].isLow) ...[
                      const SizedBox(width: 8),
                      Text(
                        'LOW',
                        style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(r[i].whereText),
                trailing: Text('${r[i].totalQty} ${r[i].unit}', style: Theme.of(context).textTheme.titleMedium),
                onTap: () => context.push('/item/${r[i].itemId}'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.labelLarge),
  );
}

// ------------------------------------------------------------------ Places: sites
class PlacesTab extends StatefulWidget {
  const PlacesTab({super.key});
  @override
  State<PlacesTab> createState() => _PlacesTabState();
}

class _PlacesTabState extends State<PlacesTab> with ReloadOnChange {
  late Future<List<Site>> sites = Repo.sites();

  @override
  void reload() {
    setState(() {
      sites = Repo.sites();
    });
  }

  Future<void> _add() async {
    final v = await promptFields(
      context,
      title: 'New site',
      fields: ['Name', 'Address'],
      required: {'Name'},
      hints: {'Name': 'e.g. Main Shop, Warehouse'},
    );
    if (v == null) return;
    try {
      await Repo.createSite(v['Name']!, v['Address']);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List<Site>>(
      future: sites,
      onRefresh: () async => reload(),
      builder: (context, s) => ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          for (final site in s)
            ListTile(
              leading: const Icon(Icons.warehouse_outlined),
              title: Text(site.name),
              subtitle: site.address == null ? null : Text(site.address!),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/site/${site.id}'),
            ),
          if (s.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: EmptyState(
                Icons.add_business_outlined,
                'Add your buildings first, e.g. "Main Shop" and "Warehouse". Then add ${session.current!.areasLabel.toLowerCase()} '
                'inside them, and ${session.current!.spotsLabel.toLowerCase()} inside those.',
              ),
            ),
          if (session.current!.canManage)
            Padding(
              padding: const EdgeInsets.all(16),
              child: OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add site')),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ Items catalogue
class ItemsTab extends StatefulWidget {
  const ItemsTab({super.key});
  @override
  State<ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends State<ItemsTab> with ReloadOnChange {
  final q = TextEditingController();
  Timer? _typing;
  late Future<List<Item>> items = Repo.items();

  @override
  void reload() {
    setState(() {
      items = Repo.items(query: q.text);
    });
  }

  Future<void> _add() async {
    final v = await promptFields(
      context,
      title: 'New item',
      fields: ['Name', 'SKU / code', 'Unit', 'Reorder at', 'Description'],
      required: {'Name'},
      numeric: {'Reorder at'},
      hints: {'Unit': 'ea, case, box, lb…', 'Reorder at': 'Warn when total falls to this'},
    );
    if (v == null) return;
    try {
      final item = await Repo.createItem(
        name: v['Name']!,
        sku: v['SKU / code'],
        unit: v['Unit']!,
        description: v['Description'],
        reorderPoint: int.tryParse(v['Reorder at']!),
      );
      if (mounted) context.push('/item/${item.id}');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: SearchBar(
                  controller: q,
                  hintText: 'Search catalogue',
                  leading: const Icon(Icons.search),
                  onChanged: (_) {
                    _typing?.cancel();
                    _typing = Timer(const Duration(milliseconds: 300), reload);
                  },
                ),
              ),
              const SizedBox(width: 8),
              if (session.current!.canWrite)
                IconButton.filledTonal(tooltip: 'New item', onPressed: _add, icon: const Icon(Icons.add)),
            ],
          ),
        ),
        Expanded(
          child: Loader<List<Item>>(
            future: items,
            onRefresh: () async => reload(),
            isEmpty: (i) => i.isEmpty,
            empty: const EmptyState(Icons.inventory_2_outlined, 'No items yet. Tap + to add what you store.'),
            builder: (context, items) => ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: items.length,
              itemBuilder: (_, i) => ListTile(
                title: Text(items[i].name),
                subtitle: items[i].sku == null ? null : Text(items[i].sku!),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/item/${items[i].id}'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ Activity log
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key});
  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> with ReloadOnChange {
  late Future<List<MovementRow>> rows = Repo.movements();

  @override
  void reload() {
    setState(() {
      rows = Repo.movements();
    });
  }

  @override
  Widget build(BuildContext context) => Loader<List<MovementRow>>(
    future: rows,
    onRefresh: () async => reload(),
    isEmpty: (r) => r.isEmpty,
    empty: const EmptyState(Icons.history, 'Every add, remove, move and count shows up here: who, what, when.'),
    builder: (context, r) => MovementList(r),
  );
}

class MovementList extends StatelessWidget {
  const MovementList(this.rows, {super.key, this.showItem = true, this.shrink = false});
  final List<MovementRow> rows;
  final bool showItem;
  final bool shrink;

  static const icons = {
    'receive': Icons.add_circle_outline,
    'remove': Icons.remove_circle_outline,
    'move': Icons.swap_horiz,
    'adjust': Icons.fact_check_outlined,
  };

  @override
  Widget build(BuildContext context) => ListView.builder(
    shrinkWrap: shrink,
    physics: shrink ? const NeverScrollableScrollPhysics() : null,
    padding: EdgeInsets.only(bottom: shrink ? 0 : 96),
    itemCount: rows.length,
    itemBuilder: (_, i) {
      final m = rows[i];
      return ListTile(
        leading: Icon(icons[m.kind]),
        title: Text(showItem ? '${m.itemName}  ·  ${m.summary}' : m.summary),
        subtitle: Text(
          [m.actor?.split('@').first ?? 'unknown', ago(m.at), if (m.note != null) '"${m.note}"'].join(' · '),
        ),
        onTap: showItem && m.itemId != null ? () => context.push('/item/${m.itemId}') : null,
      );
    },
  );
}
