import 'package:flutter/material.dart';

import '../data/countries.dart';
import '../engine/land_crossings.dart';
import '../engine/local_date.dart';
import '../engine/models.dart';
import '../engine/today_presence.dart';
import '../state/app_controller.dart';
import 'format.dart';
import 'review_copy.dart';
import 'stay_editor.dart';
import 'today_actions.dart';

String? originForDrive(AppController controller) {
  final presence = controller.today;
  final counted =
      presence.status == TodayStatus.confirmed ||
          presence.status == TodayStatus.fromFlights
      ? presence.countryCode
      : null;
  return leavingCountry(
    stays: controller.stays,
    today: controller.clock(),
    countedToday: counted,
  );
}

/// Saves a stay the traveler just edited, then offers a drive gap it left.
Future<String?> saveStayAndOfferGap(
  BuildContext context,
  AppController controller,
  Stay edited, {
  Stay? before,
}) async {
  final failure = await controller.saveStay(edited);
  if (failure != null || !context.mounted) return failure;
  await promptForDriveGapAfterSave(
    context,
    controller,
    before: before,
    saved: edited,
  );
  return null;
}

Future<void> promptForDriveGapAfterSave(
  BuildContext context,
  AppController controller, {
  Stay? before,
  required Stay saved,
}) async {
  if (!scheduleChanged(before, saved) || isLandMarker(saved)) return;
  final gap = driveGapOpenedBy(
    saved: saved,
    stays: controller.stays,
    flights: controller.flights,
    today: controller.clock(),
  );
  if (gap == null || !context.mounted) return;
  await showDriveGapDialog(
    context,
    controller,
    gap,
    intro:
        'Saving that stay left days with no flight after ${countryName(gap.fromCountry)}.',
  );
}

Future<bool> saveTodayThenOfferGap(
  BuildContext context,
  AppController controller,
  String country, {
  String note = '',
}) async {
  final origin = originForDrive(controller);
  final wrote = await saveTodayWithUndo(
    context,
    controller,
    country,
    note: note,
  );
  if (!wrote || !context.mounted) return wrote;
  if (origin != null && origin != country) {
    await offerDriveGapBetween(context, controller, from: origin, to: country);
  }
  return true;
}

Future<void> offerDriveGapBetween(
  BuildContext context,
  AppController controller, {
  required String from,
  required String to,
  String? intro,
  LocalDate? initialDate,
}) async {
  for (final gap in driveGaps(
    stays: controller.stays,
    flights: controller.flights,
    today: controller.clock(),
  )) {
    if (gap.fromCountry != from || gap.toCountry != to) continue;
    if (!context.mounted) return;
    await showDriveGapDialog(
      context,
      controller,
      gap,
      intro:
          intro ??
          'You were in ${countryName(from)}, then ${countryName(to)}. The days between have no flight.',
      initialDate: initialDate,
    );
    return;
  }
}

Future<void> showDriveGapDialog(
  BuildContext context,
  AppController controller,
  DriveGap gap, {
  String? intro,
  LocalDate? initialDate,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _DriveGapDialog(
      controller: controller,
      gap: gap,
      intro: intro,
      initialDate: initialDate != null && gap.containsCrossingDay(initialDate)
          ? initialDate
          : null,
    ),
  );
}

Future<void> applyDriveChoice(
  BuildContext context,
  AppController controller,
  DriveGap gap,
  LocalDate crossingDate,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await controller.settleDriveGap(
    gap,
    crossingDate: crossingDate,
  );
  if (!context.mounted) return;
  _showResult(messenger, result, settled: result.summary != null);
}

Future<void> dismissDriveChoice(
  BuildContext context,
  AppController controller,
  DriveGap gap,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await controller.dismissDriveGap(gap);
  if (!context.mounted) return;
  if (result.failure != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.failure!)));
    return;
  }
  messenger.showSnackBar(
    SnackBar(
      content: const Text('Left those days unknown.'),
      action: result.undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                final failure = await result.undo!.call();
                if (failure != null) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Couldn\'t undo that.')),
                  );
                }
              },
            ),
    ),
  );
}

Future<void> editDriveGapStay(
  BuildContext context,
  AppController controller,
  DriveGap gap,
) async {
  Stay? later;
  for (final stay in controller.stays) {
    if (stay.id == gap.laterId) later = stay;
  }
  if (later == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('That stay is no longer there.')),
    );
    return;
  }
  final edited = await showStayEditor(
    context,
    existing: later,
    statuses: controller.statuses,
  );
  if (edited == null || !context.mounted) return;
  final failure = await saveStayAndOfferGap(
    context,
    controller,
    edited,
    before: later,
  );
  if (failure != null && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(failure)));
  }
}

void _showResult(
  ScaffoldMessengerState messenger,
  DriveWriteResult result, {
  required bool settled,
}) {
  if (result.failure != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.failure!)));
    return;
  }
  if (!settled || result.summary == null) return;
  final summary = result.summary!;
  messenger.showSnackBar(
    SnackBar(
      content: Text(driveSettlementSentence(summary)),
      action: result.undo == null
          ? null
          : SnackBarAction(
              label: 'Undo',
              onPressed: () async {
                final failure = await result.undo!.call();
                if (failure != null) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Couldn\'t undo that.')),
                  );
                }
              },
            ),
    ),
  );
}

class _DriveGapDialog extends StatefulWidget {
  const _DriveGapDialog({
    required this.controller,
    required this.gap,
    this.intro,
    this.initialDate,
  });

  final AppController controller;
  final DriveGap gap;
  final String? intro;
  final LocalDate? initialDate;

  @override
  State<_DriveGapDialog> createState() => _DriveGapDialogState();
}

class _DriveGapDialogState extends State<_DriveGapDialog> {
  LocalDate? picked;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    picked = widget.initialDate;
  }

  Future<void> _pick() async {
    final gap = widget.gap;
    final current = picked ?? gap.gapStart;
    final choice = await showDatePicker(
      context: context,
      initialDate: DateTime(current.year, current.month, current.day),
      firstDate: DateTime(
        gap.gapStart.year,
        gap.gapStart.month,
        gap.gapStart.day,
      ),
      lastDate: DateTime(
        gap.laterStart.year,
        gap.laterStart.month,
        gap.laterStart.day,
      ),
    );
    if (choice == null) return;
    setState(() {
      picked = LocalDate(choice.year, choice.month, choice.day);
    });
  }

  Future<void> _settle(LocalDate date) async {
    if (busy) return;
    setState(() => busy = true);
    final result = await widget.controller.settleDriveGap(
      widget.gap,
      crossingDate: date,
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    _showResult(messenger, result, settled: result.summary != null);
  }

  @override
  Widget build(BuildContext context) {
    final gap = widget.gap;
    final from = countryName(gap.fromCountry);
    final to = countryName(gap.toCountry);
    final today = widget.controller.clock();
    final preview = picked == null
        ? null
        : planDriveSettlement(
            gap: gap,
            crossingDate: picked!,
            stays: widget.controller.stays,
            rules: widget.controller.rules,
            statuses: widget.controller.statuses,
          );
    return AlertDialog(
      key: const Key('drive-dialog'),
      title: Text('When did you arrive in $to?'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.intro != null) ...[
                Text(widget.intro!),
                const SizedBox(height: 8),
              ],
              Text(driveGapSentence(gap)),
              const SizedBox(height: 8),
              Text(
                'The day you pick is the first day counted in $to. Days before it stay in $from. Nothing is counted until you save.',
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('drive-pick-day'),
                onPressed: busy ? null : _pick,
                child: Text(
                  picked == null
                      ? 'Choose the day'
                      : 'Arrived ${shortDate(picked!)}',
                ),
              ),
              if (preview != null) ...[
                const SizedBox(height: 8),
                Text(
                  driveSettlementSentence(preview, today: today),
                  key: const Key('drive-preview'),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('drive-save-day'),
                onPressed: busy || picked == null
                    ? null
                    : () => _settle(picked!),
                child: const Text('Count from this day'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('drive-still-country'),
                onPressed: busy ? null : () => _settle(gap.laterStart),
                child: Text('Those days were still $from'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('drive-already-country'),
                onPressed: busy ? null : () => _settle(gap.gapStart),
                child: Text('Those days were already $to'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Not now'),
        ),
      ],
    );
  }
}

Future<String?> showDroveIntoDialog(
  BuildContext context, {
  required String from,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _DroveDialog(from: from),
  );
}

class _DroveDialog extends StatefulWidget {
  const _DroveDialog({required this.from});

  final String from;

  @override
  State<_DroveDialog> createState() => _DroveDialogState();
}

class _DroveDialogState extends State<_DroveDialog> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _matches {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    final matches = [
      for (final entry in countryNames.entries)
        if (entry.key != widget.from &&
            (entry.key.toLowerCase().contains(query) ||
                entry.value.toLowerCase().contains(query)))
          entry.key,
    ];
    int rank(String code) {
      final name = countryName(code).toLowerCase();
      if (code.toLowerCase() == query || name == query) return 0;
      if (name.startsWith(query) || code.toLowerCase().startsWith(query)) {
        return 1;
      }
      return 2;
    }

    matches.sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      return countryName(a).compareTo(countryName(b));
    });
    return matches.take(6).toList();
  }

  @override
  Widget build(BuildContext context) {
    final from = countryName(widget.from);
    final matches = _matches;
    return AlertDialog(
      key: const Key('drove-dialog'),
      title: const Text('I drove across today'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Today becomes the first day in the new country. You were in $from.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('drove-country'),
              controller: _search,
              decoration: const InputDecoration(
                labelText: 'Country you drove into',
              ),
              onChanged: (_) => setState(() {}),
            ),
            for (final code in matches)
              ListTile(
                key: Key('drove-option-$code'),
                contentPadding: EdgeInsets.zero,
                title: Text('${countryFlag(code)} ${countryName(code)}'),
                onTap: () => Navigator.of(context).pop(code),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
