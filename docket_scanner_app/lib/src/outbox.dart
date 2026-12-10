import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'docket.dart';

/// The dockets on this phone: each is `<id>.pdf` plus `<id>.json` in one folder, kept from the scan until
/// the receiver has the PDF. Sent dockets keep only their record, for the list on screen, for a week.
class Outbox {
  Outbox(this.folder);

  final Directory folder;

  /// How long a sent docket stays in the list.
  static const keepSent = Duration(days: 7);

  String pdfPath(String id) => p.join(folder.path, '$id.pdf');

  File _record(String id) => File(p.join(folder.path, '$id.json'));

  /// Saves a new docket. The PDF is complete on disk before the record that points to it exists, so a
  /// docket in the list always has its PDF.
  Future<void> add(Docket docket, Uint8List pdf) async {
    await folder.create(recursive: true);
    await _writeAtomically(File(pdfPath(docket.id)), pdf);
    await _writeRecord(docket);
  }

  /// Every docket, newest first. Records that cannot be read, unsent dockets whose PDF is gone, and files
  /// left by an interrupted save are removed.
  Future<List<Docket>> load() async {
    if (!await folder.exists()) return <Docket>[];
    final dockets = <Docket>[];
    final ids = <String>{};
    final files = await folder.list().where((entry) => entry is File).cast<File>().toList();
    for (final file in files.where((f) => f.path.endsWith('.json'))) {
      final docket = await _read(file);
      if (docket == null || (!docket.isSent && !await File(pdfPath(docket.id)).exists())) {
        await _deleteQuietly(file);
        continue;
      }
      dockets.add(docket);
      ids.add(docket.id);
    }
    for (final file in files) {
      final name = p.basename(file.path);
      final orphanPdf = name.endsWith('.pdf') && !ids.contains(p.basenameWithoutExtension(name));
      final sentPdf = name.endsWith('.pdf') && dockets.any((d) => d.isSent && '${d.id}.pdf' == name);
      if (name.endsWith('.tmp') || orphanPdf || sentPdf) await _deleteQuietly(file);
    }
    dockets.sort((a, b) => b.scannedTime.compareTo(a.scannedTime));
    return dockets;
  }

  /// Records that the receiver has the docket, then deletes its PDF.
  Future<Docket> markSent(Docket docket, DateTime at) async {
    final sent = docket.markSent(at);
    await _writeRecord(sent);
    await _deleteQuietly(File(pdfPath(docket.id)));
    return sent;
  }

  /// Forgets sent dockets scanned more than [keepSent] ago. Unsent dockets are never removed.
  Future<void> prune(DateTime now) async {
    for (final docket in await load()) {
      if (docket.isSent && now.difference(docket.scannedTime) > keepSent) {
        await _deleteQuietly(_record(docket.id));
      }
    }
  }

  Future<Docket?> _read(File file) async {
    try {
      final docket = Docket.fromJson(jsonDecode(await file.readAsString()));
      return docket != null && p.basename(file.path) == '${docket.id}.json' ? docket : null;
    } on Object {
      return null;
    }
  }

  Future<void> _writeRecord(Docket docket) =>
      _writeAtomically(_record(docket.id), utf8.encode(jsonEncode(docket.toJson())));

  /// Writes to a temporary file and renames it, so a crash never leaves a half-written file under the
  /// real name.
  static Future<void> _writeAtomically(File target, List<int> bytes) async {
    final temp = File('${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(target.path);
    } on Object {
      await _deleteQuietly(temp);
      rethrow;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // already gone
    }
  }
}
