import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'session.dart';

/// One app-wide "data changed" signal.
///  * bumped by Repo after every local write (instant, no network round-trip), and
///  * bumped by ONE realtime channel per org when another device changes stock/movements.
/// Screens mix in [ReloadOnChange] and reload when it fires.
class DataChanges extends ChangeNotifier {
  RealtimeChannel? _ch;
  String? _org;
  Timer? _debounce;

  void bump() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), notifyListeners);
  }

  void watchOrg(String? orgId) {
    if (orgId == _org) return;
    final client = Supabase.instance.client;
    if (_ch != null) client.removeChannel(_ch!);
    _ch = null;
    _org = orgId;
    if (orgId == null) return;
    final ch = client.channel('org-$orgId');
    for (final table in ['stock', 'movement', 'item', 'area', 'spot', 'site']) {
      ch.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'org_id', value: orgId),
        callback: (_) => bump(),
      );
    }
    _ch = ch.subscribe();
  }
}

final changes = DataChanges();

/// Reload a screen whenever data changes. Implement [reload] with a BLOCK body:
///   void reload() { setState(() { future = load(); }); }
/// (an arrow `setState(() => future = …)` returns the Future and Flutter rejects it.)
mixin ReloadOnChange<T extends StatefulWidget> on State<T> {
  void reload();

  void _onChange() {
    if (mounted && session.current != null) reload(); // skip after sign-out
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
