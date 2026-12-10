import 'package:background_downloader/background_downloader.dart';
import 'package:docket_scanner/src/config.dart';
import 'package:docket_scanner/src/docket.dart';
import 'package:docket_scanner/src/uploader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = '0f8fad5b-d9cb-469f-a165-70867728950e';
  const docket = Docket(id: id, scannedAt: '2026-12-10T15:30:12+08:00', pages: 2);

  test('each docket is one binary upload of its PDF, with what the receiver checks', () {
    final task = uploadTaskFor(docket, UploadConfig(url: ' https://receiver.example/dockets ', token: ' ${'t' * 64} '));
    expect(task.taskId, id);
    expect(task.url, 'https://receiver.example/dockets');
    expect(task.post, 'binary');
    expect(task.mimeType, 'application/pdf');
    expect(task.baseDirectory, BaseDirectory.applicationSupport);
    expect(task.directory, 'outbox');
    expect(task.filename, '$id.pdf');
    expect(task.httpRequestMethod, 'POST');
    expect(task.group, 'dockets');
    expect(task.retries, 10);
    expect(task.headers, <String, String>{
      'Authorization': 'Bearer ${'t' * 64}',
      'X-Docket-Id': id,
      'X-Docket-Scanned-At': '2026-12-10T15:30:12+08:00',
      'X-Docket-Pages': '2',
    });
  });

  test('an upload is known to be made with these settings or older ones', () {
    final config = UploadConfig(url: ' https://receiver.example/dockets ', token: ' ${'t' * 64} ');
    final task = uploadTaskFor(docket, config);
    expect(usesSettings(task, config), isTrue);
    expect(usesSettings(task, UploadConfig(url: 'https://receiver.example/dockets', token: 'u' * 64)), isFalse);
    expect(usesSettings(task, UploadConfig(url: 'https://other.example/dockets', token: 't' * 64)), isFalse);
    // Round trip through the plugin's own storage, as after a restart.
    expect(usesSettings(Task.createFromJson(task.toJson()), config), isTrue);
  });

  test('every upload status maps to what the app shows', () {
    for (final status in TaskStatus.values) {
      expect(() => stateFor(status), returnsNormally, reason: '$status');
    }
    expect(stateFor(TaskStatus.enqueued), UploadState.sending);
    expect(stateFor(TaskStatus.running), UploadState.sending);
    expect(stateFor(TaskStatus.waitingToRetry), UploadState.waiting);
    expect(stateFor(TaskStatus.paused), UploadState.waiting);
    expect(stateFor(TaskStatus.complete), UploadState.sent);
    expect(stateFor(TaskStatus.failed), UploadState.failed);
    expect(stateFor(TaskStatus.notFound), UploadState.failed);
    expect(stateFor(TaskStatus.canceled), UploadState.failed);
  });
}
