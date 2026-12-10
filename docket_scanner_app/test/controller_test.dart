import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/sender.dart';
import 'package:docket_scanner/src/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

void main() {
  late Rig rig;
  DocketController controller() => rig.controller;

  setUp(() async => rig = await Rig.create(settings: withEmail, clock: () => DateTime(2026, 12, 10, 15, 30)));
  tearDown(() => rig.dispose());

  group('scanning', () {
    test('copies the pages into the docket, saves it and empties the scanner cache', () async {
      rig.scanner.willScan(2);
      final outcome = await controller().scan(ScannerSource.camera);
      expect(outcome, isA<PagesAdded>().having((o) => o.count, 'count', 2));
      final pages = controller().docket.pages;
      expect(pages, hasLength(2));
      for (final page in pages) {
        expect(p.dirname(controller().pagePath(page)), rig.docketFolder.path);
        expect(File(controller().pagePath(page)).existsSync(), isTrue);
      }
      expect(rig.scanner.cleaned, 1);
      expect(rig.scanner.scratch.listSync(), isEmpty); // the scanner's own copies are gone
      final call = rig.scanner.calls.single;
      expect(call['source'], ScannerSource.camera);
      expect(call['output'], ScanOutput.images);
      expect(call['noOfPages'], maxPages);
      final ios = call['ios']! as IosScannerOptions;
      expect(ios.imageFormat, IosImageFormat.jpg);
      expect(ios.jpgCompressionQuality, 0.6);
      final reopened = await rig.reopen();
      expect(reopened.docket.pages, pages);
    });

    test('more scans add pages after the ones already there, within the page limit', () async {
      rig.scanner.willScan(2);
      await controller().scan(ScannerSource.camera);
      final first = controller().docket.pages;
      rig.scanner.willScan(1, discarded: 3);
      final outcome = await controller().scan(ScannerSource.gallery);
      expect(outcome, isA<PagesAdded>().having((o) => o.dropped, 'dropped', 3));
      expect(controller().docket.pages.take(2), first);
      expect(controller().docket.pages, hasLength(3));
      expect(rig.scanner.calls.last['noOfPages'], maxPages - 2);
      expect(rig.scanner.calls.last['source'], ScannerSource.gallery);
    });

    test('a cancelled scan changes nothing', () async {
      rig.scanner.replies.add(null);
      expect(await controller().scan(ScannerSource.camera), isA<ScanCancelled>());
      expect(controller().docket.pages, isEmpty);
      expect(controller().busy, isNull);
    });

    test('camera permission refused, and other scanner errors, are told apart', () async {
      rig.scanner.replies.add(const CunningDocumentScannerException.permissionDenied());
      expect(await controller().scan(ScannerSource.camera), isA<CameraNotAllowed>());
      rig.scanner.replies.add(const CunningDocumentScannerException('busy', code: 'ALREADY_ACTIVE'));
      final failed = await controller().scan(ScannerSource.camera);
      expect(failed, isA<ScanFailed>().having((o) => o.message, 'message', contains('ALREADY_ACTIVE')));
      expect(controller().busy, isNull);
    });

    test('a full docket does not open the scanner', () async {
      rig.scanner.willScan(maxPages);
      await controller().scan(ScannerSource.camera);
      expect(await controller().scan(ScannerSource.camera), isA<DocketFull>());
      expect(rig.scanner.calls, hasLength(1));
    });

    test('removing a page deletes its file', () async {
      rig.scanner.willScan(3);
      await controller().scan(ScannerSource.camera);
      final pages = controller().docket.pages;
      await controller().removePage(1);
      expect(controller().docket.pages, <String>[pages[0], pages[2]]);
      expect(File(controller().pagePath(pages[1])).existsSync(), isFalse);
      await controller().removePage(9); // out of range: ignored
      expect(controller().docket.pages, hasLength(2));
    });
  });

  group('details', () {
    test('are saved as they are typed', () async {
      controller().updateDetails(poNumber: '10457');
      controller().updateDetails(supplier: 'Acme Packaging', note: 'short');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final reopened = await rig.reopen();
      expect(reopened.docket.poNumber, '10457');
      expect(reopened.docket.supplier, 'Acme Packaging');
      expect(reopened.docket.note, 'short');
    });
  });

  group('sending', () {
    Future<void> scanned({int pages = 2}) async {
      controller().updateDetails(poNumber: 'po 10457', supplier: 'Acme Packaging');
      rig.scanner.willScan(pages);
      await controller().scan(ScannerSource.camera);
    }

    test('needs pages, and an address to send to', () async {
      expect(await controller().send(), isA<NothingToSend>());
      await scanned();
      await controller().saveSettings(const AppSettings());
      expect(await controller().send(), isA<NeedsDocketEmail>());
      expect(rig.sender.sent, isEmpty);
    });

    test('emails one PDF of every page; once Mail says sent, the docket is cleared', () async {
      await scanned(pages: 3);
      final pageFiles = controller().docket.pages.map(controller().pagePath).toList();
      final outcome = await controller().send();
      expect(outcome, isA<DocketSent>().having((o) => o.to, 'to', 'dockets@example.com'));
      final mail = rig.sender.sent.single;
      expect(mail.kind, 'email');
      expect(mail.to, 'dockets@example.com');
      expect(mail.subject, 'Delivery docket PO-10457 - Acme Packaging');
      expect(mail.body, contains('PO number: PO-10457\n'));
      expect(mail.body, contains('Pages: 3\n'));
      expect(mail.body, contains('Scanned by: Sam\n'));
      expect(p.basename(mail.attachmentPath), 'Docket PO-10457 Acme Packaging 2026-12-10 1530.pdf');
      expect(String.fromCharCodes(mail.pdf.sublist(0, 5)), '%PDF-');
      expect(pdfPageCount(mail.pdf), 3);
      expect(controller().docket.isBlank, isTrue);
      expect(controller().busy, isNull);
      for (final file in pageFiles) {
        expect(File(file).existsSync(), isFalse);
      }
      expect(rig.outbox.existsSync(), isFalse);
      expect((await rig.reopen()).docket.isBlank, isTrue);
    });

    test('a draft, or a discarded email, keeps the docket', () async {
      await scanned();
      rig.sender.mail = MailOutcome.saved;
      expect(await controller().send(), isA<SavedAsDraft>());
      expect(controller().docket.pages, hasLength(2));
      rig.sender.mail = MailOutcome.cancelled;
      expect(await controller().send(), isA<NotSent>());
      expect(controller().docket.pages, hasLength(2));
      expect(rig.outbox.listSync(), hasLength(1)); // only the latest PDF is kept
    });

    test('when the phone cannot say, the person is asked; yes clears the docket', () async {
      await scanned();
      rig.sender.mail = MailOutcome.unknown;
      final outcome = await controller().send();
      expect(outcome, isA<AskIfSent>().having((o) => o.viaShareSheet, 'viaShareSheet', isFalse));
      expect(controller().docket.pages, hasLength(2));
      await controller().confirmSent();
      expect(controller().docket.isBlank, isTrue);
      expect(rig.docketFolder.existsSync(), isFalse);
    });

    test('with no email account, the share sheet is offered with the address to send to', () async {
      await scanned();
      rig.sender.mail = MailOutcome.unavailable;
      final outcome = await controller().send();
      expect(outcome, isA<AskIfSent>().having((o) => o.viaShareSheet, 'viaShareSheet', isTrue));
      final share = rig.sender.sent.last;
      expect(share.kind, 'share');
      expect(share.body, contains('Send to: dockets@example.com'));
      expect(pdfPageCount(share.pdf), 2);
      rig.sender.shared = ShareOutcome.dismissed;
      expect(await controller().send(), isA<NotSent>());
      expect(controller().docket.pages, hasLength(2));
    });

    test('a failure keeps the docket and says why', () async {
      await scanned();
      rig.sender.failure = const SendFailure('The email could not be sent: no network');
      final outcome = await controller().send();
      expect(outcome, isA<SendFailed>().having((o) => o.message, 'message', contains('no network')));
      expect(controller().docket.pages, hasLength(2));
      expect(controller().busy, isNull);
    });

    test('a page file that has gone is reported, not sent half-done', () async {
      await scanned();
      await File(controller().pagePath(controller().docket.pages.first)).delete();
      final outcome = await controller().send();
      expect(outcome, isA<SendFailed>());
      expect(rig.sender.sent, isEmpty);
    });

    test('a second tap while sending does nothing', () async {
      await scanned();
      final first = controller().send();
      expect(await controller().send(), isA<StillWorking>());
      expect(await first, isA<DocketSent>());
      expect(rig.sender.sent, hasLength(1));
    });

    test('discard deletes the docket', () async {
      await scanned();
      await controller().discard();
      expect(controller().docket.isBlank, isTrue);
      expect(rig.docketFolder.existsSync(), isFalse);
    });
  });
}
