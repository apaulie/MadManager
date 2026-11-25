typedef Json = Map<String, dynamic>;

class Membership {
  Membership(this.orgId, this.orgName, this.role);
  final String orgId;
  final String orgName;
  final String role;
  bool get isAdmin => role == 'owner' || role == 'admin';
}

class Site {
  Site.fromJson(Json j)
      : id = j['id'],
        name = j['name'],
        address = j['address'];
  final String id;
  final String name;
  final String? address;
}

class Loc {
  Loc.fromJson(Json j)
      : id = j['id'],
        siteId = j['site_id'],
        parentId = j['parent_id'],
        name = j['name'],
        code = j['code'],
        siteName = j['site_name'] ?? '',
        fullPath = j['full_path'] ?? j['name'];
  final String id;
  final String siteId;
  final String? parentId;
  final String name;
  final String? code;
  final String siteName;
  final String fullPath;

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
        itemName = j['item_name'],
        unit = j['unit'] ?? 'ea',
        kind = j['kind'],
        qty = j['qty'],
        prevQty = j['prev_qty'],
        note = j['note'],
        fromPath = j['from_path'],
        toPath = j['to_path'],
        actor = j['actor_email'],
        at = DateTime.parse(j['created_at']).toLocal();
  final int id;
  final String itemId;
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
        'receive' => '+$qty $unit → ${toPath ?? '(deleted bin)'}',
        'remove' => '−$qty $unit from ${fromPath ?? '(deleted bin)'}',
        'move' => '$qty $unit: ${fromPath ?? '?'} → ${toPath ?? '?'}',
        'adjust' => 'Counted ${prevQty ?? 0} → $qty $unit at ${toPath ?? '?'}',
        _ => kind,
      };
}

class Member {
  Member.fromJson(Json j)
      : userId = j['user_id'],
        email = j['email'],
        role = j['role'];
  final String userId;
  final String email;
  final String role;
}
