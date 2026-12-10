import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket_store.dart';
import 'package:docket_scanner/src/sender.dart';
import 'package:docket_scanner/src/settings.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// A small JPEG of [width] x [height] pixels.
Uint8List jpeg(int width, int height, {int shade = 200}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(shade, shade, shade));
  return img.encodeJpg(image, quality: 80);
}

/// A small PNG of [width] x [height] pixels.
Uint8List png(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(10, 120, 200));
  return img.encodePng(image);
}

/// Stands in for the native scanner. Each scan answers with the next queued reply: a
/// [ScanResult], null (cancelled) or an exception to throw.
class FakeScanner implements CunningDocumentScannerPlatform {
  FakeScanner(this.scratch);

  final Directory scratch;
  final List<Object?> replies = <Object?>[];
  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];
  int cleaned = 0;
  int _made = 0;

  /// Queues a scan that returns [count] fresh JPEG pages written to the scratch folder.
  void willScan(int count, {int discarded = 0}) {
    final paths = <String>[];
    for (var i = 0; i < count; i++) {
      final file = File(p.join(scratch.path, 'DOCUMENT_SCAN_${_made++}.jpg'));
      file.writeAsBytesSync(jpeg(120, 160, shade: 50 + i * 20));
      paths.add(file.path);
    }
    replies.add(ScanResult(images: paths, discardedPages: discarded));
  }

  @override
  Future<ScanResult?> scanDocuments({
    required int noOfPages,
    required ScannerSource scannerSource,
    required ScanOutput output,
    required AndroidScannerMode androidScannerMode,
    IosScannerOptions? iosScannerOptions,
  }) async {
    calls.add(<String, Object?>{
      'noOfPages': noOfPages,
      'source': scannerSource,
      'output': output,
      'ios': iosScannerOptions,
    });
    final reply = replies.isEmpty ? null : replies.removeAt(0);
    if (reply is Exception) throw reply;
    return reply as ScanResult?;
  }

  @override
  Future<void> cleanCache() async {
    cleaned++;
    for (final file in scratch.listSync()) {
      if (p.basename(file.path).startsWith('DOCUMENT_SCAN_')) file.deleteSync();
    }
  }
}

/// One email or share the app asked for, with the PDF as it was at that moment.
class Sent {
  Sent(this.kind, this.to, this.subject, this.body, this.attachmentPath, this.pdf);

  final String kind; // 'email' or 'share'
  final String? to;
  final String subject;
  final String body;
  final String attachmentPath;
  final Uint8List pdf;
}

/// Stands in for Apple Mail and the share sheet.
class FakeSender implements DocketSender {
  MailOutcome mail = MailOutcome.sent;
  ShareOutcome shared = ShareOutcome.picked;
  Exception? failure;
  final List<Sent> sent = <Sent>[];

  @override
  Future<MailOutcome> email({
    required String to,
    required String subject,
    required String body,
    required String attachmentPath,
  }) async {
    sent.add(Sent('email', to, subject, body, attachmentPath, File(attachmentPath).readAsBytesSync()));
    if (failure != null) throw failure!;
    return mail;
  }

  @override
  Future<ShareOutcome> share({
    required String attachmentPath,
    required String subject,
    required String text,
    Rect? origin,
  }) async {
    sent.add(Sent('share', null, subject, text, attachmentPath, File(attachmentPath).readAsBytesSync()));
    return shared;
  }
}

/// A controller over temporary folders, with the fakes in place.
class Rig {
  Rig._(this.root, this.scanner, this.sender, this.controller);

  static Future<Rig> create({AppSettings? settings, DateTime Function()? clock}) async {
    final root = await Directory.systemTemp.createTemp('docket_test_');
    final scratch = await Directory(p.join(root.path, 'scanner')).create();
    final scanner = FakeScanner(scratch);
    CunningDocumentScannerPlatform.instance = scanner;
    final sender = FakeSender();
    final settingsStore = SettingsStore(File(p.join(root.path, 'support', 'settings.json')));
    if (settings != null) await settingsStore.save(settings);
    final controller = DocketController(
      store: DocketStore(Directory(p.join(root.path, 'support', 'docket'))),
      settingsStore: settingsStore,
      sender: sender,
      outbox: Directory(p.join(root.path, 'tmp', 'outbox')),
      clock: clock,
    );
    await controller.load();
    return Rig._(root, scanner, sender, controller);
  }

  final Directory root;
  final FakeScanner scanner;
  final FakeSender sender;
  final DocketController controller;

  Directory get docketFolder => controller.store.folder;
  Directory get outbox => controller.outbox;

  /// A second controller over the same folders, as after the app is closed and reopened.
  Future<DocketController> reopen() async {
    final again = DocketController(
      store: DocketStore(docketFolder),
      settingsStore: controller.settingsStore,
      sender: sender,
      outbox: outbox,
    );
    await again.load();
    return again;
  }

  Future<void> dispose() async {
    controller.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  }
}

const AppSettings withEmail = AppSettings(docketEmail: 'dockets@example.com', scannedBy: 'Sam');

/// How many pages a PDF has.
int pdfPageCount(Uint8List pdf) =>
    RegExp(r'/Type\s*/Page(?!s)').allMatches(String.fromCharCodes(pdf)).length;
