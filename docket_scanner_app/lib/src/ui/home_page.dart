import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../controller.dart';
import '../docket.dart';

/// The only screen: it opens the scanner by itself, and shows how recent dockets are getting on.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller, this.autoScan = true, this.clock = DateTime.now});

  final DocketController controller;

  /// The time now; tests replace it.
  final DateTime Function() clock;

  /// Open the scanner when the app starts, and when it comes back after [_awayBeforeRescan].
  final bool autoScan;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// Back in the app after this long away, the scanner opens again by itself.
const _awayBeforeRescan = Duration(seconds: 30);

class _HomePageState extends State<HomePage> {
  late final AppLifecycleListener _lifecycle;
  Timer? _retry;
  DateTime? _wentAway;
  bool _dialogOpen = false;

  DocketController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _onHide, onShow: _onShow);
    _retry = Timer.periodic(const Duration(minutes: 3), (_) => controller.sendWaiting());
    if (widget.autoScan && controller.config.isReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scan();
      });
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _retry?.cancel();
    super.dispose();
  }

  void _onHide() => _wentAway = widget.clock();

  void _onShow() {
    final away = _wentAway == null ? Duration.zero : widget.clock().difference(_wentAway!);
    _wentAway = null;
    unawaited(controller.sendWaiting());
    if (widget.autoScan && away >= _awayBeforeRescan && !controller.busy && !_dialogOpen && controller.config.isReady) {
      _scan();
    }
  }

  Future<void> _scan() async {
    final outcome = await controller.scan();
    if (!mounted) return;
    switch (outcome) {
      case DocketQueued(:final dropped):
        _tell(dropped > 0
            ? 'Docket saved. It sends by itself. Only the first $maxPages pages were kept.'
            : 'Docket saved. It sends by itself.');
      case ScanCancelled():
        break;
      case CameraNotAllowed():
        await _explain(
          'Camera is off for this app',
          'To scan dockets, turn on the camera for Docket Scanner: open the Settings app, tap Apps, then '
              'Docket Scanner, and turn on Camera. (On older iPhones, Docket Scanner is near the bottom of '
              'Settings itself.) Then come back and tap Scan a docket.',
        );
      case DocketTooBig(:final pages, :final bytes):
        await _explain(
          'Docket too big to send',
          'These $pages pages come to ${megabytes(bytes)} MB, more than the ${megabytes(maxPdfBytes)} MB '
              'that can be sent at once. Nothing was saved. Please scan the docket again in two parts.',
        );
      case NotSetUp(:final message):
        await _explain('Cannot send dockets', '$message Ask whoever set up the app for an updated copy.');
      case ScanFailed(:final message):
        await _explain('Scan failed', '$message Nothing was sent. Please scan the docket again.');
    }
  }

  void _tell(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _explain(String title, String message) async {
    _dialogOpen = true;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: <Widget>[TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
    _dialogOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Docket Scanner')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final problem = controller.config.problem;
            final now = widget.clock();
            final recent = controller.dockets.where((d) => !d.isSent || _sameDay(d.scannedTime, now)).toList();
            return ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                if (problem != null)
                  _Notice(
                    key: const Key('not-set-up'),
                    icon: Icons.error_outline,
                    text: '$problem Ask whoever set up the app for an updated copy.',
                  )
                else if (controller.refused)
                  const _Notice(
                    key: Key('refused'),
                    icon: Icons.error_outline,
                    text: 'Dockets from this phone are being turned away. The app needs updating. Scanned dockets '
                        'are kept on the phone and send once it is updated.',
                  ),
                if (controller.dockets.isNotEmpty) _Latest(controller: controller, docket: controller.dockets.first),
                const SizedBox(height: 16),
                SizedBox(
                  height: 64,
                  child: FilledButton.icon(
                    key: const Key('scan'),
                    onPressed: controller.busy || problem != null ? null : _scan,
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: Text(controller.busy ? 'Scanning…' : 'Scan a docket', style: const TextStyle(fontSize: 18)),
                  ),
                ),
                if (recent.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 24),
                  Text('Recent dockets', style: Theme.of(context).textTheme.titleMedium),
                  for (final docket in recent) _DocketTile(controller: controller, docket: docket, now: now),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      color: colors.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, color: colors.onErrorContainer),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(color: colors.onErrorContainer))),
          ],
        ),
      ),
    );
  }
}

/// The newest docket, large, so a glance says whether it went.
class _Latest extends StatelessWidget {
  const _Latest({required this.controller, required this.docket});

  final DocketController controller;
  final Docket docket;

  @override
  Widget build(BuildContext context) {
    final status = controller.statusOf(docket);
    final (icon, title, detail) = switch (status) {
      DocketStatus.sent => (Icons.check_circle, 'Docket sent', 'Ready for the next one.'),
      DocketStatus.sending => (Icons.cloud_upload_outlined, 'Sending docket…', 'You can put the phone away; it carries on.'),
      DocketStatus.waiting => (Icons.schedule, 'Waiting for signal', 'The docket is saved and sends by itself.'),
      DocketStatus.refused => (Icons.error_outline, 'Not accepted', 'The docket is saved on this phone.'),
    };
    return Card(
      key: const Key('latest'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 48, color: _colour(context, status)),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(detail),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DocketTile extends StatelessWidget {
  const _DocketTile({required this.controller, required this.docket, required this.now});

  final DocketController controller;
  final Docket docket;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final status = controller.statusOf(docket);
    final scanned = docket.scannedTime;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(scanned),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final when = _sameDay(scanned, now) ? time : '${MaterialLocalizations.of(context).formatShortDate(scanned)} $time';
    final label = switch (status) {
      DocketStatus.sent => 'Sent',
      DocketStatus.sending => 'Sending',
      DocketStatus.waiting => 'Waiting for signal',
      DocketStatus.refused => 'Not accepted',
    };
    return ListTile(
      key: Key('docket-${docket.id}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        status == DocketStatus.sent ? Icons.check_circle : Icons.cloud_upload_outlined,
        color: _colour(context, status),
      ),
      title: Text('Docket scanned $when'),
      subtitle: Text('${docket.pages} ${docket.pages == 1 ? 'page' : 'pages'} · $label'),
    );
  }
}

Color _colour(BuildContext context, DocketStatus status) {
  final colors = Theme.of(context).colorScheme;
  return switch (status) {
    DocketStatus.sent => Colors.green.shade700,
    DocketStatus.refused => colors.error,
    _ => colors.primary,
  };
}
