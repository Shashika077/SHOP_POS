import 'package:flutter/material.dart';

import '../../core/colombo_time.dart';

class ExpiryField extends StatelessWidget {
  const ExpiryField({super.key, required this.date, required this.onChanged});
  final String? date;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Flexible(
        child: TextButton.icon(
          icon: const Icon(Icons.event_outlined),
          label: Text(date == null ? 'Add expiry date' : 'Expiry $date'),
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: date == null
                  ? ColomboTime.now()
                  : DateTime.parse(date!),
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (picked != null && context.mounted)
              onChanged(ColomboTime.businessDate(picked));
          },
        ),
      ),
      if (date != null)
        IconButton(
          onPressed: () => onChanged(null),
          icon: const Icon(Icons.close),
        ),
    ],
  );
}
