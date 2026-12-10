import 'dart:typed_data';


import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/main.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/pdf_maker.dart';
import 'package:docket_scanner/src/config.dart';
import 'package:docket_scanner/src/uploader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

DocketController? _current;

/// Lets real file work and the PDF isolate finish (until the app is no longer busy saving a scan), then
/// redraws.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
    if (i >= 4 && !(_current?.busy ?? false)) break;
  }
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump(const Duration(milliseconds: 50));
}

/// Lets real file work run and redraws until [finder] finds something, for up to about 10 seconds:
/// how long the phone's file system takes is not up to the test.
Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The app on an iPhone-sized screen. [prepare] runs before the first frame, when the scanner opens.
Future<(Rig, DateTime Function(), void Function(Duration))> startApp(
  WidgetTester tester, {
  UploadConfig? config,
  bool small = false,
  PdfMaker? makePdf,
  void Function(Rig rig)? prepare,
}) async {
  tester.view.physicalSize = small ? const Size(750, 1334) : const Size(1179, 2556);
  tester.view.devicePixelRatio = small ? 2 : 3;
  addTearDown(tester.view.reset);
  var now = DateTime(2026, 12, 10, 15, 30, 12);
  DateTime clock() => now;
  void advance(Duration by) => now = now.add(by);
  final rig = (await tester.runAsync(() => Rig.create(config: config, clock: clock, makePdf: makePdf)))!;
  _current = rig.controller;
  addTearDown(() => tester.runAsync(rig.dispose));
  prepare?.call(rig);
  await tester.pumpWidget(DocketApp(controller: rig.controller, clock: clock));
  await settle(tester);
  return (rig, clock, advance);
}

Future<void> goAwayAndBack(WidgetTester tester, void Function(Duration) advance, Duration away) async {
  final binding = tester.binding;
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  advance(away);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await settle(tester);
}

void main() {
  testWidgets('opening the app opens the scanner, and the scan is sent without anything to type', (tester) async {
    final (rig, _, _) = await startApp(tester, prepare: (rig) => rig.scanner.willScan(2));
    expect(rig.scanner.calls, hasLength(1));
    expect(find.byType(TextField), findsNothing);
    expect(rig.uploader.sent, hasLength(1));
    expect(find.text('Sending docket…'), findsOneWidget);
    expect(find.text('Docket saved. It sends by itself.'), findsOneWidget);
    expect(find.textContaining('2 pages · Sending'), findsOneWidget);

    rig.uploader.report(rig.uploader.sent.single.$1.id, UploadState.sent);
    await pumpUntil(tester, find.text('Docket sent')); // recording it as sent writes to the phone
    expect(find.text('Docket sent'), findsOneWidget);
    expect(find.textContaining('2 pages · Sent'), findsOneWidget);
  });

  testWidgets('closing the scanner leaves a big button to scan', (tester) async {
    final (rig, _, _) = await startApp(tester); // no reply queued: the scanner is closed
    expect(rig.scanner.calls, hasLength(1));
    expect(find.byType(AlertDialog), findsNothing);
    rig.scanner.willScan(1);
    await tester.tap(find.byKey(const Key('scan')));
    await settle(tester);
    expect(rig.scanner.calls, hasLength(2));
    expect(rig.uploader.sent, hasLength(1));
  });

  testWidgets('no signal: the docket says it is waiting and will send by itself', (tester) async {
    final (rig, _, _) = await startApp(tester, prepare: (rig) => rig.scanner.willScan(1));
    rig.uploader.report(rig.uploader.sent.single.$1.id, UploadState.waiting);
    await settle(tester);
    expect(find.text('Waiting for signal'), findsWidgets);
    expect(find.text('The docket is saved and sends by itself.'), findsOneWidget);
  });

  testWidgets('a refused token says the app needs updating', (tester) async {
    final (rig, _, _) = await startApp(tester, prepare: (rig) => rig.scanner.willScan(1));
    rig.uploader.report(rig.uploader.sent.single.$1.id, UploadState.failed, httpStatus: 401);
    await settle(tester);
    expect(find.byKey(const Key('refused')), findsOneWidget);
    expect(find.text('Not accepted'), findsOneWidget);
  });

  testWidgets('coming back to the app after a while opens the scanner again; a quick look does not', (tester) async {
    final (rig, _, advance) = await startApp(tester);
    expect(rig.scanner.calls, hasLength(1));
    await goAwayAndBack(tester, advance, const Duration(seconds: 5));
    expect(rig.scanner.calls, hasLength(1));
    await goAwayAndBack(tester, advance, const Duration(minutes: 2));
    expect(rig.scanner.calls, hasLength(2));
  });

  testWidgets('a build without upload settings says so and does not open the scanner', (tester) async {
    final (rig, _, _) = await startApp(tester, config: notSetUp);
    expect(rig.scanner.calls, isEmpty);
    expect(find.byKey(const Key('not-set-up')), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('scan'))).onPressed, isNull);
  });

  testWidgets('a refused camera explains where to turn it on', (tester) async {
    await startApp(tester, prepare: (rig) => rig.scanner.replies.add(CunningDocumentScannerException.permissionDenied()));
    expect(find.text('Camera is off for this app'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a docket too big to send says to scan it in two parts, and nothing is sent', (tester) async {
    final (rig, _, _) = await startApp(
      tester,
      makePdf: (pages, title) async => Uint8List(maxPdfBytes + 5 * 1024 * 1024),
      prepare: (rig) => rig.scanner.willScan(30),
    );
    expect(find.text('Docket too big to send'), findsOneWidget);
    expect(find.textContaining('These 30 pages come to 33.0 MB, more than the 28.0 MB'), findsOneWidget);
    expect(find.textContaining('scan the docket again in two parts'), findsOneWidget);
    expect(rig.uploader.sent, isEmpty);
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a small iPhone shows everything without overflowing', (tester) async {
    final (rig, _, _) = await startApp(tester, small: true, prepare: (rig) {
      for (var i = 0; i < 6; i++) {
        rig.scanner.willScan(1 + i);
      }
    });
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('scan')));
      await settle(tester);
    }
    expect(rig.uploader.sent, hasLength(6));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.textContaining('1 page · Sending'), 300, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });
}
