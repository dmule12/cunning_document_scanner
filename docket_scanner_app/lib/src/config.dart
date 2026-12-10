/// Where this build of the app uploads dockets, and the token that lets it.
///
/// Both are compiled in when the app is built (`--dart-define-from-file=docket_upload.json`, written by
/// the receiver's deploy script), so nobody types anything on the phone and neither value is in the
/// source code.
class UploadConfig {
  const UploadConfig({required this.url, required this.token});

  /// The values this build was made with.
  factory UploadConfig.fromEnvironment() => const UploadConfig(
    url: String.fromEnvironment('DOCKET_UPLOAD_URL'),
    token: String.fromEnvironment('DOCKET_UPLOAD_TOKEN'),
  );

  final String url;
  final String token;

  /// Why this build cannot send dockets, worded for a person, or null when it can.
  String? get problem {
    if (url.trim().isEmpty || token.trim().isEmpty) {
      return 'This copy of the app was built without its upload settings, so it cannot send dockets.';
    }
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return 'The upload address this copy of the app was built with is not a secure (https) address.';
    }
    return null;
  }

  bool get isReady => problem == null;

  @override
  String toString() => 'UploadConfig($url)'; // never the token
}
