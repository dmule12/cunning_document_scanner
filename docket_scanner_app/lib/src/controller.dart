import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/foundation.dart';

import 'config.dart';
import 'docket.dart';
import 'outbox.dart';
import 'pdf_maker.dart';
import 'uploader.dart';

/// What a scan did, for the screen to tell the person.
sealed class ScanOutcome {
  const ScanOutcome();
}

/// The docket was saved on the phone and handed over to be sent. [dropped] pages went over [maxPages].
final class DocketQueued extends ScanOutcome {
  const DocketQueued(this.docket, {this.dropped = 0});
  final Docket docket;
  final int dropped;
}

/// The scan makes a PDF of [bytes], too big to send ([maxPdfBytes] at most). Nothing was saved.
final class DocketTooBig extends ScanOutcome {
  const DocketTooBig(this.pages, this.bytes);
  final int pages;
  final int bytes;
}

/// The scanner was closed without scanning anything (or a scan was already under way).
final class ScanCancelled extends ScanOutcome {
  const ScanCancelled();
}

/// The phone does not let the app use the camera.
final class CameraNotAllowed extends ScanOutcome {
  const CameraNotAllowed();
}

/// This build cannot send dockets; [message] says why.
final class NotSetUp extends ScanOutcome {
  const NotSetUp(this.message);
  final String message;
}

/// The scan failed; [message] says why.
final class ScanFailed extends ScanOutcome {
  const ScanFailed(this.message);
  final String message;
}

/// Receiver answers that the same upload would get again however often it is tried: a wrong token
/// (401, 403), a wrong address (404) or an upload the receiver cannot take (400, 411, 413, 415).
const refusedAnswers = <int>{400, 401, 403, 404, 411, 413, 415};

/// How a docket on the list is doing.
enum DocketStatus {
  /// On its way.
  sending,

  /// Waiting for a signal (or for the receiver); it sends by itself.
  waiting,

  /// The receiver has it.
  sent,

  /// The receiver turned the upload away (wrong token or address, or an upload it cannot take), so trying
  /// again would not help: the app needs rebuilding with current settings. Tried again when the app next
  /// starts, in case the receiver has changed.
  refused,
}

/// Scans dockets, keeps each one on the phone, and has it uploaded in the background until the
/// receiver has it.
class DocketController extends ChangeNotifier {
  DocketController({
    required this.outbox,
    required this.uploader,
    required this.config,
    PdfMaker? makePdf,
    DateTime Function()? clock,
    Random? random,
  }) : _makePdf = makePdf ?? makePdfInBackground,
       _clock = clock ?? DateTime.now,
       _random = random ?? Random.secure();

  final Outbox outbox;
  final DocketUploader uploader;
  final UploadConfig config;
  final PdfMaker _makePdf;
  final DateTime Function() _clock;
  final Random _random;

  static final IosScannerOptions iosOptions =
      IosScannerOptions(imageFormat: IosImageFormat.jpg, jpgCompressionQuality: 0.6);

  List<Docket> _dockets = <Docket>[];
  final Map<String, DocketStatus> _status = <String, DocketStatus>{};
  bool _busy = false;
  bool _started = false;
  Future<void>? _resending;

  /// Dockets on the phone, newest first: every unsent one, and sent ones from the last week.
  List<Docket> get dockets => List<Docket>.unmodifiable(_dockets);

  /// True while the scanner is open or a scan is being saved.
  bool get busy => _busy;

  DocketStatus statusOf(Docket docket) => docket.isSent ? DocketStatus.sent : _status[docket.id] ?? DocketStatus.sending;

  /// Whether the receiver has refused this phone's uploads.
  bool get refused => _dockets.any((d) => !d.isSent && _status[d.id] == DocketStatus.refused);

  /// Reads the dockets kept on the phone and makes sure every unsent one is on its way.
  Future<void> load() async {
    try {
      await outbox.prune(_clock());
      _dockets = await outbox.load();
    } on FileSystemException {
      _dockets = <Docket>[];
    }
    notifyListeners();
    if (!config.isReady) return;
    try {
      await uploader.start(_onUpdate);
      _started = true;
    } on Object {
      return; // tried again by sendWaiting
    }
    await sendWaiting();
  }

  /// Hands every unsent docket that is not already on its way to the uploader again. Called at launch, when
  /// the app comes back to the front, and every few minutes while it is open.
  Future<void> sendWaiting() {
    return _resending ??= _sendWaiting().whenComplete(() => _resending = null);
  }

  Future<void> _sendWaiting() async {
    if (!config.isReady) return;
    if (!_started) {
      try {
        await uploader.start(_onUpdate);
        _started = true;
      } on Object {
        return;
      }
    }
    for (final docket in _dockets.where((d) => !d.isSent).toList()) {
      // A refused token stays refused until a new copy of the app (with a new token) starts,
      // so trying again before then only adds more refused uploads.
      if (_status[docket.id] == DocketStatus.refused) continue;
      UploadState? state;
      try {
        state = await uploader.stateOf(docket.id);
      } on Object {
        state = null;
      }
      switch (state) {
        case UploadState.sent:
          await _markSent(docket.id);
        case UploadState.sending:
          _status[docket.id] = DocketStatus.sending;
        case UploadState.waiting:
          _status[docket.id] = DocketStatus.waiting;
        case UploadState.failed || null:
          await _handOver(docket);
      }
    }
    notifyListeners();
  }

  /// Opens the scanner; a finished scan becomes one PDF, saved on the phone and handed over to be sent.
  Future<ScanOutcome> scan() async {
    final problem = config.problem;
    if (problem != null) return NotSetUp(problem);
    if (_busy) return const ScanCancelled();
    _busy = true;
    notifyListeners();
    try {
      final result = await CunningDocumentScanner.scanDocuments(
        noOfPages: maxPages,
        scannerSource: ScannerSource.camera,
        output: ScanOutput.images,
        iosScannerOptions: iosOptions,
      );
      if (result == null || result.images.isEmpty) return const ScanCancelled();
      final pages = <Uint8List>[for (final path in result.images.take(maxPages)) await File(path).readAsBytes()];
      final scannedAt = _clock();
      final docket = Docket(id: newDocketId(_random), scannedAt: isoWithOffset(scannedAt), pages: pages.length);
      final pdf = await _makePdf(pages, docketTitle(scannedAt));
      if (pdf.length > maxPdfBytes) return DocketTooBig(pages.length, pdf.length);
      await outbox.add(docket, pdf);
      _dockets = <Docket>[docket, ..._dockets];
      await _handOver(docket);
      final dropped = result.discardedPages + max<int>(0, result.images.length - maxPages);
      return DocketQueued(docket, dropped: dropped);
    } on CunningDocumentScannerException catch (error) {
      if (error.code == 'permission_denied') return const CameraNotAllowed();
      return ScanFailed('The scanner stopped: ${error.message}${error.code == null ? '' : ' (${error.code})'}');
    } on FileSystemException catch (error) {
      return ScanFailed('The docket could not be saved on this phone: ${error.message}');
    } on Object catch (error) {
      return ScanFailed('The docket could not be made into a PDF: $error');
    } finally {
      unawaited(_cleanScannerCache());
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _handOver(Docket docket) async {
    _status[docket.id] = DocketStatus.sending;
    bool accepted;
    try {
      accepted = await uploader.send(docket);
    } on Object {
      accepted = false;
    }
    if (!accepted) _status[docket.id] = DocketStatus.waiting; // handed over again by sendWaiting
    notifyListeners();
  }

  void _onUpdate(UploadUpdate update) {
    final index = _dockets.indexWhere((d) => d.id == update.id);
    if (index < 0 || _dockets[index].isSent) return;
    switch (update.state) {
      case UploadState.sent:
        unawaited(_markSent(update.id).then((_) => notifyListeners()));
        return;
      case UploadState.sending:
        _status[update.id] = DocketStatus.sending;
      case UploadState.waiting:
        _status[update.id] = DocketStatus.waiting;
      case UploadState.failed:
        // An upload made with an older copy's settings is handed over again with this copy's.
        final turnedAway = update.currentSettings && refusedAnswers.contains(update.httpStatus);
        _status[update.id] = turnedAway ? DocketStatus.refused : DocketStatus.waiting;
    }
    notifyListeners();
  }

  Future<void> _markSent(String id) async {
    final index = _dockets.indexWhere((d) => d.id == id);
    if (index < 0 || _dockets[index].isSent) return;
    final now = _clock();
    try {
      final sent = await outbox.markSent(_dockets[index], now);
      final again = _dockets.indexWhere((d) => d.id == id);
      if (again >= 0) _dockets[again] = sent;
    } on FileSystemException {
      final again = _dockets.indexWhere((d) => d.id == id);
      if (again >= 0) _dockets[again] = _dockets[again].markSent(now); // shown as sent; the record catches up next launch
    }
    _status.remove(id);
  }

  Future<void> _cleanScannerCache() async {
    try {
      await CunningDocumentScanner.cleanCache();
    } on Object {
      // the scanner's own cache; the system reclaims it in time
    }
  }
}
