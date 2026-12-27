import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../theme.dart';
import '../widgets/actions.dart';
import '../widgets/common.dart';

/// Matches the `/l/<id>` part of a printed label's link, capturing the area/spot id.
final _locationLinkPattern = RegExp(r'/l/([AP][0-9]+)\b');

/// Point the camera at a bin label → open that bin.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  /// Set once a label was recognised, so we only navigate once.
  bool _hasNavigated = false;

  void _onDetect(BarcodeCapture capture) {
    if (_hasNavigated) {
      return;
    }

    for (final barcode in capture.barcodes) {
      final match = _locationLinkPattern.firstMatch(barcode.rawValue ?? '');
      if (match != null) {
        _hasNavigated = true;
        context.pushReplacement('/l/${match.group(1)}');
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan a bin label')),
      body: Stack(
        children: [
          MobileScanner(
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Camera unavailable: ${error.errorCode.name}.\n'
                  'Allow camera access (the site must be served over HTTPS on phones).',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Owners/admins add teammates (who must have signed up first).
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  late Future<List<Member>> _membersFuture = Repo.members();

  Membership get _currentMembership => session.current!;

  /// Admins may assign any role; managers only User/Viewer.
  List<String> get _assignableRoles {
    if (_currentMembership.isAdmin) {
      return ['user', 'viewer', 'manager', 'admin'];
    }
    return ['user', 'viewer'];
  }

  void _reload() {
    setState(() {
      _membersFuture = Repo.members();
    });
  }

  Future<void> _addTeammate() async {
    final emailController = TextEditingController();
    var selectedRole = 'user';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Add teammate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'They need to create a MadManager account first. Adding someone who is '
                'already on the team changes their role.',
              ),
              TextField(
                controller: emailController,
                decoration: const InputDecoration(labelText: 'Their email'),
              ),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  for (final role in _assignableRoles)
                    ButtonSegment(value: role, label: Text(roleNames[role]!)),
                ],
                selected: {selectedRole},
                onSelectionChanged: (selection) => setDialogState(() {
                  selectedRole = selection.first;
                }),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) {
      return;
    }

    try {
      await Repo.addMember(emailController.text, selectedRole);
      _reload();
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }
  }

  Widget _buildMemberCard(BuildContext context, Member member) {
    final isMe = member.userId == session.user?.id;

    return RowCard(
      icon: member.role == 'admin' ? Icons.admin_panel_settings : Icons.person_outline,
      title: member.email,
      subtitle: isMe ? 'You' : null,
      trailing: _RoleBadge(member.role),
      actions: memberActions(context, member, onChanged: _reload),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Team')),
      body: Loader<List<Member>>(
        future: _membersFuture,
        onRefresh: () async => _reload(),
        builder: (context, members) => ListView(
          padding: const EdgeInsets.only(bottom: 110),
          children: [
            SectionHeader(
              'People (${members.length})',
              trailing: _currentMembership.canManage
                  ? AddButton(
                      tooltip: 'Add person',
                      icon: Icons.person_add,
                      onPressed: _addTeammate,
                    )
                  : null,
            ),
            for (final member in members) _buildMemberCard(context, member),
          ],
        ),
      ),
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge(this.role);

  final String role;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final (backgroundColor, textColor) = switch (role) {
      'admin' => (MM.ink, Colors.white),
      'manager' => (colorScheme.primary, colorScheme.onPrimary),
      'user' => (MM.safety, MM.ink),
      _ => (colorScheme.outlineVariant, colorScheme.onSurface),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        roleNames[role] ?? role,
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: textColor),
      ),
    );
  }
}
