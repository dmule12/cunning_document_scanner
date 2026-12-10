import 'package:background_downloader/background_downloader.dart';

import 'config.dart';
import 'docket.dart';

/// Where a docket's upload is.
enum UploadState {
  /// Queued or uploading.
  sending,

  /// Waiting to try again: no signal, or the receiver could not take it just now.
  waiting,

  /// The receiver has it.
  sent,

  /// The upload gave up. The app hands it over again later.
  failed,
}

/// A change in one docket's upload. [httpStatus] is the receiver's answer, when there was one.
/// [currentSettings] is false when the upload was handed over with another address or token (by an
/// older copy of the app), so a refusal says nothing about the settings this copy sends with.
class UploadUpdate {
  const UploadUpdate(this.id, this.state, {this.httpStatus, this.currentSettings = true});

  final String id;
  final UploadState state;
  final int? httpStatus;
  final bool currentSettings;
}

/// Sends docket PDFs to the receiver.
abstract class DocketUploader {
  /// Starts reporting upload changes to [onUpdate], including uploads that finished or failed while the
  /// app was closed.
  Future<void> start(void Function(UploadUpdate update) onUpdate);

  /// Where the upload of docket [id] is, or null if it was never handed over (or is long forgotten).
  Future<UploadState?> stateOf(String id);

  /// Hands [docket]'s PDF, already in the outbox, to the phone to upload. Returns false if it was not
  /// accepted.
  Future<bool> send(Docket docket);
}

/// Uploads with the phone's own background transfer service (URLSession on iPhone), so an upload carries
/// on after the app is closed or the phone is locked, and waits for a signal when there is none.
class BackgroundUploader implements DocketUploader {
  BackgroundUploader(this.config, {FileDownloader? downloader}) : _downloader = downloader ?? FileDownloader();

  /// The outbox folder, inside the app's private Application Support folder.
  static const directory = 'outbox';
  static const group = 'dockets';

  final UploadConfig config;
  final FileDownloader _downloader;

  @override
  Future<void> start(void Function(UploadUpdate update) onUpdate) async {
    _downloader.registerCallbacks(
      group: group,
      taskStatusCallback: (update) {
        final exception = update.exception;
        final code = exception is TaskHttpException ? exception.httpResponseCode : update.responseStatusCode;
        onUpdate(UploadUpdate(
          update.task.taskId,
          stateFor(update.status),
          httpStatus: code,
          currentSettings: usesSettings(update.task, config),
        ));
      },
    );
    // Callbacks first: start() reports what happened while the app was closed. markDownloadedComplete only
    // concerns downloads; it is off so no upload can ever be taken as done because its file exists.
    await _downloader.start(markDownloadedComplete: false, autoCleanDatabase: true);
  }

  @override
  Future<UploadState?> stateOf(String id) async {
    final record = await _downloader.database.recordForId(id);
    return record == null ? null : stateFor(record.status);
  }

  @override
  Future<bool> send(Docket docket) => _downloader.enqueue(uploadTaskFor(docket, config));
}

/// The upload of one docket: the PDF as the raw request body, with the details the receiver needs.
UploadTask uploadTaskFor(Docket docket, UploadConfig config) => UploadTask(
  taskId: docket.id,
  url: config.url.trim(),
  filename: docket.fileName,
  baseDirectory: BaseDirectory.applicationSupport,
  directory: BackgroundUploader.directory,
  post: 'binary',
  mimeType: 'application/pdf',
  headers: <String, String>{
    'Authorization': 'Bearer ${config.token.trim()}',
    'X-Docket-Id': docket.id,
    'X-Docket-Scanned-At': docket.scannedAt,
    'X-Docket-Pages': '${docket.pages}',
  },
  group: BackgroundUploader.group,
  updates: Updates.status,
  retries: 10,
  displayName: 'Delivery docket',
);

/// Whether [task] was handed over with [config]'s address and token.
bool usesSettings(Task task, UploadConfig config) =>
    task.url == config.url.trim() && task.headers['Authorization'] == 'Bearer ${config.token.trim()}';

UploadState stateFor(TaskStatus status) => switch (status) {
  TaskStatus.enqueued || TaskStatus.running => UploadState.sending,
  TaskStatus.waitingToRetry || TaskStatus.paused => UploadState.waiting,
  TaskStatus.complete => UploadState.sent,
  TaskStatus.failed || TaskStatus.notFound || TaskStatus.canceled => UploadState.failed,
};
