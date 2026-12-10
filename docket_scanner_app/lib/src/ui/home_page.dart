import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart' show ScannerSource;
import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../docket.dart';
import 'page_viewer.dart';
import 'settings_page.dart';

/// The one working screen: type the PO number, scan the pages, send.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller});

  final DocketController controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _poNumber = TextEditingController();
  final _supplier = TextEditingController();
  final _note = TextEditingController();
  final _sendButton = GlobalKey();
  DateTime? _shown; // which docket the text fields hold

  DocketController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_syncFields);
    _syncFields();
  }

  @override
  void dispose() {
    controller.removeListener(_syncFields);
    _poNumber.dispose();
    _supplier.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Fills the text fields when a different docket appears (on start, or after sending).
  void _syncFields() {
    final docket = controller.docket;
    if (_shown == docket.startedAt) return;
    _shown = docket.startedAt;
    _poNumber.text = docket.poNumber;
    _supplier.text = docket.supplier;
    _note.text = docket.note;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final docket = controller.docket;
        final busy = controller.busy;
        final canSend = busy == null && docket.pages.isNotEmpty;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Docket Scanner'),
            actions: <Widget>[
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Settings',
                onPressed: busy == null ? _openSettings : null,
              ),
            ],
          ),
          body: Column(
            children: <Widget>[
              if (busy != null) ...<Widget>[
                const LinearProgressIndicator(),
                Padding(padding: const EdgeInsets.all(8), child: Text('$busy...')),
              ],
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: <Widget>[
                    if (!controller.settings.hasDocketEmail)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.mail_outline),
                          title: const Text('Set where dockets are sent'),
                          subtitle: const Text('Add the email address in Settings before sending.'),
                          onTap: busy == null ? _openSettings : null,
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('po-number'),
                      controller: _poNumber,
                      enabled: busy == null,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: 'PO number',
                        hintText: 'Leave blank if the docket has none',
                        helperText: _poHelper(docket.poNumber),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (value) => controller.updateDetails(poNumber: value),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('supplier'),
                      controller: _supplier,
                      enabled: busy == null,
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Supplier (optional)', border: OutlineInputBorder()),
                      onChanged: (value) => controller.updateDetails(supplier: value),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('note'),
                      controller: _note,
                      enabled: busy == null,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                        hintText: 'e.g. 2 cartons short, one box damaged',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (value) => controller.updateDetails(note: value),
                    ),
                    const SizedBox(height: 20),
                    Text('Pages (${docket.pages.length})', style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    if (docket.pages.isEmpty)
                      const Text('No pages yet. Tap "Scan docket" and hold the phone over the docket; '
                          'it takes each page by itself.')
                    else
                      GridView.count(
                        crossAxisCount: 3,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 0.72,
                        children: <Widget>[
                          for (var i = 0; i < docket.pages.length; i++)
                            _PageTile(
                              number: i + 1,
                              path: controller.pagePath(docket.pages[i]),
                              onOpen: () => _openPage(i),
                              onRemove: busy == null ? () => _removePage(i) : null,
                            ),
                        ],
                      ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          key: const Key('scan'),
                          onPressed: busy == null ? () => _scan(ScannerSource.camera) : null,
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: Text(docket.pages.isEmpty ? 'Scan docket' : 'Scan more pages'),
                        ),
                        OutlinedButton.icon(
                          key: const Key('photos'),
                          onPressed: busy == null ? () => _scan(ScannerSource.gallery) : null,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('From Photos'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: <Widget>[
                  if (!docket.isBlank)
                    TextButton(
                      key: const Key('discard'),
                      onPressed: busy == null ? _discard : null,
                      child: const Text('Discard'),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: _sendButton,
                      onPressed: canSend ? _send : null,
                      icon: const Icon(Icons.send),
                      label: const Text('Send docket'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String? _poHelper(String typed) {
    final sent = normalisePoNumber(typed);
    if (sent == null || sent == oneLine(typed)) return null;
    return 'Sent as $sent';
  }

  Future<void> _scan(ScannerSource source) async {
    final outcome = await controller.scan(source);
    if (!mounted) return;
    switch (outcome) {
      case PagesAdded(:final count, :final dropped):
        _tell(count == 1 ? 'Added 1 page.' : 'Added $count pages.');
        if (dropped > 0) _tell('$dropped more pages were left out: a docket can have up to $maxPages pages.');
      case ScanCancelled():
        break;
      case DocketFull():
        _tell('This docket already has $maxPages pages. Send it, then scan the rest as a new docket.');
      case CameraNotAllowed():
        await _explain(
          'Camera is off for this app',
          'To scan dockets, turn on the camera for Docket Scanner: open the Settings app, scroll down to '
              'Docket Scanner and turn on Camera. Then come back and tap Scan again.',
        );
      case ScanFailed(:final message):
        await _explain('Scan failed', message);
    }
  }

  Future<void> _send() async {
    final box = _sendButton.currentContext?.findRenderObject();
    final origin = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    final outcome = await controller.send(shareOrigin: origin);
    if (!mounted) return;
    switch (outcome) {
      case NeedsDocketEmail():
        _tell('First set the address dockets are sent to.');
        await _openSettings();
      case NothingToSend():
        _tell('Scan the docket first.');
      case StillWorking():
        break;
      case DocketSent(:final to):
        _tell('Docket sent to $to. Ready for the next one.');
      case SavedAsDraft():
        _tell('Saved as a draft in Mail. The docket stays here until it has been sent.');
      case NotSent():
        _tell('Not sent. The docket is still here.');
      case AskIfSent(:final to, :final viaShareSheet):
        final went = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('Did the docket go?'),
            content: Text(viaShareSheet
                ? 'There is no email account in the Mail app, so the docket went to the share sheet. '
                    'Did you send it to $to?'
                : 'Did the email to $to send?'),
            actions: <Widget>[
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No, keep it')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes, it went')),
            ],
          ),
        );
        if (went == true) {
          await controller.confirmSent();
          if (mounted) _tell('Ready for the next docket.');
        } else if (mounted) {
          _tell('The docket is still here.');
        }
      case SendFailed(:final message):
        await _explain('Not sent', '$message\n\nThe docket is still here.');
    }
  }

  Future<void> _removePage(int index) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove page ${index + 1}?'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (remove == true) await controller.removePage(index);
  }

  Future<void> _discard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this docket?'),
        content: const Text('Its details and scanned pages are deleted from this phone.'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Discard')),
        ],
      ),
    );
    if (discard == true) await controller.discard();
  }

  Future<void> _openSettings() =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SettingsPage(controller: controller)));

  Future<void> _openPage(int index) {
    final pages = controller.docket.pages;
    return Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PageViewer(
          title: 'Page ${index + 1} of ${pages.length}',
          path: controller.pagePath(pages[index]),
        ),
      ),
    );
  }

  void _tell(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _explain(String title, String message) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: <Widget>[FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
}

class _PageTile extends StatelessWidget {
  const _PageTile({required this.number, required this.path, required this.onOpen, required this.onRemove});

  final int number;
  final String path;
  final VoidCallback onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Semantics(
          button: true,
          label: 'Page $number. Open',
          child: InkWell(
            onTap: onOpen,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: 360,
                errorBuilder: (context, error, stack) =>
                    ColoredBox(color: scheme.surfaceContainerHighest, child: const Icon(Icons.broken_image_outlined)),
              ),
            ),
          ),
        ),
        Positioned(
          left: 6,
          bottom: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text('$number', style: TextStyle(color: scheme.onInverseSurface)),
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: 0,
          child: IconButton.filledTonal(
            tooltip: 'Remove page $number',
            iconSize: 18,
            onPressed: onRemove,
            icon: const Icon(Icons.close),
          ),
        ),
      ],
    );
  }
}
