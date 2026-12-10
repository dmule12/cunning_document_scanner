import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/docket_store.dart';
import 'package:docket_scanner/src/pdf_maker.dart';
import 'package:docket_scanner/src/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

void main() {
  late Directory root;
  late DocketStore store;
  final now = DateTime(2026, 12, 10, 9);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('docket_store_');
    store = DocketStore(Directory(p.join(root.path, 'docket')));
  });

  tearDown(() => root.delete(recursive: true));

  group('DocketStore', () {
    test('starts empty, and after a save loads what was saved', () async {
      expect((await store.load(now)).isBlank, isTrue);
      final names = await store.importPages(<String>[await _file(root, 'a.jpg'), await _file(root, 'b.png')]);
      expect(names, hasLength(2));
      expect(p.extension(names[1]), '.png');
      await store.save(Docket(startedAt: now, poNumber: '10457', pages: names));
      final loaded = await store.load(DateTime(2030));
      expect(loaded.poNumber, '10457');
      expect(loaded.pages, names);
      expect(loaded.startedAt, now);
    });

    test('drops pages whose files have gone, and survives a damaged file', () async {
      final names = await store.importPages(<String>[await _file(root, 'a.jpg'), await _file(root, 'b.jpg')]);
      await store.save(Docket(startedAt: now, pages: names));
      await File(store.pathOf(names.first)).delete();
      expect((await store.load(now)).pages, <String>[names.last]);
      await File(p.join(store.folder.path, 'docket.json')).writeAsString('{not json');
      expect((await store.load(now)).isBlank, isTrue);
      await File(p.join(store.folder.path, 'docket.json')).writeAsString(jsonEncode(<Object?>[1, 2]));
      expect((await store.load(now)).isBlank, isTrue);
    });

    test('saves one after another, the last one winning', () async {
      await Future.wait(<Future<void>>[
        for (var i = 0; i < 20; i++) store.save(Docket(startedAt: now, poNumber: '$i')),
      ]);
      expect((await store.load(now)).poNumber, '19');
    });

    test('a failed import leaves no pages behind', () async {
      final good = await _file(root, 'a.jpg');
      await expectLater(store.importPages(<String>[good, p.join(root.path, 'missing.jpg')]), throwsA(isA<FileSystemException>()));
      expect(store.folder.listSync(), isEmpty);
    });

    test('never joins a path to the docket folder', () {
      expect(() => store.pathOf('../x.jpg'), throwsArgumentError);
      expect(() => store.pathOf('/x.jpg'), throwsArgumentError);
    });

    test('clear removes the docket folder', () async {
      await store.importPages(<String>[await _file(root, 'a.jpg')]);
      await store.save(Docket(startedAt: now));
      await store.clear();
      expect(await store.folder.exists(), isFalse);
      await store.clear(); // nothing to clear is fine
    });
  });

  group('SettingsStore', () {
    test('saves and loads, and survives a damaged file', () async {
      final settings = SettingsStore(File(p.join(root.path, 'settings.json')));
      expect((await settings.load()).hasDocketEmail, isFalse);
      await settings.save(const AppSettings(docketEmail: 'dockets@example.com', scannedBy: 'Sam'));
      final loaded = await settings.load();
      expect(loaded.docketEmail, 'dockets@example.com');
      expect(loaded.scannedBy, 'Sam');
      await settings.file.writeAsString('nope');
      expect((await settings.load()).docketEmail, '');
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

    test('accepts PNG pages too', () async {
      final pdf = await makePdfInBackground(<Uint8List>[png(50, 70)], 'T');
      expect(pdfPageCount(pdf), 1);
    });

    test('refuses an empty docket', () {
      expect(() => buildDocketPdf(const <Uint8List>[], title: 'T'), throwsArgumentError);
    });
  });
}

Future<String> _file(Directory root, String name) async {
  final file = File(p.join(root.path, name));
  await file.writeAsBytes(name.endsWith('.png') ? png(10, 10) : jpeg(10, 10));
  return file.path;
}
