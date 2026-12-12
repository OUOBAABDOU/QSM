import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class BarcodeScanButton extends StatelessWidget {
  const BarcodeScanButton({super.key, required this.onScanned});

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> scan(BuildContext context) {
    FocusManager.instance.primaryFocus?.unfocus();
    return Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _BarcodeScanner()),
    );
  }

  final ValueChanged<String>? onScanned;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Scanner un code-barres ou un code QR',
        icon: const Icon(Icons.qr_code_scanner),
        onPressed: onScanned == null
            ? null
            : () async {
                final code = await scan(context);
                if (context.mounted && code != null) onScanned!(code);
              },
      );
}

class _BarcodeScanner extends StatefulWidget {
  const _BarcodeScanner();

  @override
  State<_BarcodeScanner> createState() => _BarcodeScannerState();
}

class _BarcodeScannerState extends State<_BarcodeScanner> {
  bool _accepted = false;

  void _detect(BarcodeCapture capture) {
    if (_accepted || !mounted || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final codes = {
      for (final barcode in capture.barcodes)
        if (barcode.rawValue?.trim() case final String code
            when code.isNotEmpty)
          code,
    };
    if (codes.length != 1) return;
    _accepted = true;
    Navigator.of(context).pop(codes.single);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scanner un code')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(builder: (context, constraints) {
                  final size = constraints.biggest;
                  final area = Alignment.center.inscribe(
                    Size(size.width * .8,
                        math.min(size.width * .65, size.height * .7)),
                    Offset.zero & size,
                  );
                  return MobileScanner(
                    onDetect: _detect,
                    scanWindow: area,
                    overlayBuilder: (_, constraints) => IgnorePointer(
                      child: Stack(children: [
                        Positioned.fromRect(
                          rect: area,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.white, width: 2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    errorBuilder: (context, error) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          error.errorCode ==
                                  MobileScannerErrorCode.permissionDenied
                              ? 'Autorise QSM à utiliser la caméra dans les paramètres Android, ou reviens à la saisie manuelle.'
                              : 'Caméra indisponible. Tu peux revenir à la saisie manuelle.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  );
                }),
              ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Place un seul code-barres ou code QR dans le cadre.',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      );
}
