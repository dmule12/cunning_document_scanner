import 'dart:math';

/// The most pages one docket can have.
const maxPages = 30;

/// The biggest docket PDF the phone will send. The receiver takes up to 30 MiB (Cloud Run refuses
/// anything over 32 MiB), so a bigger docket could never arrive.
const maxPdfBytes = 28 * 1024 * 1024;

/// [bytes] in megabytes (MiB), to one decimal place: `28.0`.
String megabytes(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

final RegExp _docketId = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

/// Whether [value] is an id made by [newDocketId]. Ids are also file names, so nothing else is allowed.
bool isDocketId(String value) => _docketId.hasMatch(value);

/// A random (version 4) UUID, made on the phone, that names a docket from scan to bucket. The receiver
/// uses it to recognise a docket the phone sent twice.
String newDocketId(Random random) {
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// One scanned docket, kept on the phone until the receiver has it.
class Docket {
  const Docket({required this.id, required this.scannedAt, required this.pages, this.sentAt});

  /// Reads a saved docket, or returns null if the record is not one.
  static Docket? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final scannedAt = json['scannedAt'];
    final pages = json['pages'];
    final sentAt = json['sentAt'];
    if (id is! String || !isDocketId(id)) return null;
    if (scannedAt is! String || DateTime.tryParse(scannedAt) == null) return null;
    if (pages is! int || pages < 1) return null;
    if (sentAt != null && (sentAt is! String || DateTime.tryParse(sentAt) == null)) return null;
    return Docket(id: id, scannedAt: scannedAt, pages: pages, sentAt: sentAt as String?);
  }

  final String id;

  /// When it was scanned, as sent to the receiver: local time with its offset (see [isoWithOffset]).
  /// Kept as text so every retry sends exactly the same value.
  final String scannedAt;

  final int pages;

  /// When the receiver confirmed it has the docket, or null while it has not.
  final String? sentAt;

  bool get isSent => sentAt != null;

  /// The scan time on this phone's clock.
  DateTime get scannedTime => DateTime.parse(scannedAt).toLocal();

  /// The PDF's file name in the outbox, and the name the receiver sees.
  String get fileName => '$id.pdf';

  Docket markSent(DateTime at) => Docket(id: id, scannedAt: scannedAt, pages: pages, sentAt: isoWithOffset(at));

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'scannedAt': scannedAt,
    'pages': pages,
    if (sentAt != null) 'sentAt': sentAt,
  };
}

/// `2026-12-10T15:30:12+08:00`: the local time with its offset, so it is unambiguous.
String isoWithOffset(DateTime time) {
  final local = time.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '${local.year.toString().padLeft(4, '0')}-${_two(local.month)}-${_two(local.day)}'
      'T${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}'
      '$sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
}

/// The PDF's title, which shows in PDF readers.
String docketTitle(DateTime scannedAt) {
  final local = scannedAt.toLocal();
  return 'Delivery docket ${local.year}-${_two(local.month)}-${_two(local.day)} ${_two(local.hour)}:${_two(local.minute)}';
}

String _two(int value) => value.toString().padLeft(2, '0');
