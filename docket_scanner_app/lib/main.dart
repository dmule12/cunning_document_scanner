import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'src/config.dart';
import 'src/controller.dart';
import 'src/outbox.dart';
import 'src/ui/home_page.dart';
import 'src/uploader.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = UploadConfig.fromEnvironment();
  // Private to the app and not shown in Files. The uploader reads the PDFs from the same folder.
  final support = await getApplicationSupportDirectory();
  final controller = DocketController(
    outbox: Outbox(Directory(p.join(support.path, BackgroundUploader.directory))),
    uploader: BackgroundUploader(config),
    config: config,
  );
  await controller.load();
  runApp(DocketApp(controller: controller));
}

class DocketApp extends StatelessWidget {
  const DocketApp({super.key, required this.controller, this.autoScan = true, this.clock = DateTime.now});

  final DocketController controller;
  final bool autoScan;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Docket Scanner',
      theme: ThemeData(colorSchemeSeed: Colors.teal),
      darkTheme: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
      home: HomePage(controller: controller, autoScan: autoScan, clock: clock),
    );
  }
}
