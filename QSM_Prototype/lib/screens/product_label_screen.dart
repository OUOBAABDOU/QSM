import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/product.dart';
import '../widgets/qsm_code_image.dart';

class ProductLabelScreen extends StatefulWidget {
  const ProductLabelScreen(
      {super.key, required this.product, required this.code});

  final Product product;
  final String code;

  @override
  State<ProductLabelScreen> createState() => _ProductLabelScreenState();
}

class _ProductLabelScreenState extends State<ProductLabelScreen> {
  bool _saving = false;

  Future<void> _export() async {
    setState(() => _saving = true);
    try {
      const mm = PdfPageFormat.mm;
      final width = (widget.code.length <= 24 ? 80 : 110) * mm;
      final document = pw.Document();
      document.addPage(pw.Page(
        pageFormat: PdfPageFormat(width, 43 * mm, marginAll: 5 * mm),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Text(widget.product.name,
                maxLines: 2,
                style: const pw.TextStyle(
                    fontWeight: pw.FontWeight.bold, fontSize: 11)),
            pw.Text(widget.product.sku,
                maxLines: 1, style: const pw.TextStyle(fontSize: 8)),
            pw.SizedBox(height: 2 * mm),
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: widget.code,
              width: width - 10 * mm,
              height: 16 * mm,
            ),
          ],
        ),
      ));
      final sku = widget.product.sku.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '-');
      final saved = await FilePicker.saveFile(
        fileName: 'QSM-etiquette-$sku.pdf',
        bytes: await document.save(),
      );
      if (mounted && saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Étiquette PDF enregistrée.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('L’étiquette PDF n’a pas pu être enregistrée.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Étiquette Code 128')),
        body: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.product.name,
                      style: Theme.of(context).textTheme.titleLarge),
                  Text(widget.product.sku),
                  const SizedBox(height: 16),
                  QsmCodeImage(
                      value: widget.code,
                      description: 'Code-barres ${widget.code}'),
                  Center(child: SelectableText(widget.code)),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _saving ? null : _export,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Exporter l’étiquette en PDF'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
