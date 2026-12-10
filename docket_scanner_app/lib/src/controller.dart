import 'dart:async';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'docket.dart';
import 'docket_store.dart';
import 'pdf_maker.dart';
import 'sender.dart';
import 'settings.dart';

/// What a scan did, for the screen to tell the person.
sealed class ScanOutcome {
  const ScanOutcome();
}

/// Pages were added to the docket. [dropped] pages went over [maxPages] and were left out.
final class PagesAdded extends ScanOutcome {
  const PagesAdded(this.count, {this.dropped = 0});
  final int count;
  final int dropped;
}

/// The scanner was closed without scanning anything.
final class ScanCancelled extends ScanOutcome {
  const ScanCancelled();
}

/// The phone does not let the app use the camera.
final class CameraNotAllowed extends ScanOutcome {
  const CameraNotAllowed();
}

/// The docket already has [maxPages] pages.
final class DocketFull extends ScanOutcome {
  const DocketFull();
}

/// The scan failed; [message] says why.
final class ScanFailed extends ScanOutcome {
  const ScanFailed(this.message);
  final String message;
}

/// What sending did, for the screen to tell the person.
sealed class SendOutcome {
  const SendOutcome();
}

/// No address to send dockets to has been set.
final class NeedsDocketEmail extends SendOutcome {
  const NeedsDocketEmail();
}

/// The docket has no pages yet.
final class NothingToSend extends SendOutcome {
  const NothingToSend();
}

/// Something else is still in progress (a second tap on Send, for example).
final class StillWorking extends SendOutcome {
  const StillWorking();
}

/// The email was sent (or queued to send) and the docket was cleared for the next one.
final class DocketSent extends SendOutcome {
  const DocketSent(this.to);
  final String to;
}

/// The email was saved as a draft; the docket stays on the phone.
final class SavedAsDraft extends SendOutcome {
  const SavedAsDraft();
}

/// The email or share sheet was closed without sending; the docket stays on the phone.
final class NotSent extends SendOutcome {
  const NotSent();
}

/// The phone cannot tell whether the email went, so the person is asked.
final class AskIfSent extends SendOutcome {
  const AskIfSent(this.to, {required this.viaShareSheet});
  final String to;

  /// True when there was no email account to compose with and the share sheet was used.
  final bool viaShareSheet;
}

/// Sending failed; [message] says why. The docket stays on the phone.
final class SendFailed extends SendOutcome {
  const SendFailed(this.message);
  final String message;
}

/// The app's state and everything it does: one docket at a time, kept on the phone until it
/// has been sent.
class DocketController extends ChangeNotifier {
  DocketController({
    required this.store,
    required this.settingsStore,
    required this.sender,
    required this.outbox,
    PdfMaker? makePdf,
    DateTime Function()? clock,
  })  : _makePdf = makePdf ?? makePdfInBackground,
        _clock = clock ?? DateTime.now;

  final DocketStore store;
  final SettingsStore settingsStore;
  final DocketSender sender;

  /// Where the PDF being sent is written. It is emptied before each send and once a
  /// docket is finished.
  final Directory outbox;

  final PdfMaker _makePdf;
  final DateTime Function() _clock;

  late Docket _docket = Docket.empty(_clock());
  AppSettings _settings = const AppSettings();
  String? _busy;

  Docket get docket => _docket;
  AppSettings get settings => _settings;

  /// What the app is doing right now, or null when it is free.
  String? get busy => _busy;

  /// The scanner's JPEG quality on iPhone: small files that still read clearly.
  @visibleForTesting
  static final IosScannerOptions iosOptions =
      IosScannerOptions(imageFormat: IosImageFormat.jpg, jpgCompressionQuality: 0.6);

  /// Reads the saved settings and any docket left from last time.
  Future<void> load() async {
    _settings = await settingsStore.load();
    _docket = await store.load(_clock());
    notifyListeners();
  }

  /// The file of a page of the current docket.
  String pagePath(String page) => store.pathOf(page);

  /// Records what was typed. The docket is saved straight away.
  void updateDetails({String? poNumber, String? supplier, String? note}) {
    _docket = _docket.copyWith(poNumber: poNumber, supplier: supplier, note: note);
    notifyListeners();
    unawaited(_saveQuietly());
  }

  /// Opens the scanner and adds what it returns to the docket.
  Future<ScanOutcome> scan(ScannerSource source) async {
    if (_busy != null) return const ScanCancelled();
    final room = maxPages - _docket.pages.length;
    if (room <= 0) return const DocketFull();
    _setBusy('Scanning');
    try {
      final result = await CunningDocumentScanner.scanDocuments(
        noOfPages: room,
        scannerSource: source,
        output: ScanOutput.images,
        iosScannerOptions: iosOptions,
      );
      if (result == null || result.images.isEmpty) return const ScanCancelled();
      final names = await store.importPages(result.images);
      _docket = _docket.copyWith(pages: <String>[..._docket.pages, ...names]);
      await _saveQuietly(); // saved before the pages are reported, so closing the app cannot lose them
      return PagesAdded(names.length, dropped: result.discardedPages);
    } on CunningDocumentScannerException catch (error) {
      if (error.code == 'permission_denied') return const CameraNotAllowed();
      return ScanFailed('The scanner stopped: ${error.message}${error.code == null ? '' : ' (${error.code})'}');
    } on FileSystemException catch (error) {
      return ScanFailed('The scanned pages could not be saved on this phone: ${error.message}');
    } finally {
      unawaited(_cleanScannerCache());
      _setBusy(null);
    }
  }

  /// Removes one page from the docket and deletes its file.
  Future<void> removePage(int index) async {
    if (_busy != null || index < 0 || index >= _docket.pages.length) return;
    final page = _docket.pages[index];
    _docket = _docket.copyWith(pages: <String>[..._docket.pages]..removeAt(index));
    notifyListeners();
    await _saveQuietly();
    await store.deletePages(<String>[page]);
  }

  /// Makes the PDF and opens an email to the docket address with it attached.
  ///
  /// The docket is cleared only once the email is known to have gone: when Apple Mail
  /// says so, or when the person confirms it after [AskIfSent].
  Future<SendOutcome> send({Rect? shareOrigin}) async {
    if (_busy != null) return const StillWorking();
    if (_docket.pages.isEmpty) return const NothingToSend();
    if (!_settings.hasDocketEmail) return const NeedsDocketEmail();
    final docket = _docket;
    final to = _settings.docketEmail.trim();
    final sentAt = _clock();
    final subject = docketSubject(docket);
    final body = docketBody(docket, sentAt: sentAt, scannedBy: _settings.scannedBy);
    _setBusy('Preparing the PDF');
    try {
      final pages = <Uint8List>[
        for (final page in docket.pages) await File(store.pathOf(page)).readAsBytes(),
      ];
      final pdf = await _makePdf(pages, subject);
      await _emptyOutbox();
      await outbox.create(recursive: true);
      final file = File(p.join(outbox.path, docketFileName(docket, sentAt)));
      await file.writeAsBytes(pdf, flush: true);
      _setBusy('Opening the email');
      final outcome = await sender.email(to: to, subject: subject, body: body, attachmentPath: file.path);
      switch (outcome) {
        case MailOutcome.sent:
          await _finish();
          return DocketSent(to);
        case MailOutcome.saved:
          return const SavedAsDraft();
        case MailOutcome.cancelled:
          return const NotSent();
        case MailOutcome.unknown:
          return AskIfSent(to, viaShareSheet: false);
        case MailOutcome.unavailable:
          _setBusy('Opening the share sheet');
          final shared = await sender.share(
            attachmentPath: file.path,
            subject: subject,
            text: '${body}Send to: $to\n',
            origin: shareOrigin,
          );
          return shared == ShareOutcome.dismissed ? const NotSent() : AskIfSent(to, viaShareSheet: true);
      }
    } on SendFailure catch (error) {
      return SendFailed(error.message);
    } on FileSystemException catch (error) {
      return SendFailed('The PDF could not be made on this phone: ${error.message}');
    } catch (error) {
      return SendFailed('The PDF could not be made: $error');
    } finally {
      _setBusy(null);
    }
  }

  /// The person confirmed the email went: clear the docket for the next one.
  Future<void> confirmSent() => _finish();

  /// Throws the current docket away, pages and all.
  Future<void> discard() => _finish();

  /// Saves new settings.
  Future<void> saveSettings(AppSettings settings) async {
    await settingsStore.save(settings);
    _settings = settings;
    notifyListeners();
  }

  Future<void> _finish() async {
    _docket = Docket.empty(_clock());
    notifyListeners();
    await store.clear();
    await _emptyOutbox();
  }

  Future<void> _saveQuietly() async {
    try {
      await store.save(_docket);
    } catch (_) {
      // A failed save leaves the docket in memory, so sending still works; the next change
      // tries again.
    }
  }

  Future<void> _emptyOutbox() async {
    try {
      if (await outbox.exists()) await outbox.delete(recursive: true);
    } on FileSystemException {
      // a stale PDF left behind is harmless; the next send tries again
    }
  }

  Future<void> _cleanScannerCache() async {
    try {
      await CunningDocumentScanner.cleanCache();
    } catch (_) {
      // the scanner's own cache; the system reclaims it in time
    }
  }

  void _setBusy(String? what) {
    _busy = what;
    notifyListeners();
  }
}
