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
  final membership = session.current!;
  final isNewArea = parent == null;
  final levelLabel = isNewArea ? membership.areaLabel : membership.spotLabel;
  final levelWord = levelLabel.toLowerCase();

  final String title;
  final String nameHint;
  final String exampleCode;
  if (parent == null) {
    title = 'New $levelWord';
    nameHint = '${membership.areaLabel} B, Walk-in cooler, Back room…';
    exampleCode = 'B';
  } else {
    title = 'New $levelWord in ${parent.name}';
    nameHint = '${membership.spotLabel} 3, Top rack, Bin 1…';
    exampleCode = 'B-03';
  }

  final values = await promptFields(
    context,
    title: title,
    fields: ['Name', 'Label code'],
    required: {'Name'},
    hints: {
      'Name': nameHint,
      'Label code': 'Short code printed on the label, e.g. $exampleCode',
    },
  );
  if (values == null) {
    return false;
  }

  try {
    await Repo.createLocation(
      siteId: siteId,
      parentId: parent?.id,
      name: values['Name']!,
      code: values['Label code'],
    );
    if (context.mounted) {
      toast(context, '$levelLabel added');
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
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

/// The site (null when not found) and its areas.
typedef _SiteData = ({Site? site, List<Loc> areas});

class _SiteScreenState extends State<SiteScreen> with ReloadOnChange {
  late Future<_SiteData> _dataFuture = _load();

  Future<_SiteData> _load() async {
    final sites = await Repo.sites();
    final site = sites.where((candidate) => candidate.id == widget.siteId).firstOrNull;
    final areas = await Repo.children(siteId: widget.siteId);
    return (site: site, areas: areas);
  }

  @override
  void reload() {
    setState(() {
      _dataFuture = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final membership = session.current!;

    return FutureBuilder(
      future: _dataFuture,
      builder: (context, snapshot) {
        final site = snapshot.data?.site;

        return Scaffold(
          appBar: AppBar(
            title: Text(site?.name ?? 'Site'),
            actions: [
              if (site != null && membership.canWrite)
                IconButton(
                  tooltip: 'Print QR labels for every ${membership.spotLabel.toLowerCase()}',
                  icon: const Icon(Icons.print_outlined),
                  onPressed: () => printSiteLabels(context, site),
                ),
              if (site != null)
                RowMenu(siteActions(context, site, onDeleted: popAfterDelete(context))),
            ],
          ),
          body: Loader<_SiteData>(
            future: _dataFuture,
            onRefresh: () async => reload(),
            builder: (context, siteData) => _buildBody(context, siteData, membership),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, _SiteData siteData, Membership membership) {
    final site = siteData.site;
    final areas = siteData.areas;

    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        if (site != null) ..._siteHeader(site),
        SectionHeader(
          '${membership.areasLabel} (${areas.length})',
          trailing: membership.canManage
              ? AddButton(
                  tooltip: 'Add ${membership.areaLabel.toLowerCase()}',
                  onPressed: () => _addLocation(context, siteId: widget.siteId),
                )
              : null,
        ),
        if (areas.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: EmptyState(
              Icons.grid_view,
              'No ${membership.areasLabel.toLowerCase()} yet. Add them, then open each one and add its '
              '${membership.spotsLabel.toLowerCase()}. Stock always goes in a ${membership.spotLabel.toLowerCase()}.',
            ),
          ),
        for (final area in areas)
          RowCard(
            icon: Icons.grid_view,
            title: area.label,
            subtitle: area.id,
            actions: locationActions(context, area),
            onTap: () => context.push('/l/${area.id}'),
          ),
      ],
    );
  }

  /// Banner with the site's name and address, then its manager's contact card if any.
  List<Widget> _siteHeader(Site site) {
    final bannerText = [
      site.name,
      if (site.address != null) site.address!,
    ].join('  ·  ');
    final hasContact = site.contactName != null || site.contactPhone != null;

    return [
      _PathBanner(path: bannerText, id: site.id),
      if (hasContact)
        Card(
          child: Column(
            children: [
              if (site.contactName != null)
                ContactLine(
                  icon: Icons.person,
                  label: 'Site manager',
                  value: site.contactName!,
                ),
              if (site.contactPhone != null)
                ContactLine(
                  icon: Icons.phone,
                  label: 'Site phone',
                  value: site.contactPhone!,
                  kind: 'tel',
                ),
            ],
          ),
        ),
    ];
  }
}

// ------------------------------------------------------------------ Area (its spots) or Spot (its stock)

class LocationScreen extends StatefulWidget {
  const LocationScreen({super.key, required this.locationId});

  final String locationId;

  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

/// Everything the location page shows. An area has [children]; a spot has [stock] and [history].
class _LocationData {
  _LocationData(this.location, this.children, this.stock, this.history);

  /// Null when the location was not found.
  final Loc? location;

  final List<Loc> children;
  final List<StockRow> stock;
  final List<MovementRow> history;
}

class _LocationScreenState extends State<LocationScreen> with ReloadOnChange {
  late Future<_LocationData> _dataFuture = _load();

  Future<_LocationData> _load() async {
    final location = await Repo.location(widget.locationId);
    if (location == null) {
      return _LocationData(null, [], [], []);
    }

    if (location.isArea) {
      final spots = await Repo.children(siteId: location.siteId, parentId: location.id);
      return _LocationData(location, spots, [], []);
    }

    final results = await Future.wait([
      Repo.stockAt(location.id),
      Repo.movements(locationId: location.id, limit: 20),
    ]);
    return _LocationData(
      location,
      [],
      results[0] as List<StockRow>,
      results[1] as List<MovementRow>,
    );
  }

  @override
  void reload() {
    setState(() {
      _dataFuture = _load();
    });
  }

  /// Quick stock actions on a row in this spot.
  List<RowAction> _stockActions(Loc spot, StockRow row) {
    final membership = session.current!;
    if (!membership.canWrite) {
      return [];
    }

    Future<void> recordChange(String kind) {
      return showMovementSheet(
        context,
        location: spot,
        kind: kind,
        itemId: row.itemId,
      );
    }

    return [
      RowAction('Add more', Icons.add_circle_outline, () => recordChange('receive')),
      RowAction('Remove some', Icons.remove_circle_outline, () => recordChange('remove')),
      RowAction('Move elsewhere', Icons.swap_horiz, () => recordChange('move')),
      RowAction('Correct the count', Icons.fact_check_outlined, () => recordChange('adjust')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final membership = session.current!;

    return FutureBuilder<_LocationData>(
      future: _dataFuture,
      builder: (context, snapshot) {
        final location = snapshot.data?.location;
        final isSpot = location != null && !location.isArea;

        return Scaffold(
          appBar: AppBar(
            title: Text(location?.label ?? 'Location'),
            actions: [
              if (location != null && !location.isArea)
                IconButton(
                  tooltip: 'QR label',
                  icon: const Icon(Icons.qr_code_2),
                  onPressed: () => _showLabel(context, location),
                ),
              if (location != null)
                RowMenu(locationActions(context, location, onDeleted: popAfterDelete(context))),
            ],
          ),
          // Floating button = the main stock action only; "add a spot" lives in the list header.
          floatingActionButton: isSpot && membership.canWrite
              ? FloatingActionButton.extended(
                  onPressed: () => showMovementSheet(context, location: location),
                  icon: const Icon(Icons.add),
                  label: const Text('Put item here'),
                )
              : null,
          body: Loader<_LocationData>(
            future: _dataFuture,
            onRefresh: () async => reload(),
            builder: (context, locationData) => _buildBody(context, locationData, membership),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, _LocationData locationData, Membership membership) {
    final location = locationData.location;
    if (location == null) {
      return const EmptyState(
        Icons.link_off,
        'This location doesn\'t exist or belongs to another business.',
      );
    }

    final List<Widget> contents;
    if (location.isArea) {
      contents = _areaContents(context, location, locationData, membership);
    } else {
      contents = _spotContents(context, location, locationData, membership);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        _PathBanner(path: location.fullPath, id: location.id),
        ...contents,
      ],
    );
  }

  /// An area page lists its spots.
  List<Widget> _areaContents(
    BuildContext context,
    Loc area,
    _LocationData locationData,
    Membership membership,
  ) {
    final spots = locationData.children;

    return [
      SectionHeader(
        '${membership.spotsLabel} in ${area.name} (${spots.length})',
        trailing: membership.canManage
            ? AddButton(
                tooltip: 'Add ${membership.spotLabel.toLowerCase()}',
                onPressed: () => _addLocation(context, siteId: area.siteId, parent: area),
              )
            : null,
      ),
      if (spots.isEmpty)
        Padding(
          padding: const EdgeInsets.all(24),
          child: EmptyState(
            Icons.shelves,
            'No ${membership.spotsLabel.toLowerCase()} yet. Add one to start putting stock here.',
          ),
        ),
      for (final spot in spots)
        RowCard(
          icon: Icons.shelves,
          title: spot.label,
          subtitle: spot.id,
          actions: locationActions(context, spot),
          onTap: () => context.push('/l/${spot.id}'),
        ),
    ];
  }

  /// A spot page lists the stock in it and its recent activity.
  List<Widget> _spotContents(
    BuildContext context,
    Loc spot,
    _LocationData locationData,
    Membership membership,
  ) {
    final stock = locationData.stock;

    return [
      SectionHeader('In this ${membership.spotLabel.toLowerCase()} (${stock.length})'),
      if (stock.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: EmptyState(Icons.inbox_outlined, 'Empty'),
        ),
      for (final row in stock)
        RowCard(
          icon: Icons.inventory_2_outlined,
          title: row.itemName,
          subtitle: '${row.itemId}  ·  updated ${ago(row.updatedAt)}',
          trailing: QtyBadge(row.qty, row.unit),
          actions: _stockActions(spot, row),
          onTap: () => context.push('/item/${row.itemId}'),
        ),
      if (locationData.history.isNotEmpty) ...[
        const SectionHeader('Recent activity'),
        MovementList(locationData.history, shrink: true),
      ],
    ];
  }

  void _showLabel(BuildContext context, Loc location) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(location.label),
        content: SizedBox(
          width: 260,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(
                data: Config.locationLink(location.id),
                size: 220,
                backgroundColor: Colors.white,
              ),
              const SizedBox(height: 8),
              Text(location.fullPath, textAlign: TextAlign.center),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => printLocationLabels(context, [location], title: location.label),
            child: const Text('Print'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Done'),
          ),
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
  Widget build(BuildContext context) {
    return Container(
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
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: MM.ink,
              ),
            ),
          ),
          _IdChip(id, dark: true),
        ],
      ),
    );
  }
}

class _IdChip extends StatelessWidget {
  const _IdChip(this.id, {this.dark = false});

  final String id;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor = dark ? MM.ink : colorScheme.primary;
    final textColor = dark ? Colors.white : colorScheme.onPrimary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        id,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: textColor,
        ),
      ),
    );
  }
}
