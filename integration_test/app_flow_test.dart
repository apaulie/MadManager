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
  final client = Supabase.instance.client;

  if (client.auth.currentUser?.email != testEmail) {
    await client.auth.signOut();
    await client.auth.signInWithPassword(email: testEmail, password: testPassword);
  }

  final adminRows = await client.from('member').select('org_id').eq('role', 'admin');
  for (final row in adminRows) {
    await client.rpc('delete_org', params: {'p_org': row['org_id']});
  }

  debugPrint('cleanup: deleted ${adminRows.length} test business(es)');
}

/// Save a PNG of the current screen (only when SHOTS_DIR is set).
Future<void> saveScreenshot(WidgetTester tester, String name) async {
  if (shotsDir.isEmpty) {
    return;
  }

  await tester.pump(const Duration(milliseconds: 700));

  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  final image = await layer.toImage(Offset.zero & view.size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

  File('$shotsDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  debugPrint('SHOT $name');
}

/// Switch the signed-in account (app follows via its auth listener).
Future<void> signInAs(WidgetTester tester, String email) async {
  final auth = Supabase.instance.client.auth;

  if (auth.currentUser?.email != email) {
    await auth.signOut();
    await tester.pump(const Duration(milliseconds: 500));
    await auth.signInWithPassword(email: email, password: testPassword);
  }

  await session.reload();
  await pumpUntil(tester, find.text('Find'));
  await tester.pump(const Duration(seconds: 1));
}

/// The ⋮ button inside the card whose title is [title].
Finder optionsOf(String title) {
  final card = find.ancestor(of: find.text(title), matching: find.byType(Card)).first;
  return find.descendant(of: card, matching: find.byTooltip('Options'));
}

/// Every non-empty plain text on screen (for debugging a failed wait).
List<String> screenTexts() {
  final texts = find.byType(Text).evaluate().map((element) => (element.widget as Text).data ?? '');
  return texts.where((text) => text.isNotEmpty).toList();
}

Future<void> pumpUntil(WidgetTester tester, Finder finder, {int seconds = 15}) async {
  for (var i = 0; i < seconds * 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }

  debugPrint('SCREEN: ${screenTexts()}');
  throw TestFailure('timed out waiting for $finder');
}

/// Soft check: record a problem instead of stopping, so one run reports everything.
Future<void> check(WidgetTester tester, Finder finder, String what, {int seconds = 6}) async {
  try {
    await pumpUntil(tester, finder, seconds: seconds);
    debugPrint('OK   $what');
  } on TestFailure {
    problems.add(what);
    debugPrint('FAIL $what');
  }
}

void checkAbsent(Finder finder, String what) {
  if (finder.evaluate().isEmpty) {
    debugPrint('OK   $what');
  } else {
    problems.add(what);
    debugPrint('FAIL $what');
  }
}

Future<void> tapText(WidgetTester tester, String text) async {
  await pumpUntil(tester, find.text(text));

  final isOffScreen = find.text(text).last.hitTestable().evaluate().isEmpty;
  if (isOffScreen) {
    await tester.ensureVisible(find.text(text).last);
    await tester.pump(const Duration(milliseconds: 300));
  }

  await tester.tap(find.text(text).last);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> fillField(WidgetTester tester, String label, String value) async {
  final textField = find.ancestor(of: find.text(label), matching: find.byType(TextField));

  await pumpUntil(tester, textField);
  await tester.ensureVisible(textField.last);
  await tester.pump();
  await tester.enterText(textField.last, value);
  await tester.pump();
}

/// Open a DropdownMenu by its label and pick an entry.
Future<void> chooseFromDropdown(
  WidgetTester tester,
  String dropdownLabel,
  String entry, {
  int? index,
}) async {
  final dropdownFields = find.ancestor(
    of: find.text(dropdownLabel),
    matching: find.byType(TextField),
  );
  await pumpUntil(tester, dropdownFields);

  final field = index == null ? dropdownFields.last : dropdownFields.at(index);
  final entryCountBefore = find.text(entry).evaluate().length;

  bool menuIsOpen() => find.text(entry).evaluate().length > entryCountBefore;

  // DropdownMenu closes when its scroll view moves, so only scroll when actually off-screen.
  if (field.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(field);
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (var attempt = 1; ; attempt++) {
    await tester.tap(field);

    for (var i = 0; i < 5 && !menuIsOpen(); i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    if (menuIsOpen()) {
      break;
    }

    debugPrint('NOTE $dropdownLabel menu did not open on tap $attempt; screen: ${screenTexts()}');
    if (attempt == 3) {
      throw TestFailure('$dropdownLabel menu never showed "$entry"');
    }
  }

  await tester.tap(find.text(entry).last);
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> tapButton(WidgetTester tester, String label) async {
  final button = find.widgetWithText(FilledButton, label);

  await tester.ensureVisible(button.last);
  await tester.pump();
  await tester.tap(button.last);
}

Future<void> goBack(WidgetTester tester) async {
  await tester.pageBack();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> tapTooltip(WidgetTester tester, String tooltip) async {
  await pumpUntil(tester, find.byTooltip(tooltip));
  await tester.tap(find.byTooltip(tooltip).last);
  await tester.pump(const Duration(milliseconds: 500));
}

/// Close an open popup menu (Escape isn't always delivered; tap the barrier if needed).
Future<void> closeMenu(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pump(const Duration(milliseconds: 400));

  final intMenuOpen = find.byType(PopupMenuItem<int>).evaluate().isNotEmpty;
  final stringMenuOpen = find.byType(PopupMenuItem<String>).evaluate().isNotEmpty;
  if (intMenuOpen || stringMenuOpen) {
    await tester.tapAt(const Offset(8, 600));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// Open the ☰ menu and pick [entry].
Future<void> openMenuEntry(WidgetTester tester, String entry) async {
  await tapTooltip(tester, 'Menu');
  await tapText(tester, entry);
}

Future<void> addLocation(WidgetTester tester, String button, String name, String code) async {
  await tapTooltip(tester, button);
  await fillField(tester, 'Name *', name);
  await fillField(tester, 'Label code', code);
  await tapText(tester, 'Save');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('core flow: places → items → find → record (aisle→shelf) → activity', (tester) async {
    // phone-sized screen (also makes screenshots look like a phone)
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // The host may be in dark mode.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await app.main();
    await tester.pump(const Duration(seconds: 2));
    final auth = Supabase.instance.client.auth;
    if (auth.currentUser != null) {
      await auth.signOut();
    }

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
    await fillField(tester, 'Business name', 'E2E test (auto-deleted)');
    await tapText(tester, 'Create');
    await pumpUntil(tester, find.text('Find'));

    // ---- places: Warehouse → Aisle B → Shelf 3 + Shelf 4
    await tapText(tester, 'Places');
    await tapTooltip(tester, 'Add site');
    await fillField(tester, 'Name *', 'Warehouse');
    await tapText(tester, 'Save');
    await check(
      tester,
      find.text('Warehouse'),
      '#1 new site appears in Places without manual refresh',
    );
    await tapText(tester, 'Warehouse');
    await addLocation(tester, 'Add area', 'Aisle B', 'B');
    await check(tester, find.text('B · Aisle B'), 'new area appears on the site page');
    await tapText(tester, 'B · Aisle B');
    await check(tester, find.byTooltip('Add spot'), '#3 area page offers the + Add spot button');
    checkAbsent(find.text('Put item here'), '#3 area page does NOT offer "Put item here"');
    await addLocation(tester, 'Add spot', 'Shelf 3', 'B-03');
    await addLocation(tester, 'Add spot', 'Shelf 4', 'B-04');
    await check(tester, find.text('B-04 · Shelf 4'), 'spots appear inside the area');
    await goBack(tester);
    await goBack(tester);

    // ---- items: add one → list shows it
    await tapText(tester, 'Items');
    await tester.tap(find.byTooltip('New item'));
    await tester.pump(const Duration(milliseconds: 400));
    await fillField(tester, 'Name *', 'Folding table');
    await tapText(tester, 'Save');
    await pumpUntil(tester, find.text('Not stocked anywhere'));
    await goBack(tester);
    await check(tester, find.text('Folding table'), '#4 items list shows the new item');

    // ---- find: unstocked item is listed
    await tapText(tester, 'Find');
    await check(tester, find.text('Folding table'), '#1 Find lists the new (unstocked) item');

    // ---- find dropdown
    await tapText(tester, 'Where is… (item, SKU, bin code)');
    await tester.enterText(find.byType(TextField).last, 'fold');
    await check(
      tester,
      find.text('MATCHING ITEMS'),
      '#2 Find search shows a dropdown of matching items',
    );
    await tester.enterText(find.byType(TextField).last, 'B-03');
    await check(tester, find.text('MATCHING PLACES'), '#2 Find dropdown also matches bin codes');
    await tester.tap(find.text('B-03 · Shelf 3').last);
    await tester.pump(const Duration(milliseconds: 600));
    await check(tester, find.text('Put item here'), 'tapping a place suggestion opens the shelf');
    await goBack(tester);

    // ---- record: Add 5 → aisle → shelf dropdown
    await tapText(tester, 'Record');
    await chooseFromDropdown(tester, 'Item', 'Folding table');
    await chooseFromDropdown(tester, 'Area', 'B · Aisle B');
    await chooseFromDropdown(tester, 'Spot', 'B-03 · Shelf 3');
    await fillField(tester, 'Quantity', '5');
    await saveScreenshot(tester, '04-record-sheet');
    await tapButton(tester, 'Add');
    await tester.pump(const Duration(seconds: 1));
    await check(
      tester,
      find.text('Warehouse › Aisle B › Shelf 3 — 5 ea', findRichText: true),
      '#6 add via area→spot; Find shows where it is',
    );

    // ---- record: Move 2 → "take from" only offers stocked places
    await tapText(tester, 'Record');
    await tapText(tester, 'Move');
    await chooseFromDropdown(tester, 'Item', 'Folding table');
    await chooseFromDropdown(tester, 'Area', 'B · Aisle B', index: 0); // Take from
    await check(
      tester,
      find.text('5 ea available'),
      '#6 take-from auto-picks the only stocked spot and shows qty',
    );
    await chooseFromDropdown(tester, 'Area', 'B · Aisle B', index: 1); // Move to
    await chooseFromDropdown(tester, 'Spot', 'B-04 · Shelf 4', index: 1);
    await fillField(tester, 'Quantity', '2');
    await tapButton(tester, 'Move');
    await tester.pump(const Duration(seconds: 1));
    await check(
      tester,
      find.text('Warehouse › Aisle B › Shelf 4 — 2 ea', findRichText: true),
      'move splits stock across spots',
    );

    // ---- activity
    await tapText(tester, 'Activity');
    await check(tester, find.textContaining('+5 ea'), '#5 Activity shows the add');
    await check(
      tester,
      find.textContaining('2 ea: Warehouse › Aisle B › Shelf 3 → Warehouse › Aisle B › Shelf 4'),
      '#5 Activity shows the move',
    );

    await saveScreenshot(tester, '05-activity');

    // ---- screenshots of the main screens
    await tapText(tester, 'Find');
    await saveScreenshot(tester, '01-find-light');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await saveScreenshot(tester, '02-find-dark');
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tapText(tester, 'Places');
    await saveScreenshot(tester, '03-places');
    await tapText(tester, 'Warehouse');
    await tapText(tester, 'B · Aisle B');
    await tapText(tester, 'B-03 · Shelf 3');
    await saveScreenshot(tester, '06-spot');
    await goBack(tester);
    await goBack(tester);
    await goBack(tester);

    // ---- admin edits via the ⋮ menu
    await tapText(tester, 'Items');
    await pumpUntil(tester, optionsOf('Folding table'));
    await tester.tap(optionsOf('Folding table'));
    await tester.pump(const Duration(milliseconds: 500));
    await check(tester, find.text('Delete item'), 'admin item menu offers Delete');
    await saveScreenshot(tester, '07-item-menu-admin');
    await tapText(tester, 'Edit item');
    await fillField(tester, 'Name *', 'Folding table XL');
    await tapText(tester, 'Save');
    await check(tester, find.text('Folding table XL'), 'edit item renames it');

    await tapText(tester, 'Places');
    await pumpUntil(tester, optionsOf('Warehouse'));
    await tester.tap(optionsOf('Warehouse'));
    await tester.pump(const Duration(milliseconds: 500));
    await tapText(tester, 'Edit site');
    await fillField(tester, 'Name *', 'Warehouse 2');
    await fillField(tester, 'Site manager', 'Wally Warehouse');
    await fillField(tester, 'Manager phone', '555-0199');
    await tapText(tester, 'Save');
    await check(tester, find.text('Warehouse 2'), 'edit site renames it');
    await tapText(tester, 'Find');
    await check(
      tester,
      find.text('Warehouse 2 › Aisle B › Shelf 3 — 3 ea', findRichText: true),
      'site rename flows through to Find paths',
    );

    // delete: blocked while stock remains, allowed when empty
    await tapText(tester, 'Places');
    await pumpUntil(tester, optionsOf('Warehouse 2'));
    await tester.tap(optionsOf('Warehouse 2'));
    await tester.pump(const Duration(milliseconds: 500));
    await tapText(tester, 'Delete site');
    await tapButton(tester, 'Delete');
    await check(
      tester,
      find.textContaining("Can't delete"),
      'deleting a site holding stock is refused with a clear message',
    );
    await tapText(tester, 'Items');
    await tester.tap(find.byTooltip('New item'));
    await tester.pump(const Duration(milliseconds: 400));
    await fillField(tester, 'Name *', 'Temp item');
    await tapText(tester, 'Save');
    await pumpUntil(tester, find.text('Not stocked anywhere'));
    await goBack(tester);
    await pumpUntil(tester, optionsOf('Temp item'));
    await tester.tap(optionsOf('Temp item'));
    await tester.pump(const Duration(milliseconds: 500));
    await tapText(tester, 'Delete item');
    await tapButton(tester, 'Delete');
    await tester.pump(const Duration(seconds: 1));
    checkAbsent(find.text('Temp item'), 'delete item removes it');
    await tapText(tester, 'Places');
    await pumpUntil(tester, find.byTooltip('Add site'));
    await saveScreenshot(tester, '10-places-circle-add');

    // ---- organization info (admin) → shared with everyone via Contacts
    await tapText(tester, 'Find');
    await openMenuEntry(tester, 'Organization info');
    await fillField(tester, 'Phone', '555-0100');
    await fillField(tester, 'Contact name', 'Pat Lead');
    await fillField(tester, 'Contact title', 'Operations manager');
    await fillField(tester, 'Contact phone', '555-0101');
    await tester.scrollUntilVisible(
      find.text('Notes'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await fillField(tester, 'Notes', 'Gate code 1234 (admin note)');
    await saveScreenshot(tester, '11-org-info-form');
    await tapButton(tester, 'Save');
    await check(tester, find.text('Organization info saved'), 'admin saves organization info');
    await pumpUntil(tester, find.text('Find'));

    // ---- role checks: Viewer sees no ⋮ menus and no add/record buttons
    await Repo.addMember(staffEmail, 'viewer');
    await signInAs(tester, staffEmail);
    await check(tester, find.textContaining('Viewer ·'), 'viewer signed in');
    await tapTooltip(tester, 'Menu');
    checkAbsent(find.text('Organization info'), 'viewer: no Organization info in the menu');
    checkAbsent(find.text('Manage organizations'), 'viewer: no Manage organizations');
    await tapText(tester, 'Contacts');
    await check(tester, find.text('Pat Lead'), 'viewer sees the main contact');
    await check(tester, find.text('555-0101'), 'viewer sees the main contact phone');
    await check(tester, find.text('Wally Warehouse'), 'viewer sees the site manager');
    await check(tester, find.text('555-0199'), 'viewer sees the site manager phone');
    checkAbsent(find.textContaining('Gate code'), 'viewer does not see admin notes');
    await saveScreenshot(tester, '12-contacts-viewer');
    await goBack(tester);
    await pumpUntil(tester, find.text('Folding table XL'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Find');
    checkAbsent(find.text('Record'), 'viewer: no Record button');
    await saveScreenshot(tester, '08-find-viewer');
    await tapText(tester, 'Places');
    await pumpUntil(tester, find.text('Warehouse 2'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Places');
    checkAbsent(find.byTooltip('Add site'), 'viewer: no + Add site');
    await tapText(tester, 'Items');
    await pumpUntil(tester, find.text('Folding table XL'));
    checkAbsent(find.byTooltip('Options'), 'viewer: no ⋮ menus on Items');
    checkAbsent(find.byTooltip('New item'), 'viewer: no New item');

    // ---- role checks: User can edit items but not delete them or touch places
    await signInAs(tester, testEmail);
    await Repo.addMember(staffEmail, 'user');
    await signInAs(tester, staffEmail);
    await check(tester, find.textContaining('User ·'), 'user signed in');
    await check(tester, find.text('Record'), 'user: has Record button');
    await tapText(tester, 'Items');
    await pumpUntil(tester, optionsOf('Folding table XL'));
    await tester.tap(optionsOf('Folding table XL'));
    await tester.pump(const Duration(milliseconds: 500));
    await check(tester, find.text('Edit item'), 'user: item menu offers Edit');
    checkAbsent(find.text('Delete item'), 'user: item menu has no Delete');
    await saveScreenshot(tester, '09-item-menu-user');
    await closeMenu(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tapText(tester, 'Places');
    await pumpUntil(tester, find.text('Warehouse 2'));
    checkAbsent(find.byTooltip('Options'), 'user: no ⋮ menus on sites');
    checkAbsent(find.byTooltip('Add site'), 'user: no + Add site');

    // ---- Manage organizations: only for admins of 2+ businesses; Open really switches
    await signInAs(tester, testEmail);
    await tapTooltip(tester, 'Menu');
    checkAbsent(
      find.text('Manage organizations'),
      'admin of one business: no Manage organizations',
    );
    await closeMenu(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await Repo.createOrg('E2E second (auto-deleted)');
    await tester.pump(const Duration(seconds: 1));
    await openMenuEntry(tester, 'Manage organizations');
    await check(
      tester,
      find.text('E2E second (auto-deleted)'),
      'manage page lists the second business',
    );
    await saveScreenshot(tester, '13-manage-orgs');
    await tester.tap(optionsOf('E2E second (auto-deleted)'));
    await tester.pump(const Duration(milliseconds: 500));
    await tapText(tester, 'Open');
    await check(tester, find.textContaining('Admin ·'), 'back on home after Open');
    await check(
      tester,
      find.text('E2E second (auto-deleted)'),
      'Open switches the app to that business',
    );

    // ---- non-admin in 2 businesses: same page, read-only "Switch organization"
    await Repo.addMember(staffEmail, 'viewer'); // into the second business (now open)
    await signInAs(tester, staffEmail); // staff = User in the first, Viewer in the second
    await openMenuEntry(tester, 'Switch organization');
    await check(
      tester,
      find.text('Switch organization'),
      'non-admin gets the read-only Switch organization page',
    );
    await pumpUntil(tester, optionsOf('E2E test (auto-deleted)'));
    await tester.tap(optionsOf('E2E test (auto-deleted)'));
    await tester.pump(const Duration(milliseconds: 500));
    await check(tester, find.text('Open'), 'non-admin card menu offers Open');
    checkAbsent(find.text('Edit info'), 'non-admin card menu has no Edit info');
    checkAbsent(find.text('Delete organization'), 'non-admin card menu has no Delete');
    await saveScreenshot(tester, '14-switch-org-nonadmin');
    await tapText(tester, 'Open');
    await check(
      tester,
      find.textContaining('User ·'),
      'switching changes business and role (now User)',
    );
    await check(
      tester,
      find.text('E2E test (auto-deleted)'),
      'non-admin Open switches the business',
    );

    debugPrint('PROBLEMS: $problems');
    expect(problems, isEmpty);
  });
}
