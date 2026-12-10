import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/main.dart';
import 'package:docket_scanner/src/sender.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Pumps frames, letting real file work run in between, until [done] holds.
Future<void> settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump();
  expect(done(), isTrue, reason: 'the screen never got there');
}

/// Shows the app on an iPhone-sized screen ([small]: the smallest current iPhone).
Future<Rig> startApp(WidgetTester tester, {bool withAddress = true, bool small = false}) async {
  tester.view.devicePixelRatio = small ? 2.0 : 3.0;
  tester.view.physicalSize = small ? const Size(750, 1334) : const Size(1179, 2556);
  addTearDown(tester.view.reset);
  final rig = (await tester.runAsync(() => Rig.create(settings: withAddress ? withEmail : null)))!;
  addTearDown(() => tester.runAsync(rig.dispose));
  await tester.pumpWidget(DocketApp(controller: rig.controller));
  return rig;
}

FilledButton sendButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.ancestor(of: find.text('Send docket'), matching: find.bySubtype<FilledButton>()));

void main() {
  testWidgets('a new install asks for the address, and cannot send without pages', (tester) async {
    await startApp(tester, withAddress: false);
    expect(find.text('Set where dockets are sent'), findsOneWidget);
    expect(find.text('Pages (0)'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull);
  });

  testWidgets('settings refuse a bad address and save a good one', (tester) async {
    final rig = await startApp(tester, withAddress: false);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('docket-email')), 'not an address');
    await tester.tap(find.byKey(const Key('save-settings')));
    await tester.pump();
    expect(find.text('Enter one email address, like dockets@example.com'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('docket-email')), ' dockets@example.com ');
    await tester.enterText(find.byKey(const Key('scanned-by')), 'Sam');
    await tester.tap(find.byKey(const Key('save-settings')));
    await settle(tester, () => find.text('Docket Scanner').evaluate().isNotEmpty && find.text('Settings').evaluate().isEmpty);
    expect(rig.controller.settings.docketEmail, 'dockets@example.com');
    expect(rig.controller.settings.scannedBy, 'Sam');
    expect(find.text('Set where dockets are sent'), findsNothing);
  });

  testWidgets('scan, check the PO number, send, and confirm', (tester) async {
    final rig = await startApp(tester);
    await tester.enterText(find.byKey(const Key('po-number')), '10457');
    await tester.pump();
    expect(find.text('Sent as PO-10457'), findsOneWidget);

    await tester.runAsync(() async => rig.scanner.willScan(2));
    await tester.tap(find.byKey(const Key('scan')));
    await settle(tester, () => find.text('Pages (2)').evaluate().isNotEmpty);
    expect(find.text('Added 2 pages.'), findsOneWidget);
    expect(find.text('Scan more pages'), findsOneWidget);
    expect(sendButton(tester).onPressed, isNotNull);

    rig.sender.mail = MailOutcome.unknown; // as on Android: the phone does not say
    await tester.tap(find.text('Send docket'));
    await settle(tester, () => find.text('Did the docket go?').evaluate().isNotEmpty);
    expect(rig.sender.sent.single.subject, 'Delivery docket PO-10457');
    await tester.tap(find.text('Yes, it went'));
    await settle(tester, () => find.text('Pages (0)').evaluate().isNotEmpty);
    final poField = tester.widget<TextField>(find.byKey(const Key('po-number')));
    expect(poField.controller!.text, isEmpty); // ready for the next docket
  });

  testWidgets('fits a small iPhone with a full set of details and pages', (tester) async {
    final rig = await startApp(tester, small: true);
    await tester.enterText(find.byKey(const Key('po-number')), 'po 10457');
    await tester.enterText(find.byKey(const Key('supplier')), 'A supplier with a long trading name');
    await tester.enterText(find.byKey(const Key('note')), 'Two cartons short.\nOne box damaged.\nDriver waited.');
    await tester.runAsync(() async => rig.scanner.willScan(7));
    await tester.tap(find.byKey(const Key('scan')));
    await settle(tester, () => find.text('Pages (7)').evaluate().isNotEmpty);
    await tester.scrollUntilVisible(find.byKey(const Key('photos')), 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
    expect(find.text('Scan more pages'), findsOneWidget);
    expect(tester.takeException(), isNull); // no layout overflow
  });

  testWidgets('removing a page asks first', (tester) async {
    final rig = await startApp(tester);
    await tester.runAsync(() async => rig.scanner.willScan(2));
    await tester.tap(find.byKey(const Key('scan')));
    await settle(tester, () => find.text('Pages (2)').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Remove page 2'));
    await tester.pumpAndSettle();
    expect(find.text('Remove page 2?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(find.text('Pages (2)'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove page 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await settle(tester, () => find.text('Pages (1)').evaluate().isNotEmpty);
  });

  testWidgets('a refused camera explains where to turn it on', (tester) async {
    final rig = await startApp(tester);
    rig.scanner.replies.add(const CunningDocumentScannerException.permissionDenied());
    await tester.tap(find.byKey(const Key('scan')));
    await settle(tester, () => find.text('Camera is off for this app').evaluate().isNotEmpty);
    expect(find.textContaining('Settings app'), findsOneWidget);
  });
}
