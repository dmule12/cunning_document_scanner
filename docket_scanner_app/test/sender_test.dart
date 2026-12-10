// The real PlatformDocketSender, run against the email and share plugins' own Dart code,
// with only their native side faked: what iOS and Android answer over the method channels.

import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket_store.dart';
import 'package:docket_scanner/src/sender.dart';
import 'package:docket_scanner/src/settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_email_sender_method_channel/flutter_email_sender_method_channel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

/// What iOS's getCapabilities answers when Apple Mail has an account.
const appleMail = <String, Object?>{'canSend': true, 'composer': 'native'};

/// No account in Apple Mail, but the Mail app (or Gmail, or Outlook) opens `mailto:` links.
const mailtoOnly = <String, Object?>{'canSend': true, 'composer': 'mailto'};

/// No app on the phone opens `mailto:` links at all.
const noMailApp = <String, Object?>{'canSend': false, 'composer': 'mailto'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mailChannel = MethodChannel('flutter_email_sender');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> mailCalls;
  late List<MethodCall> shareCalls;
  late Directory root;

  /// Fakes the native email side: [capabilities] for getCapabilities, and [onSend] for send.
  void nativeMail(Map<String, Object?> capabilities, {Object? Function()? onSend}) {
    messenger.setMockMethodCallHandler(mailChannel, (call) async {
      mailCalls.add(call);
      if (call.method == 'getCapabilities') return capabilities;
      if (call.method == 'send') return (onSend ?? () => 'sent')();
      return null;
    });
  }

  /// Fakes the native share sheet, answering [result] (`''` means it was closed).
  void nativeShare(String result) {
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      shareCalls.add(call);
      return result;
    });
  }

  Future<MailOutcome> email() => const PlatformDocketSender().email(
    to: 'dockets@example.com',
    subject: 'Delivery docket PO-10457',
    body: 'Delivery docket\nPO number: PO-10457\n',
    attachmentPath: p.join(root.path, 'Docket PO-10457 2026-12-10 1530.pdf'),
  );

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    MethodChannelFlutterEmailSender.registerWith();
    mailCalls = <MethodCall>[];
    shareCalls = <MethodCall>[];
    root = await Directory.systemTemp.createTemp('sender_test_');
    await File(p.join(root.path, 'Docket PO-10457 2026-12-10 1530.pdf')).writeAsBytes(<int>[1, 2, 3]);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(mailChannel, null);
    messenger.setMockMethodCallHandler(shareChannel, null);
    await root.delete(recursive: true);
  });

  group('email on iPhone', () {
    test('with Apple Mail set up, opens Mail with the PDF and reports how it was left', () async {
      for (final (native, outcome) in <(String?, MailOutcome)>[
        ('sent', MailOutcome.sent),
        ('saved', MailOutcome.saved),
        ('cancelled', MailOutcome.cancelled),
        (null, MailOutcome.unknown),
      ]) {
        mailCalls.clear();
        nativeMail(appleMail, onSend: () => native);
        expect(await email(), outcome, reason: '$native');
        expect(mailCalls.last.method, 'send');
      }
      final args = mailCalls.last.arguments as Map<Object?, Object?>;
      expect(args['recipients'], <String>['dockets@example.com']);
      expect(args['subject'], 'Delivery docket PO-10457');
      expect(args['body'], 'Delivery docket\nPO number: PO-10457\n');
      expect(args.toString(), contains('Docket PO-10457 2026-12-10 1530.pdf'));
    });

    test('with no Apple Mail account, says Mail is unavailable instead of failing', () async {
      nativeMail(mailtoOnly);
      expect(await email(), MailOutcome.unavailable);
      expect(mailCalls.map((c) => c.method), isNot(contains('send')));
    });

    test('with no mail app at all, says Mail is unavailable', () async {
      nativeMail(noMailApp);
      expect(await email(), MailOutcome.unavailable);
      expect(mailCalls.map((c) => c.method), isNot(contains('send')));
    });

    test('if Mail itself turns the attachment down, still says unavailable', () async {
      for (final code in <String>['unsupported', 'not_available']) {
        nativeMail(appleMail, onSend: () => throw PlatformException(code: code, message: 'no'));
        expect(await email(), MailOutcome.unavailable, reason: code);
      }
    });

    test('any other Mail error is a SendFailure a person can read', () async {
      nativeMail(appleMail, onSend: () => throw PlatformException(code: 'send_failed', message: 'Mail is offline'));
      await expectLater(
        email(),
        throwsA(isA<SendFailure>().having((f) => f.message, 'message', contains('Mail is offline'))),
      );
    });
  });

  test('email on Android opens the email app when one is installed', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    nativeMail(<String, Object?>{'canSend': true}, onSend: () => 'unknown');
    expect(await email(), MailOutcome.unknown);
    expect(mailCalls.map((c) => c.method), contains('send'));

    mailCalls.clear();
    nativeMail(<String, Object?>{'canSend': false});
    expect(await email(), MailOutcome.unavailable);
    expect(mailCalls.map((c) => c.method), isNot(contains('send')));
  });

  test('share reports whether an app was picked', () async {
    final pdf = p.join(root.path, 'Docket PO-10457 2026-12-10 1530.pdf');
    Future<ShareOutcome> share() =>
        const PlatformDocketSender().share(attachmentPath: pdf, subject: 'Delivery docket', text: 'Send to: x');
    nativeShare('com.google.Gmail.ShareExtension');
    expect(await share(), ShareOutcome.picked);
    nativeShare('');
    expect(await share(), ShareOutcome.dismissed);
    final args = shareCalls.first.arguments as Map<Object?, Object?>;
    expect(args['subject'], 'Delivery docket');
    expect(args.toString(), contains(pdf));
    expect(args.toString(), contains('application/pdf'));
  });

  group('sending a docket from an iPhone with no Apple Mail account', () {
    late DocketController controller;

    setUp(() async {
      final scanner = FakeScanner(await Directory(p.join(root.path, 'scanner')).create());
      CunningDocumentScannerPlatform.instance = scanner;
      final settingsStore = SettingsStore(File(p.join(root.path, 'support', 'settings.json')));
      await settingsStore.save(withEmail);
      controller = DocketController(
        store: DocketStore(Directory(p.join(root.path, 'support', 'docket'))),
        settingsStore: settingsStore,
        sender: const PlatformDocketSender(),
        outbox: Directory(p.join(root.path, 'tmp', 'outbox')),
        makePdf: (pages, title) async => Uint8List.fromList(<int>[1, 2, 3]),
        clock: () => DateTime(2026, 12, 10, 15, 30),
      );
      await controller.load();
      scanner.willScan(2);
      await controller.scan(ScannerSource.camera);
      controller.updateDetails(poNumber: '10457');
    });

    test('opens the share sheet with the PDF and asks whether it went', () async {
      nativeMail(mailtoOnly);
      nativeShare('com.google.Gmail.ShareExtension');
      final outcome = await controller.send();
      expect(outcome, isA<AskIfSent>().having((o) => o.viaShareSheet, 'viaShareSheet', isTrue));
      expect(shareCalls, hasLength(1));
      final args = shareCalls.single.arguments as Map<Object?, Object?>;
      expect(args['text'], contains('Send to: dockets@example.com'));
      expect(args.toString(), contains('Docket PO-10457 2026-12-10 1530.pdf'));
      expect(controller.docket.pages, hasLength(2), reason: 'kept until the person says it went');
    });

    test('keeps the docket if the share sheet is closed', () async {
      nativeMail(mailtoOnly);
      nativeShare('');
      expect(await controller.send(), isA<NotSent>());
      expect(controller.docket.pages, hasLength(2));
    });
  });
}
