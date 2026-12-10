# Docket Scanner

An iPhone app (it also builds for Android) for scanning supplier delivery dockets. Staff type nothing:

1. Open the app. The scanner opens by itself.
2. Hold the phone over each page of the docket. The scanner finds the edges and takes it by itself.
   Tap **Save**.
3. That's it. The pages become one PDF, which uploads in the background, even after the app is
   closed or the phone is locked.

The screen then shows the latest docket (**Docket sent**, **Sending docket…** or **Waiting for signal**),
a big **Scan a docket** button for the next one, and the dockets scanned today. Coming back to the app after
30 seconds or more opens the scanner again. Closing the scanner without saving sends nothing.

Scanning uses [cunning_document_scanner](https://pub.dev/packages/cunning_document_scanner) 3.1.0 from
pub.dev, which uses Apple's own document camera on iPhone. (The copy of the plugin in the folder above this
one is the older 1.2.2. The app does not use it, because 3.x asks for the camera itself and builds with Swift
Package Manager.) Uploads use [background_downloader](https://pub.dev/packages/background_downloader), which
hands them to iOS, so they carry on while the app is not running.

## Sending

Each scan is saved on the phone first, as one PDF of up to 30 pages (the scanner allows more; pages past 30
are left out and the app says so) and at most 28 MB. A scan that would make a bigger PDF is not saved: the app
asks for the docket to be scanned again in two parts. The PDF is then uploaded, with up to 10 automatic
retries. When there is no signal, iOS waits and sends it when there is. The app also hands any docket that is
still not sent back to iOS when it opens, when it comes back to the screen, and every 3 minutes while it is
open. Once a docket is sent, its PDF is deleted from the phone.

iOS carries on with uploads, and their retries, while the app is in the background or after iOS has closed
it. If someone force-quits the app (swipes it away in the app switcher), iOS stops its uploads. They carry on
the next time the app is opened.

The upload address and its access token are built into the app, so there is nothing to set up on each phone
and nothing in this public repository. A copy of the app built without them says so and does not open the
scanner.

If the receiver turns a docket away with an answer that trying again would not change (a wrong token, 401 or
403; a wrong address, 404; or an upload it cannot take, 400, 411, 413 or 415), the docket shows **Not
accepted** once its retries have run out, and the screen asks for an updated copy of the app. A 404 is not
retried. For the others the retries take at least about 26 minutes, longer if the phone is locked or has no
signal, and until then the docket shows **Waiting for signal**. The docket stays on the phone and is tried again each time the app starts, so it
goes once a copy with working settings is installed. Uploads that an older copy of the app started with its
old settings are sent again with the new copy's settings if the receiver turns them away.

### What the receiver gets

One HTTPS `POST` per docket to the upload address, the body being the PDF itself (not a form):

| Header | Value |
| --- | --- |
| `Authorization` | `Bearer <token>` |
| `Content-Type` | `application/pdf` |
| `X-Docket-Id` | A random lowercase UUID (version 4), the same on every retry of that docket |
| `X-Docket-Scanned-At` | When it was scanned, in the phone's local time with its offset: `2026-12-10T15:30:12+08:00` |
| `X-Docket-Pages` | Number of pages |

The body is at most 28 MB (28 × 1024 × 1024 bytes). An answer from 200 to 206 counts as received. Anything
else is retried, except 404. The same docket can
arrive more than once (for example, when the answer to the first try was lost), so the receiver should store
it under `X-Docket-Id` and answer 2xx to a repeat without storing it again. Nothing in the PDF has been
checked: the receiver and whatever reads the dockets should treat it as untrusted input.

## Putting it on an iPhone

You need a Mac with Xcode 26 or later (from the App Store) and Flutter 3.50.2 or later
([install guide](https://docs.flutter.dev/get-started/install/macos)). Older Xcode cannot build the app: a
plugin the uploader uses needs the iOS 26 SDK. CocoaPods is not needed: every plugin the app uses builds with
Swift Package Manager.

1. Check the setup, and fetch the app's packages:

   ```bash
   flutter doctor
   ```

   ```bash
   cd docket_scanner_app && flutter pub get
   ```

2. Put the upload settings in a file **outside this repository**, for example `~/docket_upload.json`
   (the receiver's deploy script can write it for you):

   ```json
   {
     "DOCKET_UPLOAD_URL": "https://your-receiver.example/dockets",
     "DOCKET_UPLOAD_TOKEN": "the token"
   }
   ```

   The address must start with `https://`. `docket_upload.json` is listed in `.gitignore` in case a copy
   ends up in this folder, but keep it out of the repository, chat and email.

3. Open `ios/Runner.xcworkspace` in Xcode. Select **Runner**, then **Signing & Capabilities**:
   - **Team**: your Apple ID or your Apple Developer Program team.
   - **Bundle Identifier**: change `com.example.docketScanner` to one of your own, for example
     `com.yourbusiness.docketscanner`.

4. Connect the iPhone with a cable. On the iPhone, turn on **Settings > Privacy & Security > Developer
   Mode** (iOS asks for this once), then run:

   ```bash
   flutter run --release --dart-define-from-file=$HOME/docket_upload.json
   ```

With a free Apple ID the app stops opening after 7 days and has to be installed again. With the Apple
Developer Program (paid, yearly) you can put it on staff phones through TestFlight instead:

```bash
flutter build ipa --dart-define-from-file=$HOME/docket_upload.json
```

Then upload `build/ios/ipa/*.ipa` with Apple's Transporter app (or Xcode: Product > Archive > Distribute
App), add the staff as testers in App Store Connect, and they install it from the TestFlight app.

The token is inside every copy of the app, so it should be good only for uploading dockets (that is all the
receiver should let it do). If a phone is lost, give the receiver a new token while keeping the old one
working, rebuild with the new one and send out the new copy; once every phone has it, retire the old token.
Phones on the old copy keep sending with the old token until then. If the old token has to stop at once,
retire it straight away: phones still on the old copy then keep their dockets, showing **Not accepted** once
their retries run out, until they install the new copy.

## Each phone

The first scan asks for the camera. If it was refused, the app explains where to turn it back on: in the
Settings app, **Apps > Docket Scanner > Camera** (on iOS 17 and earlier, Docket Scanner is listed near the
bottom of Settings itself).

## Development

```bash
flutter test
```

The tests replace the scanner and the uploader with fakes, so they run without a phone; the uploader tests
check the exact upload request handed to background_downloader. The GitHub Actions workflow
`.github/workflows/docket_app.yml` runs them and also compiles the app for iPhone, unsigned, with the newest
Xcode on both an Apple-silicon and an Intel Mac runner. When GitHub is short of Macs, a build job can be cancelled after
waiting 15 minutes without starting ("not acquired by Runner"). That is not a build failure: re-run it from
the Actions tab, or use **Run workflow** there.

Code: `lib/src/controller.dart` (what the app does), `docket.dart` (a docket and its id), `outbox.dart`
(dockets kept on the phone until sent), `pdf_maker.dart`, `uploader.dart` (background uploads),
`config.dart` (the built-in upload settings) and `lib/src/ui/home_page.dart` (the screen).
