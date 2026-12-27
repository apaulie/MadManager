import 'package:flutter/material.dart';

import 'package:url_launcher/url_launcher.dart';

import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

void showError(BuildContext context, Object error) {
  debugPrint('MadManager error: $error');
  toast(context, friendlyError(error));
}

/// "just now", "5m ago", "3h ago", "12d ago", or the date for anything older.
String ago(DateTime time) {
  final elapsed = DateTime.now().difference(time);

  if (elapsed.inMinutes < 1) {
    return 'just now';
  }
  if (elapsed.inHours < 1) {
    return '${elapsed.inMinutes}m ago';
  }
  if (elapsed.inDays < 1) {
    return '${elapsed.inHours}h ago';
  }
  if (elapsed.inDays < 30) {
    return '${elapsed.inDays}d ago';
  }

  final month = time.month.toString().padLeft(2, '0');
  final day = time.day.toString().padLeft(2, '0');
  return '${time.year}-$month-$day';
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
    if (actions.isEmpty) {
      return const SizedBox.shrink();
    }

    final errorColor = Theme.of(context).colorScheme.error;

    return PopupMenuButton<int>(
      tooltip: 'Options',
      icon: Icon(Icons.more_vert, size: 30, color: color),
      onSelected: (index) => actions[index].run(),
      itemBuilder: (_) => _buildMenuEntries(errorColor),
    );
  }

  /// One menu entry per action, with a divider before the first destructive one.
  List<PopupMenuEntry<int>> _buildMenuEntries(Color errorColor) {
    final entries = <PopupMenuEntry<int>>[];

    for (var i = 0; i < actions.length; i++) {
      final action = actions[i];

      final startsDestructiveGroup = action.destructive && i > 0 && !actions[i - 1].destructive;
      if (startsDestructiveGroup) {
        entries.add(const PopupMenuDivider());
      }

      final Color? actionColor = action.destructive ? errorColor : null;
      entries.add(
        PopupMenuItem<int>(
          value: i,
          height: 54,
          child: Row(
            children: [
              Icon(action.icon, size: 24, color: actionColor),
              const SizedBox(width: 14),
              Flexible(
                child: Text(action.label, style: TextStyle(color: actionColor)),
              ),
            ],
          ),
        ),
      );
    }

    return entries;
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
    final colorScheme = Theme.of(context).colorScheme;
    final tileColor = iconColor ?? colorScheme.primary;
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;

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
                decoration: BoxDecoration(
                  color: tileColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: tileColor, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleWidget ??
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                          ),
                        ),
                    if (hasSubtitle) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: colorScheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                    ?body,
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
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
  const AddButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon = Icons.add,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return IconButton.filled(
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
}

/// A contact detail. Phones open the dialer, emails the mail app, websites the browser.
class ContactLine extends StatelessWidget {
  const ContactLine({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.kind,
  });

  final IconData icon;
  final String label;
  final String value;

  /// 'tel', 'mailto' or 'web' to make it tappable; null for plain text.
  final String? kind;

  Uri? get _uri => switch (kind) {
    'tel' => Uri(scheme: 'tel', path: value.replaceAll(RegExp(r'[^0-9+]'), '')),
    'mailto' => Uri(scheme: 'mailto', path: value),
    'web' => _webUri(value),
    _ => null,
  };

  IconData get _openIcon => switch (kind) {
    'tel' => Icons.call,
    'mailto' => Icons.mail_outline,
    _ => Icons.open_in_new,
  };

  Future<void> _open(BuildContext context, Uri uri) async {
    final opened = await launchUrl(uri);
    if (!opened && context.mounted) {
      toast(context, 'Could not open $value');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final uri = _uri;

    return ListTile(
      leading: Icon(icon, size: 28),
      title: Text(value),
      subtitle: Text(label),
      trailing: uri == null ? null : Icon(_openIcon, color: colorScheme.primary),
      onTap: uri == null ? null : () => _open(context, uri),
    );
  }
}

/// Only real web links: http(s) with a host. Anything else (javascript:, file:, custom schemes) is not tappable.
Uri? _webUri(String text) {
  final textWithScheme = text.contains('://') ? text : 'https://$text';

  final parsed = Uri.tryParse(textWithScheme);
  if (parsed == null) {
    return null;
  }

  final isWebScheme = parsed.scheme == 'https' || parsed.scheme == 'http';
  if (!isWebScheme || parsed.host.isEmpty) {
    return null;
  }

  return parsed;
}

/// Big, readable quantity pill. Red when [low].
class QtyBadge extends StatelessWidget {
  const QtyBadge(this.qty, this.unit, {super.key, this.low = false});

  final int qty;
  final String unit;
  final bool low;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor = low ? colorScheme.error : colorScheme.primary;
    final textColor = low ? colorScheme.onError : colorScheme.onPrimary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$qty',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: textColor),
            ),
            if (unit.isNotEmpty)
              TextSpan(
                text: ' $unit',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textColor),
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
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: MM.remove,
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Text(
        'LOW',
        style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900),
      ),
    );
  }
}

/// Bold all-caps section label.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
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
}

/// Ask before deleting. Returns true when confirmed.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final errorColor = Theme.of(context).colorScheme.error;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: Icon(Icons.delete_forever, color: errorColor, size: 40),
      title: Text(title),
      content: Text(message, style: const TextStyle(fontSize: 16)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: errorColor,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );

  return confirmed == true;
}

// ---------------------------------------------------------------------------- loading + empty

/// FutureBuilder with consistent loading / error / empty states and pull-to-refresh.
class Loader<T> extends StatelessWidget {
  const Loader({
    super.key,
    required this.future,
    required this.builder,
    this.onRefresh,
    this.isEmpty,
    this.empty,
  });

  final Future<T> future;
  final Widget Function(BuildContext, T) builder;
  final Future<void> Function()? onRefresh;
  final bool Function(T)? isEmpty;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }

        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(friendlyError(snapshot.error!), textAlign: TextAlign.center),
            ),
          );
        }

        // Signed out while loading.
        if (session.current == null) {
          return const SizedBox.shrink();
        }

        final data = snapshot.data as T;
        final dataIsEmpty = isEmpty?.call(data) ?? false;

        final Widget content;
        if (dataIsEmpty) {
          content = ListView(
            children: [
              Padding(padding: const EdgeInsets.all(32), child: empty),
            ],
          );
        } else {
          content = builder(context, data);
        }

        final refresh = onRefresh;
        if (refresh == null) {
          return content;
        }
        return RefreshIndicator(onRefresh: refresh, child: content);
      },
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Column(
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
      var filterText = '';

      bool matchesFilter(T option) {
        final searchable = '${label(option)} ${subtitle?.call(option) ?? ''}';
        return searchable.toLowerCase().contains(filterText.toLowerCase());
      }

      return StatefulBuilder(
        builder: (context, setDialogState) {
          final shownOptions = options.where(matchesFilter).toList();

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
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Filter',
                    ),
                    onChanged: (text) => setDialogState(() {
                      filterText = text;
                    }),
                  ),
                  Expanded(
                    child: shownOptions.isEmpty
                        ? const Center(child: Text('Nothing matches'))
                        : ListView.builder(
                            itemCount: shownOptions.length,
                            itemBuilder: (_, i) => ListTile(
                              title: Text(label(shownOptions[i])),
                              subtitle: subtitle == null ? null : Text(subtitle(shownOptions[i])),
                              onTap: () => Navigator.pop(context, shownOptions[i]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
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
  final controllers = {
    for (final field in fields) field: TextEditingController(text: initial[field] ?? ''),
  };
  final formKey = GlobalKey<FormState>();

  String? validateField(String field, String? value) {
    final trimmed = value?.trim() ?? '';

    if (required.contains(field) && trimmed.isEmpty) {
      return 'Required';
    }

    final isBadNumber = numeric.contains(field) && trimmed.isNotEmpty && int.tryParse(trimmed) == null;
    if (isBadNumber) {
      return 'Whole number';
    }

    return null;
  }

  return showDialog<Map<String, String>>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Form(
        key: formKey,
        child: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextFormField(
                      controller: controllers[field],
                      autofocus: field == fields.first,
                      keyboardType: numeric.contains(field) ? TextInputType.number : null,
                      decoration: InputDecoration(
                        labelText: required.contains(field) ? '$field *' : field,
                        hintText: hints[field],
                      ),
                      validator: (value) => validateField(field, value),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.pop(context, {
                for (final field in fields) field: controllers[field]!.text.trim(),
              });
            }
          },
          child: Text(submit),
        ),
      ],
    ),
  );
}
