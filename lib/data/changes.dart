import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'session.dart';

/// One app-wide "data changed" signal.
///  * bumped by Repo after every local write (instant, no network round-trip), and
///  * bumped by ONE realtime channel per org when another device changes stock/movements.
/// Screens mix in [ReloadOnChange] and reload when it fires.
class DataChanges extends ChangeNotifier {
  /// The realtime channel for [_watchedOrgId]; null while no org is watched.
  RealtimeChannel? _channel;

  /// The org whose changes we listen to; null when signed out.
  String? _watchedOrgId;

  /// Waits a moment so a burst of changes causes one reload; null until the first bump.
  Timer? _debounceTimer;

  /// Tables whose changes should make screens reload.
  static const _watchedTables = ['stock', 'movement', 'item', 'area', 'spot', 'site'];

  void bump() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 250), notifyListeners);
  }

  void watchOrg(String? orgId) {
    if (orgId == _watchedOrgId) {
      return;
    }

    final client = Supabase.instance.client;

    final oldChannel = _channel;
    if (oldChannel != null) {
      client.removeChannel(oldChannel);
    }
    _channel = null;
    _watchedOrgId = orgId;

    if (orgId == null) {
      return;
    }

    final newChannel = client.channel('org-$orgId');
    for (final table in _watchedTables) {
      newChannel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'org_id',
          value: orgId,
        ),
        callback: (_) => bump(),
      );
    }
    _channel = newChannel.subscribe();
  }
}

final changes = DataChanges();

/// Reload a screen whenever data changes. Implement [reload] with a BLOCK body:
///   void reload() { setState(() { future = load(); }); }
/// (an arrow `setState(() => future = …)` returns the Future and Flutter rejects it.)
mixin ReloadOnChange<T extends StatefulWidget> on State<T> {
  void reload();

  void _onChange() {
    // Skip after sign-out: there is no business to load for.
    if (mounted && session.current != null) {
      reload();
    }
  }

  @override
  void initState() {
    super.initState();
    changes.addListener(_onChange);
  }

  @override
  void dispose() {
    changes.removeListener(_onChange);
    super.dispose();
  }
}
