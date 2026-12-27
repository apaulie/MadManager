MadManager: a Flutter (web + Android) inventory app on Supabase for small warehouses and storerooms — sites, areas and spots with QR labels, "where is X?" search, and a history of every stock change.

## Code style
- Declare private fields together at the top of the class.
- Make a value a field only if the object must remember it
  after the method ends.
- Use the smallest scope that lasts as long as the value is
  needed. Loop counters go in the loop; running totals go
  just outside it.
- Initialize with a real value at declaration or in the
  constructor. Avoid null placeholders; if unavoidable,
  comment why.
- Put blank lines between logical blocks and between methods.
- One statement per line. No dense one-liners or nested ternaries.
- Use descriptive variable and method names.
- Run the formatter and linter before calling a task done.

## Formatter and linter
- Format: `dart format .`
- Lint: `flutter analyze` (rules come from `analysis_options.yaml`, which includes `package:flutter_lints/flutter.yaml`).
- Tests: there is no `test/` folder yet. The end-to-end test in `integration_test/` runs against the local Supabase stack (`supabase start`):
  `flutter test integration_test -d linux --dart-define=SUPABASE_KEY=<local publishable key>`
