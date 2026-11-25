import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'changes.dart';
import 'models.dart';

SupabaseClient get supa => Supabase.instance.client;

/// Who is signed in and which organization they are working in.
class Session extends ChangeNotifier {
  Session() {
    _sub = supa.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.initialSession ||
          s.event == AuthChangeEvent.signedIn ||
          s.event == AuthChangeEvent.signedOut) {
        reload();
      }
    });
  }

  late final StreamSubscription<AuthState> _sub;

  bool ready = false;
  String? error;
  List<Membership> memberships = [];

  /// MadManager vendor account: may create businesses.
  bool isPlatformAdmin = false;
  Membership? current;

  /// Deep link (e.g. a scanned bin) to open once sign-in finishes.
  String? pendingLocation;

  User? get user => supa.auth.currentUser;
  String get orgId => current!.orgId;

  Future<void> reload() async {
    final u = user;
    if (u == null) {
      memberships = [];
      current = null;
      isPlatformAdmin = false;
      changes.watchOrg(null);
      ready = true;
      notifyListeners();
      return;
    }
    try {
      final rows = await supa
          .from('member')
          .select('role, org(id, name, area_label, areas_label, spot_label, spots_label)')
          .eq('user_id', u.id);
      memberships = rows.map(Membership.fromJson).toList()..sort((a, b) => a.orgName.compareTo(b.orgName));
      isPlatformAdmin = (await supa.rpc('is_platform_admin')) == true;
      final keep = memberships.where((m) => m.orgId == current?.orgId);
      current = keep.isNotEmpty ? keep.first : (memberships.isEmpty ? null : memberships.first);
      error = null;
    } catch (e) {
      error = '$e';
    }
    changes.watchOrg(current?.orgId);
    ready = true;
    notifyListeners();
  }

  void switchTo(Membership m) {
    current = m;
    changes.watchOrg(m.orgId);
    notifyListeners();
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

final session = Session();
