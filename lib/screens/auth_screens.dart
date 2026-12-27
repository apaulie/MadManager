import 'package:flutter/material.dart';

import '../data/repo.dart';
import '../data/session.dart';
import '../widgets/common.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isCreatingAccount = false;
  bool _isBusy = false;

  /// Same rule as the server (config.toml: 10+ chars, letters and digits).
  bool _isStrongPassword(String password) {
    final isLongEnough = password.length >= 10;
    final hasLetter = password.contains(RegExp(r'[A-Za-z]'));
    final hasDigit = password.contains(RegExp(r'[0-9]'));
    return isLongEnough && hasLetter && hasDigit;
  }

  Future<void> _submit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      toast(context, 'Enter your email and password');
      return;
    }

    // Only checked for new accounts.
    if (_isCreatingAccount && !_isStrongPassword(password)) {
      toast(context, 'Use a password of 10+ characters with letters and numbers');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      if (_isCreatingAccount) {
        final response = await supa.auth.signUp(email: email, password: password);
        if (response.session == null && mounted) {
          toast(context, 'Check your email to confirm, then sign in.');
        }
      } else {
        await supa.auth.signInWithPassword(email: email, password: password);
      }
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }

    if (mounted) {
      setState(() {
        _isBusy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final submitLabel = _isCreatingAccount ? 'Create account' : 'Sign in';
    final switchModeLabel = _isCreatingAccount
        ? 'Have an account? Sign in'
        : 'New here? Create an account';

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Icon(
                Icons.warehouse_outlined,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 8),
              Text(
                'MadManager',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const Text('Know what\'s in every storeroom.', textAlign: TextAlign.center),
              const SizedBox(height: 24),
              TextField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  labelText: 'Password',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _isBusy ? null : _submit,
                child: Text(submitLabel),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _isCreatingAccount = !_isCreatingAccount;
                }),
                child: Text(switchModeLabel),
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
  final _businessNameController = TextEditingController();
  final _adminEmailController = TextEditingController();
  bool _isBusy = false;

  Future<void> _createBusiness() async {
    if (_businessNameController.text.trim().isEmpty) {
      toast(context, 'Enter the business name');
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      await Repo.createOrg(
        _businessNameController.text,
        adminEmail: _adminEmailController.text,
      );
    } catch (e) {
      if (mounted) {
        showError(context, e);
      }
    }

    if (mounted) {
      setState(() {
        _isBusy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Get started'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            icon: const Icon(Icons.logout),
            onPressed: () => supa.auth.signOut(),
          ),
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
                  controller: _businessNameController,
                  decoration: const InputDecoration(
                    labelText: 'Business name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _adminEmailController,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: "Admin's email",
                    helperText: 'Leave blank to be the admin yourself. They must have signed up first.',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _createBusiness(),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _isBusy ? null : _createBusiness,
                  child: const Text('Create'),
                ),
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
