// End-to-end flow against the LOCAL Supabase stack (supabase start).
// Run:  flutter test integration_test -d linux --dart-define=SUPABASE_KEY=sb_publishable_...
//
// Data hygiene: uses ONE fixed account (e2e@madmanager.test) and deletes its business
// before and after every run (delete_org), so runs never pile up test data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:madmanager/data/session.dart';
import 'package:madmanager/main.dart' as app;
import 'package:supabase_flutter/supabase_flutter.dart';

final problems = <String>[];
const testEmail = 'e2e@madmanager.test';
const testPassword = 'e2e-pass-123';

/// Delete every business the test account belongs to.
Future<void> deleteTestOrgs() async {
  final c = Supabase.instance.client;
  if (c.auth.currentUser?.email != testEmail) return;
  final rows = await c.from('member').select('org_id').eq('role', 'admin');
  for (final r in rows) {
    await c.rpc('delete_org', params: {'p_org': r['org_id']});
  }
  debugPrint('cleanup: deleted ${rows.length} test business(es)');
}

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

Future<void> addLocation(WidgetTester t, String button, String name, String code) async {
  await tapText(t, button);
  await fill(t, 'Name *', name);
  await fill(t, 'Label code', code);
  await tapText(t, 'Save');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('core flow: places → items → find → record (aisle→shelf) → activity', (t) async {
    await app.main();
    await t.pump(const Duration(seconds: 2));
    final auth = Supabase.instance.client.auth;
    if (auth.currentUser != null) await auth.signOut();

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
    await tapText(t, 'Add site');
    await fill(t, 'Name *', 'Warehouse');
    await tapText(t, 'Save');
    await check(t, find.text('Warehouse'), '#1 new site appears in Places without manual refresh');
    await tapText(t, 'Warehouse');
    await addLocation(t, 'Add area', 'Aisle B', 'B');
    await check(t, find.text('B · Aisle B'), 'new area appears on the site page');
    await tapText(t, 'B · Aisle B');
    await check(t, find.text('Add spot'), '#3 area page offers "Add spot"');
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
    await check(t, find.text('Matching items'), '#2 Find search shows a dropdown of matching items');
    await t.enterText(find.byType(TextField).last, 'B-03');
    await check(t, find.text('Matching places'), '#2 Find dropdown also matches bin codes');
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
    await tapButton(t, 'Add');
    await t.pump(const Duration(seconds: 1));
    await check(t, find.text('Warehouse › Aisle B › Shelf 3: 5'), '#6 add via area→spot; Find shows where it is');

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
    await check(t, find.text('Warehouse › Aisle B › Shelf 3: 3\nWarehouse › Aisle B › Shelf 4: 2'), 'move splits stock across spots');

    // ---- activity
    await tapText(t, 'Activity');
    await check(t, find.textContaining('+5 ea'), '#5 Activity shows the add');
    await check(t, find.textContaining('2 ea: Warehouse › Aisle B › Shelf 3 → Warehouse › Aisle B › Shelf 4'), '#5 Activity shows the move');

    debugPrint('PROBLEMS: $problems');
    expect(problems, isEmpty);
  });
}
