import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Defines the selection motion for a navigation icon.
enum NavigationIconMotion { bounce, rotate, mirror, rotateAndStay }

/// Animates an outlined-to-filled icon with a per-destination transition.
class AnimatedNavigationIcon extends StatefulWidget {
  const AnimatedNavigationIcon({
    super.key,
    required this.isSelected,
    required this.icon,
    required this.selectedIcon,
    required this.motion,
  });

  final bool isSelected;
  final IconData icon;
  final IconData selectedIcon;
  final NavigationIconMotion motion;

  @override
  State<AnimatedNavigationIcon> createState() =>
      AnimatedNavigationIconState();
}

class AnimatedNavigationIconState extends State<AnimatedNavigationIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 170),
      value: widget.isSelected ? 1.0 : 0.0,
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedNavigationIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSelected == widget.isSelected) return;

    if (widget.isSelected) {
      _controller.forward(from: 0.0);
    } else {
      _controller.reverse(from: 1.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _rotationTurns(double progress) {
    switch (widget.motion) {
      case NavigationIconMotion.bounce:
        return 0.0;
      case NavigationIconMotion.rotate:
        // Settings/Home rotate briefly and settle back to their original angle.
        return 0.09 * math.sin(progress * math.pi);
      case NavigationIconMotion.mirror:
        return 0.0;
      case NavigationIconMotion.rotateAndStay:
        // Categories remain at a quarter turn while selected.
        return 0.25 * progress;
    }
  }

  double _horizontalScale(double progress) {
    if (widget.motion == NavigationIconMotion.mirror) {
      // A scaleX transition through zero creates a left-to-right mirror flip.
      return 1.0 - (2.0 * progress);
    }
    return 1.0;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final progress = _controller.value;
        final selectionOpacity = Curves.easeIn.transform(progress);
        final selectedScale =
            0.88 + 0.12 * Curves.easeOutBack.transform(progress);
        final rotation = _rotationTurns(progress) * 2 * math.pi;
        final horizontalScale = _horizontalScale(progress);
        final keepsRotation =
            widget.motion == NavigationIconMotion.rotateAndStay;
        final unselectedRotation = keepsRotation ? rotation : -rotation;

        return Stack(
          alignment: Alignment.center,
          children: [
            Opacity(
              opacity: 1.0 - selectionOpacity,
              child: Transform.rotate(
                angle: unselectedRotation,
                child: Transform.scale(
                  scaleX: horizontalScale,
                  scaleY: 1.0 - 0.06 * progress,
                  child: Icon(widget.icon),
                ),
              ),
            ),
            Opacity(
              opacity: selectionOpacity,
              child: Transform.rotate(
                angle: rotation,
                child: Transform.scale(
                  scaleX: horizontalScale,
                  scaleY: selectedScale,
                  child: Icon(widget.selectedIcon),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
