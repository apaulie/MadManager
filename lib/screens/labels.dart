import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../config.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../widgets/common.dart';

/// Labels per Letter page (a 3×5 grid).
const _labelsPerPage = 15;

/// Every spot in a site on one printable sheet (Letter, 3×5 grid of labels).
Future<void> printSiteLabels(BuildContext context, Site site) async {
  try {
    final siteLocations = await Repo.allLocations(siteId: site.id);

    // Only spots get labels (areas hold no stock).
    final spots = siteLocations.where((location) => !location.isArea).toList();

    if (!context.mounted) {
      return;
    }

    if (spots.isEmpty) {
      toast(context, 'No spots in ${site.name} yet.');
      return;
    }

    await printLocationLabels(context, spots, title: '${site.name} labels');
  } catch (e) {
    if (context.mounted) {
      showError(context, e);
    }
  }
}

Future<void> printLocationLabels(
  BuildContext context,
  List<Loc> locations, {
  required String title,
}) async {
  final document = pw.Document(title: title);

  for (var start = 0; start < locations.length; start += _labelsPerPage) {
    final locationsOnPage = locations.skip(start).take(_labelsPerPage).toList();

    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.GridView(
          crossAxisCount: 3,
          childAspectRatio: 1.05,
          children: [
            for (final location in locationsOnPage) _labelCell(location),
          ],
        ),
      ),
    );
  }

  await Printing.layoutPdf(name: title, onLayout: (_) => document.save());
}

/// The big text on a label: its code, or its name when it has no code.
String _labelHeading(Loc location) {
  final hasCode = location.code?.isNotEmpty == true;
  if (hasCode) {
    return location.code!;
  }
  return location.name;
}

/// One label: heading, QR code that opens the spot, and its full path.
pw.Widget _labelCell(Loc location) {
  return pw.Container(
    margin: const pw.EdgeInsets.all(4),
    padding: const pw.EdgeInsets.all(6),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(width: 0.5, color: PdfColors.grey500),
    ),
    child: pw.Column(
      children: [
        pw.Text(
          _labelHeading(location),
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          maxLines: 1,
        ),
        pw.SizedBox(height: 4),
        pw.Expanded(
          child: pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(),
            data: Config.locationLink(location.id),
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          location.fullPath,
          style: const pw.TextStyle(fontSize: 7),
          maxLines: 2,
          textAlign: pw.TextAlign.center,
        ),
      ],
    ),
  );
}
