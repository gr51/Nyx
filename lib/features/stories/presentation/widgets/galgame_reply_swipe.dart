import 'package:flutter/material.dart';

class GalgameReplySwipe extends StatelessWidget {
  final Widget child;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  const GalgameReplySwipe({super.key, required this.child, required this.onPrevious, required this.onNext});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onHorizontalDragEnd: (details) {
      if (details.primaryVelocity! > 0) onPrevious();
      else if (details.primaryVelocity! < 0) onNext();
    },
    child: child,
  );
}
