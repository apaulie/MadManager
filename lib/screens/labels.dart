import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../config.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../widgets/common.dart';

/// Every spot in a site on one printable sheet (Letter, 3×5 grid of labels).
Future<void> printSiteLabels(BuildContext context, Site site) async {
  try {
    // only spots get labels (areas hold no stock)
    final locs = (await Repo.allLocations(siteId: site.id)).where((l) => !l.isArea).toList();
    if (!context.mounted) return;
    if (locs.isEmpty) return toast(context, 'No spots in ${site.name} yet.');
    await printLocationLabels(context, locs, title: '${site.name} labels');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> printLocationLabels(BuildContext context, List<Loc> locs, {required String title}) async {
  final doc = pw.Document(title: title);
  const perPage = 15;
  for (var start = 0; start < locs.length; start += perPage) {
    final page = locs.skip(start).take(perPage).toList();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.GridView(
          crossAxisCount: 3,
          childAspectRatio: 1.05,
          children: [
            for (final l in page)
              pw.Container(
                margin: const pw.EdgeInsets.all(4),
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(border: pw.Border.all(width: 0.5, color: PdfColors.grey500)),
                child: pw.Column(
                  children: [
                    pw.Text(
                      l.code?.isNotEmpty == true ? l.code! : l.name,
                      style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                      maxLines: 1,
                    ),
                    pw.SizedBox(height: 4),
                    pw.Expanded(
                      child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: Config.locationLink(l.id)),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      l.fullPath,
                      style: const pw.TextStyle(fontSize: 7),
                      maxLines: 2,
                      textAlign: pw.TextAlign.center,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
  await Printing.layoutPdf(name: title, onLayout: (_) => doc.save());
}
