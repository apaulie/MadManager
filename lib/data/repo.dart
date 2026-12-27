import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'changes.dart';
import 'models.dart';
import 'session.dart';

/// All database access for the current org. RLS on the server is the real guard;
/// the org_id filters here just keep queries scoped and indexed.
class Repo {
  /// Area IDs look like A12, spot IDs like P34.
  static final _locationIdPattern = RegExp(r'^[AP][0-9]+$');

  /// PostgREST filter strings treat these characters as syntax.
  static final _filterSyntaxCharacters = RegExp(r'[,()%*"\\]');

  static const _maxPhotoBytes = 5 * 1024 * 1024;

  /// Only these image types are accepted (the storage bucket enforces the same list).
  static const photoTypes = {
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
  };

  static String get _orgId => session.orgId;

  /// Strips filter syntax out of what the user typed.
  static String _cleanSearchText(String text) {
    return text.replaceAll(_filterSyntaxCharacters, ' ').trim();
  }

  // ---------------------------------------------------------------- find

  /// Every item (stocked or not) with its total and where it is.
  static Future<List<ItemSummary>> itemSummaries({
    String query = '',
    int limit = 300,
  }) async {
    final searchText = _cleanSearchText(query);

    var request = supa
        .from('item_stock_summary')
        .select()
        .eq('org_id', _orgId)
        .eq('archived', false);
    if (searchText.isNotEmpty) {
      request = request.or('name.ilike.*$searchText*,sku.ilike.*$searchText*');
    }

    final rows = await request.order('name').limit(limit);
    return rows.map(ItemSummary.fromJson).toList();
  }

  /// Aisles/shelves/bins whose name, code or path matches (for the Find dropdown).
  static Future<List<Loc>> searchLocations(String query, {int limit = 6}) async {
    final searchText = _cleanSearchText(query);
    if (searchText.isEmpty) {
      return [];
    }

    final rows = await supa
        .from('location_view')
        .select()
        .eq('org_id', _orgId)
        .or(
          'name.ilike.*$searchText*,'
          'code.ilike.*$searchText*,'
          'full_path.ilike.*$searchText*',
        )
        .order('full_path')
        .limit(limit);
    return rows.map(Loc.fromJson).toList();
  }

  // ---------------------------------------------------------------- stock

  static Future<List<StockRow>> stockAt(String locationId) async {
    final rows = await supa
        .from('stock_view')
        .select()
        .eq('location_id', locationId)
        .order('item_name');
    return rows.map(StockRow.fromJson).toList();
  }

  static Future<List<StockRow>> stockForItem(String itemId) async {
    final rows = await supa
        .from('stock_view')
        .select()
        .eq('item_id', itemId)
        .order('location_path');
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
    final movementId = await supa.rpc(
      'record_movement',
      params: {
        'p_org': _orgId,
        'p_item': itemId,
        'p_kind': kind,
        'p_qty': qty,
        'p_from': fromId,
        'p_to': toId,
        'p_note': note,
      },
    );
    changes.bump();
    return movementId as String;
  }

  static Future<List<MovementRow>> movements({
    String? itemId,
    String? locationId,
    int limit = 100,
  }) async {
    var request = supa.from('movement_view').select().eq('org_id', _orgId);

    if (itemId != null) {
      request = request.eq('item_id', itemId);
    }

    if (locationId != null) {
      // The id comes from the URL: only allow real spot/area ids into the filter string.
      if (!_locationIdPattern.hasMatch(locationId)) {
        return [];
      }
      request = request.or(
        'from_location_id.eq.$locationId,to_location_id.eq.$locationId',
      );
    }

    final rows = await request.order('created_at', ascending: false).limit(limit);
    return rows.map(MovementRow.fromJson).toList();
  }

  // ---------------------------------------------------------------- sites / locations

  static Future<List<Site>> sites() async {
    final rows = await supa.from('site').select().eq('org_id', _orgId).order('name');
    return rows.map(Site.fromJson).toList();
  }

  static Future<Site> createSite(
    String name,
    String? address, {
    String? contactName,
    String? contactPhone,
  }) async {
    final row = await supa
        .from('site')
        .insert({
          'org_id': _orgId,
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
    var request = supa.from('location_view').select().eq('org_id', _orgId);

    if (siteId != null) {
      request = request.eq('site_id', siteId);
    }

    final rows = await request.order('full_path');
    return rows.map(Loc.fromJson).toList();
  }

  static Future<List<Loc>> children({
    required String siteId,
    String? parentId,
  }) async {
    var request = supa.from('location_view').select().eq('site_id', siteId);

    if (parentId == null) {
      request = request.isFilter('parent_id', null);
    } else {
      request = request.eq('parent_id', parentId);
    }

    final rows = await request.order('code').order('name');
    return rows.map(Loc.fromJson).toList();
  }

  static Future<Loc?> location(String id) async {
    final row = await supa.from('location_view').select().eq('id', id).maybeSingle();
    if (row == null) {
      return null;
    }
    return Loc.fromJson(row);
  }

  static Future<void> createLocation({
    required String siteId,
    String? parentId,
    required String name,
    String? code,
  }) async {
    // No parent → a new area in the site; parent = an area → a new spot in it.
    if (parentId == null) {
      await supa.from('area').insert({
        'org_id': _orgId,
        'site_id': siteId,
        'name': name.trim(),
        'code': _nullIfBlank(code),
      });
    } else {
      await supa.from('spot').insert({
        'org_id': _orgId,
        'area_id': parentId,
        'name': name.trim(),
        'code': _nullIfBlank(code),
      });
    }
    changes.bump();
  }

  /// Area IDs start with A, spot IDs with P.
  static String _tableForLocation(String id) {
    if (id.startsWith('A')) {
      return 'area';
    }
    return 'spot';
  }

  static Future<void> updateLocation(
    String id, {
    required String name,
    String? code,
  }) {
    return _update(_tableForLocation(id), id, {
      'name': name.trim(),
      'code': _nullIfBlank(code),
    });
  }

  static Future<void> deleteLocation(String id) {
    return _delete(_tableForLocation(id), id);
  }

  static Future<void> updateSite(
    String id, {
    required String name,
    String? address,
    String? contactName,
    String? contactPhone,
  }) {
    return _update('site', id, {
      'name': name.trim(),
      'address': _nullIfBlank(address),
      'contact_name': _nullIfBlank(contactName),
      'contact_phone': _nullIfBlank(contactPhone),
    });
  }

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
    final columnValues = <String, String?>{};
    for (final entry in values.entries) {
      final column = entry.key;
      final text = entry.value;

      if (column == 'name') {
        columnValues[column] = text.trim();
      } else {
        columnValues[column] = _nullIfBlank(text);
      }
    }

    await _update('org', orgId, columnValues);
  }

  /// Admin-only notes (null for everyone else: the database hides the row).
  static Future<String?> orgNotes(String orgId) async {
    final row = await supa
        .from('org_private')
        .select('notes')
        .eq('org_id', orgId)
        .maybeSingle();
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
  static Future<void> _update(
    String table,
    String id,
    Map<String, dynamic> values,
  ) async {
    final changedRows = await supa.from(table).update(values).eq('id', id).select('id');
    if (changedRows.isEmpty) {
      throw const PostgrestException(
        message: "You don't have permission to change that.",
        code: '42501',
      );
    }
    changes.bump();
  }

  static Future<void> _delete(String table, String id) async {
    final deletedRows = await supa.from(table).delete().eq('id', id).select('id');
    if (deletedRows.isEmpty) {
      throw const PostgrestException(
        message: "You don't have permission to delete that.",
        code: '42501',
      );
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
        .eq('id', _orgId);
    await session.reload();
  }

  // ---------------------------------------------------------------- items

  static Future<List<Item>> items({String query = ''}) async {
    final searchText = _cleanSearchText(query);

    var request = supa
        .from('item')
        .select()
        .eq('org_id', _orgId)
        .eq('archived', false);
    if (searchText.isNotEmpty) {
      request = request.or('name.ilike.*$searchText*,sku.ilike.*$searchText*');
    }

    final rows = await request.order('name').limit(500);
    return rows.map(Item.fromJson).toList();
  }

  static Future<Item?> item(String id) async {
    final row = await supa.from('item').select().eq('id', id).maybeSingle();
    if (row == null) {
      return null;
    }
    return Item.fromJson(row);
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
          'org_id': _orgId,
          'name': name.trim(),
          'sku': _nullIfBlank(sku),
          'unit': _unitOrDefault(unit),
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
  }) {
    return _update('item', id, {
      'name': name.trim(),
      'sku': _nullIfBlank(sku),
      'unit': _unitOrDefault(unit),
      'description': _nullIfBlank(description),
      'reorder_point': reorderPoint,
    });
  }

  /// Blocked by the database while any stock of it remains; history keeps the name.
  static Future<void> deleteItem(String id) => _delete('item', id);

  static Future<void> setItemPhoto(
    String itemId,
    Uint8List bytes,
    String fileExtension,
    String? mimeType,
  ) async {
    final lowerCaseExtension = fileExtension.toLowerCase();

    final contentType = photoTypes[lowerCaseExtension];
    if (contentType == null) {
      throw const StorageException('Unsupported photo type', statusCode: '415');
    }

    if (bytes.length > _maxPhotoBytes) {
      throw const StorageException('Photo too large', statusCode: '413');
    }

    var savedExtension = lowerCaseExtension;
    if (savedExtension == 'jpeg') {
      savedExtension = 'jpg';
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final path = '$_orgId/items/$itemId-$timestamp.$savedExtension';

    await supa.storage
        .from('photos')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: false),
        );
    await supa.from('item').update({'photo_path': path}).eq('id', itemId);
    changes.bump();
  }

  static Future<String?> photoUrl(String? path) async {
    if (path == null) {
      return null;
    }

    try {
      return await supa.storage.from('photos').createSignedUrl(path, 3600);
    } catch (e) {
      debugPrint('photo url failed: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------- members

  static Future<List<Member>> members() async {
    final rows = await supa.from('member').select().eq('org_id', _orgId).order('email');
    return rows.map(Member.fromJson).toList();
  }

  static Future<void> addMember(String email, String role) {
    return supa.rpc(
      'add_member',
      params: {'p_org': _orgId, 'p_email': email.trim(), 'p_role': role},
    );
  }

  static Future<void> removeMember(String userId) {
    return supa.rpc(
      'remove_member',
      params: {'p_org': _orgId, 'p_user': userId},
    );
  }

  /// Vendor only. Blank [adminEmail] makes the vendor the business's admin.
  static Future<String> createOrg(String name, {String? adminEmail}) async {
    final result = await supa.rpc(
      'create_org',
      params: {
        'p_name': name.trim(),
        'p_admin_email': _nullIfBlank(adminEmail),
      },
    );
    final newOrgId = result as String;

    await session.reload();
    return newOrgId;
  }

  /// Trimmed text, or null when it is missing or only spaces.
  static String? _nullIfBlank(String? text) {
    if (text == null || text.trim().isEmpty) {
      return null;
    }
    return text.trim();
  }

  /// A blank unit means "each".
  static String _unitOrDefault(String unit) {
    if (unit.trim().isEmpty) {
      return 'ea';
    }
    return unit.trim();
  }
}

/// Turns PostgREST / Postgres errors into something a warehouse worker can read.
String friendlyError(Object error) {
  if (error is PostgrestException) {
    return _friendlyDatabaseError(error);
  }

  if (error is AuthException) {
    return error.message;
  }

  if (error is StorageException) {
    debugPrint('Storage error ${error.statusCode}: ${error.message}');
    return 'Upload failed. Photos must be JPEG, PNG or WebP and under 5 MB.';
  }

  debugPrint('Unexpected error: $error');
  return 'Something went wrong. Check your connection and try again.';
}

String _friendlyDatabaseError(PostgrestException error) {
  switch (error.code) {
    case '23505':
      return 'That already exists (duplicate SKU or name).';

    case '23503':
      return 'Can\'t delete: stock is still stored there (or in something inside it). '
          'Move or remove the stock first.';

    case '23514':
      return 'That entry is too long or not allowed.';

    case '42501':
      // Our own functions raise readable 42501s ("only admins can …"); Postgres' raw ones are not.
      final isOurOwnMessage =
          error.message.startsWith('only ') ||
          error.message.startsWith('your role') ||
          error.message.startsWith('You don');
      if (isOurOwnMessage) {
        return error.message;
      }
      return 'You don\'t have permission to do that.';

    case 'P0001':
      // A message our database functions raise on purpose for people to read.
      return error.message;
  }

  // Anything else could expose table/constraint names: log it, show something generic.
  debugPrint('Unexpected database error ${error.code}: ${error.message}');
  return 'Something went wrong (code ${error.code}). Try again, or tell your manager.';
}
