import 'package:flutter/material.dart';

import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

class ContactAvatar extends StatelessWidget {
  const ContactAvatar({
    super.key,
    required this.contact,
    this.diameter = 40,
    this.textStyle,
  });

  final Contact contact;
  final double diameter;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final imageUrl = contact.imageUrl?.trim();
    final hasImage = imageUrl != null && imageUrl.isNotEmpty;
    final fallback = Text(contactInitials(contact), style: textStyle);

    return CircleAvatar(
      radius: diameter / 2,
      backgroundColor: theme.colorScheme.primaryContainer,
      foregroundColor: theme.colorScheme.onPrimaryContainer,
      child: hasImage
          ? SizedBox.square(
              dimension: diameter,
              child: ClipOval(
                child: Image.network(
                  imageUrl,
                  key: ValueKey<String>(imageUrl),
                  width: diameter,
                  height: diameter,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Center(child: fallback);
                  },
                  errorBuilder: (context, error, stackTrace) {
                    return Center(child: fallback);
                  },
                ),
              ),
            )
          : fallback,
    );
  }
}

String contactInitials(Contact contact) {
  final first = contact.firstName.trim();
  final last = contact.lastName.trim();
  final initials =
      '${first.isEmpty ? '' : first[0]}${last.isEmpty ? '' : last[0]}';
  return initials.isEmpty ? '?' : initials.toUpperCase();
}
