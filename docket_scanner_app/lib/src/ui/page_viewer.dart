import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// One scanned page, full screen; pinch to zoom.
class PageViewer extends StatelessWidget {
  const PageViewer({super.key, required this.title, required this.path});

  final String title;
  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.file(
            File(path),
            errorBuilder: (context, error, stack) => const Text('This page can no longer be shown.'),
          ),
        ),
      ),
    );
  }
}
