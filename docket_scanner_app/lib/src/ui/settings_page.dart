import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../settings.dart';

/// Where dockets are sent, and whose name goes on them.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final DocketController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.controller.settings.docketEmail);
  late final _name = TextEditingController(text: widget.controller.settings.scannedBy);
  bool _saving = false;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            TextFormField(
              key: const Key('docket-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Send dockets to',
                hintText: 'dockets@example.com',
                helperText: 'Every docket is emailed to this address.',
                border: OutlineInputBorder(),
              ),
              validator: (value) =>
                  isPlausibleEmail(value ?? '') ? null : 'Enter one email address, like dockets@example.com',
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('scanned-by'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Your name (optional)',
                helperText: 'Shown on each docket as "Scanned by".',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('save-settings'),
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      await widget.controller.saveSettings(
        AppSettings(docketEmail: _email.text.trim(), scannedBy: _name.text.trim()),
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Settings were not saved: $error')));
    }
  }
}
