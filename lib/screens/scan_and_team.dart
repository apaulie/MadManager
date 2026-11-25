import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/models.dart';
import '../data/repo.dart';
import '../data/session.dart';
import '../widgets/common.dart';

final _locLink = RegExp(r'/l/([0-9a-fA-F-]{36})');

/// Point the camera at a bin label → open that bin.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  bool handled = false;

  void _onDetect(BarcodeCapture cap) {
    if (handled) return;
    for (final b in cap.barcodes) {
      final m = _locLink.firstMatch(b.rawValue ?? '');
      if (m != null) {
        handled = true;
        context.pushReplacement('/l/${m.group(1)}');
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan a bin label')),
        body: Stack(children: [
          MobileScanner(
            onDetect: _onDetect,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Camera unavailable: ${error.errorCode.name}.\n'
                    'Allow camera access (the site must be served over HTTPS on phones).', textAlign: TextAlign.center),
              ),
            ),
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(16)),
            ),
          ),
        ]),
      );
}

/// Owners/admins add teammates (who must have signed up first).
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});
  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  late Future<List<Member>> members = Repo.members();
  void reload() {
    setState(() {
      members = Repo.members();
    });
  }
  bool get admin => session.current!.isAdmin;

  Future<void> _add() async {
    final email = TextEditingController();
    var role = 'staff';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Add teammate'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('They need to create a MadManager account first.'),
            TextField(controller: email, decoration: const InputDecoration(labelText: 'Their email')),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'staff', label: Text('Staff')),
                ButtonSegment(value: 'admin', label: Text('Admin')),
              ],
              selected: {role},
              onSelectionChanged: (s) => set(() => role = s.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await Repo.addMember(email.text, role);
      reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Team')),
        floatingActionButton: admin
            ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.person_add), label: const Text('Add'))
            : null,
        body: Loader<List<Member>>(
          future: members,
          onRefresh: () async => reload(),
          builder: (context, ms) => ListView(children: [
            for (final m in ms)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(m.email),
                subtitle: Text(m.role),
                trailing: admin && m.userId != session.user?.id
                    ? IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.person_remove_outlined),
                        onPressed: () async {
                          try {
                            await Repo.removeMember(m.userId);
                            reload();
                          } catch (e) {
                            if (context.mounted) showError(context, e);
                          }
                        },
                      )
                    : null,
              ),
          ]),
        ),
      );
}
