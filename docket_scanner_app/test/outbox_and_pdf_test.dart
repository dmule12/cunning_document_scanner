import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/outbox.dart';
import 'package:docket_scanner/src/pdf_maker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

const idA = '0f8fad5b-d9cb-469f-a165-70867728950e';
const idB = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

Docket docket(String id, DateTime at, {int pages = 1}) => Docket(id: id, scannedAt: isoWithOffset(at), pages: pages);

void main() {
  late Directory root;
  late Outbox outbox;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('outbox_test_');
    outbox = Outbox(Directory(p.join(root.path, 'support', 'outbox')));
  });

  tearDown(() => root.delete(recursive: true));

  List<String> files() => outbox.folder.listSync().map((e) => p.basename(e.path)).toList()..sort();

  group('Outbox', () {
    test('starts empty, and keeps each docket as a PDF and a record, newest first', () async {
      expect(await outbox.load(), isEmpty);
      await outbox.add(docket(idA, DateTime(2026, 12, 10, 9)), Uint8List.fromList(<int>[1, 2]));
      await outbox.add(docket(idB, DateTime(2026, 12, 10, 10), pages: 3), Uint8List.fromList(<int>[3]));
      expect(files(), <String>['$idA.json', '$idA.pdf', '$idB.json', '$idB.pdf']);
      final loaded = await outbox.load();
      expect(loaded.map((d) => d.id), <String>[idB, idA]);
      expect(loaded.first.pages, 3);
      expect(await File(outbox.pdfPath(idA)).readAsBytes(), <int>[1, 2]);
    });

    test('a sent docket keeps its record but not its PDF', () async {
      final a = docket(idA, DateTime(2026, 12, 10, 9));
      await outbox.add(a, Uint8List.fromList(<int>[1]));
      final sent = await outbox.markSent(a, DateTime(2026, 12, 10, 9, 1));
      expect(sent.isSent, isTrue);
      expect(files(), <String>['$idA.json']);
      expect((await outbox.load()).single.isSent, isTrue);
    });

    test('prune forgets sent dockets after a week, and never unsent ones', () async {
      final old = docket(idA, DateTime(2026, 12, 1));
      final oldUnsent = docket(idB, DateTime(2026, 11, 1));
      await outbox.add(old, Uint8List.fromList(<int>[1]));
      await outbox.add(oldUnsent, Uint8List.fromList(<int>[2]));
      await outbox.markSent(old, DateTime(2026, 12, 1, 0, 5));
      await outbox.prune(DateTime(2026, 12, 7)); // 6 days: kept
      expect((await outbox.load()).map((d) => d.id), containsAll(<String>[idA, idB]));
      await outbox.prune(DateTime(2026, 12, 9));
      expect((await outbox.load()).map((d) => d.id), <String>[idB]);
    });

    test('cleans up after crashes and damage, and never lists an unsent docket without its PDF', () async {
      await outbox.add(docket(idA, DateTime(2026, 12, 10, 9)), Uint8List.fromList(<int>[1]));
      await outbox.add(docket(idB, DateTime(2026, 12, 10, 10)), Uint8List.fromList(<int>[2]));
      await File(outbox.pdfPath(idB)).delete(); // its PDF went missing
      const orphan = '11111111-1111-4111-8111-111111111111';
      await File(p.join(outbox.folder.path, '$orphan.pdf')).writeAsBytes(<int>[9]); // PDF saved, record never written
      await File(p.join(outbox.folder.path, '$idA.json.123.tmp')).writeAsString('half'); // interrupted write
      await File(p.join(outbox.folder.path, 'broken.json')).writeAsString('{not json');
      const misnamed = '22222222-2222-4222-8222-222222222222';
      await File(p.join(outbox.folder.path, '$misnamed.json'))
          .writeAsString(jsonEncode(docket(idA, DateTime(2026, 12, 10)).toJson())); // record under another id's name
      final loaded = await outbox.load();
      expect(loaded.map((d) => d.id), <String>[idA]);
      expect(files(), <String>['$idA.json', '$idA.pdf']);
    });

    test('a failed save leaves no record behind', () async {
      await outbox.folder.create(recursive: true);
      await Directory(outbox.pdfPath(idA)).create(); // a folder where the PDF should go makes the rename fail
      await expectLater(outbox.add(docket(idA, DateTime(2026, 12, 10)), Uint8List.fromList(<int>[1])), throwsA(isA<FileSystemException>()));
      expect(files().where((f) => f.endsWith('.json') || f.endsWith('.tmp')), isEmpty);
    });
  });

  group('buildDocketPdf', () {
    test('one page per image, JPEGs embedded as they are', () async {
      final portrait = jpeg(300, 400);
      final landscape = jpeg(400, 300);
      final pdf = await buildDocketPdf(<Uint8List>[portrait, landscape], title: 'T');
      expect(String.fromCharCodes(pdf.sublist(0, 5)), '%PDF-');
      expect(pdfPageCount(pdf), 2);
      final text = latin1.decode(pdf);
      expect(RegExp('/DCTDecode').allMatches(text).length, 2);
      expect(pdf.length, lessThan(portrait.length + landscape.length + 8000));
      final boxes = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]').allMatches(text).toList();
      expect(boxes, hasLength(2));
      final first = boxes[0], second = boxes[1];
      expect(double.parse(first.group(2)!), closeTo(841.89, 0.5)); // portrait: A4 tall
      expect(double.parse(first.group(1)!), closeTo(841.89 * 300 / 400, 0.5));
      expect(double.parse(second.group(1)!), closeTo(841.89, 0.5)); // landscape: A4 wide
    });

    test('accepts PNG pages too, built off the UI thread', () async {
      final pdf = await makePdfInBackground(<Uint8List>[png(50, 70)], 'T');
      expect(pdfPageCount(pdf), 1);
    });

    test('refuses an empty docket', () {
      expect(() => buildDocketPdf(const <Uint8List>[], title: 'T'), throwsArgumentError);
    });
  });
}
