import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/repository.dart';
import '../logic/format.dart';
import '../models.dart';
import '../notifications/local_notifications.dart';

Future<void> _askForPermissions(ReminderStyle style) =>
    requestReminderPermissions(
      askExact: true,
      askFullScreen: style == ReminderStyle.doNow,
    );

/// One exercise's reminders: list, add, edit, delete.
class RemindersScreen extends StatefulWidget {
  const RemindersScreen({
    super.key,
    required this.repo,
    required this.type,
    this.requestPermissions = _askForPermissions,
  });

  final LedgerRepository repo;
  final ExerciseType type;

  /// Called with the saved reminder's style after it's saved; tests
  /// replace it.
  final Future<void> Function(ReminderStyle style) requestPermissions;

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  List<Reminder>? _reminders;

  LedgerRepository get repo => widget.repo;

  @override
  void initState() {
    super.initState();
    repo.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    repo.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final r = await repo.reminders(typeId: widget.type.id);
    if (mounted) setState(() => _reminders = r);
  }

  Future<void> _edit([Reminder? existing]) async {
    final saved = await showDialog<ReminderStyle>(
      context: context,
      builder: (_) =>
          _ReminderDialog(repo: repo, type: widget.type, existing: existing),
    );
    if (saved != null) await widget.requestPermissions(saved);
  }

  @override
  Widget build(BuildContext context) {
    final reminders = _reminders;
    return Scaffold(
      appBar: AppBar(title: Text('${widget.type.name} reminders')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add_alarm),
        label: const Text('Reminder'),
      ),
      body: reminders == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.only(
                bottom: 96 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              children: [
                if (reminders.isEmpty)
                  const ListTile(
                    title: Text('No reminders yet'),
                    subtitle: Text(
                      'Add one to get a notification at set times: '
                      '"Do it now" to do a set amount (tap Done to log it), '
                      'or "Log it" as a nudge to record what you\'ve done.',
                    ),
                  ),
                for (final r in reminders)
                  ListTile(
                    leading: Icon(
                      r.style == ReminderStyle.doNow
                          ? Icons.alarm
                          : Icons.edit_note,
                    ),
                    title: Text(
                      '${_hhmm(r.hour, r.minute)} · ${describeDays(r.days)}',
                    ),
                    subtitle: Text(
                      r.style == ReminderStyle.doNow
                          ? 'Do it now · '
                                '${describeReminderAmount(widget.type.kind, r)}'
                          : 'Log it',
                    ),
                    onTap: () => _edit(r),
                    trailing: IconButton(
                      tooltip: 'Delete reminder',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => repo.deleteReminder(r.id!),
                    ),
                  ),
              ],
            ),
    );
  }
}

String _hhmm(int h, int m) =>
    '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _dayFullNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

class _ReminderDialog extends StatefulWidget {
  const _ReminderDialog({
    required this.repo,
    required this.type,
    required this.existing,
  });

  final LedgerRepository repo;
  final ExerciseType type;
  final Reminder? existing;

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  late TimeOfDay _time = widget.existing == null
      ? const TimeOfDay(hour: 9, minute: 0)
      : TimeOfDay(hour: widget.existing!.hour, minute: widget.existing!.minute);
  late int _days = widget.existing?.days ?? 0;
  late ReminderStyle _style = widget.existing?.style ?? ReminderStyle.doNow;
  late final _reps = TextEditingController(
    text: widget.existing?.reps?.toString() ?? '',
  );
  late final _weight = TextEditingController(
    text: _kgText(widget.existing?.weightKg),
  );
  late final _minutes = TextEditingController(
    text: _secs == null ? '' : '${_secs! ~/ 60}',
  );
  late final _seconds = TextEditingController(
    text: _secs == null ? '' : '${_secs! % 60}',
  );
  int? get _secs => widget.existing?.durationSeconds;
  String? _error;
  bool _saving = false;

  ExerciseKind get _kind => widget.type.kind;

  static String _kgText(double? kg) => kg == null
      ? ''
      : (kg == kg.roundToDouble() ? kg.toStringAsFixed(0) : '$kg');

  @override
  void initState() {
    super.initState();
    if (widget.existing == null && _kind == ExerciseKind.weighted) {
      _prefillWeight();
    }
  }

  Future<void> _prefillWeight() async {
    final last = await widget.repo.lastLogForType(widget.type.id!);
    if (!mounted || last?.weightKg == null || _weight.text.isNotEmpty) return;
    setState(() => _weight.text = _kgText(last!.weightKg));
  }

  @override
  void dispose() {
    _reps.dispose();
    _weight.dispose();
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _save() async {
    if (_saving) return;
    final reps = int.tryParse(_reps.text.trim());
    final weight = double.tryParse(_weight.text.trim().replaceAll(',', '.'));
    final secs =
        (int.tryParse(_minutes.text.trim()) ?? 0) * 60 +
        (int.tryParse(_seconds.text.trim()) ?? 0);

    String? error;
    final doNow = _style == ReminderStyle.doNow;
    if (_days == 0) {
      error = 'Pick at least one day';
    } else if (doNow) {
      switch (_kind) {
        case ExerciseKind.reps:
          if (reps == null || reps <= 0) error = 'Enter a number of reps';
        case ExerciseKind.weighted:
          if (reps == null || reps <= 0) {
            error = 'Enter a number of reps';
          } else if (weight == null || weight < 0) {
            error = 'Enter a weight';
          }
        case ExerciseKind.timed:
          if (secs <= 0) error = 'Enter a duration';
      }
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }

    setState(() => _saving = true);
    try {
      await widget.repo.saveReminder(
        Reminder(
          id: widget.existing?.id,
          exerciseTypeId: widget.type.id!,
          style: _style,
          hour: _time.hour,
          minute: _time.minute,
          days: _days,
          // A log reminder has no amount.
          reps: doNow && _kind != ExerciseKind.timed ? reps : null,
          weightKg: doNow && _kind == ExerciseKind.weighted ? weight : null,
          durationSeconds: doNow && _kind == ExerciseKind.timed ? secs : null,
        ),
      );
    } catch (_) {
      if (mounted) setState(() => _saving = false);
      rethrow;
    }
    if (mounted) Navigator.of(context).pop(_style);
  }

  TextField _number(
    TextEditingController c,
    String label, {
    String? suffix,
    bool decimal = false,
  }) => TextField(
    controller: c,
    keyboardType: TextInputType.numberWithOptions(decimal: decimal),
    inputFormatters: [
      FilteringTextInputFormatter.allow(
        decimal ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]'),
      ),
    ],
    decoration: InputDecoration(labelText: label, suffixText: suffix),
  );

  List<Widget> _amountFields() => switch (_kind) {
    ExerciseKind.reps => [_number(_reps, 'Reps', suffix: 'reps')],
    ExerciseKind.weighted => [
      _number(_reps, 'Reps', suffix: 'reps'),
      _number(_weight, 'Weight', suffix: 'kg', decimal: true),
    ],
    ExerciseKind.timed => [
      Row(
        children: [
          Expanded(child: _number(_minutes, 'Min', suffix: 'min')),
          const SizedBox(width: 12),
          Expanded(child: _number(_seconds, 'Sec', suffix: 'sec')),
        ],
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    return AlertDialog(
      title: Text(widget.existing == null ? 'New reminder' : 'Edit reminder'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ReminderStyle>(
                segments: const [
                  ButtonSegment(
                    value: ReminderStyle.doNow,
                    icon: Icon(Icons.alarm),
                    label: Text('Do it now'),
                  ),
                  ButtonSegment(
                    value: ReminderStyle.log,
                    icon: Icon(Icons.edit_note),
                    label: Text('Log it'),
                  ),
                ],
                selected: {_style},
                onSelectionChanged: (s) => setState(() {
                  _style = s.single;
                  _error = null;
                }),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _style == ReminderStyle.doNow
                  ? 'Stays on screen until you tap Done (logs the amount) '
                        'or Skip.'
                  : 'A quick nudge to record what you\'ve done. Swipe it '
                        'away, or tap it to open the app.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.schedule),
              title: Text(_time.format(context)),
              subtitle: const Text('Time'),
              trailing: const Icon(Icons.edit),
              onTap: _pickTime,
            ),
            const SizedBox(height: 8),
            Text('Repeat on', style: labelStyle),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (var i = 0; i < 7; i++)
                  Tooltip(
                    message: _dayFullNames[i],
                    child: FilterChip(
                      label: Text(_dayLetters[i]),
                      showCheckmark: false,
                      selected: _days & (1 << i) != 0,
                      onSelected: (on) => setState(() {
                        _days = on ? _days | (1 << i) : _days & ~(1 << i);
                        _error = null;
                      }),
                    ),
                  ),
              ],
            ),
            if (_style == ReminderStyle.doNow) ...[
              const SizedBox(height: 16),
              Text('Amount', style: labelStyle),
              ..._amountFields(),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
