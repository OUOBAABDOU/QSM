import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/money.dart';
import '../models/commercial_document.dart';

Future<Uint8List> buildCommercialDocumentPdf(
    CommercialDocument snapshot) async {
  final regularFont =
      pw.Font.ttf(await rootBundle.load('assets/fonts/roboto-regular.ttf'));
  final boldFont =
      pw.Font.ttf(await rootBundle.load('assets/fonts/roboto-bold.ttf'));
  final file = pw.Document(
    title: '${snapshot.kind.title} ${snapshot.number}',
    author: snapshot.issuer.name,
    creator: 'QSM',
    theme: pw.ThemeData.withFont(base: regularFont, bold: boldFont),
  );
  final accent = PdfColor.fromHex('#174a72');
  final muted = PdfColor.fromHex('#4c6476');
  final heading =
      pw.TextStyle(color: accent, fontSize: 20, fontWeight: pw.FontWeight.bold);
  final label = pw.TextStyle(color: muted, fontSize: 9);
  const bold = pw.TextStyle(fontWeight: pw.FontWeight.bold);
  final columns = snapshot.columns.length;
  pw.ImageProvider? logo;
  if (snapshot.issuer.logoBase64.isNotEmpty) {
    try {
      logo = pw.MemoryImage(base64Decode(snapshot.issuer.logoBase64));
    } on FormatException {
      logo = null;
    }
  }

  file.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(38, 34, 38, 32),
    maxPages: snapshot.lines.length + 4,
    footer: (context) => pw.Column(children: [
      pw.Divider(color: PdfColors.grey300),
      pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(snapshot.number, style: label),
        pw.Text('${context.pageNumber} / ${context.pagesCount}', style: label),
      ]),
    ]),
    build: (context) => [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        if (logo != null)
          pw.Padding(
            padding: const pw.EdgeInsets.only(right: 12),
            child: pw.Container(
              width: 58,
              height: 58,
              child: pw.Image(logo, fit: pw.BoxFit.contain),
            ),
          ),
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(_pdfText(snapshot.issuer.name), style: heading),
              if (snapshot.issuer.address.isNotEmpty)
                pw.Text(_pdfText(snapshot.issuer.address)),
              if (snapshot.issuer.phone.isNotEmpty)
                pw.Text(_pdfText(snapshot.issuer.phone)),
              if (snapshot.issuer.email.isNotEmpty)
                pw.Text(_pdfText(snapshot.issuer.email)),
              if (snapshot.issuer.taxId.isNotEmpty)
                pw.Text('IFU ${_pdfText(snapshot.issuer.taxId)}'),
            ],
          ),
        ),
      ]),
      pw.SizedBox(height: 22),
      pw.Text('${snapshot.kind.title} ${snapshot.number}', style: heading),
      pw.SizedBox(height: 4),
      pw.Text('Émis le ${snapshot.issuedOn} · ${snapshot.issuer.currency}',
          style: label),
      pw.SizedBox(height: 14),
      for (final field in snapshot.fields.entries)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 5),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(width: 124, child: pw.Text(field.key, style: bold)),
              pw.Expanded(child: pw.Text(_pdfText(field.value))),
            ],
          ),
        ),
      pw.SizedBox(height: 14),
      if (columns > 0)
        pw.TableHelper.fromTextArray(
          headers: snapshot.columns,
          data:
              snapshot.lines.map((row) => row.map(_pdfText).toList()).toList(),
          columnWidths: {
            0: const pw.FlexColumnWidth(2.5),
            for (var i = 1; i < columns; i++) i: const pw.FlexColumnWidth(),
          },
          headerDecoration: pw.BoxDecoration(color: accent),
          headerStyle: const pw.TextStyle(
              color: PdfColors.white,
              fontWeight: pw.FontWeight.bold,
              fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellPadding: const pw.EdgeInsets.all(6),
          cellAlignments: {
            for (var i = 1; i < columns; i++) i: pw.Alignment.centerRight,
          },
          border: const pw.TableBorder(
              horizontalInside: pw.BorderSide(color: PdfColors.grey300)),
        ),
      pw.SizedBox(height: 14),
      for (final item in snapshot.totals.entries)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 4),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.end,
            children: [
              pw.Text(_pdfText(item.key), style: bold),
              pw.SizedBox(width: 13),
              pw.SizedBox(
                width: 130,
                child: pw.Text(
                    '${formatAmount(item.value)} ${snapshot.issuer.currency}',
                    textAlign: pw.TextAlign.right,
                    style: bold),
              ),
            ],
          ),
        ),
    ],
  ));
  return file.save();
}

String _pdfText(String value) =>
    value.replaceAll('’', "'").replaceAll('—', '-').replaceAll('–', '-');
