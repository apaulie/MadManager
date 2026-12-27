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
Membership? get _membershipOrNull => session.current;

/// Only use after checking [_membershipOrNull] is not null.
Membership get _membership => _membershipOrNull!;

// ---------------------------------------------------------------- sites

/// [onDeleted] runs after a successful delete (e.g. pop the detail page).
List<RowAction> siteActions(BuildContext context, Site site, {VoidCallback? onDeleted}) {
  if (_membershipOrNull == null || !_membership.canManage) {
    return [];
  }

  // Read the business's words now, while we know someone is signed in.
  final areasWord = _membership.areasLabel.toLowerCase();
  final spotsWord = _membership.spotsLabel.toLowerCase();

  return [
    RowAction(
      'Edit site',
      Icons.edit,
      () => _editSite(context, site),
    ),
    RowAction(
      'Delete site',
      Icons.delete_outline,
      destructive: true,
      () => _deleteSite(context, site, areasWord, spotsWord, onDeleted),
    ),
  ];
}

Future<void> _editSite(BuildContext context, Site site) async {
  final values = await promptFields(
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

  if (values == null || !context.mounted) {
    return;
  }

  await _runAndReport(
    context,
    () => Repo.updateSite(
      site.id,
      name: values['Name']!,
      address: values['Address'],
      contactName: values['Site manager'],
      contactPhone: values['Manager phone'],
    ),
    'Site updated',
  );
}

Future<void> _deleteSite(
  BuildContext context,
  Site site,
  String areasWord,
  String spotsWord,
  VoidCallback? onDeleted,
) async {
  final confirmed = await confirmDelete(
    context,
    title: 'Delete ${site.name}?',
    message:
        'Also deletes its empty $areasWord and $spotsWord. '
        'Not possible while any of them holds stock. History is kept.',
  );
  if (!confirmed || !context.mounted) {
    return;
  }

  final deleted = await _runAndReport(
    context,
    () => Repo.deleteSite(site.id),
    'Site deleted',
  );
  if (deleted) {
    onDeleted?.call();
  }
}

// ---------------------------------------------------------------- areas and spots

List<RowAction> locationActions(BuildContext context, Loc loc, {VoidCallback? onDeleted}) {
  if (_membershipOrNull == null) {
    return [];
  }

  final levelLabel = loc.isArea ? _membership.areaLabel : _membership.spotLabel;
  final levelWord = levelLabel.toLowerCase();

  return [
    if (!loc.isArea && _membership.canWrite) ...[
      RowAction(
        'Put item here',
        Icons.add_box_outlined,
        () => showMovementSheet(context, location: loc),
      ),
      RowAction(
        'Print label',
        Icons.qr_code_2,
        () => printLocationLabels(context, [loc], title: loc.label),
      ),
    ],
    if (_membership.canManage) ...[
      RowAction(
        'Edit $levelWord',
        Icons.edit,
        () => _editLocation(context, loc, levelLabel),
      ),
      RowAction(
        'Delete $levelWord',
        Icons.delete_outline,
        destructive: true,
        () => _deleteLocation(context, loc, levelLabel, onDeleted),
      ),
    ],
  ];
}

Future<void> _editLocation(BuildContext context, Loc loc, String levelLabel) async {
  final values = await promptFields(
    context,
    title: 'Edit ${levelLabel.toLowerCase()}',
    fields: ['Name', 'Label code'],
    required: {'Name'},
    initial: {'Name': loc.name, 'Label code': loc.code},
  );

  if (values == null || !context.mounted) {
    return;
  }

  await _runAndReport(
    context,
    () => Repo.updateLocation(loc.id, name: values['Name']!, code: values['Label code']),
    '$levelLabel updated',
  );
}

Future<void> _deleteLocation(
  BuildContext context,
  Loc loc,
  String levelLabel,
  VoidCallback? onDeleted,
) async {
  final String message;
  if (loc.isArea) {
    final spotsWord = _membership.spotsLabel.toLowerCase();
    message = 'Also deletes its empty $spotsWord. Not possible while any of them holds stock.';
  } else {
    message = 'Only possible when it is empty. History is kept.';
  }

  final confirmed = await confirmDelete(
    context,
    title: 'Delete ${loc.label}?',
    message: message,
  );
  if (!confirmed || !context.mounted) {
    return;
  }

  final deleted = await _runAndReport(
    context,
    () => Repo.deleteLocation(loc.id),
    '$levelLabel deleted',
  );
  if (deleted) {
    onDeleted?.call();
  }
}

// ---------------------------------------------------------------- items

List<RowAction> itemActions(
  BuildContext context, {
  required String id,
  required String name,
  VoidCallback? onDeleted,
}) {
  if (_membershipOrNull == null) {
    return [];
  }

  return [
    if (_membership.canWrite) ...[
      RowAction(
        'Record a change',
        Icons.swap_vert,
        () => showMovementSheet(context, itemId: id),
      ),
      RowAction(
        'Edit item',
        Icons.edit,
        () => _editItem(context, id),
      ),
    ],
    if (_membership.canManage)
      RowAction(
        'Delete item',
        Icons.delete_outline,
        destructive: true,
        () => _deleteItem(context, id, name, onDeleted),
      ),
  ];
}

Future<void> _editItem(BuildContext context, String itemId) async {
  final item = await Repo.item(itemId);
  if (item == null || !context.mounted) {
    return;
  }

  final values = await promptFields(
    context,
    title: 'Edit item',
    fields: ['Name', 'SKU / code', 'Unit', 'Reorder at', 'Description'],
    required: {'Name'},
    numeric: {'Reorder at'},
    initial: {
      'Name': item.name,
      'SKU / code': item.sku,
      'Unit': item.unit,
      'Reorder at': item.reorderPoint?.toString(),
      'Description': item.description,
    },
  );

  if (values == null || !context.mounted) {
    return;
  }

  await _runAndReport(
    context,
    () => Repo.updateItem(
      itemId,
      name: values['Name']!,
      sku: values['SKU / code'],
      unit: values['Unit']!,
      description: values['Description'],
      reorderPoint: int.tryParse(values['Reorder at']!),
    ),
    'Item updated',
  );
}

Future<void> _deleteItem(
  BuildContext context,
  String itemId,
  String itemName,
  VoidCallback? onDeleted,
) async {
  final confirmed = await confirmDelete(
    context,
    title: 'Delete $itemName?',
    message:
        'Removes it from the catalogue. Not possible while any stock of it remains. '
        'History keeps its name.',
  );
  if (!confirmed || !context.mounted) {
    return;
  }

  final deleted = await _runAndReport(
    context,
    () => Repo.deleteItem(itemId),
    'Item deleted',
  );
  if (deleted) {
    onDeleted?.call();
  }
}

// ---------------------------------------------------------------- team members

/// Admins manage anyone (the server protects the last admin); managers only users/viewers.
List<RowAction> memberActions(
  BuildContext context,
  Member member, {
  required VoidCallback onChanged,
}) {
  if (_membershipOrNull == null) {
    return [];
  }

  final isSelf = member.userId == session.user?.id;
  final memberIsUserOrViewer = member.role == 'user' || member.role == 'viewer';
  final canChangeMember = _membership.isAdmin || (_membership.canManage && memberIsUserOrViewer);
  if (isSelf || !canChangeMember) {
    return [];
  }

  final List<String> assignableRoles;
  if (_membership.isAdmin) {
    assignableRoles = ['admin', 'manager', 'user', 'viewer'];
  } else {
    assignableRoles = ['user', 'viewer'];
  }
  final otherRoles = assignableRoles.where((role) => role != member.role);

  return [
    for (final role in otherRoles)
      RowAction(
        'Make ${roleNames[role]}',
        Icons.badge_outlined,
        () => _changeRole(context, member, role, onChanged),
      ),
    RowAction(
      'Remove from team',
      Icons.person_remove_outlined,
      destructive: true,
      () => _removeMember(context, member, onChanged),
    ),
  ];
}

Future<void> _changeRole(
  BuildContext context,
  Member member,
  String role,
  VoidCallback onChanged,
) async {
  final changed = await _runAndReport(
    context,
    () => Repo.addMember(member.email, role),
    '${member.email} is now ${roleNames[role]}',
  );
  if (changed) {
    onChanged();
  }
}

Future<void> _removeMember(
  BuildContext context,
  Member member,
  VoidCallback onChanged,
) async {
  final confirmed = await confirmDelete(
    context,
    title: 'Remove ${member.email}?',
    message: 'They lose access to this business. Their history entries stay.',
  );
  if (!confirmed || !context.mounted) {
    return;
  }

  final removed = await _runAndReport(
    context,
    () => Repo.removeMember(member.userId),
    'Removed ${member.email}',
  );
  if (removed) {
    onChanged();
  }
}

// ---------------------------------------------------------------- helpers

/// Runs [operation], toasts [successMessage] or the error. Returns true on success.
Future<bool> _runAndReport(
  BuildContext context,
  Future<void> Function() operation,
  String successMessage,
) async {
  try {
    await operation();
    if (context.mounted) {
      toast(context, successMessage);
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
    return false;
  }
}

/// Pops a detail page after its object was deleted.
VoidCallback popAfterDelete(BuildContext context) {
  return () {
    if (context.mounted && context.canPop()) {
      context.pop();
    }
  };
}
