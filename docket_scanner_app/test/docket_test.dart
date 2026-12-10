import 'dart:math';

import 'package:docket_scanner/src/config.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('docket ids', () {
    test('are random version 4 UUIDs the receiver accepts', () {
      final random = Random(7);
      final ids = <String>{for (var i = 0; i < 500; i++) newDocketId(random)};
      expect(ids, hasLength(500));
      final receiverPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      for (final id in ids) {
        expect(id, matches(receiverPattern));
        expect(isDocketId(id), isTrue);
      }
    });

    test('anything else is not an id', () {
      for (final value in <String>['', 'x', '../0f8fad5b-d9cb-469f-a165-70867728950e', '0F8FAD5B-D9CB-469F-A165-70867728950E',
          '0f8fad5b-d9cb-169f-a165-70867728950e', '0f8fad5b-d9cb-469f-a165-70867728950e.pdf']) {
        expect(isDocketId(value), isFalse, reason: value);
      }
    });
  });

  test('sizes are shown in megabytes to one decimal place', () {
    expect(megabytes(maxPdfBytes), '28.0');
    expect(megabytes(33 * 1024 * 1024 + 60000), '33.1');
    expect(megabytes(0), '0.0');
  });

  test('scan times are sent with their offset', () {
    final when = DateTime(2026, 12, 10, 15, 30, 12);
    final text = isoWithOffset(when);
    expect(text, startsWith('2026-12-10T15:30:12'));
    expect(text, matches(RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$')));
    expect(DateTime.parse(text).isAtSameMomentAs(when), isTrue);
    expect(docketTitle(when), 'Delivery docket 2026-12-10 15:30');
  });

  group('Docket', () {
    const id = '0f8fad5b-d9cb-469f-a165-70867728950e';
    final docket = Docket(id: id, scannedAt: isoWithOffset(DateTime(2026, 12, 10, 15, 30, 12)), pages: 2);

    test('round-trips through JSON, sent or not', () {
      final back = Docket.fromJson(docket.toJson())!;
      expect((back.id, back.scannedAt, back.pages, back.isSent), (id, docket.scannedAt, 2, false));
      final sent = docket.markSent(DateTime(2026, 12, 10, 15, 31));
      expect(Docket.fromJson(sent.toJson())!.isSent, isTrue);
      expect(docket.fileName, '$id.pdf');
      expect(docket.scannedTime, DateTime(2026, 12, 10, 15, 30, 12));
    });

    test('a damaged record is not a docket', () {
      for (final json in <Object?>[
        null,
        'x',
        <String, Object?>{},
        <String, Object?>{'id': '../x', 'scannedAt': docket.scannedAt, 'pages': 1},
        <String, Object?>{'id': id, 'scannedAt': 'yesterday', 'pages': 1},
        <String, Object?>{'id': id, 'scannedAt': docket.scannedAt, 'pages': 0},
        <String, Object?>{'id': id, 'scannedAt': docket.scannedAt, 'pages': '2'},
        <String, Object?>{'id': id, 'scannedAt': docket.scannedAt, 'pages': 1, 'sentAt': 5},
      ]) {
        expect(Docket.fromJson(json), isNull, reason: '$json');
      }
    });
  });

  group('UploadConfig', () {
    test('needs an https address and a token', () {
      expect(const UploadConfig(url: 'https://r.example/dockets', token: 'abc').isReady, isTrue);
      expect(const UploadConfig(url: '', token: '').problem, contains('built without its upload settings'));
      expect(const UploadConfig(url: 'https://r.example/dockets', token: ' ').isReady, isFalse);
      expect(const UploadConfig(url: 'http://r.example/dockets', token: 'abc').problem, contains('https'));
      expect(const UploadConfig(url: 'not a url', token: 'abc').isReady, isFalse);
    });

    test('never shows the token', () {
      expect(const UploadConfig(url: 'https://r.example', token: 'secret-token').toString(), isNot(contains('secret')));
    });
  });
}
