import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';
import '../widgets/common.dart';

Membership? _membershipOf(String orgId) => session.memberships.where((m) => m.orgId == orgId).firstOrNull;

// ------------------------------------------------------------------ Contacts (everyone)
/// Who to call: business details, the main contact and each site's manager.
/// Shown to every role. Admin-only notes are NOT here.
class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = session.current!;
    final i = m.info;
    final business = [
      if (i.phone != null) ContactLine(icon: Icons.phone, label: 'Business phone', value: i.phone!, kind: 'tel'),
      if (i.email != null)
        ContactLine(icon: Icons.mail_outline, label: 'Business email', value: i.email!, kind: 'mailto'),
      if (i.address != null) ContactLine(icon: Icons.location_on_outlined, label: 'Address', value: i.address!),
      if (i.website != null) ContactLine(icon: Icons.language, label: 'Website', value: i.website!, kind: 'web'),
    ];
    final contact = [
      if (i.contactName != null)
        ContactLine(icon: Icons.person, label: i.contactTitle ?? 'Main contact', value: i.contactName!),
      if (i.contactPhone != null)
        ContactLine(icon: Icons.phone, label: 'Main contact phone', value: i.contactPhone!, kind: 'tel'),
      if (i.contactEmail != null)
        ContactLine(icon: Icons.mail_outline, label: 'Main contact email', value: i.contactEmail!, kind: 'mailto'),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Contacts'),
        actions: [
          if (m.isAdmin)
            IconButton(
              tooltip: 'Edit organization info',
              icon: const Icon(Icons.edit),
              onPressed: () => context.push('/org/${m.orgId}'),
            ),
        ],
      ),
      body: FutureBuilder<List<Site>>(
        future: Repo.sitesOf(m.orgId),
        builder: (context, snap) {
          final sites = (snap.data ?? []).where((s) => s.contactName != null || s.contactPhone != null).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              _Banner(title: i.name, subtitle: i.id),
              const SectionHeader('Questions? Main contact'),
              _CardList(
                contact,
                empty: m.isAdmin ? 'No main contact yet. Tap ✎ to add one.' : 'No main contact set yet.',
              ),
              const SectionHeader('Business'),
              _CardList(business, empty: 'No business details yet.'),
              SectionHeader('Site managers (${sites.length})'),
              if (snap.connectionState != ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              for (final s in sites)
                Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                      ),
                      if (s.contactName != null)
                        ContactLine(icon: Icons.person, label: 'Site manager', value: s.contactName!),
                      if (s.contactPhone != null)
                        ContactLine(icon: Icons.phone, label: 'Site phone', value: s.contactPhone!, kind: 'tel'),
                    ],
                  ),
                ),
              if (snap.connectionState == ConnectionState.done && sites.isEmpty)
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

class _CardList extends StatelessWidget {
  const _CardList(this.children, {required this.empty});
  final List<Widget> children;
  final String empty;
  @override
  Widget build(BuildContext context) => Card(
    child: children.isEmpty
        ? Padding(
            padding: const EdgeInsets.all(18),
            child: Text(empty, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          )
        : Column(children: children),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.title, required this.subtitle});
  final String title;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Container(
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
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: MM.ink),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: MM.ink, borderRadius: BorderRadius.circular(8)),
          child: Text(
            subtitle,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900),
          ),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------------ Organization info (admins edit)
class OrgInfoScreen extends StatefulWidget {
  const OrgInfoScreen({super.key, required this.orgId});
  final String orgId;
  @override
  State<OrgInfoScreen> createState() => _OrgInfoScreenState();
}

class _OrgInfoScreenState extends State<OrgInfoScreen> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c;
  final _notes = TextEditingController();
  bool _busy = false;

  Membership? get _m => _membershipOf(widget.orgId);

  @override
  void initState() {
    super.initState();
    final info = _m?.info;
    _c = {for (final col in OrgInfo.fields.values) col: TextEditingController(text: info?.value(col) ?? '')};
    if (_m?.isAdmin == true) {
      Repo.orgNotes(widget.orgId).then((n) {
        if (mounted) _notes.text = n ?? '';
      });
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
    });
    try {
      await Repo.updateOrgInfo(widget.orgId, {for (final e in _c.entries) e.key: e.value.text});
      await Repo.saveOrgNotes(widget.orgId, _notes.text);
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        context.pop(); // leave first…
        messenger.showSnackBar(const SnackBar(content: Text('Organization info saved')));
      }
      await session.reload(); // …then refresh names/contacts everywhere
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) {
      setState(() {
        _busy = false;
      });
    }
  }

  Widget _field(String label, String col, {TextInputType? type, bool required = false, int lines = 1}) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
    child: TextFormField(
      controller: _c[col],
      keyboardType: type,
      maxLines: lines,
      decoration: InputDecoration(labelText: required ? '$label *' : label),
      validator: (v) => required && (v == null || v.trim().isEmpty) ? 'Required' : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = _m;
    if (m == null || !m.isAdmin) {
      return Scaffold(
        appBar: AppBar(title: const Text('Organization info')),
        body: const Padding(
          padding: EdgeInsets.all(32),
          child: EmptyState(Icons.lock_outline, 'Only admins of this organization can edit its information.'),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text('Edit ${m.orgName}')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy ? null : _save,
            icon: const Icon(Icons.check),
            label: const Text('Save'),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Banner(title: m.orgName, subtitle: m.orgId),
            const SectionHeader('Business · everyone in the business sees this'),
            _field('Business name', 'name', required: true),
            _field('Address', 'address', lines: 2),
            _field('Phone', 'phone', type: TextInputType.phone),
            _field('Email', 'email', type: TextInputType.emailAddress),
            _field('Website', 'website', type: TextInputType.url),
            const SectionHeader('Main contact · who staff call with questions'),
            _field('Contact name', 'contact_name'),
            _field('Contact title', 'contact_title'),
            _field('Contact phone', 'contact_phone', type: TextInputType.phone),
            _field('Contact email', 'contact_email', type: TextInputType.emailAddress),
            const SectionHeader('Admin notes · only admins see this'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: TextField(
                controller: _notes,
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
String get orgsPageTitle => session.memberships.any((m) => m.isAdmin) ? 'Manage organizations' : 'Switch organization';

class _RoleTag extends StatelessWidget {
  const _RoleTag(this.role);
  final String role;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outline, width: 1.5),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(role, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
  );
}

class ManageOrgsScreen extends StatelessWidget {
  const ManageOrgsScreen({super.key});

  Future<void> _delete(BuildContext context, Membership m) async {
    final typed = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          icon: Icon(Icons.warning_amber, color: Theme.of(context).colorScheme.error, size: 40),
          title: Text('Delete ${m.orgName}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This permanently deletes the organization with ALL its sites, stock, items, history and team access. '
                'It cannot be undone.',
                style: TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 14),
              Text('Type "${m.orgName}" to confirm:', style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              TextField(controller: typed, autofocus: true, onChanged: (_) => set(() {})),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Colors.white,
              ),
              onPressed: typed.text.trim() == m.orgName ? () => Navigator.pop(c, true) : null,
              child: const Text('Delete forever'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await Repo.deleteOrg(m.orgId);
      if (context.mounted) toast(context, 'Deleted ${m.orgName}');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  void _open(BuildContext context, Membership m) {
    session.switchTo(m);
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        // One page for everyone in 2+ businesses: Open on every card; Edit/Delete only where you're Admin.
        final mine = session.memberships;
        return Scaffold(
          appBar: AppBar(title: Text(orgsPageTitle)),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              SectionHeader('Your organizations (${mine.length})'),
              for (final m in mine)
                RowCard(
                  icon: Icons.business,
                  iconColor: m.orgId == session.current?.orgId ? MM.add : null,
                  title: m.orgName,
                  subtitle: [
                    m.orgId,
                    if (m.orgId == session.current?.orgId) 'OPEN NOW',
                    if (m.info.contactName != null) 'contact: ${m.info.contactName}',
                    if (m.info.phone != null) m.info.phone!,
                  ].join('  ·  '),
                  trailing: _RoleTag(m.roleName),
                  onTap: () => _open(context, m),
                  actions: [
                    RowAction('Open', Icons.login, () async => _open(context, m)),
                    if (m.isAdmin) ...[
                      RowAction('Edit info', Icons.edit, () => context.push('/org/${m.orgId}')),
                      RowAction(
                        'Delete organization',
                        Icons.delete_forever,
                        destructive: true,
                        () => _delete(context, m),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}
