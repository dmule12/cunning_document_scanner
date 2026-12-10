import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:docket_scanner/src/config.dart';
import 'package:docket_scanner/src/controller.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/outbox.dart';
import 'package:docket_scanner/src/pdf_maker.dart';
import 'package:docket_scanner/src/uploader.dart';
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
/// [ScanResult], null (cancelled), an exception to throw, or pages queued by [willScan].
class FakeScanner implements CunningDocumentScannerPlatform {
  FakeScanner(this.scratch);

  final Directory scratch;
  final List<Object?> replies = <Object?>[];
  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];
  int cleaned = 0;
  int _made = 0;

  /// Queues a scan that returns [count] fresh JPEG pages. Like the real scanner, the pages are
  /// written to the scratch folder only when that scan runs, so cleaning the cache after one
  /// scan cannot remove the pages of the next.
  void willScan(int count, {int discarded = 0}) => replies.add(() {
        final paths = <String>[];
        for (var i = 0; i < count; i++) {
          final file = File(p.join(scratch.path, 'DOCUMENT_SCAN_${_made++}.jpg'));
          file.writeAsBytesSync(jpeg(120, 160, shade: 50 + i * 20));
          paths.add(file.path);
        }
        return ScanResult(images: paths, discardedPages: discarded);
      });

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
    if (reply is ScanResult Function()) return reply();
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

/// Settings like a real build's: an https address and a long token.
final ready = UploadConfig(url: 'https://receiver.example/dockets', token: 't' * 64);

/// A build made without upload settings.
const notSetUp = UploadConfig(url: '', token: '');

/// Stands in for the phone's background upload service. Tests decide what it reports.
class FakeUploader implements DocketUploader {
  void Function(UploadUpdate update)? _onUpdate;
  int starts = 0;

  /// Every docket handed over, in order, with its PDF as it was on disk at that moment.
  final List<(Docket, Uint8List)> sent = <(Docket, Uint8List)>[];

  /// What [stateOf] answers, by docket id. Ids not here answer null (never handed over).
  final Map<String, UploadState> states = <String, UploadState>{};

  /// What [send] answers; an [Exception] is thrown instead.
  Object accept = true;

  /// Thrown by [start] when set.
  Object? startFails;

  /// Where the outbox keeps PDFs, to read what was handed over.
  late Outbox outbox;

  bool get started => _onUpdate != null;

  @override
  Future<void> start(void Function(UploadUpdate update) onUpdate) async {
    starts++;
    if (startFails != null) throw startFails!;
    _onUpdate = onUpdate;
  }

  @override
  Future<UploadState?> stateOf(String id) async => states[id];

  @override
  Future<bool> send(Docket docket) async {
    if (accept is Exception) throw accept;
    sent.add((docket, await File(outbox.pdfPath(docket.id)).readAsBytes()));
    if (accept == true) states[docket.id] = UploadState.sending;
    return accept == true;
  }

  /// Reports a change, as the phone would.
  void report(String id, UploadState state, {int? httpStatus, bool currentSettings = true}) {
    states[id] = state;
    _onUpdate!(UploadUpdate(id, state, httpStatus: httpStatus, currentSettings: currentSettings));
  }
}

/// A docket controller over temporary folders, with the scanner and uploader faked.
class Rig {
  Rig._(this.root, this.scanner, this.uploader, this.controller, this._clock);

  static Future<Rig> create({UploadConfig? config, DateTime Function()? clock, PdfMaker? makePdf, bool load = true}) async {
    final root = await Directory.systemTemp.createTemp('docket_test_');
    final scratch = await Directory(p.join(root.path, 'scanner')).create();
    final scanner = FakeScanner(scratch);
    CunningDocumentScannerPlatform.instance = scanner;
    final uploader = FakeUploader();
    final now = clock ?? () => DateTime(2026, 12, 10, 15, 30, 12);
    final controller = _controller(root, uploader, config ?? ready, now, 1, makePdf: makePdf);
    final rig = Rig._(root, scanner, uploader, controller, now);
    if (load) await controller.load();
    return rig;
  }

  static DocketController _controller(
    Directory root,
    FakeUploader uploader,
    UploadConfig config,
    DateTime Function() clock,
    int seed, {
    PdfMaker? makePdf,
  }) {
    final outbox = Outbox(Directory(p.join(root.path, 'support', 'outbox')));
    uploader.outbox = outbox;
    return DocketController(
      outbox: outbox,
      uploader: uploader,
      config: config,
      makePdf: makePdf,
      clock: clock,
      random: Random(seed),
    );
  }

  final Directory root;
  final FakeScanner scanner;
  final FakeUploader uploader;
  final DocketController controller;
  final DateTime Function() _clock;

  Outbox get outbox => controller.outbox;
  Directory get outboxFolder => outbox.folder;

  /// The app closed and opened again: a new controller and uploader over the same folders.
  Future<(DocketController, FakeUploader)> reopen({UploadConfig? config, DateTime Function()? clock}) async {
    final uploader = FakeUploader()..states.addAll(this.uploader.states);
    final again = _controller(root, uploader, config ?? ready, clock ?? _clock, 2);
    await again.load();
    return (again, uploader);
  }

  /// Files in the outbox folder.
  List<String> files() => outboxFolder.existsSync()
      ? (outboxFolder.listSync().map((e) => p.basename(e.path)).toList()..sort())
      : <String>[];

  Future<void> dispose() async {
    controller.dispose();
    await root.delete(recursive: true);
  }
}

/// Lets queued async work (callbacks, file writes) finish.
/// Waits until [done] is true, for up to about 10 seconds: how long real file work takes is not up to
/// the test. The test's own expectations then say what went wrong if it never happens.
Future<void> waitUntil(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

int pdfPageCount(Uint8List pdf) =>
    RegExp(r'/Type\s*/Page(?!s)').allMatches(String.fromCharCodes(pdf)).length;

