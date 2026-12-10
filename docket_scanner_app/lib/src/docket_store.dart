import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'docket.dart';

/// Keeps the docket being put together on the phone: its details in `docket.json` and a
/// copy of every scanned page, all in one folder the app owns. The scanner's own files live
/// in a cache the system may empty at any time, so pages are copied here straight away, and
/// a docket survives the app being closed before it is sent.
class DocketStore {
  DocketStore(this.folder);

  /// The folder holding the current docket. Nothing else is kept in it.
  final Directory folder;

  Future<void> _writes = Future<void>.value();

  File get _file => File(p.join(folder.path, 'docket.json'));

  /// The path of a page file returned by [importPages].
  String pathOf(String page) {
    if (!isPlainFileName(page)) throw ArgumentError.value(page, 'page', 'not a plain file name');
    return p.join(folder.path, page);
  }

  /// The saved docket, or a new one when there is none or it cannot be read.
  /// Pages whose files have gone are dropped.
  Future<Docket> load(DateTime now) async {
    try {
      if (!await _file.exists()) return Docket.empty(now);
      final json = jsonDecode(await _file.readAsString());
      if (json is! Map<String, Object?>) return Docket.empty(now);
      final docket = Docket.fromJson(json, now);
      final present = <String>[
        for (final page in docket.pages)
          if (await File(pathOf(page)).exists()) page,
      ];
      return docket.copyWith(pages: present);
    } on FormatException {
      return Docket.empty(now);
    } on FileSystemException {
      return Docket.empty(now);
    }
  }

  /// Saves [docket]. Writes happen one after another, each to a temporary file that then
  /// replaces `docket.json`, so a crash never leaves half a file behind.
  Future<void> save(Docket docket) {
    final next = _writes.then((_) async {
      await folder.create(recursive: true);
      final temp = File('${_file.path}.tmp');
      await temp.writeAsString(jsonEncode(docket.toJson()), flush: true);
      await temp.rename(_file.path);
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  /// Copies scanned page files into the docket folder and returns their new names, in order.
  Future<List<String>> importPages(List<String> sources) async {
    await folder.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final names = <String>[];
    try {
      for (var i = 0; i < sources.length; i++) {
        final extension = p.extension(sources[i]).toLowerCase();
        final name = 'page-$stamp-$i${extension.isEmpty ? '.jpg' : extension}';
        await File(sources[i]).copy(pathOf(name));
        names.add(name);
      }
    } catch (_) {
      await deletePages(names); // all or nothing: never a docket with some pages of a scan
      rethrow;
    }
    return names;
  }

  /// Deletes page files. A file that is already gone is not an error.
  Future<void> deletePages(Iterable<String> pages) async {
    for (final page in pages) {
      try {
        await File(pathOf(page)).delete();
      } on FileSystemException {
        // already gone
      }
    }
  }

  /// Deletes the docket and every file in its folder.
  Future<void> clear() async {
    await _writes;
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
