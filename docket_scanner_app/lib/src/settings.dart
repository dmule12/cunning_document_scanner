import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// What the app needs to know before it can send a docket.
@immutable
class AppSettings {
  const AppSettings({this.docketEmail = '', this.scannedBy = ''});

  /// The address every docket is emailed to.
  final String docketEmail;

  /// The name put on each docket as "Scanned by" (optional).
  final String scannedBy;

  bool get hasDocketEmail => isPlausibleEmail(docketEmail);

  Map<String, Object?> toJson() => <String, Object?>{'docketEmail': docketEmail, 'scannedBy': scannedBy};

  factory AppSettings.fromJson(Map<String, Object?> json) => AppSettings(
        docketEmail: json['docketEmail'] is String ? (json['docketEmail']! as String).trim() : '',
        scannedBy: json['scannedBy'] is String ? (json['scannedBy']! as String).trim() : '',
      );
}

/// A single address: something@domain.tld, with no spaces, commas or semicolons.
bool isPlausibleEmail(String value) =>
    RegExp(r'^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$').hasMatch(value.trim());

/// Settings saved as a small JSON file in the app's own storage.
class SettingsStore {
  SettingsStore(this.file);

  final File file;

  Future<AppSettings> load() async {
    try {
      if (!await file.exists()) return const AppSettings();
      final json = jsonDecode(await file.readAsString());
      return json is Map<String, Object?> ? AppSettings.fromJson(json) : const AppSettings();
    } on FormatException {
      return const AppSettings();
    } on FileSystemException {
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(settings.toJson()), flush: true);
    await temp.rename(file.path);
  }
}
