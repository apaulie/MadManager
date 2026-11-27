import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'changes.dart';
import 'models.dart';
import 'session.dart';

/// All database access for the current org. RLS on the server is the real guard;
/// the org_id filters here just keep queries scoped and indexed.
class Repo {
  static String get _org => session.orgId;

  /// PostgREST filter strings treat , ( ) as syntax — strip them from user input.
  static String _clean(String q) => q.replaceAll(RegExp(r'[,()%*"\\]'), ' ').trim();

  // ---------------------------------------------------------------- find
  /// Every item (stocked or not) with its total and where it is.
  static Future<List<ItemSummary>> itemSummaries({String query = '', int limit = 300}) async {
    final q = _clean(query);
    var f = supa.from('item_stock_summary').select().eq('org_id', _org).eq('archived', false);
    if (q.isNotEmpty) f = f.or('name.ilike.*$q*,sku.ilike.*$q*');
    final rows = await f.order('name').limit(limit);
    return rows.map(ItemSummary.fromJson).toList();
  }

  /// Aisles/shelves/bins whose name, code or path matches (for the Find dropdown).
  static Future<List<Loc>> searchLocations(String query, {int limit = 6}) async {
    final q = _clean(query);
    if (q.isEmpty) return [];
    final rows = await supa
        .from('location_view')
        .select()
        .eq('org_id', _org)
        .or('name.ilike.*$q*,code.ilike.*$q*,full_path.ilike.*$q*')
        .order('full_path')
        .limit(limit);
    return rows.map(Loc.fromJson).toList();
  }

  // ---------------------------------------------------------------- stock
  static Future<List<StockRow>> stockAt(String locationId) async {
    final rows = await supa.from('stock_view').select().eq('location_id', locationId).order('item_name');
    return rows.map(StockRow.fromJson).toList();
  }

  static Future<List<StockRow>> stockForItem(String itemId) async {
    final rows = await supa.from('stock_view').select().eq('item_id', itemId).order('location_path');
    return rows.map(StockRow.fromJson).toList();
  }

  static Future<String> recordMovement({
    required String itemId,
    required String kind,
    required int qty,
    String? fromId,
    String? toId,
    String? note,
  }) async {
    final id = await supa.rpc(
      'record_movement',
      params: {
        'p_org': _org,
        'p_item': itemId,
        'p_kind': kind,
        'p_qty': qty,
        'p_from': fromId,
        'p_to': toId,
        'p_note': note,
      },
    );
    changes.bump();
    return id as String;
  }

  static Future<List<MovementRow>> movements({String? itemId, String? locationId, int limit = 100}) async {
    var f = supa.from('movement_view').select().eq('org_id', _org);
    if (itemId != null) f = f.eq('item_id', itemId);
    if (locationId != null) {
      // the id comes from the URL: only allow real spot/area ids into the filter string
      if (!_locId.hasMatch(locationId)) return [];
      f = f.or('from_location_id.eq.$locationId,to_location_id.eq.$locationId');
    }
    final rows = await f.order('created_at', ascending: false).limit(limit);
    return rows.map(MovementRow.fromJson).toList();
  }

  // ---------------------------------------------------------------- sites / locations
  static Future<List<Site>> sites() async {
    final rows = await supa.from('site').select().eq('org_id', _org).order('name');
    return rows.map(Site.fromJson).toList();
  }

  static Future<Site> createSite(String name, String? address, {String? contactName, String? contactPhone}) async {
    final row = await supa
        .from('site')
        .insert({
          'org_id': _org,
          'name': name.trim(),
          'address': _nullIfBlank(address),
          'contact_name': _nullIfBlank(contactName),
          'contact_phone': _nullIfBlank(contactPhone),
        })
        .select()
        .single();
    changes.bump();
    return Site.fromJson(row);
  }

  static Future<List<Loc>> allLocations({String? siteId}) async {
    var f = supa.from('location_view').select().eq('org_id', _org);
    if (siteId != null) f = f.eq('site_id', siteId);
    final rows = await f.order('full_path');
    return rows.map(Loc.fromJson).toList();
  }

  static Future<List<Loc>> children({required String siteId, String? parentId}) async {
    var f = supa.from('location_view').select().eq('site_id', siteId);
    f = parentId == null ? f.isFilter('parent_id', null) : f.eq('parent_id', parentId);
    final rows = await f.order('code').order('name');
    return rows.map(Loc.fromJson).toList();
  }

  static Future<Loc?> location(String id) async {
    final row = await supa.from('location_view').select().eq('id', id).maybeSingle();
    return row == null ? null : Loc.fromJson(row);
  }

  static Future<void> createLocation({
    required String siteId,
    String? parentId,
    required String name,
    String? code,
  }) async {
    // no parent → a new area in the site; parent = an area → a new spot in it
    if (parentId == null) {
      await supa.from('area').insert({
        'org_id': _org,
        'site_id': siteId,
        'name': name.trim(),
        'code': _nullIfBlank(code),
      });
    } else {
      await supa.from('spot').insert({
        'org_id': _org,
        'area_id': parentId,
        'name': name.trim(),
        'code': _nullIfBlank(code),
      });
    }
    changes.bump();
  }

  /// Area IDs start with A, spot IDs with P.
  static String _locTable(String id) => id.startsWith('A') ? 'area' : 'spot';

  static Future<void> updateLocation(String id, {required String name, String? code}) =>
      _update(_locTable(id), id, {'name': name.trim(), 'code': _nullIfBlank(code)});

  static Future<void> deleteLocation(String id) => _delete(_locTable(id), id);

  static Future<void> updateSite(
    String id, {
    required String name,
    String? address,
    String? contactName,
    String? contactPhone,
  }) => _update('site', id, {
    'name': name.trim(),
    'address': _nullIfBlank(address),
    'contact_name': _nullIfBlank(contactName),
    'contact_phone': _nullIfBlank(contactPhone),
  });

  /// Sites of any business the user belongs to (for the Contacts page of [orgId]).
  static Future<List<Site>> sitesOf(String orgId) async {
    final rows = await supa.from('site').select().eq('org_id', orgId).order('name');
    return rows.map(Site.fromJson).toList();
  }

  // ---------------------------------------------------------------- organization info (admins edit)
  /// [values] maps column → text (blank clears it). Name can't be blank.
  /// Caller refreshes the session afterwards (after leaving the edit screen: reloading the
  /// session while a page is popping made the router re-check routes mid-pop and keep it open).
  static Future<void> updateOrgInfo(String orgId, Map<String, String> values) async {
    await _update('org', orgId, {
      for (final e in values.entries) e.key: e.key == 'name' ? e.value.trim() : _nullIfBlank(e.value),
    });
  }

  /// Admin-only notes (null for everyone else: the database hides the row).
  static Future<String?> orgNotes(String orgId) async {
    final row = await supa.from('org_private').select('notes').eq('org_id', orgId).maybeSingle();
    return row?['notes'] as String?;
  }

  static Future<void> saveOrgNotes(String orgId, String notes) async {
    await supa.from('org_private').upsert({
      'org_id': orgId,
      'notes': _nullIfBlank(notes),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  static Future<void> deleteOrg(String orgId) async {
    await supa.rpc('delete_org', params: {'p_org': orgId});
    await session.reload();
  }

  static Future<void> deleteSite(String id) => _delete('site', id);

  // RLS turns a forbidden UPDATE/DELETE into "0 rows" instead of an error. Ask for the
  // affected ids back so the user hears "no permission" rather than a silent no-op.
  static Future<void> _update(String table, String id, Map<String, dynamic> values) async {
    final rows = await supa.from(table).update(values).eq('id', id).select('id');
    if (rows.isEmpty) {
      throw const PostgrestException(message: "You don't have permission to change that.", code: '42501');
    }
    changes.bump();
  }

  static Future<void> _delete(String table, String id) async {
    final rows = await supa.from(table).delete().eq('id', id).select('id');
    if (rows.isEmpty) {
      throw const PostgrestException(message: "You don't have permission to delete that.", code: '42501');
    }
    changes.bump();
  }

  /// Owners/admins rename the storage levels for their business (e.g. Aisle/Shelf).
  static Future<void> updateLabels({
    required String area,
    required String areas,
    required String spot,
    required String spots,
  }) async {
    await supa
        .from('org')
        .update({
          'area_label': area.trim(),
          'areas_label': areas.trim(),
          'spot_label': spot.trim(),
          'spots_label': spots.trim(),
        })
        .eq('id', _org);
    await session.reload();
  }

  // ---------------------------------------------------------------- items
  static Future<List<Item>> items({String query = ''}) async {
    final q = _clean(query);
    var f = supa.from('item').select().eq('org_id', _org).eq('archived', false);
    if (q.isNotEmpty) f = f.or('name.ilike.*$q*,sku.ilike.*$q*');
    final rows = await f.order('name').limit(500);
    return rows.map(Item.fromJson).toList();
  }

  static Future<Item?> item(String id) async {
    final row = await supa.from('item').select().eq('id', id).maybeSingle();
    return row == null ? null : Item.fromJson(row);
  }

  static Future<Item> createItem({
    required String name,
    String? sku,
    String unit = 'ea',
    String? description,
    int? reorderPoint,
  }) async {
    final row = await supa
        .from('item')
        .insert({
          'org_id': _org,
          'name': name.trim(),
          'sku': _nullIfBlank(sku),
          'unit': unit.trim().isEmpty ? 'ea' : unit.trim(),
          'description': _nullIfBlank(description),
          'reorder_point': reorderPoint,
        })
        .select()
        .single();
    changes.bump();
    return Item.fromJson(row);
  }

  static Future<void> updateItem(
    String id, {
    required String name,
    String? sku,
    String unit = 'ea',
    String? description,
    int? reorderPoint,
  }) => _update('item', id, {
    'name': name.trim(),
    'sku': _nullIfBlank(sku),
    'unit': unit.trim().isEmpty ? 'ea' : unit.trim(),
    'description': _nullIfBlank(description),
    'reorder_point': reorderPoint,
  });

  /// Blocked by the database while any stock of it remains; history keeps the name.
  static Future<void> deleteItem(String id) => _delete('item', id);

  static final _locId = RegExp(r'^[AP][0-9]+$');

  /// Only these image types are accepted (the storage bucket enforces the same list).
  static const photoTypes = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp'};

  static Future<void> setItemPhoto(String itemId, Uint8List bytes, String ext, String? mime) async {
    final type = photoTypes[ext.toLowerCase()];
    if (type == null) throw const StorageException('Unsupported photo type', statusCode: '415');
    if (bytes.length > 5 * 1024 * 1024) throw const StorageException('Photo too large', statusCode: '413');
    ext = ext.toLowerCase() == 'jpeg' ? 'jpg' : ext.toLowerCase();
    final path = '$_org/items/$itemId-${DateTime.now().millisecondsSinceEpoch}.$ext';
    await supa.storage
        .from('photos')
        .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type, upsert: false));
    await supa.from('item').update({'photo_path': path}).eq('id', itemId);
    changes.bump();
  }

  static Future<String?> photoUrl(String? path) async {
    if (path == null) return null;
    try {
      return await supa.storage.from('photos').createSignedUrl(path, 3600);
    } catch (e) {
      debugPrint('photo url failed: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------- members
  static Future<List<Member>> members() async {
    final rows = await supa.from('member').select().eq('org_id', _org).order('email');
    return rows.map(Member.fromJson).toList();
  }

  static Future<void> addMember(String email, String role) =>
      supa.rpc('add_member', params: {'p_org': _org, 'p_email': email.trim(), 'p_role': role});

  static Future<void> removeMember(String userId) =>
      supa.rpc('remove_member', params: {'p_org': _org, 'p_user': userId});

  /// Vendor only. Blank [adminEmail] makes the vendor the business's admin.
  static Future<String> createOrg(String name, {String? adminEmail}) async {
    final id = (await supa.rpc(
      'create_org',
      params: {
        'p_name': name.trim(),
        'p_admin_email': adminEmail == null || adminEmail.trim().isEmpty ? null : adminEmail.trim(),
      },
    )) as String;
    await session.reload();
    return id;
  }

  static String? _nullIfBlank(String? s) => s == null || s.trim().isEmpty ? null : s.trim();
}

/// Turns PostgREST / Postgres errors into something a warehouse worker can read.
String friendlyError(Object e) {
  if (e is PostgrestException) {
    if (e.code == '23505') return 'That already exists (duplicate SKU or name).';
    if (e.code == '23503') {
      return 'Can\'t delete: stock is still stored there (or in something inside it). Move or remove the stock first.';
    }
    if (e.code == '23514') return 'That entry is too long or not allowed.';
    if (e.code == '42501') {
      // our own functions raise readable 42501s ("only admins can …"); Postgres' raw ones are not
      final ours =
          e.message.startsWith('only ') || e.message.startsWith('your role') || e.message.startsWith('You don');
      return ours ? e.message : 'You don\'t have permission to do that.';
    }
    // P0001 = a message our database functions raise on purpose for people to read
    if (e.code == 'P0001') return e.message;
    // anything else could expose table/constraint names: log it, show something generic
    debugPrint('Unexpected database error ${e.code}: ${e.message}');
    return 'Something went wrong (code ${e.code}). Try again, or tell your manager.';
  }
  if (e is AuthException) return e.message;
  if (e is StorageException) {
    debugPrint('Storage error ${e.statusCode}: ${e.message}');
    return 'Upload failed. Photos must be JPEG, PNG or WebP and under 5 MB.';
  }
  debugPrint('Unexpected error: $e');
  return 'Something went wrong. Check your connection and try again.';
}
