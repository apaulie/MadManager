import 'package:flutter/material.dart';

import '../data/repo.dart';

void toast(BuildContext context, String msg) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

void showError(BuildContext context, Object e) {
  debugPrint('MadManager error: $e');
  toast(context, friendlyError(e));
}

String ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

/// FutureBuilder with consistent loading / error / empty states and pull-to-refresh.
class Loader<T> extends StatelessWidget {
  const Loader({super.key, required this.future, required this.builder, this.onRefresh, this.isEmpty, this.empty});

  final Future<T> future;
  final Widget Function(BuildContext, T) builder;
  final Future<void> Function()? onRefresh;
  final bool Function(T)? isEmpty;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(friendlyError(snap.error!), textAlign: TextAlign.center),
            ),
          );
        }
        final data = snap.data as T;
        final child = (isEmpty?.call(data) ?? false)
            ? ListView(
                children: [Padding(padding: const EdgeInsets.all(32), child: empty)],
              )
            : builder(context, data);
        return onRefresh == null ? child : RefreshIndicator(onRefresh: onRefresh!, child: child);
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
      const SizedBox(height: 12),
      Text(text, textAlign: TextAlign.center),
    ],
  );
}

/// Searchable pick-one dialog (items, locations…).
Future<T?> pickFrom<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required String Function(T) label,
  String Function(T)? subtitle,
}) {
  return showDialog<T>(
    context: context,
    builder: (context) {
      var filter = '';
      return StatefulBuilder(
        builder: (context, setState) {
          final shown = options
              .where((o) => '${label(o)} ${subtitle?.call(o) ?? ''}'.toLowerCase().contains(filter.toLowerCase()))
              .toList();
          return AlertDialog(
            title: Text(title),
            contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            content: SizedBox(
              width: 420,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Filter'),
                    onChanged: (v) => setState(() => filter = v),
                  ),
                  Expanded(
                    child: shown.isEmpty
                        ? const Center(child: Text('Nothing matches'))
                        : ListView.builder(
                            itemCount: shown.length,
                            itemBuilder: (_, i) => ListTile(
                              title: Text(label(shown[i])),
                              subtitle: subtitle == null ? null : Text(subtitle(shown[i])),
                              onTap: () => Navigator.pop(context, shown[i]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
          );
        },
      );
    },
  );
}

/// Simple multi-field text prompt. Returns values keyed by field label, or null if cancelled.
Future<Map<String, String>?> promptFields(
  BuildContext context, {
  required String title,
  required List<String> fields,
  Set<String> required = const {},
  Map<String, String> hints = const {},
  Set<String> numeric = const {},
  String submit = 'Save',
}) {
  final ctrls = {for (final f in fields) f: TextEditingController()};
  final key = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Form(
        key: key,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in fields)
                TextFormField(
                  controller: ctrls[f],
                  autofocus: f == fields.first,
                  keyboardType: numeric.contains(f) ? TextInputType.number : null,
                  decoration: InputDecoration(labelText: required.contains(f) ? '$f *' : f, hintText: hints[f]),
                  validator: (v) {
                    if (required.contains(f) && (v == null || v.trim().isEmpty)) return 'Required';
                    if (numeric.contains(f) && v != null && v.trim().isNotEmpty && int.tryParse(v.trim()) == null) {
                      return 'Whole number';
                    }
                    return null;
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (key.currentState!.validate()) {
              Navigator.pop(context, {for (final f in fields) f: ctrls[f]!.text.trim()});
            }
          },
          child: Text(submit),
        ),
      ],
    ),
  );
}
