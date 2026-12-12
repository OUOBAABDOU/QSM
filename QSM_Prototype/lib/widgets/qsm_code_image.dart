import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' show Barcode, BarcodeBar;

class QsmCodeImage extends StatelessWidget {
  const QsmCodeImage({
    super.key,
    required this.value,
    required this.description,
    this.square = false,
  });

  final String value, description;
  final bool square;

  @override
  Widget build(BuildContext context) => Semantics(
        image: true,
        label: description,
        child: ColoredBox(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: AspectRatio(
              aspectRatio: square ? 1 : 4,
              child: CustomPaint(painter: _CodePainter(value, square)),
            ),
          ),
        ),
      );
}

class _CodePainter extends CustomPainter {
  const _CodePainter(this.value, this.square);

  final String value;
  final bool square;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final encoding = square ? Barcode.qrCode() : Barcode.code128();
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final bar in encoding
        .make(value, width: size.width, height: size.height, drawText: false)
        .whereType<BarcodeBar>()) {
      if (!bar.black) continue;
      canvas.drawRect(
          Rect.fromLTWH(bar.left, bar.top, bar.width, bar.height), ink);
    }
  }

  @override
  bool shouldRepaint(_CodePainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.square != square;
}
