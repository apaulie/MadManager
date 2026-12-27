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
  if (kIsWeb) {
    MobileScannerPlatform.instance.setBarcodeLibraryScriptUrl(
      'vendor/zxing-library-0.23.0.min.js',
    );
  }

  if (Config.supabaseKey.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('Missing SUPABASE_KEY — see README (--dart-define).'),
          ),
        ),
      ),
    );
    return;
  }

  await Supabase.initialize(
    url: Config.supabaseUrl,
    publishableKey: Config.supabaseKey,
  );
  runApp(const MadManagerApp());
}

/// Pages shown before the user is signed in and inside a business.
const _gatePages = {'/splash', '/signin', '/setup'};

/// The gate page the user has to see right now, or null when they may go anywhere.
String? _requiredGatePage() {
  if (!session.ready) {
    return '/splash';
  }

  if (session.user == null) {
    return '/signin';
  }

  if (session.current == null) {
    return '/setup';
  }

  return null;
}

String? _redirect(BuildContext context, GoRouterState state) {
  final currentPath = state.matchedLocation;
  final gatePage = _requiredGatePage();

  if (gatePage != null) {
    // Remember a scanned deep link so we land there after signing in.
    final isDeepLink = !_gatePages.contains(currentPath) && currentPath != '/';
    if (isDeepLink) {
      session.pendingLocation = state.uri.toString();
    }

    if (currentPath == gatePage) {
      return null;
    }
    return gatePage;
  }

  // Signed in and inside a business: leave the gate pages for the saved link or home.
  if (_gatePages.contains(currentPath)) {
    final nextPath = session.pendingLocation ?? '/';
    session.pendingLocation = null;
    return nextPath;
  }

  return null;
}

final router = GoRouter(
  refreshListenable: session,
  initialLocation: '/',
  redirect: _redirect,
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
      builder: (_, state) => OrgInfoScreen(orgId: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/site/:id',
      builder: (_, state) => SiteScreen(siteId: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/l/:id',
      builder: (_, state) {
        final locationId = state.pathParameters['id']!;
        return LocationScreen(
          key: ValueKey(locationId),
          locationId: locationId,
        );
      },
    ),
    GoRoute(
      path: '/item/:id',
      builder: (_, state) {
        final itemId = state.pathParameters['id']!;
        return ItemScreen(
          key: ValueKey(itemId),
          itemId: itemId,
        );
      },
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
