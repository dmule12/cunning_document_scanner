import 'package:flutter/foundation.dart';

/// The most pages one docket may have. Dockets are one to a few pages; the cap
/// keeps a mistaken burst of scans from building an attachment mail servers refuse.
const int maxPages = 30;

/// A delivery docket being put together: what was typed in and the scanned pages.
@immutable
class Docket {
  const Docket({
    required this.startedAt,
    this.poNumber = '',
    this.supplier = '',
    this.note = '',
    this.pages = const <String>[],
  });

  /// A new, empty docket.
  factory Docket.empty(DateTime now) => Docket(startedAt: now);

  /// Reads a docket saved by [toJson]. Anything malformed is dropped rather than
  /// trusted: a page name must be a plain file name, never a path.
  factory Docket.fromJson(Map<String, Object?> json, DateTime now) {
    String text(String key) => json[key] is String ? json[key]! as String : '';
    final pages = <String>[
      for (final page in json['pages'] is List ? json['pages']! as List : const <Object?>[])
        if (page is String && isPlainFileName(page)) page,
    ];
    return Docket(
      startedAt: DateTime.tryParse(text('startedAt')) ?? now,
      poNumber: text('poNumber'),
      supplier: text('supplier'),
      note: text('note'),
      pages: List<String>.unmodifiable(pages),
    );
  }

  /// When this docket was started; it tells one docket from the next.
  final DateTime startedAt;

  /// The PO number as typed (may be empty: some dockets have none).
  final String poNumber;

  /// The supplier as typed (optional).
  final String supplier;

  /// A free-text note for whoever receives the docket (optional).
  final String note;

  /// File names of the scanned pages inside the docket folder, in page order.
  final List<String> pages;

  /// True when nothing has been typed or scanned.
  bool get isBlank =>
      pages.isEmpty && poNumber.trim().isEmpty && supplier.trim().isEmpty && note.trim().isEmpty;

  Docket copyWith({String? poNumber, String? supplier, String? note, List<String>? pages}) => Docket(
        startedAt: startedAt,
        poNumber: poNumber ?? this.poNumber,
        supplier: supplier ?? this.supplier,
        note: note ?? this.note,
        pages: pages == null ? this.pages : List<String>.unmodifiable(pages),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'startedAt': startedAt.toIso8601String(),
        'poNumber': poNumber,
        'supplier': supplier,
        'note': note,
        'pages': pages,
      };
}

/// Whether [name] is a bare file name (no folder, no `..`), safe to join to a folder.
bool isPlainFileName(String name) =>
    name.isNotEmpty && name != '.' && name != '..' && !name.contains('/') && !name.contains(r'\');

final RegExp _poPattern = RegExp(
  r'^(?:p\s*\.?\s*o\s*\.?)?\s*(?:no\.?|number|#)?\s*[-#:.]?\s*(\d{1,12})$',
  caseSensitive: false,
);

/// The PO number as it will be sent, or null when none was typed.
///
/// The ways people write a PO number (`10457`, `po 10457`, `P.O. #10457`, `PO-10457`) all
/// become `PO-10457`. Anything else is kept as typed, tidied onto one line, so the person
/// receiving the docket still sees what was on it.
String? normalisePoNumber(String typed) {
  final tidy = oneLine(typed);
  if (tidy.isEmpty) return null;
  final match = _poPattern.firstMatch(tidy);
  if (match != null) return 'PO-${match.group(1)}';
  return tidy.toUpperCase();
}

/// [value] on one line: line breaks, invisible control characters and runs of spaces become
/// single spaces. (Some programs, Python's `splitlines` among them, also break lines at
/// U+0085 and U+001C to U+001E, which `\s` does not match.)
String oneLine(String value) => value.replaceAll(RegExp(r'[\s\u0000-\u001F\u007F-\u009F]+'), ' ').trim();

/// The email subject for a docket.
String docketSubject(Docket docket) {
  final po = normalisePoNumber(docket.poNumber);
  final supplier = oneLine(docket.supplier);
  final parts = <String>['Delivery docket', po ?? '(no PO)'];
  if (supplier.isNotEmpty) parts.addAll(<String>['-', supplier]);
  return parts.join(' ');
}

/// The PDF's file name: readable in a mail client, and safe on every file system.
///
/// The PO and the supplier are shortened on their own, so a long supplier name never pushes
/// the date and time off the end: two dockets from one supplier keep different names.
String docketFileName(Docket docket, DateTime sentAt) {
  final po = _fileNamePart(normalisePoNumber(docket.poNumber) ?? 'no PO', 30);
  final supplier = _fileNamePart(oneLine(docket.supplier), 40);
  final stamp = '${_date(sentAt)} ${_two(sentAt.hour)}${_two(sentAt.minute)}';
  return '${<String>['Docket', po, if (supplier.isNotEmpty) supplier, stamp].join(' ')}.pdf';
}

/// [value] with only file-name-safe characters, at most [max] long.
String _fileNamePart(String value, int max) {
  final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '-').replaceAll(RegExp(r' {2,}'), ' ').trim();
  return safe.length > max ? safe.substring(0, max).trimRight() : safe;
}

/// The email body: one `Label: value` line per detail, so a person can read it and a
/// script can pick the values out. A note typed on several lines is sent on one line, its
/// lines joined with ` / `, so no line of it can pass for another detail.
String docketBody(Docket docket, {required DateTime sentAt, String scannedBy = ''}) {
  final po = normalisePoNumber(docket.poNumber);
  final supplier = oneLine(docket.supplier);
  final who = oneLine(scannedBy);
  final note = docket.note
      .split(RegExp(r'[\n\r\v\f\u001C-\u001E\u0085\u2028\u2029]'))
      .map(oneLine)
      .where((line) => line.isNotEmpty)
      .join(' / ');
  final lines = <String>[
    'Delivery docket',
    'PO number: ${po ?? 'not on the docket'}',
    'Supplier: ${supplier.isEmpty ? 'not given' : supplier}',
    'Pages: ${docket.pages.length}',
    if (who.isNotEmpty) 'Scanned by: $who',
    'Sent: ${formatLocalTime(sentAt)}',
    if (note.isNotEmpty) 'Note: $note',
  ];
  return '${lines.join('\n')}\n';
}

/// `2026-12-10 15:30 +08:00`: the local time with its offset, so it is unambiguous.
String formatLocalTime(DateTime time) {
  final offset = time.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '${_date(time)} ${_two(time.hour)}:${_two(time.minute)} $sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
}

String _date(DateTime time) =>
    '${time.year.toString().padLeft(4, '0')}-${_two(time.month)}-${_two(time.day)}';

String _two(int value) => value.toString().padLeft(2, '0');
