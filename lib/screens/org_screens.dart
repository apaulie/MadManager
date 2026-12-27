import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';
import '../widgets/common.dart';

Membership? _membershipOf(String orgId) {
  return session.memberships.where((membership) => membership.orgId == orgId).firstOrNull;
}

// ------------------------------------------------------------------ Contacts (everyone)

/// Who to call: business details, the main contact and each site's manager.
/// Shown to every role. Admin-only notes are NOT here.
class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  List<Widget> _businessLines(OrgInfo info) {
    return [
      if (info.phone != null)
        ContactLine(
          icon: Icons.phone,
          label: 'Business phone',
          value: info.phone!,
          kind: 'tel',
        ),
      if (info.email != null)
        ContactLine(
          icon: Icons.mail_outline,
          label: 'Business email',
          value: info.email!,
          kind: 'mailto',
        ),
      if (info.address != null)
        ContactLine(
          icon: Icons.location_on_outlined,
          label: 'Address',
          value: info.address!,
        ),
      if (info.website != null)
        ContactLine(
          icon: Icons.language,
          label: 'Website',
          value: info.website!,
          kind: 'web',
        ),
    ];
  }

  List<Widget> _mainContactLines(OrgInfo info) {
    return [
      if (info.contactName != null)
        ContactLine(
          icon: Icons.person,
          label: info.contactTitle ?? 'Main contact',
          value: info.contactName!,
        ),
      if (info.contactPhone != null)
        ContactLine(
          icon: Icons.phone,
          label: 'Main contact phone',
          value: info.contactPhone!,
          kind: 'tel',
        ),
      if (info.contactEmail != null)
        ContactLine(
          icon: Icons.mail_outline,
          label: 'Main contact email',
          value: info.contactEmail!,
          kind: 'mailto',
        ),
    ];
  }

  Widget _siteContactCard(Site site) {
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              site.name,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
            ),
          ),
          if (site.contactName != null)
            ContactLine(
              icon: Icons.person,
              label: 'Site manager',
              value: site.contactName!,
            ),
          if (site.contactPhone != null)
            ContactLine(
              icon: Icons.phone,
              label: 'Site phone',
              value: site.contactPhone!,
              kind: 'tel',
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final membership = session.current!;
    final info = membership.info;

    final businessLines = _businessLines(info);
    final mainContactLines = _mainContactLines(info);

    final String noMainContactText;
    if (membership.isAdmin) {
      noMainContactText = 'No main contact yet. Tap ✎ to add one.';
    } else {
      noMainContactText = 'No main contact set yet.';
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Contacts'),
        actions: [
          if (membership.isAdmin)
            IconButton(
              tooltip: 'Edit organization info',
              icon: const Icon(Icons.edit),
              onPressed: () => context.push('/org/${membership.orgId}'),
            ),
        ],
      ),
      body: FutureBuilder<List<Site>>(
        future: Repo.sitesOf(membership.orgId),
        builder: (context, snapshot) {
          final isLoading = snapshot.connectionState != ConnectionState.done;
          final allSites = snapshot.data ?? [];
          final sitesWithContacts = allSites
              .where((site) => site.contactName != null || site.contactPhone != null)
              .toList();

          return ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              _Banner(title: info.name, subtitle: info.id),
              const SectionHeader('Questions? Main contact'),
              _CardList(mainContactLines, empty: noMainContactText),
              const SectionHeader('Business'),
              _CardList(businessLines, empty: 'No business details yet.'),
              SectionHeader('Site managers (${sitesWithContacts.length})'),
              if (isLoading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              for (final site in sitesWithContacts) _siteContactCard(site),
              if (!isLoading && sitesWithContacts.isEmpty)
                const _CardList(
                  [],
                  empty: 'No site managers listed. Add them by editing a site (Places → ⋮ → Edit site).',
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A card holding [children], or the [empty] message when there are none.
class _CardList extends StatelessWidget {
  const _CardList(this.children, {required this.empty});

  final List<Widget> children;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            empty,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }

    return Card(
      child: Column(children: children),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: MM.safety,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Row(
        children: [
          const Icon(Icons.business, color: MM.ink, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: MM.ink,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: MM.ink,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              subtitle,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ Organization info (admins edit)

class OrgInfoScreen extends StatefulWidget {
  const OrgInfoScreen({super.key, required this.orgId});

  final String orgId;

  @override
  State<OrgInfoScreen> createState() => _OrgInfoScreenState();
}

class _OrgInfoScreenState extends State<OrgInfoScreen> {
  final _formKey = GlobalKey<FormState>();

  // `late` because the starting text comes from widget.orgId, which is only
  // available once the State is attached (filled in initState).
  late final Map<String, TextEditingController> _controllersByColumn;

  final _notesController = TextEditingController();
  bool _isSaving = false;

  Membership? get _membership => _membershipOf(widget.orgId);

  @override
  void initState() {
    super.initState();

    final info = _membership?.info;
    _controllersByColumn = {
      for (final column in OrgInfo.fields.values)
        column: TextEditingController(text: info?.value(column) ?? ''),
    };

    if (_membership?.isAdmin == true) {
      Repo.orgNotes(widget.orgId).then((notes) {
        if (mounted) {
          _notesController.text = notes ?? '';
        }
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final values = {
        for (final entry in _controllersByColumn.entries) entry.key: entry.value.text,
      };
      await Repo.updateOrgInfo(widget.orgId, values);
      await Repo.saveOrgNotes(widget.orgId, _notesController.text);

      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        context.pop(); // leave first…
        messenger.showSnackBar(const SnackBar(content: Text('Organization info saved')));
      }

      await session.reload(); // …then refresh names/contacts everywhere
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }

    if (mounted) {
      setState(() {
        _isSaving = false;
      });
    }
  }

  Widget _buildField(
    String label,
    String column, {
    TextInputType? keyboardType,
    bool required = false,
    int lines = 1,
  }) {
    String? validate(String? value) {
      final isBlank = value == null || value.trim().isEmpty;
      if (required && isBlank) {
        return 'Required';
      }
      return null;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: TextFormField(
        controller: _controllersByColumn[column],
        keyboardType: keyboardType,
        maxLines: lines,
        decoration: InputDecoration(labelText: required ? '$label *' : label),
        validator: validate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final membership = _membership;

    if (membership == null || !membership.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Organization info')),
        body: const Padding(
          padding: EdgeInsets.all(32),
          child: EmptyState(
            Icons.lock_outline,
            'Only admins of this organization can edit its information.',
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('Edit ${membership.orgName}')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _isSaving ? null : _save,
            icon: const Icon(Icons.check),
            label: const Text('Save'),
          ),
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Banner(title: membership.orgName, subtitle: membership.orgId),
            const SectionHeader('Business · everyone in the business sees this'),
            _buildField('Business name', 'name', required: true),
            _buildField('Address', 'address', lines: 2),
            _buildField('Phone', 'phone', keyboardType: TextInputType.phone),
            _buildField('Email', 'email', keyboardType: TextInputType.emailAddress),
            _buildField('Website', 'website', keyboardType: TextInputType.url),
            const SectionHeader('Main contact · who staff call with questions'),
            _buildField('Contact name', 'contact_name'),
            _buildField('Contact title', 'contact_title'),
            _buildField('Contact phone', 'contact_phone', keyboardType: TextInputType.phone),
            _buildField('Contact email', 'contact_email', keyboardType: TextInputType.emailAddress),
            const SectionHeader('Admin notes · only admins see this'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: TextField(
                controller: _notesController,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  hintText: 'Gate codes, account numbers, vendor reps, billing…',
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text(
                'Site managers and their phone numbers are set per site: Places → ⋮ → Edit site.',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ Organizations (anyone in 2+)

/// Shown in the ☰ menu when you belong to 2+ businesses. Admins of any of them "manage";
/// everyone else just switches. Same page, actions filtered per card by your role there.
bool get showOrgsPage => session.memberships.length >= 2;

String get orgsPageTitle {
  final isAdminSomewhere = session.memberships.any((membership) => membership.isAdmin);
  if (isAdminSomewhere) {
    return 'Manage organizations';
  }
  return 'Switch organization';
}

class _RoleTag extends StatelessWidget {
  const _RoleTag(this.role);

  final String role;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outline, width: 1.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        role,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
      ),
    );
  }
}

class ManageOrgsScreen extends StatelessWidget {
  const ManageOrgsScreen({super.key});

  /// Asks the user to type the business name, then deletes it for good.
  Future<void> _confirmAndDeleteOrg(BuildContext context, Membership membership) async {
    final confirmationController = TextEditingController();
    final errorColor = Theme.of(context).colorScheme.error;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final nameMatches = confirmationController.text.trim() == membership.orgName;

          return AlertDialog(
            icon: Icon(Icons.warning_amber, color: errorColor, size: 40),
            title: Text('Delete ${membership.orgName}?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This permanently deletes the organization with ALL its sites, stock, items, '
                  'history and team access. It cannot be undone.',
                  style: TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 14),
                Text(
                  'Type "${membership.orgName}" to confirm:',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmationController,
                  autofocus: true,
                  onChanged: (_) => setDialogState(() {}),
                ),
              ],
            ),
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
                onPressed: nameMatches ? () => Navigator.pop(dialogContext, true) : null,
                child: const Text('Delete forever'),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true || !context.mounted) {
      return;
    }

    try {
      await Repo.deleteOrg(membership.orgId);
      if (context.mounted) {
        toast(context, 'Deleted ${membership.orgName}');
      }
    } catch (e) {
      if (context.mounted) {
        showError(context, e);
      }
    }
  }

  void _openOrg(BuildContext context, Membership membership) {
    session.switchTo(membership);
    context.go('/');
  }

  Widget _buildOrgCard(BuildContext context, Membership membership) {
    final isOpenNow = membership.orgId == session.current?.orgId;

    final subtitle = [
      membership.orgId,
      if (isOpenNow) 'OPEN NOW',
      if (membership.info.contactName != null) 'contact: ${membership.info.contactName}',
      if (membership.info.phone != null) membership.info.phone!,
    ].join('  ·  ');

    return RowCard(
      icon: Icons.business,
      iconColor: isOpenNow ? MM.add : null,
      title: membership.orgName,
      subtitle: subtitle,
      trailing: _RoleTag(membership.roleName),
      onTap: () => _openOrg(context, membership),
      actions: [
        RowAction(
          'Open',
          Icons.login,
          () async => _openOrg(context, membership),
        ),
        if (membership.isAdmin) ...[
          RowAction(
            'Edit info',
            Icons.edit,
            () => context.push('/org/${membership.orgId}'),
          ),
          RowAction(
            'Delete organization',
            Icons.delete_forever,
            destructive: true,
            () => _confirmAndDeleteOrg(context, membership),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        // One page for everyone in 2+ businesses: Open on every card; Edit/Delete only where you're Admin.
        final memberships = session.memberships;

        return Scaffold(
          appBar: AppBar(title: Text(orgsPageTitle)),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              SectionHeader('Your organizations (${memberships.length})'),
              for (final membership in memberships) _buildOrgCard(context, membership),
            ],
          ),
        );
      },
    );
  }
}
