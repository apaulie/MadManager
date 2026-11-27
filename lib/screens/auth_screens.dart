import 'package:flutter/material.dart';

import '../data/repo.dart';
import '../data/session.dart';
import '../widgets/common.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool signUp = false;
  bool busy = false;

  Future<void> _go() async {
    if (email.text.trim().isEmpty || password.text.isEmpty) return toast(context, 'Enter your email and password');
    // same rule as the server (config.toml: 10+ chars, letters and digits); only checked for new accounts
    if (signUp &&
        (password.text.length < 10 ||
            !password.text.contains(RegExp(r'[A-Za-z]')) ||
            !password.text.contains(RegExp(r'[0-9]')))) {
      return toast(context, 'Use a password of 10+ characters with letters and numbers');
    }
    setState(() => busy = true);
    try {
      if (signUp) {
        final res = await supa.auth.signUp(email: email.text.trim(), password: password.text);
        if (res.session == null && mounted) toast(context, 'Check your email to confirm, then sign in.');
      } else {
        await supa.auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Icon(Icons.warehouse_outlined, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 8),
              Text('MadManager', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
              const Text('Know what\'s in every storeroom.', textAlign: TextAlign.center),
              const SizedBox(height: 24),
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _go(),
                decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: busy ? null : _go, child: Text(signUp ? 'Create account' : 'Sign in')),
              TextButton(
                onPressed: () => setState(() => signUp = !signUp),
                child: Text(signUp ? 'Have an account? Sign in' : 'New here? Create an account'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Signed in but not in any business yet. Businesses are created by the vendor
/// (platform admin); everyone else waits to be added by their manager/admin.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final name = TextEditingController();
  final adminEmail = TextEditingController();
  bool busy = false;

  Future<void> _create() async {
    if (name.text.trim().isEmpty) return toast(context, 'Enter the business name');
    setState(() => busy = true);
    try {
      await Repo.createOrg(name.text, adminEmail: adminEmail.text);
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Get started'),
        actions: [
          IconButton(tooltip: 'Sign out', icon: const Icon(Icons.logout), onPressed: () => supa.auth.signOut()),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              if (session.isPlatformAdmin) ...[
                Text('Create a business', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                const Text('Vendor account: you set up businesses for customers.'),
                const SizedBox(height: 12),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Business name', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: adminEmail,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: "Admin's email",
                    helperText: 'Leave blank to be the admin yourself. They must have signed up first.',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _create(),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: busy ? null : _create, child: const Text('Create')),
                const Divider(height: 48),
              ],
              Text('Waiting to be added', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                'You are signed in as ${session.user?.email}, but not part of a business yet. '
                'Ask your manager or admin to add that email in MadManager → Team, then tap Refresh.',
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: session.reload,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
