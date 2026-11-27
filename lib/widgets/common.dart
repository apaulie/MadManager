import 'package:flutter/material.dart';

import 'package:url_launcher/url_launcher.dart';

import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';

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

// ---------------------------------------------------------------------------- row building blocks

/// One entry in a row's ⋮ menu. Build the list per role; an empty list = no menu at all.
class RowAction {
  const RowAction(this.label, this.icon, this.run, {this.destructive = false});
  final String label;
  final IconData icon;
  final Future<void> Function() run;
  final bool destructive;
}

/// The ⋮ "Options" menu. Renders nothing when the user's role allows no actions.
class RowMenu extends StatelessWidget {
  const RowMenu(this.actions, {super.key, this.color});
  final List<RowAction> actions;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final err = Theme.of(context).colorScheme.error;
    return PopupMenuButton<int>(
      tooltip: 'Options',
      icon: Icon(Icons.more_vert, size: 30, color: color),
      onSelected: (i) => actions[i].run(),
      itemBuilder: (_) => [
        for (var i = 0; i < actions.length; i++) ...[
          if (actions[i].destructive && i > 0 && !actions[i - 1].destructive) const PopupMenuDivider(),
          PopupMenuItem<int>(
            value: i,
            height: 54,
            child: Row(
              children: [
                Icon(actions[i].icon, size: 24, color: actions[i].destructive ? err : null),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(actions[i].label, style: TextStyle(color: actions[i].destructive ? err : null)),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A list row as a bold card: tinted icon tile, big title, optional trailing badge, ⋮ menu.
class RowCard extends StatelessWidget {
  const RowCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.actions = const [],
    this.iconColor,
    this.titleWidget,
    this.body,
  });

  final IconData icon;
  final String title;
  final Widget? titleWidget;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final List<RowAction> actions;
  final Color? iconColor;

  /// Extra content under the title (used instead of / after [subtitle]).
  final Widget? body;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final c = iconColor ?? s.primary;
    return Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 2, 10),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: c, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleWidget ??
                        Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.2)),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: s.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                    ?body,
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              if (actions.isNotEmpty) RowMenu(actions) else const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
  }
}

/// THE "create a new thing in this list" button: a yellow circle +, always in the list's header.
/// (The floating button is reserved for the main stock action: Record / Put item here.)
class AddButton extends StatelessWidget {
  const AddButton({super.key, required this.tooltip, required this.onPressed, this.icon = Icons.add});
  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => IconButton.filled(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      backgroundColor: MM.safety,
      foregroundColor: MM.ink,
      minimumSize: const Size(56, 56),
      elevation: 2,
      shadowColor: Colors.black54,
    ),
    icon: Icon(icon, size: 30),
  );
}

/// A contact detail. Phones open the dialer, emails the mail app, websites the browser.
class ContactLine extends StatelessWidget {
  const ContactLine({super.key, required this.icon, required this.label, required this.value, this.kind});
  final IconData icon;
  final String label;
  final String value;

  /// 'tel', 'mailto' or 'web' to make it tappable.
  final String? kind;

  Uri? get _uri => switch (kind) {
    'tel' => Uri(scheme: 'tel', path: value.replaceAll(RegExp(r'[^0-9+]'), '')),
    'mailto' => Uri(scheme: 'mailto', path: value),
    'web' => _webUri(value),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final uri = _uri;
    return ListTile(
      leading: Icon(icon, size: 28),
      title: Text(value),
      subtitle: Text(label),
      trailing: uri == null
          ? null
          : Icon(
              kind == 'tel' ? Icons.call : (kind == 'mailto' ? Icons.mail_outline : Icons.open_in_new),
              color: s.primary,
            ),
      onTap: uri == null
          ? null
          : () async {
              if (!await launchUrl(uri) && context.mounted) toast(context, 'Could not open $value');
            },
    );
  }
}

/// Only real web links: http(s) with a host. Anything else (javascript:, file:, custom schemes) is not tappable.
Uri? _webUri(String v) {
  final u = Uri.tryParse(v.contains('://') ? v : 'https://$v');
  return u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.isNotEmpty ? u : null;
}

/// Big, readable quantity pill. Red when [low].
class QtyBadge extends StatelessWidget {
  const QtyBadge(this.qty, this.unit, {super.key, this.low = false});
  final int qty;
  final String unit;
  final bool low;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final bg = low ? s.error : s.primary;
    final fg = low ? s.onError : s.onPrimary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(22)),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$qty',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: fg),
            ),
            if (unit.isNotEmpty)
              TextSpan(
                text: ' $unit',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg),
              ),
          ],
        ),
      ),
    );
  }
}

/// Small red "LOW" tag for titles.
class LowTag extends StatelessWidget {
  const LowTag({super.key});
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: MM.remove, borderRadius: BorderRadius.circular(6)),
    child: const Text(
      'LOW',
      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
    ),
  );
}

/// Bold all-caps section label.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 18, 12, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.1,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Ask before deleting. Returns true when confirmed.
Future<bool> confirmDelete(BuildContext context, {required String title, required String message}) async {
  final err = Theme.of(context).colorScheme.error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: Icon(Icons.delete_forever, color: err, size: 40),
      title: Text(title),
      content: Text(message, style: const TextStyle(fontSize: 16)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: err, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return ok == true;
}

// ---------------------------------------------------------------------------- loading + empty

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
        if (session.current == null) return const SizedBox.shrink(); // signed out while loading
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
      Icon(icon, size: 64, color: Theme.of(context).colorScheme.outline),
      const SizedBox(height: 14),
      Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------- dialogs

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

/// Multi-field text prompt (also used for editing: pass [initial]).
/// Returns values keyed by field label, or null if cancelled.
Future<Map<String, String>?> promptFields(
  BuildContext context, {
  required String title,
  required List<String> fields,
  Set<String> required = const {},
  Map<String, String> hints = const {},
  Map<String, String?> initial = const {},
  Set<String> numeric = const {},
  String submit = 'Save',
}) {
  final ctrls = {for (final f in fields) f: TextEditingController(text: initial[f] ?? '')};
  final key = GlobalKey<FormState>();
  return showDialog<Map<String, String>>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Form(
        key: key,
        child: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in fields)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextFormField(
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
                  ),
              ],
            ),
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
