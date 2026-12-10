import 'package:flutter/material.dart';

/// Tiruan layar OLED ABOT dua warna (16 baris atas kuning, sisanya biru),
/// supaya pengguna tahu apa yang harus terlihat di perangkat.
class OledPreview extends StatelessWidget {
  const OledPreview({
    super.key,
    required this.title,
    this.step,
    this.lines = const [],
    this.big,
    this.footer,
    this.width = 220,
  });

  final String title;
  final int? step;
  final List<String> lines;
  final String? big;
  final String? footer;
  final double width;

  static const Color _yellow = Color(0xFFFFD628);
  static const Color _blue = Color(0xFF46AFFF);

  @override
  Widget build(BuildContext context) {
    final scale = width / 128;
    TextStyle mono(Color color, double size, {bool bold = false}) => TextStyle(
          fontFamily: 'monospace',
          color: color,
          fontSize: size * scale,
          height: 1.15,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        );

    return Container(
      width: width + 12,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1F24),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Container(
        width: width,
        height: width / 2,
        color: Colors.black,
        child: Column(
          children: [
            SizedBox(
              height: 16 * scale,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 2 * scale),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title, style: mono(_yellow, 7.5), overflow: TextOverflow.clip, maxLines: 1),
                    ),
                    if (step != null) Text('$step/10', style: mono(_yellow, 7.5)),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 3 * scale),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final line in lines)
                      Text(line, style: mono(_blue, 7.5), maxLines: 1, overflow: TextOverflow.clip),
                    if (big != null)
                      Expanded(
                        child: Center(
                          child: FittedBox(child: Text(big!, style: mono(_blue, 15, bold: true))),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (footer != null)
              Container(
                width: double.infinity,
                height: 11 * scale,
                color: _blue,
                alignment: Alignment.center,
                child: Text(footer!, style: mono(Colors.black, 7)),
              ),
          ],
        ),
      ),
    );
  }
}
