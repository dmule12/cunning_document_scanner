import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Builds the PDF sent for a docket: one page per scanned image, in order.
typedef PdfMaker = Future<Uint8List> Function(List<Uint8List> pages, String title);

/// Builds the PDF away from the UI thread, so the screen never freezes while it works.
Future<Uint8List> makePdfInBackground(List<Uint8List> pages, String title) =>
    Isolate.run(() => buildDocketPdf(pages, title: title));

const double _a4Long = 841.89; // the long side of A4, in PDF points

/// One PDF page per image. Each page has the image's own shape, sized like A4 along its
/// long side, so a docket prints at a natural size. JPEG pages are embedded as they are,
/// without being decoded and compressed again, which keeps the file small and quick to make.
Future<Uint8List> buildDocketPdf(List<Uint8List> pages, {required String title}) {
  if (pages.isEmpty) throw ArgumentError.value(pages, 'pages', 'a docket needs at least one page');
  final document = pw.Document(title: title, creator: 'Docket Scanner', compress: true);
  for (final bytes in pages) {
    final image = pw.MemoryImage(bytes);
    final width = image.width?.toDouble();
    final height = image.height?.toDouble();
    final PdfPageFormat format;
    if (width == null || height == null || width <= 0 || height <= 0) {
      format = PdfPageFormat.a4;
    } else if (height >= width) {
      format = PdfPageFormat(_a4Long * width / height, _a4Long);
    } else {
      format = PdfPageFormat(_a4Long, _a4Long * height / width);
    }
    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(image, fit: pw.BoxFit.contain),
      ),
    );
  }
  return document.save();
}
