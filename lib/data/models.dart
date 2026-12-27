typedef Json = Map<String, dynamic>;

class Membership {
  Membership.fromJson(Json json)
    : orgId = json['org']['id'],
      orgName = json['org']['name'],
      role = json['role'],
      areaLabel = json['org']['area_label'] ?? 'Area',
      areasLabel = json['org']['areas_label'] ?? 'Areas',
      spotLabel = json['org']['spot_label'] ?? 'Spot',
      spotsLabel = json['org']['spots_label'] ?? 'Spots',
      info = OrgInfo.fromJson(json['org']);

  final String orgId; // e.g. B1
  final String orgName;
  final String role;

  /// What this business calls its storage levels, e.g. Aisle/Aisles and Shelf/Shelves.
  final String areaLabel;
  final String areasLabel;
  final String spotLabel;
  final String spotsLabel;

  /// Address, phone, main contact… (visible to every member, editable by admins).
  final OrgInfo info;

  /// admin: everything · manager: no business create/delete, no manager/admin changes
  /// user: stock work + items, no structure · viewer: read only
  bool get isAdmin => role == 'admin';

  bool get canManage => role == 'admin' || role == 'manager';

  bool get canWrite => role != 'viewer';

  String get roleName => roleNames[role] ?? role;
}

const roleNames = {
  'admin': 'Admin',
  'manager': 'Manager',
  'user': 'User',
  'viewer': 'Viewer',
};

/// Business details shared with everyone in the business.
/// The nullable fields are null when the admin has not filled them in.
class OrgInfo {
  OrgInfo.fromJson(Json json)
    : id = json['id'],
      name = json['name'],
      address = json['address'],
      phone = json['phone'],
      email = json['email'],
      website = json['website'],
      contactName = json['contact_name'],
      contactTitle = json['contact_title'],
      contactPhone = json['contact_phone'],
      contactEmail = json['contact_email'];

  final String id;
  final String name;
  final String? address;
  final String? phone;
  final String? email;
  final String? website;
  final String? contactName;
  final String? contactTitle;
  final String? contactPhone;
  final String? contactEmail;

  /// Field label → column, in display order (used by the edit form).
  static const fields = {
    'Business name': 'name',
    'Address': 'address',
    'Phone': 'phone',
    'Email': 'email',
    'Website': 'website',
    'Contact name': 'contact_name',
    'Contact title': 'contact_title',
    'Contact phone': 'contact_phone',
    'Contact email': 'contact_email',
  };

  String? value(String column) => switch (column) {
    'name' => name,
    'address' => address,
    'phone' => phone,
    'email' => email,
    'website' => website,
    'contact_name' => contactName,
    'contact_title' => contactTitle,
    'contact_phone' => contactPhone,
    'contact_email' => contactEmail,
    _ => null,
  };
}

class Site {
  Site.fromJson(Json json)
    : id = json['id'],
      name = json['name'],
      address = json['address'],
      contactName = json['contact_name'],
      contactPhone = json['contact_phone'];

  final String id;
  final String name;
  final String? address;

  /// Site manager / who to call about this site.
  final String? contactName;
  final String? contactPhone;
}

/// An area (A…) or a spot (P…) inside a site.
class Loc {
  Loc.fromJson(Json json)
    : id = json['id'],
      siteId = json['site_id'],
      parentId = json['parent_id'],
      name = json['name'],
      code = json['code'],
      siteName = json['site_name'] ?? '',
      fullPath = json['full_path'] ?? json['name'],
      path = json['path'] ?? json['name'],
      depth = json['depth'] ?? 0;

  final String id;
  final String siteId;

  /// The area a spot sits in; null for an area (areas sit directly in a site).
  final String? parentId;

  final String name;

  /// Short code printed on the label; null when none was given.
  final String? code;

  final String siteName;
  final String fullPath;

  /// Path inside the site, without the site name ("Aisle B › Shelf 3").
  final String path;

  /// 0 = area (A…, container only), 1 = spot (P…, holds stock).
  final int depth;

  bool get isArea => depth == 0;

  String get label {
    final hasCode = code != null && code!.isNotEmpty;
    if (!hasCode) {
      return name;
    }
    return '$code · $name';
  }
}

class Item {
  Item.fromJson(Json json)
    : id = json['id'],
      name = json['name'],
      sku = json['sku'],
      unit = json['unit'] ?? 'ea',
      description = json['description'],
      photoPath = json['photo_path'],
      reorderPoint = json['reorder_point'];

  final String id;
  final String name;
  final String? sku;
  final String unit;
  final String? description;
  final String? photoPath;

  /// Warn when the total falls to this; null means no warning.
  final int? reorderPoint;
}

class StockRow {
  StockRow.fromJson(Json json)
    : itemId = json['item_id'],
      itemName = json['item_name'],
      sku = json['sku'],
      unit = json['unit'] ?? 'ea',
      locationId = json['location_id'],
      locationCode = json['location_code'],
      locationPath = json['location_path'],
      siteName = json['site_name'],
      qty = json['qty'],
      updatedAt = DateTime.parse(json['updated_at']).toLocal();

  final String itemId;
  final String itemName;
  final String? sku;
  final String unit;
  final String locationId;
  final String? locationCode;
  final String locationPath;
  final String siteName;
  final int qty;
  final DateTime updatedAt;
}

class MovementRow {
  MovementRow.fromJson(Json json)
    : id = json['id'],
      itemId = json['item_id'],
      itemName = json['item_name'] ?? '(deleted item)',
      unit = json['unit'] ?? '',
      kind = json['kind'],
      qty = json['qty'],
      prevQty = json['prev_qty'],
      note = json['note'],
      fromPath = json['from_path'],
      toPath = json['to_path'],
      actor = json['actor_email'],
      at = DateTime.parse(json['created_at']).toLocal();

  final String id; // e.g. M12
  final String? itemId; // null if the item was deleted (name is kept)
  final String itemName;
  final String unit;
  final String kind;
  final int qty;
  final int? prevQty; // only counts ('adjust') have a previous quantity
  final String? note;
  final String? fromPath; // null when nothing was taken from a place, or it was deleted
  final String? toPath; // null when nothing was put in a place, or it was deleted
  final String? actor;
  final DateTime at;

  String get summary => switch (kind) {
    'receive' => '+$qty $unit → ${toPath ?? '(deleted)'}',
    'remove' => '−$qty $unit from ${fromPath ?? '(deleted)'}',
    'move' => '$qty $unit: ${fromPath ?? '?'} → ${toPath ?? '?'}',
    'adjust' => 'Counted ${prevQty ?? 0} → $qty $unit at ${toPath ?? '?'}',
    _ => kind,
  };
}

class Member {
  Member.fromJson(Json json)
    : userId = json['user_id'],
      email = json['email'],
      role = json['role'];

  final String userId;
  final String email;
  final String role;
}

class ItemSummary {
  ItemSummary.fromJson(Json json)
    : itemId = json['item_id'],
      name = json['name'],
      sku = json['sku'],
      unit = json['unit'] ?? 'ea',
      reorderPoint = json['reorder_point'],
      totalQty = json['total_qty'] ?? 0,
      locations = [
        for (final location in (json['locations'] as List? ?? const []))
          (
            id: location['location_id'] as String,
            path: location['path'] as String,
            code: location['code'] as String?,
            qty: location['qty'] as int,
          ),
      ];

  final String itemId;
  final String name;
  final String? sku;
  final String unit;
  final int? reorderPoint;
  final int totalQty;
  final List<({String id, String path, String? code, int qty})> locations;

  bool get isLow => reorderPoint != null && totalQty <= reorderPoint!;

  String get whereText {
    if (locations.isEmpty) {
      return 'Not stocked anywhere';
    }
    return locations.map((location) => '${location.path}: ${location.qty}').join('\n');
  }
}
