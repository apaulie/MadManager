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
import 'org_screens.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedTabIndex = 0;

  // Rebuild when the session changes (e.g. opening another organization).
  // Without this the page kept showing the old business.
  void _onSessionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    session.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    session.removeListener(_onSessionChanged);
    super.dispose();
  }

  Future<void> _onMenuChoice(String choice, Membership membership) async {
    switch (choice) {
      case 'contacts':
        context.push('/contacts');

      case 'orginfo':
        context.push('/org/${membership.orgId}');

      case 'orgs':
        context.push('/orgs');

      case 'team':
        context.push('/team');

      case 'newbiz':
        if (context.mounted) {
          await _newBusiness(context);
        }

      case 'labels':
        if (context.mounted) {
          await _editLabels(context);
        }

      case 'out':
        await supa.auth.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Signing out: the router moves on next frame.
    if (session.current == null) {
      return const Scaffold();
    }

    final membership = session.current!;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(membership.orgName),
            Text(
              '${membership.roleName} · ${session.user?.email ?? ''}',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white70,
              ),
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
            onSelected: (choice) => _onMenuChoice(choice, membership),
            itemBuilder: (_) => [
              _menuItem('contacts', Icons.contact_phone_outlined, 'Contacts'),
              if (membership.isAdmin) _menuItem('orginfo', Icons.business, 'Organization info'),
              if (showOrgsPage) _menuItem('orgs', Icons.domain, orgsPageTitle),
              _menuItem('team', Icons.groups_outlined, 'Team'),
              if (membership.canManage) _menuItem('labels', Icons.label_outline, 'Storage names'),
              if (session.isPlatformAdmin)
                _menuItem('newbiz', Icons.add_business_outlined, 'New business (vendor)'),
              const PopupMenuDivider(),
              _menuItem('out', Icons.logout, 'Sign out'),
            ],
          ),
        ],
      ),
      // Keyed by org so switching orgs rebuilds every tab.
      body: KeyedSubtree(
        key: ValueKey(membership.orgId),
        child: IndexedStack(
          index: _selectedTabIndex,
          children: const [
            FindTab(),
            PlacesTab(),
            ItemsTab(),
            ActivityTab(),
          ],
        ),
      ),
      floatingActionButton: membership.canWrite
          ? FloatingActionButton.extended(
              onPressed: () => showMovementSheet(context),
              icon: const Icon(Icons.swap_vert),
              label: const Text('Record'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTabIndex,
        onDestinationSelected: (index) => setState(() {
          _selectedTabIndex = index;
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

PopupMenuItem<String> _menuItem(String value, IconData icon, String text) {
  return PopupMenuItem(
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
}

/// Vendor: create another business (name + its admin).
Future<void> _newBusiness(BuildContext context) async {
  final values = await promptFields(
    context,
    title: 'New business',
    fields: ['Business name', "Admin's email"],
    required: {'Business name'},
    hints: {"Admin's email": 'Blank = you. They must have signed up first.'},
    submit: 'Create',
  );
  if (values == null) {
    return;
  }

  try {
    final newOrgId = await Repo.createOrg(
      values['Business name']!,
      adminEmail: values["Admin's email"],
    );

    final newMembership = session.memberships.where(
      (membership) => membership.orgId == newOrgId,
    );
    if (newMembership.isNotEmpty) {
      session.switchTo(newMembership.first);
    }

    if (context.mounted) {
      toast(context, 'Created ${values['Business name']} ($newOrgId)');
    }
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

/// Managers/admins choose what their business calls the two storage levels.
Future<void> _editLabels(BuildContext context) async {
  final membership = session.current!;

  final controllers = {
    'area': TextEditingController(text: membership.areaLabel),
    'areas': TextEditingController(text: membership.areasLabel),
    'spot': TextEditingController(text: membership.spotLabel),
    'spots': TextEditingController(text: membership.spotsLabel),
  };

  Widget labelField(String key, String label) {
    return TextField(
      controller: controllers[key],
      decoration: InputDecoration(labelText: label),
    );
  }

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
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
                Expanded(child: labelField('area', 'Area (one)')),
                const SizedBox(width: 12),
                Expanded(child: labelField('areas', 'Areas (many)')),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: labelField('spot', 'Spot (one)')),
                const SizedBox(width: 12),
                Expanded(child: labelField('spots', 'Spots (many)')),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Save'),
        ),
      ],
    ),
  );

  if (saved != true) {
    return;
  }

  final anyBlank = controllers.values.any((controller) => controller.text.trim().isEmpty);
  if (anyBlank) {
    if (context.mounted) {
      toast(context, 'All four names are needed');
    }
    return;
  }

  try {
    await Repo.updateLabels(
      area: controllers['area']!.text,
      areas: controllers['areas']!.text,
      spot: controllers['spot']!.text,
      spots: controllers['spots']!.text,
    );
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

// ------------------------------------------------------------------ Find: "where is X?"

class FindTab extends StatefulWidget {
  const FindTab({super.key});

  @override
  State<FindTab> createState() => _FindTabState();
}

class _FindTabState extends State<FindTab> with ReloadOnChange {
  late Future<List<ItemSummary>> _summariesFuture = Repo.itemSummaries();

  @override
  void reload() {
    setState(() {
      _summariesFuture = Repo.itemSummaries();
    });
  }

  Future<Iterable<Widget>> _suggestions(
    BuildContext _,
    SearchController searchController,
  ) async {
    final searchText = searchController.text.trim();

    final results = await Future.wait([
      Repo.itemSummaries(query: searchText, limit: 8),
      Repo.searchLocations(searchText),
    ]);
    final matchingItems = results[0] as List<ItemSummary>;
    final matchingPlaces = results[1] as List<Loc>;

    void openPage(String path) {
      searchController.closeView('');
      context.push(path);
    }

    if (matchingItems.isEmpty && matchingPlaces.isEmpty) {
      final String message;
      if (searchText.isEmpty) {
        message = 'Start typing an item, SKU or bin code';
      } else {
        message = 'Nothing matches "$searchText"';
      }
      return [ListTile(title: Text(message))];
    }

    return [
      if (matchingItems.isNotEmpty) const SectionHeader('Matching items'),
      for (final summary in matchingItems)
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined, size: 28),
          title: Text(summary.name),
          subtitle: Text(
            _placesText(summary),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: QtyBadge(summary.totalQty, summary.unit, low: summary.isLow),
          onTap: () => openPage('/item/${summary.itemId}'),
        ),
      if (matchingPlaces.isNotEmpty) const SectionHeader('Matching places'),
      for (final place in matchingPlaces)
        ListTile(
          leading: Icon(place.isArea ? Icons.grid_view : Icons.shelves, size: 28),
          title: Text(place.label),
          subtitle: Text(place.fullPath),
          onTap: () => openPage('/l/${place.id}'),
        ),
    ];
  }

  /// "Aisle B › Shelf 3  ·  Back room › Bin 1", or a note that it isn't stocked.
  String _placesText(ItemSummary summary) {
    if (summary.locations.isEmpty) {
      return 'Not stocked anywhere';
    }
    return summary.locations.map((location) => location.path).join('  ·  ');
  }

  Widget _buildSummaryCard(BuildContext context, ItemSummary summary) {
    final isStocked = summary.locations.isNotEmpty;

    return RowCard(
      icon: Icons.inventory_2_outlined,
      iconColor: summary.isLow ? MM.remove : null,
      title: summary.name,
      titleWidget: Row(
        children: [
          Flexible(
            child: Text(
              summary.name,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
          ),
          if (summary.isLow) const LowTag(),
        ],
      ),
      subtitle: isStocked ? null : 'Not stocked anywhere',
      body: isStocked ? _WhereLines(summary) : null,
      trailing: QtyBadge(summary.totalQty, summary.unit, low: summary.isLow),
      actions: itemActions(context, id: summary.itemId, name: summary.name),
      onTap: () => context.push('/item/${summary.itemId}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spotWord = session.current!.spotLabel.toLowerCase();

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
            future: _summariesFuture,
            onRefresh: () async => reload(),
            isEmpty: (summaries) => summaries.isEmpty,
            empty: EmptyState(
              Icons.inventory_2_outlined,
              'No items yet. Add them on the Items tab, '
              'then tap Record → Add to put them in a $spotWord.',
            ),
            builder: (context, summaries) => ListView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 110),
              itemCount: summaries.length,
              itemBuilder: (_, i) => _buildSummaryCard(context, summaries[i]),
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
    final mutedColor = Theme.of(context).colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final location in item.locations)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: location.path,
                      style: TextStyle(color: mutedColor, fontWeight: FontWeight.w600),
                    ),
                    TextSpan(
                      text: ' — ${location.qty} ${item.unit}',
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
  late Future<List<Site>> _sitesFuture = Repo.sites();

  @override
  void reload() {
    setState(() {
      _sitesFuture = Repo.sites();
    });
  }

  Future<void> _addSite() async {
    final values = await promptFields(
      context,
      title: 'New site',
      fields: ['Name', 'Address', 'Site manager', 'Manager phone'],
      required: {'Name'},
      hints: {
        'Name': 'e.g. Main Shop, Warehouse',
        'Site manager': 'Who to call about this site',
      },
    );
    if (values == null) {
      return;
    }

    try {
      await Repo.createSite(
        values['Name']!,
        values['Address'],
        contactName: values['Site manager'],
        contactPhone: values['Manager phone'],
      );
      if (mounted) {
        toast(context, 'Site added');
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  String _siteSubtitle(Site site) {
    return [
      site.id,
      if (site.address != null) site.address!,
      if (site.contactName != null) 'mgr ${site.contactName}',
    ].join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    final membership = session.current!;
    final areasWord = membership.areasLabel.toLowerCase();
    final spotsWord = membership.spotsLabel.toLowerCase();

    return Loader<List<Site>>(
      future: _sitesFuture,
      onRefresh: () async => reload(),
      builder: (context, sites) => ListView(
        padding: const EdgeInsets.only(bottom: 110),
        children: [
          SectionHeader(
            'Sites (${sites.length})',
            trailing: membership.canManage
                ? AddButton(tooltip: 'Add site', onPressed: _addSite)
                : null,
          ),
          for (final site in sites)
            RowCard(
              icon: Icons.warehouse_outlined,
              title: site.name,
              subtitle: _siteSubtitle(site),
              actions: siteActions(context, site),
              onTap: () => context.push('/site/${site.id}'),
            ),
          if (sites.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: EmptyState(
                Icons.add_business_outlined,
                'Add your buildings first, e.g. "Main Shop" and "Warehouse". Then add $areasWord '
                'inside them, and $spotsWord inside those.',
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
  final _searchController = TextEditingController();

  /// Waits for a pause in typing before searching; null until the first keystroke.
  Timer? _searchDebounceTimer;

  late Future<List<Item>> _itemsFuture = Repo.items();

  @override
  void reload() {
    setState(() {
      _itemsFuture = Repo.items(query: _searchController.text);
    });
  }

  void _onSearchChanged(String _) {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(const Duration(milliseconds: 300), reload);
  }

  Future<void> _addItem() async {
    final values = await promptFields(
      context,
      title: 'New item',
      fields: ['Name', 'SKU / code', 'Unit', 'Reorder at', 'Description'],
      required: {'Name'},
      numeric: {'Reorder at'},
      hints: {
        'Unit': 'ea, case, box, lb…',
        'Reorder at': 'Warn when total falls to this',
      },
    );
    if (values == null) {
      return;
    }

    try {
      final newItem = await Repo.createItem(
        name: values['Name']!,
        sku: values['SKU / code'],
        unit: values['Unit']!,
        description: values['Description'],
        reorderPoint: int.tryParse(values['Reorder at']!),
      );
      if (mounted) {
        toast(context, 'Item added');
        context.push('/item/${newItem.id}');
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  Widget _buildItemCard(BuildContext context, Item item) {
    final subtitle = [
      item.id,
      if (item.sku != null) 'SKU ${item.sku}',
      item.unit,
    ].join('  ·  ');

    return RowCard(
      icon: Icons.inventory_2_outlined,
      title: item.name,
      subtitle: subtitle,
      actions: itemActions(context, id: item.id, name: item.name),
      onTap: () => context.push('/item/${item.id}'),
    );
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
                  controller: _searchController,
                  hintText: 'Search catalogue',
                  leading: const Icon(Icons.search, size: 28),
                  onChanged: _onSearchChanged,
                ),
              ),
              if (session.current!.canWrite) ...[
                const SizedBox(width: 10),
                AddButton(tooltip: 'New item', onPressed: _addItem),
              ],
            ],
          ),
        ),
        Expanded(
          child: Loader<List<Item>>(
            future: _itemsFuture,
            onRefresh: () async => reload(),
            isEmpty: (items) => items.isEmpty,
            empty: const EmptyState(
              Icons.inventory_2_outlined,
              'No items yet. Tap + to add what you store.',
            ),
            builder: (context, items) => ListView.builder(
              padding: const EdgeInsets.only(top: 4, bottom: 110),
              itemCount: items.length,
              itemBuilder: (_, i) => _buildItemCard(context, items[i]),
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
  late Future<List<MovementRow>> _movementsFuture = Repo.movements();

  @override
  void reload() {
    setState(() {
      _movementsFuture = Repo.movements();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List<MovementRow>>(
      future: _movementsFuture,
      onRefresh: () async => reload(),
      isEmpty: (movements) => movements.isEmpty,
      empty: const EmptyState(
        Icons.history,
        'Every add, remove, move and count shows up here: who, what, when.',
      ),
      builder: (context, movements) => MovementList(movements),
    );
  }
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

  Widget _buildMovementCard(BuildContext context, MovementRow movement) {
    final actorName = movement.actor?.split('@').first ?? 'unknown';
    final title = showItem ? '${movement.itemName}  ·  ${movement.summary}' : movement.summary;
    final canOpenItem = showItem && movement.itemId != null;

    return RowCard(
      icon: icons[movement.kind] ?? Icons.circle,
      iconColor: MM.kind(movement.kind),
      title: title,
      subtitle: [
        actorName,
        ago(movement.at),
        movement.id,
        if (movement.note != null) '"${movement.note}"',
      ].join('  ·  '),
      onTap: canOpenItem ? () => context.push('/item/${movement.itemId}') : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: shrink,
      physics: shrink ? const NeverScrollableScrollPhysics() : null,
      padding: EdgeInsets.only(
        top: shrink ? 0 : 6,
        bottom: shrink ? 0 : 110,
      ),
      itemCount: rows.length,
      itemBuilder: (_, i) => _buildMovementCard(context, rows[i]),
    );
  }
}
