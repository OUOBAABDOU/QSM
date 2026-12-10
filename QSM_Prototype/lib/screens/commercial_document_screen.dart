import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/commercial_document_repository.dart';
import '../data/money.dart';
import '../data/security_repository.dart';
import '../documents/commercial_document_pdf.dart';
import '../models/commercial_document.dart';
import '../widgets/workflow_widgets.dart';

Future<void> openCommercialDocument(
  BuildContext context,
  QsmSession session,
  CommercialDocumentKind kind,
  String source,
) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _CommercialDocumentScreen(
        repository: CommercialDocumentRepository(session),
        kind: kind,
        source: source,
      ),
    ));

class _CommercialDocumentScreen extends StatelessWidget {
  const _CommercialDocumentScreen({
    required this.repository,
    required this.kind,
    required this.source,
  });

  final CommercialDocumentRepository repository;
  final CommercialDocumentKind kind;
  final String source;

  @override
  Widget build(BuildContext context) => WorkflowPage<CommercialDocument>(
        title: kind.title,
        load: () => repository.issue(kind, source),
        content: (context, document, reload) => workflowList([
          workflowAction('Enregistrer le PDF', Icons.picture_as_pdf_outlined,
              () => _save(context, document)),
        ], [
          ListTile(
            title: Text(document.number),
            subtitle: Text('${document.issuer.name} · ${document.issuedOn}'),
          ),
          for (final field in document.fields.entries)
            ListTile(title: Text(field.key), subtitle: Text(field.value)),
          const Divider(),
          for (final total in document.totals.entries)
            ListTile(
              title: Text(total.key),
              trailing: Text(
                  '${formatAmount(total.value)} ${document.issuer.currency}'),
            ),
        ]),
      );

  Future<void> _save(BuildContext context, CommercialDocument document) async {
    try {
      await repository.session.check('documents.issue');
      await repository.session.check(kind.sourcePermission);
      final bytes = await buildCommercialDocumentPdf(document);
      if (!context.mounted) return;
      final saved = await FilePicker.saveFile(
        fileName: '${document.number}.pdf',
        mimeType: 'application/pdf',
        bytes: bytes,
      );
      if (saved != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document PDF enregistré.')),
        );
      }
    } catch (error) {
      workflowError(context, error);
    }
  }
}
