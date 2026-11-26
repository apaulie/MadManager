import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../screens/labels.dart';
import 'common.dart';
import 'movement_sheet.dart';

// The ⋮ menu for every kind of row, decided by role in ONE place.
// The database enforces the same rules; these lists only decide what's offered.
//
//                       admin  manager  user   viewer
//   site/area/spot edit   ✓      ✓       –       –
//   site/area/spot delete ✓      ✓       –       –
//   spot: put item, label ✓      ✓       ✓       –
//   item record / edit    ✓      ✓       ✓       –
//   item delete           ✓      ✓       –       –
//   team member           role rules (see memberActions)

/// Null right after sign-out, while the last screens are still settling.
Membership? get _current => session.current;
Membership get _me => _current!;

/// [onDeleted] runs after a successful delete (e.g. pop the detail page).
List<RowAction> siteActions(BuildContext context, Site site, {VoidCallback? onDeleted}) {
  if (_current == null || !_me.canManage) return [];
  final areas = _me.areasLabel.toLowerCase(), spots = _me.spotsLabel.toLowerCase();
  return [
    RowAction('Edit site', Icons.edit, () async {
      final v = await promptFields(
        context,
        title: 'Edit site',
        fields: ['Name', 'Address', 'Site manager', 'Manager phone'],
        required: {'Name'},
        hints: {'Site manager': 'Who to call about this site'},
        initial: {
          'Name': site.name,
          'Address': site.address,
          'Site manager': site.contactName,
          'Manager phone': site.contactPhone,
        },
      );
      if (v == null || !context.mounted) return;
      await _run(
        context,
        () => Repo.updateSite(
          site.id,
          name: v['Name']!,
          address: v['Address'],
          contactName: v['Site manager'],
          contactPhone: v['Manager phone'],
        ),
        'Site updated',
      );
    }),
    RowAction('Delete site', Icons.delete_outline, destructive: true, () async {
      if (!await confirmDelete(
        context,
        title: 'Delete ${site.name}?',
        message:
            'Also deletes its empty $areas and $spots. Not possible while any of them holds stock. History is kept.',
      )) {
        return;
      }
      if (context.mounted && await _run(context, () => Repo.deleteSite(site.id), 'Site deleted')) onDeleted?.call();
    }),
  ];
}

List<RowAction> locationActions(BuildContext context, Loc loc, {VoidCallback? onDeleted}) {
  if (_current == null) return [];
  final what = loc.isArea ? _me.areaLabel : _me.spotLabel;
  return [
    if (!loc.isArea && _me.canWrite) ...[
      RowAction('Put item here', Icons.add_box_outlined, () => showMovementSheet(context, location: loc)),
      RowAction('Print label', Icons.qr_code_2, () => printLocationLabels(context, [loc], title: loc.label)),
    ],
    if (_me.canManage) ...[
      RowAction('Edit ${what.toLowerCase()}', Icons.edit, () async {
        final v = await promptFields(
          context,
          title: 'Edit ${what.toLowerCase()}',
          fields: ['Name', 'Label code'],
          required: {'Name'},
          initial: {'Name': loc.name, 'Label code': loc.code},
        );
        if (v == null || !context.mounted) return;
        await _run(
          context,
          () => Repo.updateLocation(loc.id, name: v['Name']!, code: v['Label code']),
          '$what updated',
        );
      }),
      RowAction('Delete ${what.toLowerCase()}', Icons.delete_outline, destructive: true, () async {
        if (!await confirmDelete(
          context,
          title: 'Delete ${loc.label}?',
          message: loc.isArea
              ? 'Also deletes its empty ${_me.spotsLabel.toLowerCase()}. Not possible while any of them holds stock.'
              : 'Only possible when it is empty. History is kept.',
        )) {
          return;
        }
        if (context.mounted && await _run(context, () => Repo.deleteLocation(loc.id), '$what deleted')) {
          onDeleted?.call();
        }
      }),
    ],
  ];
}

List<RowAction> itemActions(BuildContext context, {required String id, required String name, VoidCallback? onDeleted}) {
  if (_current == null) return [];
  return [
    if (_me.canWrite) ...[
      RowAction('Record a change', Icons.swap_vert, () => showMovementSheet(context, itemId: id)),
      RowAction('Edit item', Icons.edit, () async {
        final it = await Repo.item(id);
        if (it == null || !context.mounted) return;
        final v = await promptFields(
          context,
          title: 'Edit item',
          fields: ['Name', 'SKU / code', 'Unit', 'Reorder at', 'Description'],
          required: {'Name'},
          numeric: {'Reorder at'},
          initial: {
            'Name': it.name,
            'SKU / code': it.sku,
            'Unit': it.unit,
            'Reorder at': it.reorderPoint?.toString(),
            'Description': it.description,
          },
        );
        if (v == null || !context.mounted) return;
        await _run(
          context,
          () => Repo.updateItem(
            id,
            name: v['Name']!,
            sku: v['SKU / code'],
            unit: v['Unit']!,
            description: v['Description'],
            reorderPoint: int.tryParse(v['Reorder at']!),
          ),
          'Item updated',
        );
      }),
    ],
    if (_me.canManage)
      RowAction('Delete item', Icons.delete_outline, destructive: true, () async {
        if (!await confirmDelete(
          context,
          title: 'Delete $name?',
          message: 'Removes it from the catalogue. Not possible while any stock of it remains. History keeps its name.',
        )) {
          return;
        }
        if (context.mounted && await _run(context, () => Repo.deleteItem(id), 'Item deleted')) onDeleted?.call();
      }),
  ];
}

/// Admins manage anyone (the server protects the last admin); managers only users/viewers.
List<RowAction> memberActions(BuildContext context, Member m, {required VoidCallback onChanged}) {
  if (_current == null) return [];
  final self = m.userId == session.user?.id;
  final canTouch = _me.isAdmin || (_me.canManage && (m.role == 'user' || m.role == 'viewer'));
  if (self || !canTouch) return [];
  final roles = _me.isAdmin ? ['admin', 'manager', 'user', 'viewer'] : ['user', 'viewer'];
  return [
    for (final r in roles.where((r) => r != m.role))
      RowAction('Make ${roleNames[r]}', Icons.badge_outlined, () async {
        if (await _run(context, () => Repo.addMember(m.email, r), '${m.email} is now ${roleNames[r]}')) onChanged();
      }),
    RowAction('Remove from team', Icons.person_remove_outlined, destructive: true, () async {
      if (!await confirmDelete(
        context,
        title: 'Remove ${m.email}?',
        message: 'They lose access to this business. Their history entries stay.',
      )) {
        return;
      }
      if (context.mounted && await _run(context, () => Repo.removeMember(m.userId), 'Removed ${m.email}')) onChanged();
    }),
  ];
}

/// Runs [op], toasts [ok] or the error. Returns true on success.
Future<bool> _run(BuildContext context, Future<void> Function() op, String ok) async {
  try {
    await op();
    if (context.mounted) toast(context, ok);
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

/// Pops a detail page after its object was deleted.
VoidCallback popAfterDelete(BuildContext context) => () {
  if (context.mounted && context.canPop()) context.pop();
};
