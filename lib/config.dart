import 'package:flutter/foundation.dart';

/// Build-time config. Pass with --dart-define (see README):
///   flutter run -d chrome --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=sb_publishable_...
class Config {
  /// Public URL of the hosted web app, if one was passed at build time (empty otherwise).
  static const _appUrlFromBuild = String.fromEnvironment('APP_URL');

  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'http://127.0.0.1:55321',
  );

  /// Publishable (client-safe) key: `sb_publishable_…`. NEVER the secret/service-role key.
  static const supabaseKey = String.fromEnvironment('SUPABASE_KEY');

  /// Public URL of the hosted web app. QR labels encode `<appUrl>/#/l/<locationId>`
  /// so a phone's normal camera opens the right bin. Defaults to the current origin on web.
  static String get appUrl {
    if (_appUrlFromBuild.isNotEmpty) {
      return _appUrlFromBuild;
    }

    if (kIsWeb) {
      return Uri.base.origin;
    }

    return 'https://madmanager.app';
  }

  static String locationLink(String locationId) => '$appUrl/#/l/$locationId';
}
