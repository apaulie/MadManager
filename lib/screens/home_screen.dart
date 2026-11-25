import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
          IconButton(tooltip: 'Scan a label', icon: const Icon(Icons.qr_code_scanner), onPressed: () => context.push('/scan')),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'team') context.push('/team');
              if (v == 'out') await supa.auth.signOut();
              if (v.startsWith('org:')) {
                session.switchTo(session.memberships.firstWhere((x) => x.orgId == v.substring(4)));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'team', child: Text('Team')),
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showMovementSheet(context),
        icon: const Icon(Icons.swap_vert),
        label: const Text('Record'),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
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

/// Mixin: reload when stock/movements change anywhere in the org (realtime).
mixin LiveReload<T extends StatefulWidget> on State<T> {
  RealtimeChannel? _ch;
  Timer? _debounce;
  void reload();

  @override
  void initState() {
    super.initState();
    _ch = Repo.watch(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), () {
        if (mounted) reload();
      });
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_ch != null) supa.removeChannel(_ch!);
    super.dispose();
  }
}

// ------------------------------------------------------------------ Find: "where is X?"
class FindTab extends StatefulWidget {
  const FindTab({super.key});
  @override
  State<FindTab> createState() => _FindTabState();
}

class _FindTabState extends State<FindTab> with LiveReload {
  final q = TextEditingController();
  Timer? _typing;
  late Future<List<StockRow>> rows = Repo.searchStock('');

  @override
  void reload() => setState(() => rows = Repo.searchStock(q.text));

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: SearchBar(
          controller: q,
          hintText: 'Where is… (item, SKU, bin code)',
          leading: const Icon(Icons.search),
          onChanged: (_) {
            _typing?.cancel();
            _typing = Timer(const Duration(milliseconds: 300), reload);
          },
        ),
      ),
      Expanded(
        child: Loader<List<StockRow>>(
          future: rows,
          onRefresh: () async => reload(),
          isEmpty: (r) => r.isEmpty,
          empty: EmptyState(Icons.search_off,
              q.text.isEmpty ? 'Nothing in stock yet. Tap Record → Add to put items on a shelf.' : 'No stock matches "${q.text}".'),
          builder: (context, r) => ListView.separated(
            padding: const EdgeInsets.only(bottom: 96),
            itemCount: r.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) => ListTile(
              title: Text(r[i].itemName),
              subtitle: Text('${r[i].locationPath}\nupdated ${ago(r[i].updatedAt)}'),
              isThreeLine: true,
              trailing: Text('${r[i].qty} ${r[i].unit}', style: Theme.of(context).textTheme.titleMedium),
              onTap: () => context.push('/l/${r[i].locationId}'),
            ),
          ),
        ),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ Places: sites
class PlacesTab extends StatefulWidget {
  const PlacesTab({super.key});
  @override
  State<PlacesTab> createState() => _PlacesTabState();
}

class _PlacesTabState extends State<PlacesTab> {
  late Future<List<Site>> sites = Repo.sites();
  void reload() => setState(() => sites = Repo.sites());

  Future<void> _add() async {
    final v = await promptFields(context,
        title: 'New site', fields: ['Name', 'Address'], required: {'Name'}, hints: {'Name': 'e.g. Main Shop, Warehouse'});
    if (v == null) return;
    try {
      await Repo.createSite(v['Name']!, v['Address']);
      reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List<Site>>(
      future: sites,
      onRefresh: () async => reload(),
      builder: (context, s) => ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        for (final site in s)
          ListTile(
            leading: const Icon(Icons.warehouse_outlined),
            title: Text(site.name),
            subtitle: site.address == null ? null : Text(site.address!),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/site/${site.id}'),
          ),
        if (s.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: EmptyState(Icons.add_business_outlined,
                'Add your buildings first — e.g. "Main Shop" and "Warehouse". Then add aisles, shelves and bins inside them.'),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add site')),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ Items catalogue
class ItemsTab extends StatefulWidget {
  const ItemsTab({super.key});
  @override
  State<ItemsTab> createState() => _ItemsTabState();
}

class _ItemsTabState extends State<ItemsTab> {
  final q = TextEditingController();
  Timer? _typing;
  late Future<List<Item>> items = Repo.items();
  void reload() => setState(() => items = Repo.items(query: q.text));

  Future<void> _add() async {
    final v = await promptFields(context,
        title: 'New item',
        fields: ['Name', 'SKU / code', 'Unit', 'Reorder at', 'Description'],
        required: {'Name'},
        numeric: {'Reorder at'},
        hints: {'Unit': 'ea, case, box, lb…', 'Reorder at': 'Warn when total falls to this'});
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
      reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: Row(children: [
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
          IconButton.filledTonal(tooltip: 'New item', onPressed: _add, icon: const Icon(Icons.add)),
        ]),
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
    ]);
  }
}

// ------------------------------------------------------------------ Activity log
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key});
  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> with LiveReload {
  late Future<List<MovementRow>> rows = Repo.movements();
  @override
  void reload() => setState(() => rows = Repo.movements());

  @override
  Widget build(BuildContext context) => Loader<List<MovementRow>>(
        future: rows,
        onRefresh: () async => reload(),
        isEmpty: (r) => r.isEmpty,
        empty: const EmptyState(Icons.history, 'Every add, remove, move and count shows up here — who, what, when.'),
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
            subtitle: Text([
              m.actor?.split('@').first ?? 'unknown',
              ago(m.at),
              if (m.note != null) '"${m.note}"',
            ].join(' · ')),
            onTap: showItem ? () => context.push('/item/${m.itemId}') : null,
          );
        },
      );
}
