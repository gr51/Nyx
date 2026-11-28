import 'package:flutter/material.dart';

class GalgameReplyPager extends StatelessWidget {
  final int index;
  final int total;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  const GalgameReplyPager({super.key, required this.index, required this.total, required this.onPrevious, required this.onNext});
  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(icon: const Icon(Icons.arrow_back), onPressed: onPrevious),
      Text('${index + 1} / $total'),
      IconButton(icon: const Icon(Icons.arrow_forward), onPressed: onNext),
    ],
  );
}
