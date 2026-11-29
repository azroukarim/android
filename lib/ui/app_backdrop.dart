import 'package:flutter/material.dart';

/// Colourful backdrop shared by every screen (originally drawn only behind
/// the home screen): a diagonal gradient with four soft glows and a subtle
/// fade at the bottom.
///
/// It is static, so it is wrapped in a [RepaintBoundary]: the gradient is
/// rasterised once per size instead of on every focus move on low-end TV
/// boxes.
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF20257F),
              Color(0xFF42257F),
              Color(0xFF7C2A63),
              Color(0xFFC85C3A),
              Color(0xFF6B1D2A),
            ],
            stops: [0.0, 0.28, 0.52, 0.78, 1.0],
          ),
        ),
        child: Stack(
          children: const [
            Positioned(
              left: -140,
              top: -120,
              child: _Glow(color: Color(0xAA2F4ED0), size: 520),
            ),
            Positioned(
              left: 240,
              top: -180,
              child: _Glow(color: Color(0x88572DA6), size: 460),
            ),
            Positioned(
              right: -120,
              bottom: -160,
              child: _Glow(color: Color(0xDDE56F36), size: 620),
            ),
            Positioned(
              right: 80,
              top: 20,
              child: _Glow(color: Color(0x66B23A62), size: 420),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 150,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xCC05030F)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  final Color color;
  final double size;

  const _Glow({required this.color, required this.size});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      ),
    );
  }
}
