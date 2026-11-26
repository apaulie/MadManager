import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/changes.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';
import '../widgets/actions.dart';
import '../widgets/common.dart';
import '../widgets/movement_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int tab = 0;

  // Rebuild when the session changes (e.g. opening another organization).
  // Without this the page kept showing the old business.
  void _onSession() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    session.addListener(_onSession);
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (session.current == null) return const Scaffold(); // signing out: router moves on next frame
    final m = session.current!;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(m.orgName),
            Text(
              '${m.roleName} · ${session.user?.email ?? ''}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Scan a label',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => context.push('/scan'),
          ),
          PopupMenuButton<String>(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu),
            onSelected: (v) async {
              if (v == 'contacts') context.push('/contacts');
              if (v == 'orginfo') context.push('/org/${m.orgId}');
              if (v == 'orgs') context.push('/orgs');
              if (v == 'team') context.push('/team');
              if (v == 'newbiz' && context.mounted) await _newBusiness(context);
              if (v == 'labels' && context.mounted) await _editLabels(context);
              if (v == 'out') await supa.auth.signOut();
            },
            itemBuilder: (_) => [
              _menuItem('contacts', Icons.contact_phone_outlined, 'Contacts'),
              if (m.isAdmin) _menuItem('orginfo', Icons.business, 'Organization info'),
              if (session.memberships.where((x) => x.isAdmin).length >= 2)
                _menuItem('orgs', Icons.domain, 'Manage organizations'),
              _menuItem('team', Icons.groups_outlined, 'Team'),
              if (m.canManage) _menuItem('labels', Icons.label_outline, 'Storage names'),
              if (session.isPlatformAdmin) _menuItem('newbiz', Icons.add_business_outlined, 'New business (vendor)'),
              const PopupMenuDivider(),
              _menuItem('out', Icons.logout, 'Sign out'),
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

PopupMenuItem<String> _menuItem(String value, IconData icon, String text) => PopupMenuItem(
  value: value,
  height: 54,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 24),
      const SizedBox(width: 14),
      Flexible(child: Text(text)),
    ],
  ),
);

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
            const SizedBox(height: 12),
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
      if (found.isNotEmpty) const SectionHeader('Matching items'),
      for (final i in found)
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined, size: 28),
          title: Text(i.name),
          subtitle: Text(
            i.locations.isEmpty ? 'Not stocked anywhere' : i.locations.map((l) => l.path).join('  ·  '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: QtyBadge(i.totalQty, i.unit, low: i.isLow),
          onTap: () => open('/item/${i.itemId}'),
        ),
      if (places.isNotEmpty) const SectionHeader('Matching places'),
      for (final l in places)
        ListTile(
          leading: Icon(l.isArea ? Icons.grid_view : Icons.shelves, size: 28),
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
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
          child: SearchAnchor.bar(
            isFullScreen: false,
            barHintText: 'Where is… (item, SKU, bin code)',
            barLeading: const Icon(Icons.search, size: 28),
            viewHintText: 'Item, SKU or bin code',
            viewConstraints: const BoxConstraints(maxHeight: 460),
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
            builder: (context, r) => ListView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 110),
              itemCount: r.length,
              itemBuilder: (_, i) => RowCard(
                icon: Icons.inventory_2_outlined,
                iconColor: r[i].isLow ? MM.remove : null,
                title: r[i].name,
                titleWidget: Row(
                  children: [
                    Flexible(
                      child: Text(
                        r[i].name,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2),
                      ),
                    ),
                    if (r[i].isLow) const LowTag(),
                  ],
                ),
                subtitle: r[i].locations.isEmpty ? 'Not stocked anywhere' : null,
                body: r[i].locations.isEmpty ? null : _WhereLines(r[i]),
                trailing: QtyBadge(r[i].totalQty, r[i].unit, low: r[i].isLow),
                actions: itemActions(context, id: r[i].itemId, name: r[i].name),
                onTap: () => context.push('/item/${r[i].itemId}'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// One line per place an item sits: "Warehouse › Aisle B › Shelf 3 — 3 ea".
class _WhereLines extends StatelessWidget {
  const _WhereLines(this.item);
  final ItemSummary item;
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in item.locations)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: l.path,
                      style: TextStyle(color: muted, fontWeight: FontWeight.w600),
                    ),
                    TextSpan(
                      text: ' — ${l.qty} ${item.unit}',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                style: const TextStyle(fontSize: 14.5, height: 1.25),
              ),
            ),
        ],
      ),
    );
  }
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
      fields: ['Name', 'Address', 'Site manager', 'Manager phone'],
      required: {'Name'},
      hints: {'Name': 'e.g. Main Shop, Warehouse', 'Site manager': 'Who to call about this site'},
    );
    if (v == null) return;
    try {
      await Repo.createSite(v['Name']!, v['Address'], contactName: v['Site manager'], contactPhone: v['Manager phone']);
      if (mounted) toast(context, 'Site added');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = session.current!;
    return Loader<List<Site>>(
      future: sites,
      onRefresh: () async => reload(),
      builder: (context, s) => ListView(
        padding: const EdgeInsets.only(bottom: 110),
        children: [
          SectionHeader(
            'Sites (${s.length})',
            trailing: m.canManage ? AddButton(tooltip: 'Add site', onPressed: _add) : null,
          ),
          for (final site in s)
            RowCard(
              icon: Icons.warehouse_outlined,
              title: site.name,
              subtitle: [
                site.id,
                if (site.address != null) site.address!,
                if (site.contactName != null) 'mgr ${site.contactName}',
              ].join('  ·  '),
              actions: siteActions(context, site),
              onTap: () => context.push('/site/${site.id}'),
            ),
          if (s.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: EmptyState(
                Icons.add_business_outlined,
                'Add your buildings first, e.g. "Main Shop" and "Warehouse". Then add ${m.areasLabel.toLowerCase()} '
                'inside them, and ${m.spotsLabel.toLowerCase()} inside those.',
              ),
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
      if (mounted) {
        toast(context, 'Item added');
        context.push('/item/${item.id}');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: SearchBar(
                  controller: q,
                  hintText: 'Search catalogue',
                  leading: const Icon(Icons.search, size: 28),
                  onChanged: (_) {
                    _typing?.cancel();
                    _typing = Timer(const Duration(milliseconds: 300), reload);
                  },
                ),
              ),
              if (session.current!.canWrite) ...[
                const SizedBox(width: 10),
                AddButton(tooltip: 'New item', onPressed: _add),
              ],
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
              padding: const EdgeInsets.only(top: 4, bottom: 110),
              itemCount: items.length,
              itemBuilder: (_, i) => RowCard(
                icon: Icons.inventory_2_outlined,
                title: items[i].name,
                subtitle: [items[i].id, if (items[i].sku != null) 'SKU ${items[i].sku}', items[i].unit].join('  ·  '),
                actions: itemActions(context, id: items[i].id, name: items[i].name),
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

/// History rows: color-coded by kind. No ⋮ menu: history can't be edited.
class MovementList extends StatelessWidget {
  const MovementList(this.rows, {super.key, this.showItem = true, this.shrink = false});
  final List<MovementRow> rows;
  final bool showItem;
  final bool shrink;

  static const icons = {
    'receive': Icons.add_circle,
    'remove': Icons.remove_circle,
    'move': Icons.swap_horizontal_circle,
    'adjust': Icons.fact_check,
  };

  @override
  Widget build(BuildContext context) => ListView.builder(
    shrinkWrap: shrink,
    physics: shrink ? const NeverScrollableScrollPhysics() : null,
    padding: EdgeInsets.only(top: shrink ? 0 : 6, bottom: shrink ? 0 : 110),
    itemCount: rows.length,
    itemBuilder: (_, i) {
      final m = rows[i];
      return RowCard(
        icon: icons[m.kind] ?? Icons.circle,
        iconColor: MM.kind(m.kind),
        title: showItem ? '${m.itemName}  ·  ${m.summary}' : m.summary,
        subtitle: [
          m.actor?.split('@').first ?? 'unknown',
          ago(m.at),
          m.id,
          if (m.note != null) '"${m.note}"',
        ].join('  ·  '),
        onTap: showItem && m.itemId != null ? () => context.push('/item/${m.itemId}') : null,
      );
    },
  );
}
