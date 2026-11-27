import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'data/session.dart';
import 'screens/auth_screens.dart';
import 'screens/home_screen.dart';
import 'screens/item_screen.dart';
import 'screens/org_screens.dart';
import 'screens/place_screens.dart';
import 'screens/scan_and_team.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The web QR scanner normally downloads its decoder from unpkg.com, which our
  // Content-Security-Policy blocks. Serve the same pinned version from our own origin.
  if (kIsWeb) MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl('vendor/zxing-library-0.23.0.min.js');
  if (Config.supabaseKey.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('Missing SUPABASE_KEY — see README (--dart-define).'))),
      ),
    );
    return;
  }
  await Supabase.initialize(url: Config.supabaseUrl, publishableKey: Config.supabaseKey);
  runApp(const MadManagerApp());
}

const _gatePages = {'/splash', '/signin', '/setup'};

final router = GoRouter(
  refreshListenable: session,
  initialLocation: '/',
  redirect: (context, state) {
    final at = state.matchedLocation;
    String? gate;
    if (!session.ready) {
      gate = '/splash';
    } else if (session.user == null) {
      gate = '/signin';
    } else if (session.current == null) {
      gate = '/setup';
    }
    if (gate != null) {
      // remember a scanned deep link so we land there after signing in
      if (!_gatePages.contains(at) && at != '/') session.pendingLocation = state.uri.toString();
      return at == gate ? null : gate;
    }
    if (_gatePages.contains(at)) {
      final next = session.pendingLocation ?? '/';
      session.pendingLocation = null;
      return next;
    }
    return null;
  },
  routes: [
    GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
    GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
    GoRoute(path: '/signin', builder: (_, _) => const SignInScreen()),
    GoRoute(path: '/setup', builder: (_, _) => const SetupScreen()),
    GoRoute(path: '/scan', builder: (_, _) => const ScanScreen()),
    GoRoute(path: '/team', builder: (_, _) => const TeamScreen()),
    GoRoute(path: '/contacts', builder: (_, _) => const ContactsScreen()),
    GoRoute(path: '/orgs', builder: (_, _) => const ManageOrgsScreen()),
    GoRoute(
      path: '/org/:id',
      builder: (_, s) => OrgInfoScreen(orgId: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/site/:id',
      builder: (_, s) => SiteScreen(siteId: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/l/:id',
      builder: (_, s) => LocationScreen(key: ValueKey(s.pathParameters['id']), locationId: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/item/:id',
      builder: (_, s) => ItemScreen(key: ValueKey(s.pathParameters['id']), itemId: s.pathParameters['id']!),
    ),
  ],
);

class MadManagerApp extends StatelessWidget {
  const MadManagerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'MadManager',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
    );
  }
}
