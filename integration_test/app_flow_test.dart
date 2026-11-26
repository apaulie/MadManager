// End-to-end flow against the LOCAL Supabase stack (supabase start).
// Run:  flutter test integration_test -d linux --dart-define=SUPABASE_KEY=sb_publishable_...
//
// Data hygiene: uses fixed accounts (e2e@ = admin, e2e-staff@ = viewer/user role checks) and
// deletes the test business before and after every run (delete_org), so runs leave no data.
//
// Screenshots: add --dart-define=SHOTS_DIR=/abs/path to save PNGs of key screens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:madmanager/data/session.dart';
import 'package:madmanager/data/repo.dart';
import 'package:madmanager/main.dart' as app;
import 'package:supabase_flutter/supabase_flutter.dart';

final problems = <String>[];
const testEmail = 'e2e@madmanager.test';
const staffEmail = 'e2e-staff@madmanager.test';
const testPassword = 'e2e-pass-123';
const shotsDir = String.fromEnvironment('SHOTS_DIR');

/// Delete every business the test admin account belongs to.
Future<void> deleteTestOrgs() async {
  final c = Supabase.instance.client;
  if (c.auth.currentUser?.email != testEmail) {
    await c.auth.signOut();
    await c.auth.signInWithPassword(email: testEmail, password: testPassword);
  }
  final rows = await c.from('member').select('org_id').eq('role', 'admin');
  for (final r in rows) {
    await c.rpc('delete_org', params: {'p_org': r['org_id']});
  }
  debugPrint('cleanup: deleted ${rows.length} test business(es)');
}

/// Save a PNG of the current screen (only when SHOTS_DIR is set).
Future<void> snap(WidgetTester t, String name) async {
  if (shotsDir.isEmpty) return;
  await t.pump(const Duration(milliseconds: 700));
  final view = t.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  final image = await layer.toImage(Offset.zero & view.size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File('$shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  debugPrint('SHOT $name');
}

/// Switch the signed-in account (app follows via its auth listener).
Future<void> signInAs(WidgetTester t, String email) async {
  final auth = Supabase.instance.client.auth;
  if (auth.currentUser?.email != email) {
    await auth.signOut();
    await t.pump(const Duration(milliseconds: 500));
    await auth.signInWithPassword(email: email, password: testPassword);
  }
  await session.reload();
  await pumpUntil(t, find.text('Find'));
  await t.pump(const Duration(seconds: 1));
}

/// The ⋮ button inside the card whose title is [title].
Finder optionsOf(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(Card)).first,
  matching: find.byTooltip('Options'),
);

List<String> screenTexts() =>
    find.byType(Text).evaluate().map((e) => (e.widget as Text).data ?? '').where((x) => x.isNotEmpty).toList();

Future<void> pumpUntil(WidgetTester t, Finder f, {int seconds = 15}) async {
  for (var i = 0; i < seconds * 5; i++) {
    await t.pump(const Duration(milliseconds: 200));
    if (f.evaluate().isNotEmpty) return;
  }
  debugPrint('SCREEN: ${screenTexts()}');
  throw TestFailure('timed out waiting for $f');
}

/// Soft check: record a problem instead of stopping, so one run reports everything.
Future<void> check(WidgetTester t, Finder f, String what, {int seconds = 6}) async {
  try {
    await pumpUntil(t, f, seconds: seconds);
    debugPrint('OK   $what');
  } on TestFailure {
    problems.add(what);
    debugPrint('FAIL $what');
  }
}

void checkAbsent(Finder f, String what) {
  if (f.evaluate().isEmpty) {
    debugPrint('OK   $what');
  } else {
    problems.add(what);
    debugPrint('FAIL $what');
  }
}

Future<void> tapText(WidgetTester t, String text) async {
  await pumpUntil(t, find.text(text));
  if (find.text(text).last.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(find.text(text).last);
    await t.pump(const Duration(milliseconds: 300));
  }
  await t.tap(find.text(text).last);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> fill(WidgetTester t, String label, String value) async {
  final f = find.ancestor(of: find.text(label), matching: find.byType(TextField));
  await pumpUntil(t, f);
  await t.ensureVisible(f.last);
  await t.pump();
  await t.enterText(f.last, value);
  await t.pump();
}

/// Open a DropdownMenu by its label and pick an entry.
Future<void> choose(WidgetTester t, String dropdownLabel, String entry, {int? index}) async {
  final menu = find.ancestor(of: find.text(dropdownLabel), matching: find.byType(TextField));
  await pumpUntil(t, menu);
  final field = index == null ? menu.last : menu.at(index);
  final before = find.text(entry).evaluate().length;
  // DropdownMenu closes when its scroll view moves, so only scroll when actually off-screen.
  if (field.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(field);
    await t.pump(const Duration(milliseconds: 300));
  }
  for (var attempt = 1; ; attempt++) {
    await t.tap(field);
    for (var i = 0; i < 5 && find.text(entry).evaluate().length <= before; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    if (find.text(entry).evaluate().length > before) break;
    debugPrint('NOTE $dropdownLabel menu did not open on tap $attempt; screen: ${screenTexts()}');
    if (attempt == 3) throw TestFailure('$dropdownLabel menu never showed "$entry"');
  }
  await t.tap(find.text(entry).last);
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> tapButton(WidgetTester t, String label) async {
  final b = find.widgetWithText(FilledButton, label);
  await t.ensureVisible(b.last);
  await t.pump();
  await t.tap(b.last);
}

Future<void> back(WidgetTester t) async {
  await t.pageBack();
  await t.pump(const Duration(milliseconds: 600));
}

Future<void> tapTooltip(WidgetTester t, String tooltip) async {
  await pumpUntil(t, find.byTooltip(tooltip));
  await t.tap(find.byTooltip(tooltip).last);
  await t.pump(const Duration(milliseconds: 500));
}

/// Close an open popup menu (Escape isn't always delivered; tap the barrier if needed).
Future<void> closeMenu(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pump(const Duration(milliseconds: 400));
  if (find.byType(PopupMenuItem<int>).evaluate().isNotEmpty || find.byType(PopupMenuItem<String>).evaluate().isNotEmpty) {
    await t.tapAt(const Offset(8, 600));
    await t.pump(const Duration(milliseconds: 400));
  }
}

/// Open the ☰ menu and pick [entry].
Future<void> menu(WidgetTester t, String entry) async {
  await tapTooltip(t, 'Menu');
  await tapText(t, entry);
}

Future<void> addLocation(WidgetTester t, String button, String name, String code) async {
  await tapTooltip(t, button);
  await fill(t, 'Name *', name);
  await fill(t, 'Label code', code);
  await tapText(t, 'Save');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('core flow: places → items → find → record (aisle→shelf) → activity', (t) async {
    // phone-sized screen (also makes screenshots look like a phone)
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light; // the host may be in dark mode
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await app.main();
    await t.pump(const Duration(seconds: 2));
    final auth = Supabase.instance.client.auth;
    if (auth.currentUser != null) await auth.signOut();

    // fixed second account for the role checks (created once, reused)
    try {
      await auth.signInWithPassword(email: staffEmail, password: testPassword);
    } on AuthException {
      await auth.signUp(email: staffEmail, password: testPassword);
    }
    await auth.signOut();

    // fixed test account: sign in, or create it the first time
    try {
      await auth.signInWithPassword(email: testEmail, password: testPassword);
    } on AuthException {
      await auth.signUp(email: testEmail, password: testPassword);
    }
    addTearDown(deleteTestOrgs); // runs even if a step below fails
    await deleteTestOrgs(); // leftovers from a crashed run
    await session.reload();

    // ---- create the test business through the UI
    await fill(t, 'Business name', 'E2E test (auto-deleted)');
    await tapText(t, 'Create');
    await pumpUntil(t, find.text('Find'));

    // ---- places: Warehouse → Aisle B → Shelf 3 + Shelf 4
    await tapText(t, 'Places');
    await tapTooltip(t, 'Add site');
    await fill(t, 'Name *', 'Warehouse');
    await tapText(t, 'Save');
    await check(t, find.text('Warehouse'), '#1 new site appears in Places without manual refresh');
    await tapText(t, 'Warehouse');
    await addLocation(t, 'Add area', 'Aisle B', 'B');
    await check(t, find.text('B · Aisle B'), 'new area appears on the site page');
    await tapText(t, 'B · Aisle B');
    await check(t, find.byTooltip('Add spot'), '#3 area page offers the + Add spot button');
    checkAbsent(find.text('Put item here'), '#3 area page does NOT offer "Put item here"');
    await addLocation(t, 'Add spot', 'Shelf 3', 'B-03');
    await addLocation(t, 'Add spot', 'Shelf 4', 'B-04');
    await check(t, find.text('B-04 · Shelf 4'), 'spots appear inside the area');
    await back(t);
    await back(t);

    // ---- items: add one → list shows it
    await tapText(t, 'Items');
    await t.tap(find.byTooltip('New item'));
    await t.pump(const Duration(milliseconds: 400));
    await fill(t, 'Name *', 'Folding table');
    await tapText(t, 'Save');
    await pumpUntil(t, find.text('Not stocked anywhere'));
    await back(t);
    await check(t, find.text('Folding table'), '#4 items list shows the new item');

    // ---- find: unstocked item is listed
    await tapText(t, 'Find');
    await check(t, find.text('Folding table'), '#1 Find lists the new (unstocked) item');

    // ---- find dropdown
    await tapText(t, 'Where is… (item, SKU, bin code)');
    await t.enterText(find.byType(TextField).last, 'fold');
    await check(t, find.text('MATCHING ITEMS'), '#2 Find search shows a dropdown of matching items');
    await t.enterText(find.byType(TextField).last, 'B-03');
    await check(t, find.text('MATCHING PLACES'), '#2 Find dropdown also matches bin codes');
    await t.tap(find.text('B-03 · Shelf 3').last);
    await t.pump(const Duration(milliseconds: 600));
    await check(t, find.text('Put item here'), 'tapping a place suggestion opens the shelf');
    await back(t);

    // ---- record: Add 5 → aisle → shelf dropdown
    await tapText(t, 'Record');
    await choose(t, 'Item', 'Folding table');
    await choose(t, 'Area', 'B · Aisle B');
    await choose(t, 'Spot', 'B-03 · Shelf 3');
    await fill(t, 'Quantity', '5');
    await snap(t, '04-record-sheet');
    await tapButton(t, 'Add');
    await t.pump(const Duration(seconds: 1));
    await check(
      t,
      find.text('Warehouse › Aisle B › Shelf 3 — 5 ea', findRichText: true),
      '#6 add via area→spot; Find shows where it is',
    );

    // ---- record: Move 2 → "take from" only offers stocked places
    await tapText(t, 'Record');
    await tapText(t, 'Move');
    await choose(t, 'Item', 'Folding table');
    await choose(t, 'Area', 'B · Aisle B', index: 0); // Take from
    await check(t, find.text('5 ea available'), '#6 take-from auto-picks the only stocked spot and shows qty');
    await choose(t, 'Area', 'B · Aisle B', index: 1); // Move to
    await choose(t, 'Spot', 'B-04 · Shelf 4', index: 1);
    await fill(t, 'Quantity', '2');
    await tapButton(t, 'Move');
    await t.pump(const Duration(seconds: 1));
    await check(
      t,
      find.text('Warehouse › Aisle B › Shelf 4 — 2 ea', findRichText: true),
      'move splits stock across spots',
    );

    // ---- activity
    await tapText(t, 'Activity');
    await check(t, find.textContaining('+5 ea'), '#5 Activity shows the add');
    await check(
      t,
      find.textContaining('2 ea: Warehouse › Aisle B › Shelf 3 → Warehouse › Aisle B › Shelf 4'),
      '#5 Activity shows the move',
    );

    await snap(t, '05-activity');

    // ---- screenshots of the main screens
    await tapText(t, 'Find');
    await snap(t, '01-find-light');
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await snap(t, '02-find-dark');
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tapText(t, 'Places');
    await snap(t, '03-places');
    await tapText(t, 'Warehouse');
    await tapText(t, 'B · Aisle B');
    await tapText(t, 'B-03 · Shelf 3');
    await snap(t, '06-spot');
    await back(t);
    await back(t);
    await back(t);

    // ---- admin edits via the ⋮ menu
    await tapText(t, 'Items');
    await pumpUntil(t, optionsOf('Folding table'));
    await t.tap(optionsOf('Folding table'));
    await t.pump(const Duration(milliseconds: 500));
    await check(t, find.text('Delete item'), 'admin item menu offers Delete');
    await snap(t, '07-item-menu-admin');
    await tapText(t, 'Edit item');
    await fill(t, 'Name *', 'Folding table XL');
    await tapText(t, 'Save');
    await check(t, find.text('Folding table XL'), 'edit item renames it');

    await tapText(t, 'Places');
    await pumpUntil(t, optionsOf('Warehouse'));
    await t.tap(optionsOf('Warehouse'));
    await t.pump(const Duration(milliseconds: 500));
    await tapText(t, 'Edit site');
    await fill(t, 'Name *', 'Warehouse 2');
    await fill(t, 'Site manager', 'Wally Warehouse');
    await fill(t, 'Manager phone', '555-0199');
    await tapText(t, 'Save');
    await check(t, find.text('Warehouse 2'), 'edit site renames it');
    await tapText(t, 'Find');
    await check(
      t,
      find.text('Warehouse 2 › Aisle B › Shelf 3 — 3 ea', findRichText: true),
      'site rename flows through to Find paths',
    );

    // delete: blocked while stock remains, allowed when empty
    await tapText(t, 'Places');
    await pumpUntil(t, optionsOf('Warehouse 2'));
    await t.tap(optionsOf('Warehouse 2'));
    await t.pump(const Duration(milliseconds: 500));
    await tapText(t, 'Delete site');
    await tapButton(t, 'Delete');
    await check(
      t,
      find.textContaining("Can't delete"),
      'deleting a site holding stock is refused with a clear message',
    );
    await tapText(t, 'Items');
    await t.tap(find.byTooltip('New item'));
    await t.pump(const Duration(milliseconds: 400));
    await fill(t, 'Name *', 'Temp item');
    await tapText(t, 'Save');
    await pumpUntil(t, find.text('Not stocked anywhere'));
    await back(t);
    await pumpUntil(t, optionsOf('Temp item'));
    await t.tap(optionsOf('Temp item'));
    await t.pump(const Duration(milliseconds: 500));
    await tapText(t, 'Delete item');
    await tapButton(t, 'Delete');
    await t.pump(const Duration(seconds: 1));
    checkAbsent(find.text('Temp item'), 'delete item removes it');
    await tapText(t, 'Places');
    await pumpUntil(t, find.byTooltip('Add site'));
    await snap(t, '10-places-circle-add');

    // ---- organization info (admin) → shared with everyone via Contacts
    await tapText(t, 'Find');
    await menu(t, 'Organization info');
    await fill(t, 'Phone', '555-0100');
    await fill(t, 'Contact name', 'Pat Lead');
    await fill(t, 'Contact title', 'Operations manager');
    await fill(t, 'Contact phone', '555-0101');
    await t.scrollUntilVisible(find.text('Notes'), 300, scrollable: find.byType(Scrollable).last);
    await fill(t, 'Notes', 'Gate code 1234 (admin note)');
    await snap(t, '11-org-info-form');
    await tapButton(t, 'Save');
    await check(t, find.text('Organization info saved'), 'admin saves organization info');
    await pumpUntil(t, find.text('Find'));

    // ---- role checks: Viewer sees no ⋮ menus and no add/record buttons
    await Repo.addMember(staffEmail, 'viewer');
    await signInAs(t, staffEmail);
    await check(t, find.textContaining('Viewer ·'), 'viewer signed in');
    await tapTooltip(t, 'Menu');
    checkAbsent(find.text('Organization info'), 'viewer: no Organization info in the menu');
    checkAbsent(find.text('Manage organizations'), 'viewer: no Manage organizations');
    await tapText(t, 'Contacts');
    await check(t, find.text('Pat Lead'), 'viewer sees the main contact');
    await check(t, find.text('555-0101'), 'viewer sees the main contact phone');
    await check(t, find.text('Wally Warehouse'), 'viewer sees the site manager');
    await check(t, find.text('555-0199'), 'viewer sees the site manager phone');
    checkAbsent(find.textContaining('Gate code'), 'viewer does not see admin notes');
    await snap(t, '12-contacts-viewer');
    await back(t);
    await pumpUntil(t, find.text('Folding table XL'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Find');
    checkAbsent(find.text('Record'), 'viewer: no Record button');
    await snap(t, '08-find-viewer');
    await tapText(t, 'Places');
    await pumpUntil(t, find.text('Warehouse 2'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Places');
    checkAbsent(find.byTooltip('Add site'), 'viewer: no + Add site');
    await tapText(t, 'Items');
    await pumpUntil(t, find.text('Folding table XL'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Items');
    checkAbsent(find.byTooltip('New item'), 'viewer: no New item');

    // ---- role checks: User can edit items but not delete them or touch places
    await signInAs(t, testEmail);
    await Repo.addMember(staffEmail, 'user');
    await signInAs(t, staffEmail);
    await check(t, find.textContaining('User ·'), 'user signed in');
    await check(t, find.text('Record'), 'user: has Record button');
    await tapText(t, 'Items');
    await pumpUntil(t, optionsOf('Folding table XL'));
    await t.tap(optionsOf('Folding table XL'));
    await t.pump(const Duration(milliseconds: 500));
    await check(t, find.text('Edit item'), 'user: item menu offers Edit');
    checkAbsent(find.text('Delete item'), 'user: item menu has no Delete');
    await snap(t, '09-item-menu-user');
    await closeMenu(t);
    await t.pump(const Duration(milliseconds: 500));
    await tapText(t, 'Places');
    await pumpUntil(t, find.text('Warehouse 2'));
    checkAbsent(find.byTooltip('Options'), 'user: no ⋮ menus on sites');
    checkAbsent(find.byTooltip('Add site'), 'user: no + Add site');

    // ---- Manage organizations: only for admins of 2+ businesses; Open really switches
    await signInAs(t, testEmail);
    await tapTooltip(t, 'Menu');
    checkAbsent(find.text('Manage organizations'), 'admin of one business: no Manage organizations');
    await closeMenu(t);
    await t.pump(const Duration(milliseconds: 400));
    await Repo.createOrg('E2E second (auto-deleted)');
    await t.pump(const Duration(seconds: 1));
    await menu(t, 'Manage organizations');
    await check(t, find.text('E2E second (auto-deleted)'), 'manage page lists the second business');
    await snap(t, '13-manage-orgs');
    await t.tap(optionsOf('E2E second (auto-deleted)'));
    await t.pump(const Duration(milliseconds: 500));
    await tapText(t, 'Open');
    await check(t, find.textContaining('Admin ·'), 'back on home after Open');
    await check(t, find.text('E2E second (auto-deleted)'), 'Open switches the app to that business');

    // ---- non-admin in 2 businesses: same page, read-only "Switch organization"
    await Repo.addMember(staffEmail, 'viewer'); // into the second business (now open)
    await signInAs(t, staffEmail); // staff = User in the first, Viewer in the second
    await menu(t, 'Switch organization');
    await check(t, find.text('Switch organization'), 'non-admin gets the read-only Switch organization page');
    await pumpUntil(t, optionsOf('E2E test (auto-deleted)'));
    await t.tap(optionsOf('E2E test (auto-deleted)'));
    await t.pump(const Duration(milliseconds: 500));
    await check(t, find.text('Open'), 'non-admin card menu offers Open');
    checkAbsent(find.text('Edit info'), 'non-admin card menu has no Edit info');
    checkAbsent(find.text('Delete organization'), 'non-admin card menu has no Delete');
    await snap(t, '14-switch-org-nonadmin');
    await tapText(t, 'Open');
    await check(t, find.textContaining('User ·'), 'switching changes business and role (now User)');
    await check(t, find.text('E2E test (auto-deleted)'), 'non-admin Open switches the business');

    debugPrint('PROBLEMS: $problems');
    expect(problems, isEmpty);
  });
}
