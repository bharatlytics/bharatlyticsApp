import 'dart:math';
import 'package:flutter/material.dart';

class ParticleNode {
  double x;
  double y;
  double vx;
  double vy;
  double radius;
  final Color color;

  ParticleNode({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
    required this.color,
  });
}

class ParticleCanvasBackground extends StatefulWidget {
  final Widget child;
  final int nodeCount;

  const ParticleCanvasBackground({
    super.key,
    required this.child,
    this.nodeCount = 20,
  });

  @override
  State<ParticleCanvasBackground> createState() => _ParticleCanvasBackgroundState();
}

class _ParticleCanvasBackgroundState extends State<ParticleCanvasBackground> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  final List<ParticleNode> _nodes = [];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    )..repeat();

    final random = Random();
    // Enterprise Muted Precision Palette (Sophisticated Slate & Subdued Tech Indigo)
    final colors = [
      const Color(0xFF94A3B8), // Muted Slate 400
      const Color(0xFF818CF8), // Subdued Indigo 400
      const Color(0xFF64748B), // Neutral Slate 500
    ];

    for (int i = 0; i < widget.nodeCount; i++) {
      _nodes.add(ParticleNode(
        x: random.nextDouble(),
        y: random.nextDouble(),
        vx: (random.nextDouble() - 0.5) * 0.0005,
        vy: (random.nextDouble() - 0.5) * 0.0005,
        radius: random.nextDouble() * 0.6 + 0.9, // Microscopic data point: 0.9 - 1.5px
        color: colors[random.nextInt(colors.length)],
      ));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // 1. Pristine Executive White / Light-Slate Canvas
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFFFFFFFF),
                Color(0xFFF8FAFC),
                Color(0xFFF1F5F9),
              ],
            ),
          ),
        ),

        // 2. Ultra-Soft Ambient Atmospheric Mesh Glow
        Positioned(
          top: -120,
          left: -60,
          child: Container(
            width: 340,
            height: 340,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFFEEF2FF).withValues(alpha: 0.45),
            ),
          ),
        ),
        Positioned(
          bottom: -100,
          right: -60,
          child: Container(
            width: 320,
            height: 320,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFFF1F5F9).withValues(alpha: 0.50),
            ),
          ),
        ),

        // 3. Faded, Architectural Precision Constellation CustomPaint
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return CustomPaint(
                painter: _LightParticlePainter(_nodes),
              );
            },
          ),
        ),

        // 4. Foreground Content
        widget.child,
      ],
    );
  }
}

class _LightParticlePainter extends CustomPainter {
  final List<ParticleNode> nodes;

  _LightParticlePainter(this.nodes);

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..strokeWidth = 0.55 // Hairline architectural stroke
      ..style = PaintingStyle.stroke;

    // Update positions
    for (final node in nodes) {
      node.x += node.vx;
      node.y += node.vy;

      if (node.x < 0 || node.x > 1) node.vx = -node.vx;
      if (node.y < 0 || node.y > 1) node.vy = -node.vy;
    }

    // Draw faint connecting architectural lines
    for (int i = 0; i < nodes.length; i++) {
      for (int j = i + 1; j < nodes.length; j++) {
        final dx = (nodes[i].x - nodes[j].x) * size.width;
        final dy = (nodes[i].y - nodes[j].y) * size.height;
        final dist = sqrt(dx * dx + dy * dy);

        if (dist < 115) {
          final alpha = (1 - dist / 115) * 0.08; // Very subtle and faded
          linePaint.color = const Color(0xFF818CF8).withValues(alpha: alpha);
          canvas.drawLine(
            Offset(nodes[i].x * size.width, nodes[i].y * size.height),
            Offset(nodes[j].x * size.width, nodes[j].y * size.height),
            linePaint,
          );
        }
      }
    }

    // Draw subtle, crisp micro-nodes
    for (final node in nodes) {
      final center = Offset(node.x * size.width, node.y * size.height);

      // Micro data point with gentle opacity (clean, professional, non-distracting)
      canvas.drawCircle(
        center,
        node.radius,
        Paint()..color = node.color.withValues(alpha: 0.22),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
