import 'dart:ui' show Rect;

import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:share_plus/share_plus.dart';

/// How the person left the email they were shown.
enum MailOutcome {
  /// Sent, or queued in the outbox to send.
  sent,

  /// Saved as a draft.
  saved,

  /// Discarded.
  cancelled,

  /// The phone does not say (Android never does).
  unknown,

  /// No email app on the phone can compose a message with the PDF attached (on iPhone:
  /// no account is set up in Apple Mail).
  unavailable,
}

/// How the share sheet ended.
enum ShareOutcome {
  /// An app was picked to share with (it may still not have sent anything).
  picked,

  /// The share sheet was closed without picking an app.
  dismissed,

  /// The phone does not say.
  unknown,
}

/// A failure the email or share screen reported, worded for a person.
class SendFailure implements Exception {
  const SendFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Hands a finished docket PDF to the phone's own email or share screens.
abstract class DocketSender {
  /// Opens an email to [to] with the PDF attached, for the person to send.
  Future<MailOutcome> email({
    required String to,
    required String subject,
    required String body,
    required String attachmentPath,
  });

  /// Opens the share sheet with the PDF, for phones with no email app set up.
  Future<ShareOutcome> share({
    required String attachmentPath,
    required String subject,
    required String text,
    Rect? origin,
  });
}

/// The real [DocketSender]: Apple Mail's compose screen (or Android's email app), and the
/// system share sheet.
class PlatformDocketSender implements DocketSender {
  const PlatformDocketSender();

  @override
  Future<MailOutcome> email({
    required String to,
    required String subject,
    required String body,
    required String attachmentPath,
  }) async {
    try {
      // With no account in Apple Mail, iOS can still offer a `mailto:` link to another mail
      // app, but a link cannot carry the PDF. Both cases go to the share sheet instead.
      final capabilities = await FlutterEmailSender.getCapabilities();
      if (!capabilities.canSend || !capabilities.supportsAttachments) return MailOutcome.unavailable;
      final result = await FlutterEmailSender.send(
        Email(recipients: <String>[to], subject: subject, body: body, attachmentPaths: <String>[attachmentPath]),
      );
      switch (result) {
        case EmailSendResult.sent:
          return MailOutcome.sent;
        case EmailSendResult.saved:
          return MailOutcome.saved;
        case EmailSendResult.cancelled:
          return MailOutcome.cancelled;
        case EmailSendResult.unknown:
          return MailOutcome.unknown;
      }
    } on FlutterEmailSenderNotAvailableException {
      return MailOutcome.unavailable;
    } on FlutterEmailSenderUnsupportedFeatureException {
      // The composer it found cannot attach files (see above).
      return MailOutcome.unavailable;
    } on FlutterEmailSenderException catch (error) {
      throw SendFailure('The email could not be sent: ${error.message}');
    }
  }

  @override
  Future<ShareOutcome> share({
    required String attachmentPath,
    required String subject,
    required String text,
    Rect? origin,
  }) async {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile(attachmentPath, mimeType: 'application/pdf')],
        subject: subject,
        text: text,
        sharePositionOrigin: origin,
      ),
    );
    switch (result.status) {
      case ShareResultStatus.success:
        return ShareOutcome.picked;
      case ShareResultStatus.dismissed:
        return ShareOutcome.dismissed;
      case ShareResultStatus.unavailable:
        return ShareOutcome.unknown;
    }
  }
}
