import 'dart:io';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/uploader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Rig rig;

  setUp(() async => rig = await Rig.create());
  tearDown(() => rig.dispose());

  DocketController controller() => rig.controller;

  Future<Docket> scanOne({int pages = 2}) async {
    rig.scanner.willScan(pages);
    final outcome = await controller().scan();
    expect(outcome, isA<DocketQueued>());
    return (outcome as DocketQueued).docket;
  }

  group('scanning', () {
    test('a scan becomes one PDF on the phone, handed straight over to be sent', () async {
      final docket = await scanOne(pages: 3);
      expect(isDocketId(docket.id), isTrue);
      expect(docket.pages, 3);
      expect(docket.scannedAt, startsWith('2026-12-10T15:30:12'));
      expect(rig.files(), <String>['${docket.id}.json', '${docket.id}.pdf']);
      final (handed, pdf) = rig.uploader.sent.single;
      expect(handed.id, docket.id);
      expect(pdfPageCount(pdf), 3);
      expect(controller().dockets.single.id, docket.id);
      expect(controller().statusOf(docket), DocketStatus.sending);
      expect(controller().busy, isFalse);
    });

    test('asks the scanner for camera pages as JPEG, and clears its cache afterwards', () async {
      await scanOne();
      final call = rig.scanner.calls.single;
      expect(call['noOfPages'], maxPages);
      expect(call['source'], ScannerSource.camera);
      expect(call['output'], ScanOutput.images);
      expect((call['ios'] as IosScannerOptions?)?.imageFormat, IosImageFormat.jpg);
      await waitUntil(() => rig.scanner.cleaned > 0);
      expect(rig.scanner.cleaned, 1);
      expect(rig.scanner.scratch.listSync(), isEmpty);
    });

    test('each docket gets its own id', () async {
      final a = await scanOne();
      final b = await scanOne();
      expect(a.id, isNot(b.id));
      expect(controller().dockets.map((d) => d.id), <String>[b.id, a.id]);
    });

    test('closing the scanner sends nothing', () async {
      rig.scanner.replies.add(null);
      expect(await controller().scan(), isA<ScanCancelled>());
      rig.scanner.replies.add(const ScanResult(images: <String>[]));
      expect(await controller().scan(), isA<ScanCancelled>());
      expect(rig.uploader.sent, isEmpty);
      expect(rig.files(), isEmpty);
    });

    test('a refused camera is reported as such', () async {
      rig.scanner.replies.add(CunningDocumentScannerException.permissionDenied());
      expect(await controller().scan(), isA<CameraNotAllowed>());
    });

    test('other scanner errors are reported, and nothing is sent', () async {
      rig.scanner.replies.add(const CunningDocumentScannerException('busy', code: 'ALREADY_ACTIVE'));
      final outcome = await controller().scan();
      expect(outcome, isA<ScanFailed>().having((o) => o.message, 'message', contains('busy')));
      expect(rig.uploader.sent, isEmpty);
    });

    test('a page the phone cannot read fails the scan rather than sending part of a docket', () async {
      rig.scanner.replies.add(const ScanResult(images: <String>['/nowhere/DOCUMENT_SCAN_x.jpg']));
      expect(await controller().scan(), isA<ScanFailed>());
      expect(rig.uploader.sent, isEmpty);
      expect(rig.files(), isEmpty);
    });

    test('a docket too big to send is turned down before anything is saved or sent', () async {
      final big = await Rig.create(makePdf: (pages, title) async => Uint8List(maxPdfBytes + 1));
      addTearDown(big.dispose);
      big.scanner.willScan(3);
      final outcome = await big.controller.scan();
      expect(outcome, isA<DocketTooBig>().having((o) => o.pages, 'pages', 3).having((o) => o.bytes, 'bytes', maxPdfBytes + 1));
      expect(big.controller.dockets, isEmpty);
      expect(big.files(), isEmpty);
      expect(big.uploader.sent, isEmpty);
      await waitUntil(() => big.scanner.cleaned > 0);
      expect(big.scanner.cleaned, 1);
    });

    test('a docket right at the size limit is sent', () async {
      final atLimit = await Rig.create(makePdf: (pages, title) async => Uint8List(maxPdfBytes));
      addTearDown(atLimit.dispose);
      atLimit.scanner.willScan(1);
      expect(await atLimit.controller.scan(), isA<DocketQueued>());
      expect(atLimit.uploader.sent.single.$2, hasLength(maxPdfBytes));
    });

    test('pages beyond the limit are reported as left out', () async {
      rig.scanner.willScan(2, discarded: 1);
      final outcome = await controller().scan() as DocketQueued;
      expect(outcome.dropped, 1);
    });

    test('a second scan while one is open is ignored', () async {
      rig.scanner.willScan(1);
      final first = controller().scan();
      expect(await controller().scan(), isA<ScanCancelled>());
      expect(await first, isA<DocketQueued>());
      expect(rig.scanner.calls, hasLength(1));
    });

    test('a build without upload settings does not open the scanner', () async {
      final bare = await Rig.create(config: notSetUp);
      addTearDown(bare.dispose);
      expect(await bare.controller.scan(), isA<NotSetUp>());
      expect(bare.scanner.calls, isEmpty);
      expect(bare.uploader.starts, 0);
    });
  });

  group('sending', () {
    test('once the receiver has it, the docket shows as sent and its PDF is deleted', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.sent);
      await waitUntil(() => controller().dockets.single.isSent);
      expect(controller().statusOf(controller().dockets.single), DocketStatus.sent);
      expect(rig.files(), <String>['${docket.id}.json']);
    });

    test('no signal shows as waiting, and the docket stays', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.waiting);
      expect(controller().statusOf(docket), DocketStatus.waiting);
      expect(rig.files(), contains('${docket.id}.pdf'));
    });

    test('an upload that gave up is handed over again later', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.failed, httpStatus: 503);
      expect(controller().statusOf(docket), DocketStatus.waiting);
      await controller().sendWaiting();
      expect(rig.uploader.sent.map((s) => s.$1.id), <String>[docket.id, docket.id]);
      expect(controller().statusOf(docket), DocketStatus.sending);
    });

    test('answers the receiver would give again are shown as not accepted, and not sent again', () async {
      for (final code in <int>[400, 404, 411, 413, 415]) {
        final docket = await scanOne();
        rig.uploader.report(docket.id, UploadState.failed, httpStatus: code);
        expect(controller().statusOf(docket), DocketStatus.refused, reason: 'HTTP $code');
      }
      final before = rig.uploader.sent.length;
      await controller().sendWaiting();
      expect(rig.uploader.sent, hasLength(before));
    });

    test('a refusal of an upload an older copy of the app made is not held against this copy', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.failed, httpStatus: 401, currentSettings: false);
      expect(controller().statusOf(docket), DocketStatus.waiting);
      expect(controller().refused, isFalse);
      await controller().sendWaiting();
      expect(rig.uploader.sent.map((s) => s.$1.id), <String>[docket.id, docket.id]);
    });

    test('a refused token is shown, and the docket is kept for the next copy of the app', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.failed, httpStatus: 401);
      expect(controller().statusOf(docket), DocketStatus.refused);
      expect(controller().refused, isTrue);
      await controller().sendWaiting();
      expect(rig.uploader.sent, hasLength(1), reason: 'the same token would only be refused again');
      expect(controller().statusOf(docket), DocketStatus.refused);
      expect(rig.files(), contains('${docket.id}.pdf'));

      final (again, uploader) = await rig.reopen();
      addTearDown(again.dispose);
      expect(uploader.sent.single.$1.id, docket.id);
      expect(again.refused, isFalse);
    });

    test('if the phone will not take the upload, the docket waits and is handed over later', () async {
      rig.uploader.accept = false;
      final docket = await scanOne();
      expect(controller().statusOf(docket), DocketStatus.waiting);
      rig.uploader.accept = Exception('boom');
      await controller().sendWaiting();
      expect(controller().statusOf(docket), DocketStatus.waiting);
      rig.uploader.accept = true;
      await controller().sendWaiting();
      expect(controller().statusOf(docket), DocketStatus.sending);
    });

    test('uploads already on their way are not handed over twice', () async {
      await scanOne();
      await controller().sendWaiting();
      await controller().sendWaiting();
      expect(rig.uploader.sent, hasLength(1));
    });

    test('updates for unknown or already-sent dockets are ignored', () async {
      final docket = await scanOne();
      rig.uploader.report('11111111-1111-4111-8111-111111111111', UploadState.sent);
      rig.uploader.report(docket.id, UploadState.sent);
      await waitUntil(() => controller().dockets.single.isSent);
      rig.uploader.report(docket.id, UploadState.failed, httpStatus: 401);
      expect(controller().statusOf(controller().dockets.single), DocketStatus.sent);
      expect(controller().refused, isFalse);
    });
  });

  group('after the app was closed', () {
    test('dockets are still there, and unsent ones are handed over again', () async {
      final docket = await scanOne();
      rig.uploader.states.remove(docket.id); // the phone forgot the upload
      final (again, uploader) = await rig.reopen();
      addTearDown(again.dispose);
      expect(again.dockets.single.id, docket.id);
      expect(uploader.starts, 1);
      expect(uploader.sent.single.$1.id, docket.id);
    });

    test('an upload that finished while the app was closed is recorded as sent', () async {
      final docket = await scanOne();
      rig.uploader.states[docket.id] = UploadState.sent;
      final (again, uploader) = await rig.reopen();
      addTearDown(again.dispose);
      expect(again.statusOf(again.dockets.single), DocketStatus.sent);
      expect(uploader.sent, isEmpty);
      expect(rig.files(), <String>['${docket.id}.json']);
    });

    test('an upload still going is left alone', () async {
      final docket = await scanOne();
      rig.uploader.states[docket.id] = UploadState.waiting;
      final (again, uploader) = await rig.reopen();
      addTearDown(again.dispose);
      expect(uploader.sent, isEmpty);
      expect(again.statusOf(again.dockets.single), DocketStatus.waiting);
    });

    test('sent dockets drop off the list after a week', () async {
      final docket = await scanOne();
      rig.uploader.report(docket.id, UploadState.sent);
      await waitUntil(() => controller().dockets.single.isSent);
      final (later, _) = await rig.reopen(clock: () => DateTime(2026, 12, 18));
      addTearDown(later.dispose);
      expect(later.dockets, isEmpty);
    });

    test('if the upload service cannot start, it is tried again on the next round', () async {
      await scanOne();
      final fresh = FakeUploader()..startFails = Exception('no');
      fresh.outbox = rig.outbox;
      final again = DocketController(outbox: rig.outbox, uploader: fresh, config: ready);
      addTearDown(again.dispose);
      await again.load();
      expect(fresh.sent, isEmpty);
      fresh.startFails = null;
      await again.sendWaiting();
      expect(fresh.starts, 2);
      expect(fresh.sent, hasLength(1));
    });

    test('a damaged outbox does not stop the app', () async {
      await rig.outboxFolder.create(recursive: true);
      await File('${rig.outboxFolder.path}/junk.json').writeAsString('{');
      final (again, _) = await rig.reopen();
      addTearDown(again.dispose);
      expect(again.dockets, isEmpty);
    });
  });
}
