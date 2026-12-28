import 'package:flutter/material.dart';

/// Search box for filtering exercises by name, with a clear button.
class ExerciseSearchField extends StatelessWidget {
  const ExerciseSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  final TextEditingController controller;

  /// Called when the text changes, including when it's cleared.
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      onChanged: (_) => onChanged(),
      // Put the keyboard away once an exercise is tapped.
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        labelText: 'Search exercises',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                icon: const Icon(Icons.clear),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
              ),
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }
}
