import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'src/controller.dart';
import 'src/docket_store.dart';
import 'src/sender.dart';
import 'src/settings.dart';
import 'src/ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory(); // private to the app, not shown in Files
  final temporary = await getTemporaryDirectory();
  final controller = DocketController(
    store: DocketStore(Directory(p.join(support.path, 'docket'))),
    settingsStore: SettingsStore(File(p.join(support.path, 'settings.json'))),
    sender: const PlatformDocketSender(),
    outbox: Directory(p.join(temporary.path, 'outbox')),
  );
  await controller.load();
  runApp(DocketApp(controller: controller));
}

class DocketApp extends StatelessWidget {
  const DocketApp({super.key, required this.controller});

  final DocketController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Docket Scanner',
      theme: ThemeData(colorSchemeSeed: Colors.teal),
      darkTheme: ThemeData(colorSchemeSeed: Colors.teal, brightness: Brightness.dark),
      home: HomePage(controller: controller),
    );
  }
}
