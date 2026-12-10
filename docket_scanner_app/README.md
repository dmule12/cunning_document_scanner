# Docket Scanner

An iPhone app (it also builds for Android) for scanning supplier delivery dockets and emailing them as a
single PDF to one address, where they can be filed or read by a script.

1. Type the PO number if the docket has one. The supplier and a note are optional.
2. Tap **Scan docket**. Hold the phone over each page; the scanner finds the edges and takes it by itself.
   **From Photos** adds a photo taken earlier.
3. Tap **Send docket**. Mail opens with the address, subject, details and PDF filled in; tap Send.

The docket stays on the phone, even if the app is closed, until the email is known to have gone. If Mail
saves it as a draft or it is cancelled, the docket is still there to send again. If the phone has no account
in Apple's Mail app (for example, staff use the Gmail or Outlook app), the share sheet opens instead, with the
PDF and the address to send it to; the app then asks whether it was sent before clearing the docket.

Scanning uses [cunning_document_scanner](https://pub.dev/packages/cunning_document_scanner) 3.1.0 from
pub.dev, which uses Apple's own document camera on iPhone. (The copy of the plugin in the folder above this
one is the older 1.2.2. The app does not use it, because 3.x asks for the camera itself and builds with Swift
Package Manager.)

## What the email looks like

Subject: `Delivery docket PO-10457 - Supplier name`, or `Delivery docket (no PO)` when none was typed.

Body, one `Label: value` per line:

```
Delivery docket
PO number: PO-10457
Supplier: Supplier name
Pages: 2
Scanned by: Sam
Sent: 2026-12-10 15:30 +08:00
Note: 2 cartons short
```

`10457`, `po 10457`, `P.O. #10457` and `PO-10457` are all sent as `PO-10457`. Anything else typed in the PO
field is sent as typed, in capitals. `Scanned by` and `Note` appear only when filled in. A note typed on
several lines is sent on one line, its lines joined with ` / `, so it can never add a line that looks like
another detail.

Attachment: `Docket PO-10457 Supplier name 2026-12-10 1530.pdf`, one page per scanned page. A long PO or
supplier is shortened in the file name (30 and 40 characters), so the date and time are always there.

## Putting it on an iPhone

You need a Mac with Xcode (from the App Store) and Flutter 3.50 or later
([install guide](https://docs.flutter.dev/get-started/install/macos)). CocoaPods is not needed: every plugin
the app uses builds with Swift Package Manager.

1. Check the setup, and fetch the app's packages:

   ```bash
   flutter doctor
   ```

   ```bash
   cd docket_scanner_app && flutter pub get
   ```

2. Open `ios/Runner.xcworkspace` in Xcode. Select **Runner**, then **Signing & Capabilities**:
   - **Team**: your Apple ID or your Apple Developer Program team.
   - **Bundle Identifier**: change `com.example.docketScanner` to one of your own, for example
     `com.yourbusiness.docketscanner`.
3. Connect the iPhone with a cable. On the iPhone, turn on **Settings > Privacy & Security > Developer
   Mode** (iOS asks for this once), then run:

   ```bash
   flutter run --release
   ```

4. In the app, open **Settings** (top right) and enter the address dockets are sent to.

With a free Apple ID the app stops opening after 7 days and has to be installed again. With the Apple
Developer Program (paid, yearly) you can put it on staff phones through TestFlight instead:

```bash
flutter build ipa
```

Then upload `build/ios/ipa/*.ipa` with Apple's Transporter app (or Xcode: Product > Archive > Distribute
App), add the staff as testers in App Store Connect, and they install it from the TestFlight app.

## Each phone

- Sign in to an email account in Apple's **Mail** app so dockets send straight from the app. Without one,
  the share sheet is used and the address has to be picked each time.
- The first scan asks for the camera. If it was refused: Settings app > Docket Scanner > Camera.

## Development

```bash
flutter test
```

The tests replace the scanner, Mail and the share sheet with fakes, so they run without a phone.
`test/sender_test.dart` goes further: it runs the email and share plugins' own code and fakes only what
iOS and Android answer, including an iPhone with no Mail account. The GitHub
Actions workflow `.github/workflows/docket_app.yml` runs them and also compiles the app for iPhone, unsigned,
on both an Apple-silicon and an Intel Mac runner. When GitHub is short of Macs, a build job can be
cancelled after waiting 15 minutes without starting ("not acquired by Runner"). That is not a build
failure: re-run it from the Actions tab, or use **Run workflow** there.

Code: `lib/src/controller.dart` (what the app does), `docket.dart` (email subject, body and file name),
`docket_store.dart` (the docket kept on the phone), `pdf_maker.dart`, `sender.dart` (Mail and the share
sheet), and `lib/src/ui/` (screens).
