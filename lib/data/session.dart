import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'changes.dart';
import 'models.dart';

SupabaseClient get supa => Supabase.instance.client;

/// Who is signed in and which organization they are working in.
class Session extends ChangeNotifier {
  // `late` because the listener calls methods on this object,
  // so it can only be set up in the constructor body, not in the declaration.
  late final StreamSubscription<AuthState> _authSubscription;

  Session() {
    _authSubscription = supa.auth.onAuthStateChange.listen(_onAuthStateChange);
  }

  bool ready = false;

  /// The last loading error, or null when the last load worked.
  String? error;

  List<Membership> memberships = [];

  /// MadManager vendor account: may create businesses.
  bool isPlatformAdmin = false;

  /// The business being worked in; null when signed out or not in any business yet.
  Membership? current;

  /// Deep link (e.g. a scanned bin) to open once sign-in finishes; null when there is none.
  String? pendingLocation;

  User? get user => supa.auth.currentUser;

  String get orgId => current!.orgId;

  void _onAuthStateChange(AuthState authState) {
    final event = authState.event;
    final isRelevant =
        event == AuthChangeEvent.initialSession ||
        event == AuthChangeEvent.signedIn ||
        event == AuthChangeEvent.signedOut;

    if (isRelevant) {
      reload();
    }
  }

  Future<void> reload() async {
    final signedInUser = user;

    if (signedInUser == null) {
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
          .select('role, org(*)')
          .eq('user_id', signedInUser.id);

      final loadedMemberships = rows.map(Membership.fromJson).toList();
      loadedMemberships.sort(
        (first, second) => first.orgName.compareTo(second.orgName),
      );
      memberships = loadedMemberships;

      final platformAdminResult = await supa.rpc('is_platform_admin');
      isPlatformAdmin = platformAdminResult == true;

      current = _membershipToKeepOpen();
      error = null;
    } catch (e) {
      error = '$e';
    }

    changes.watchOrg(current?.orgId);
    ready = true;
    notifyListeners();
  }

  /// Stay in the same business after a reload if we still belong to it,
  /// otherwise open the first one (or none).
  Membership? _membershipToKeepOpen() {
    final sameBusiness = memberships.where(
      (membership) => membership.orgId == current?.orgId,
    );

    if (sameBusiness.isNotEmpty) {
      return sameBusiness.first;
    }

    if (memberships.isEmpty) {
      return null;
    }

    return memberships.first;
  }

  void switchTo(Membership membership) {
    current = membership;
    changes.watchOrg(membership.orgId);
    notifyListeners();
  }

  @override
  void dispose() {
    _authSubscription.cancel();
    super.dispose();
  }
}

final session = Session();
