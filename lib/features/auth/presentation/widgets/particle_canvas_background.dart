import 'dart:math';
import 'package:flutter/material.dart';

class ParticleNode {
  double x;
  double y;
  double vx;
  double vy;
  double radius;

  ParticleNode({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.radius,
  });
}

class ParticleCanvasBackground extends StatefulWidget {
  final Widget child;
  final int nodeCount;

  const ParticleCanvasBackground({
    super.key,
    required this.child,
    this.nodeCount = 28,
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
      duration: const Duration(seconds: 10),
    )..repeat();

    final random = Random();
    for (int i = 0; i < widget.nodeCount; i++) {
      _nodes.add(ParticleNode(
        x: random.nextDouble(),
        y: random.nextDouble(),
        vx: (random.nextDouble() - 0.5) * 0.0014,
        vy: (random.nextDouble() - 0.5) * 0.0014,
        radius: random.nextDouble() * 2.0 + 1.5,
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
        Positioned.fill(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return CustomPaint(
                painter: _ParticlePainter(_nodes),
              );
            },
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _ParticlePainter extends CustomPainter {
  final List<ParticleNode> nodes;

  _ParticlePainter(this.nodes);

  @override
  void paint(Canvas canvas, Size size) {
    final dotPaint = Paint()..color = const Color(0xFF4338CA).withOpacity(0.18);
    final linePaint = Paint()
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    // Update positions
    for (final node in nodes) {
      node.x += node.vx;
      node.y += node.vy;

      if (node.x < 0 || node.x > 1) node.vx = -node.vx;
      if (node.y < 0 || node.y > 1) node.vy = -node.vy;
    }

    // Draw connecting lines between nearby nodes
    for (int i = 0; i < nodes.length; i++) {
      for (int j = i + 1; j < nodes.length; j++) {
        final dx = (nodes[i].x - nodes[j].x) * size.width;
        final dy = (nodes[i].y - nodes[j].y) * size.height;
        final dist = sqrt(dx * dx + dy * dy);

        if (dist < 110) {
          linePaint.color = const Color(0xFF4338CA).withOpacity((1 - dist / 110) * 0.12);
          canvas.drawLine(
            Offset(nodes[i].x * size.width, nodes[i].y * size.height),
            Offset(nodes[j].x * size.width, nodes[j].y * size.height),
            linePaint,
          );
        }
      }
    }

    // Draw nodes
    for (final node in nodes) {
      canvas.drawCircle(
        Offset(node.x * size.width, node.y * size.height),
        node.radius,
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
