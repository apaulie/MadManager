typedef Json = Map<String, dynamic>;

class Membership {
  Membership.fromJson(Json r)
    : orgId = r['org']['id'],
      orgName = r['org']['name'],
      role = r['role'],
      areaLabel = r['org']['area_label'] ?? 'Area',
      areasLabel = r['org']['areas_label'] ?? 'Areas',
      spotLabel = r['org']['spot_label'] ?? 'Spot',
      spotsLabel = r['org']['spots_label'] ?? 'Spots',
      info = OrgInfo.fromJson(r['org']);
  final String orgId; // e.g. B1
  final String orgName;
  final String role;

  /// What this business calls its storage levels, e.g. Aisle/Aisles and Shelf/Shelves.
  final String areaLabel, areasLabel, spotLabel, spotsLabel;

  /// Address, phone, main contact… (visible to every member, editable by admins).
  final OrgInfo info;

  /// admin: everything · manager: no business create/delete, no manager/admin changes
  /// user: stock work + items, no structure · viewer: read only
  bool get isAdmin => role == 'admin';
  bool get canManage => role == 'admin' || role == 'manager';
  bool get canWrite => role != 'viewer';
  String get roleName => roleNames[role] ?? role;
}

const roleNames = {'admin': 'Admin', 'manager': 'Manager', 'user': 'User', 'viewer': 'Viewer'};

/// Business details shared with everyone in the business.
class OrgInfo {
  OrgInfo.fromJson(Json j)
    : id = j['id'],
      name = j['name'],
      address = j['address'],
      phone = j['phone'],
      email = j['email'],
      website = j['website'],
      contactName = j['contact_name'],
      contactTitle = j['contact_title'],
      contactPhone = j['contact_phone'],
      contactEmail = j['contact_email'];
  final String id;
  final String name;
  final String? address, phone, email, website;
  final String? contactName, contactTitle, contactPhone, contactEmail;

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
  Site.fromJson(Json j)
    : id = j['id'],
      name = j['name'],
      address = j['address'],
      contactName = j['contact_name'],
      contactPhone = j['contact_phone'];
  final String id;
  final String name;
  final String? address;

  /// Site manager / who to call about this site.
  final String? contactName, contactPhone;
}

class Loc {
  Loc.fromJson(Json j)
    : id = j['id'],
      siteId = j['site_id'],
      parentId = j['parent_id'],
      name = j['name'],
      code = j['code'],
      siteName = j['site_name'] ?? '',
      fullPath = j['full_path'] ?? j['name'],
      path = j['path'] ?? j['name'],
      depth = j['depth'] ?? 0;
  final String id;
  final String siteId;
  final String? parentId;
  final String name;
  final String? code;
  final String siteName;
  final String fullPath;

  /// Path inside the site, without the site name ("Aisle B › Shelf 3").
  final String path;

  /// 0 = area (A…, container only), 1 = spot (P…, holds stock).
  final int depth;
  bool get isArea => depth == 0;

  String get label => code == null || code!.isEmpty ? name : '$code · $name';
}

class Item {
  Item.fromJson(Json j)
    : id = j['id'],
      name = j['name'],
      sku = j['sku'],
      unit = j['unit'] ?? 'ea',
      description = j['description'],
      photoPath = j['photo_path'],
      reorderPoint = j['reorder_point'];
  final String id;
  final String name;
  final String? sku;
  final String unit;
  final String? description;
  final String? photoPath;
  final int? reorderPoint;
}

class StockRow {
  StockRow.fromJson(Json j)
    : itemId = j['item_id'],
      itemName = j['item_name'],
      sku = j['sku'],
      unit = j['unit'] ?? 'ea',
      locationId = j['location_id'],
      locationCode = j['location_code'],
      locationPath = j['location_path'],
      siteName = j['site_name'],
      qty = j['qty'],
      updatedAt = DateTime.parse(j['updated_at']).toLocal();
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
  MovementRow.fromJson(Json j)
    : id = j['id'],
      itemId = j['item_id'],
      itemName = j['item_name'] ?? '(deleted item)',
      unit = j['unit'] ?? '',
      kind = j['kind'],
      qty = j['qty'],
      prevQty = j['prev_qty'],
      note = j['note'],
      fromPath = j['from_path'],
      toPath = j['to_path'],
      actor = j['actor_email'],
      at = DateTime.parse(j['created_at']).toLocal();
  final String id; // e.g. M12
  final String? itemId; // null if the item was deleted (name is kept)
  final String itemName;
  final String unit;
  final String kind;
  final int qty;
  final int? prevQty;
  final String? note;
  final String? fromPath;
  final String? toPath;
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
  Member.fromJson(Json j) : userId = j['user_id'], email = j['email'], role = j['role'];
  final String userId;
  final String email;
  final String role;
}

class ItemSummary {
  ItemSummary.fromJson(Json j)
    : itemId = j['item_id'],
      name = j['name'],
      sku = j['sku'],
      unit = j['unit'] ?? 'ea',
      reorderPoint = j['reorder_point'],
      totalQty = j['total_qty'] ?? 0,
      locations = [
        for (final l in (j['locations'] as List? ?? const []))
          (id: l['location_id'] as String, path: l['path'] as String, code: l['code'] as String?, qty: l['qty'] as int),
      ];
  final String itemId;
  final String name;
  final String? sku;
  final String unit;
  final int? reorderPoint;
  final int totalQty;
  final List<({String id, String path, String? code, int qty})> locations;

  bool get isLow => reorderPoint != null && totalQty <= reorderPoint!;
  String get whereText =>
      locations.isEmpty ? 'Not stocked anywhere' : locations.map((l) => '${l.path}: ${l.qty}').join('\n');
}
