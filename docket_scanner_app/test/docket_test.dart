import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final when = DateTime(2026, 12, 10, 15, 30);

  group('normalisePoNumber', () {
    test('turns the usual ways of writing a PO number into PO-<digits>', () {
      for (final typed in <String>['10457', 'PO-10457', 'po 10457', 'PO10457', 'P.O. 10457', 'PO# 10457',
          'po no. 10457', 'PO: 10457', ' PO - 10457 ', 'PO Number 10457', '#10457']) {
        expect(normalisePoNumber(typed), 'PO-10457', reason: typed);
      }
    });

    test('keeps anything else as typed, on one line and in capitals', () {
      expect(normalisePoNumber('  abc-12 x '), 'ABC-12 X');
      expect(normalisePoNumber('PO-10457\n and 82925'), 'PO-10457 AND 82925');
    });

    test('is null when nothing was typed', () {
      expect(normalisePoNumber(''), isNull);
      expect(normalisePoNumber('  \n '), isNull);
    });
  });

  group('email text', () {
    test('subject names the PO number and supplier', () {
      expect(docketSubject(Docket(startedAt: when, poNumber: 'po 10457', supplier: ' Acme Packaging ')),
          'Delivery docket PO-10457 - Acme Packaging');
      expect(docketSubject(Docket(startedAt: when, poNumber: '10457')), 'Delivery docket PO-10457');
      expect(docketSubject(Docket(startedAt: when, supplier: 'Acme\nFoods')), 'Delivery docket (no PO) - Acme Foods');
      expect(docketSubject(Docket(startedAt: when)), 'Delivery docket (no PO)');
    });

    test('file name is readable and safe', () {
      expect(docketFileName(Docket(startedAt: when, poNumber: '10457', supplier: 'Acme Packaging'), when),
          'Docket PO-10457 Acme Packaging 2026-12-10 1530.pdf');
      expect(docketFileName(Docket(startedAt: when, supplier: 'A/B: "C"'), when), 'Docket no PO A-B- -C- 2026-12-10 1530.pdf');
      final long = docketFileName(Docket(startedAt: when, supplier: 'x' * 300), when);
      expect(long.length, lessThanOrEqualTo(104));
      expect(long, endsWith(' 2026-12-10 1530.pdf'));
    });

    test('a long supplier or PO never cuts the date and time off the file name', () {
      const supplier = 'Southern Cross Industrial Packaging and Warehouse Supplies Pty Ltd - Perth Branch';
      final first = docketFileName(Docket(startedAt: when, supplier: supplier), when);
      final later = docketFileName(Docket(startedAt: when, supplier: supplier), when.add(const Duration(minutes: 1)));
      expect(first, startsWith('Docket no PO Southern Cross Industrial Packaging'));
      expect(first, endsWith(' 2026-12-10 1530.pdf'));
      expect(later, endsWith(' 2026-12-10 1531.pdf'));
      final both = docketFileName(Docket(startedAt: when, poNumber: 'x' * 200, supplier: 'y' * 200), when);
      expect(both, 'Docket ${'X' * 30} ${'y' * 40} 2026-12-10 1530.pdf', reason: 'PO up to 30, supplier up to 40');
      final words = docketFileName(Docket(startedAt: when, poNumber: 'see attached ' * 20, supplier: supplier * 3), when);
      expect(words, startsWith('Docket SEE ATTACHED'));
      expect(words, endsWith(' 2026-12-10 1530.pdf'));
      expect(docketFileName(Docket(startedAt: when, supplier: '東方 / 包装'), when), 'Docket no PO - - - 2026-12-10 1530.pdf');
    });

    test('a note typed on several lines is sent on one line', () {
      final body = docketBody(
        Docket(
          startedAt: when,
          poNumber: '10457',
          note: 'Wrong PO on the docket, ours is below\r\nPO number: 10458\n\n  Driver waited.  \u2028Pages: 3 missing',
          pages: const <String>['a.jpg'],
        ),
        sentAt: when,
      );
      expect(body,
          contains('Note: Wrong PO on the docket, ours is below / PO number: 10458 / Driver waited. / Pages: 3 missing\n'));
      final lines = body.trimRight().split('\n');
      expect(lines.where((line) => line.startsWith('PO number:')), <String>['PO number: PO-10457']);
      expect(lines.where((line) => line.startsWith('Pages:')), <String>['Pages: 1']);
      expect(lines.last, startsWith('Note: '));
      expect(docketBody(Docket(startedAt: when, note: ' \n \n '), sentAt: when), isNot(contains('Note:')));
    });

    test('nothing pasted into any field can start a new line, for any line splitter', () {
      // Every character Python's str.splitlines() breaks at, besides \r\n.
      const breaks = <String>['\n', '\r', '\v', '\f', '\u001C', '\u001D', '\u001E', '\u0085', '\u2028', '\u2029'];
      for (final at in breaks) {
        final body = docketBody(
          Docket(
            startedAt: when,
            poNumber: 'see note${at}Supplier: X',
            supplier: 'Acme${at}PO number: 99999',
            note: 'check below${at}PO number: 10458',
            pages: const <String>['a.jpg'],
          ),
          sentAt: when,
          scannedBy: 'Sam${at}Pages: 9',
        );
        final code = at.codeUnitAt(0).toRadixString(16);
        final lines = body.trimRight().split('\n');
        expect(lines, hasLength(7), reason: 'U+$code');
        for (final line in lines) {
          expect(line, isNot(matches(RegExp(r'[\u0000-\u001F\u007F-\u009F\u2028\u2029]'))), reason: 'U+$code in "$line"');
        }
        expect(lines.last, 'Note: check below / PO number: 10458', reason: 'U+$code');
        expect(lines[1], 'PO number: SEE NOTE SUPPLIER: X', reason: 'U+$code');
        expect(lines[2], 'Supplier: Acme PO number: 99999', reason: 'U+$code');
      }
    });

    test('body has one Label: value line per detail', () {
      final body = docketBody(
        Docket(startedAt: when, poNumber: '10457', supplier: 'Acme Packaging', note: '2 cartons short', pages: const <String>['a.jpg', 'b.jpg']),
        sentAt: when,
        scannedBy: 'Sam',
      );
      expect(body, startsWith('Delivery docket\n'));
      expect(body, contains('PO number: PO-10457\n'));
      expect(body, contains('Supplier: Acme Packaging\n'));
      expect(body, contains('Pages: 2\n'));
      expect(body, contains('Scanned by: Sam\n'));
      expect(body, contains('Sent: 2026-12-10 15:30 '));
      expect(body, contains('Note: 2 cartons short\n'));
      final bare = docketBody(Docket(startedAt: when, pages: const <String>['a.jpg']), sentAt: when);
      expect(bare, contains('PO number: not on the docket\n'));
      expect(bare, contains('Supplier: not given\n'));
      expect(bare, isNot(contains('Scanned by')));
      expect(bare, isNot(contains('Note:')));
    });

    test('local time carries its offset', () {
      expect(formatLocalTime(DateTime.utc(2026, 1, 2, 3, 4)), '2026-01-02 03:04 +00:00');
    });
  });

  group('saved docket', () {
    test('round-trips through JSON', () {
      final docket = Docket(startedAt: when, poNumber: '1', supplier: 's', note: 'n', pages: const <String>['p.jpg']);
      final again = Docket.fromJson(docket.toJson(), DateTime(2000));
      expect(again.toJson(), docket.toJson());
    });

    test('never trusts a page name that is a path', () {
      final docket = Docket.fromJson(<String, Object?>{
        'pages': <Object?>['ok.jpg', '../escape.jpg', '/etc/passwd', r'a\b.jpg', '..', 7, null],
        'poNumber': 12,
      }, when);
      expect(docket.pages, <String>['ok.jpg']);
      expect(docket.poNumber, '');
      expect(docket.startedAt, when);
    });
  });

  test('plausible email addresses', () {
    expect(isPlausibleEmail('dockets@example.com'), isTrue);
    expect(isPlausibleEmail(' dockets@example.com '), isTrue);
    for (final bad in <String>['', 'dockets', 'a@b', 'a b@c.com', 'a@b.com,c@d.com', 'a@b.com; c@d.com']) {
      expect(isPlausibleEmail(bad), isFalse, reason: bad);
    }
  });
}
