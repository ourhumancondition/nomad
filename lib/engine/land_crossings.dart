import '../data/countries.dart';
import 'day_engine.dart';
import 'local_date.dart';
import 'models.dart';

/// A country change with days between the stays and no flight in that window.
///
/// Building the list only reads stays and flights. Nothing is written, and
/// the days stay uncounted until the traveler picks a crossing date.
class DriveGap {
  const DriveGap({
    required this.fromCountry,
    required this.toCountry,
    required this.earlierEnd,
    required this.laterStart,
    required this.earlierId,
    required this.laterId,
    required this.earlierTimezone,
    required this.laterTimezone,
  });

  final String fromCountry;
  final String toCountry;
  final LocalDate earlierEnd;
  final LocalDate laterStart;
  final String earlierId;
  final String laterId;
  final String earlierTimezone;
  final String laterTimezone;

  LocalDate get gapStart => earlierEnd.addDays(1);

  LocalDate get gapEnd => laterStart.addDays(-1);

  int get days => gapEnd.differenceInDays(gapStart) + 1;

  LocalDate get date => gapStart;

  int get year => gapStart.year;

  String get id =>
      'drive:$fromCountry:$toCountry:${gapStart.iso}:${gapEnd.iso}';

  String get dismissalId =>
      'land-skip:$fromCountry:$toCountry:${gapStart.iso}:${gapEnd.iso}';

  bool containsCrossingDay(LocalDate date) =>
      date >= gapStart && date <= laterStart;
}

/// The writes for one confirmed crossing. Empty ids are new rows.
class DriveSettlement {
  const DriveSettlement({
    required this.writes,
    required this.crossingDate,
    required this.fromCountry,
    required this.toCountry,
    this.earlierDays,
    this.laterDays,
  });

  final List<Stay> writes;
  final LocalDate crossingDate;
  final String fromCountry;
  final String toCountry;

  /// Gap days assigned to the earlier country. Null when that side is empty.
  final DateRange? earlierDays;

  /// Gap days assigned to the later country. Null when that side is empty.
  final DateRange? laterDays;
}

final landCrossingId = RegExp(
  r'^land:([A-Z]{2}):([A-Z]{2}):(\d{4}-\d{2}-\d{2})$',
);

final landDismissalId = RegExp(
  r'^land-skip:([A-Z]{2}):([A-Z]{2}):(\d{4}-\d{2}-\d{2}):(\d{4}-\d{2}-\d{2})$',
);

class LandCrossingRef {
  const LandCrossingRef(this.from, this.to, this.date);

  final String from;
  final String to;
  final LocalDate date;
}

bool isLandCrossing(Stay stay) => landCrossingId.hasMatch(stay.externalId);

bool isLandDismissal(Stay stay) => landDismissalId.hasMatch(stay.externalId);

bool isLandMarker(Stay stay) => isLandCrossing(stay) || isLandDismissal(stay);

LandCrossingRef? parseLandCrossing(Stay stay) {
  final match = landCrossingId.firstMatch(stay.externalId);
  if (match == null) return null;
  final date = LocalDate.tryParse(match.group(3)!);
  if (date == null) return null;
  return LandCrossingRef(match.group(1)!, match.group(2)!, date);
}

/// Actual wake-up stays that can form either side of a drive gap.
bool isAnchorStay(Stay stay) {
  if (stay.id.isEmpty || isLandMarker(stay)) return false;
  if (stay.phase != TripPhase.actual) return false;
  if (stay.role != PresenceRole.primary) return false;
  return RegExp(r'^[A-Z]{2}$').hasMatch(stay.countryCode);
}

/// Gaps between two different countries with no flight in the window.
///
/// [today] hides a gap that has not started. A null [today] keeps every gap,
/// including ones that are still in the future.
List<DriveGap> driveGaps({
  required Iterable<Stay> stays,
  required Iterable<FlightRecord> flights,
  LocalDate? today,
}) {
  final spans = _spans(stays.where(isAnchorStay));
  final dismissed = stays.map((stay) => stay.externalId).toSet();
  final tickets = flights.toList();
  final gaps = <DriveGap>[];
  for (var i = 0; i < spans.length; i++) {
    for (var j = i + 1; j < spans.length; j++) {
      final earlier = spans[i];
      final later = spans[j];
      if (later.start <= earlier.end.addDays(1)) continue;
      if (earlier.country == later.country) continue;
      if (_somethingBetween(spans, i, j)) continue;
      final gap = DriveGap(
        fromCountry: earlier.country,
        toCountry: later.country,
        earlierEnd: earlier.end,
        laterStart: later.start,
        earlierId: earlier.latest.id,
        laterId: later.earliest.id,
        earlierTimezone: earlier.latest.timezone,
        laterTimezone: later.earliest.timezone,
      );
      if (today != null && gap.gapStart > today) continue;
      if (dismissed.contains(gap.dismissalId)) continue;
      if (_flightInWindow(tickets, earlier.end, later.start)) continue;
      gaps.add(gap);
    }
  }
  gaps.sort((a, b) {
    final byDate = a.gapStart.compareTo(b.gapStart);
    if (byDate != 0) return byDate;
    return a.id.compareTo(b.id);
  });
  return gaps;
}

/// The gap this stay just opened or still borders, if there is one.
DriveGap? driveGapOpenedBy({
  required Stay saved,
  required Iterable<Stay> stays,
  required Iterable<FlightRecord> flights,
  required LocalDate today,
}) {
  if (!isAnchorStay(saved) &&
      !(saved.role == PresenceRole.primary &&
          saved.phase == TripPhase.actual &&
          RegExp(r'^[A-Z]{2}$').hasMatch(saved.countryCode))) {
    return null;
  }
  for (final gap in driveGaps(stays: stays, flights: flights, today: today)) {
    if (saved.id.isNotEmpty &&
        (gap.laterId == saved.id || gap.earlierId == saved.id)) {
      return gap;
    }
    if (saved.countryCode == gap.toCountry && saved.start == gap.laterStart) {
      return gap;
    }
    if (saved.countryCode == gap.fromCountry && saved.end == gap.earlierEnd) {
      return gap;
    }
  }
  return null;
}

bool scheduleChanged(Stay? before, Stay after) {
  if (before == null) return true;
  return before.countryCode != after.countryCode ||
      before.start != after.start ||
      before.end != after.end ||
      before.phase != after.phase ||
      before.role != after.role;
}

/// The country he is leaving, for "I drove across today".
///
/// [countedToday] is the wake-up country when today already counts.
/// Otherwise the latest actual stay that ended on or before today is used.
String? leavingCountry({
  required Iterable<Stay> stays,
  required LocalDate today,
  String? countedToday,
}) {
  if (countedToday != null && RegExp(r'^[A-Z]{2}$').hasMatch(countedToday)) {
    return countedToday;
  }
  Stay? best;
  for (final stay in stays) {
    if (!isAnchorStay(stay) || stay.end > today) continue;
    if (best == null ||
        stay.end > best.end ||
        (stay.end == best.end && stay.start > best.start)) {
      best = stay;
    }
  }
  return best?.countryCode;
}

/// What confirming [crossingDate] would write. Nothing is saved here.
///
/// [crossingDate] is the first day in the later country. Days before it
/// stay in the earlier country. A boundary stay that already counts is
/// extended. One that does not count is left unchanged, and the new days
/// are a separate confirmed stay, so an inferred row is not flipped.
DriveSettlement? planDriveSettlement({
  required DriveGap gap,
  required LocalDate crossingDate,
  required Iterable<Stay> stays,
  required CountingRules rules,
  required List<EvidenceStatusDef> statuses,
}) {
  if (!gap.containsCrossingDay(crossingDate)) return null;
  Stay? earlier;
  Stay? later;
  for (final stay in stays) {
    if (stay.id == gap.earlierId) earlier = stay;
    if (stay.id == gap.laterId) later = stay;
  }
  if (earlier == null || later == null) return null;

  final writes = <Stay>[];
  DateRange? earlierDays;
  DateRange? laterDays;

  if (crossingDate > gap.gapStart) {
    final end = crossingDate.addDays(-1);
    earlierDays = DateRange(gap.gapStart, end);
    if (DayEngine.countsAsActual(earlier, rules, statuses)) {
      if (end > earlier.end && end < later.start) {
        writes.add(earlier.copyWith(end: end));
      }
    } else {
      writes.add(
        _confirmedDays(
          country: gap.fromCountry,
          start: gap.gapStart,
          end: end,
          timezone: earlier.timezone,
        ),
      );
    }
  }

  if (crossingDate <= gap.gapEnd) {
    laterDays = DateRange(crossingDate, gap.gapEnd);
    if (DayEngine.countsAsActual(later, rules, statuses)) {
      if (crossingDate < later.start && crossingDate > earlier.end) {
        writes.add(later.copyWith(start: crossingDate));
      }
    } else {
      writes.add(
        _confirmedDays(
          country: gap.toCountry,
          start: crossingDate,
          end: gap.gapEnd,
          timezone: later.timezone,
        ),
      );
    }
  }

  final marker = landCrossingStay(
    from: gap.fromCountry,
    to: gap.toCountry,
    date: crossingDate,
    timezone: _zone(later.timezone),
  );
  Stay? existingMarker;
  for (final stay in stays) {
    if (stay.externalId == marker.externalId) existingMarker = stay;
  }
  writes.add(
    existingMarker == null
        ? marker
        : marker.copyWith(id: existingMarker.id, source: existingMarker.source),
  );

  return DriveSettlement(
    writes: writes,
    crossingDate: crossingDate,
    fromCountry: gap.fromCountry,
    toCountry: gap.toCountry,
    earlierDays: earlierDays,
    laterDays: laterDays,
  );
}

/// A non-counting record that the crossing happened. It is not a wake-up day.
Stay landCrossingStay({
  required String from,
  required String to,
  required LocalDate date,
  required String timezone,
}) {
  return Stay(
    id: '',
    countryCode: to,
    start: date,
    end: date,
    role: PresenceRole.layover,
    evidenceStatus: 'unknown',
    inference: InferenceKind.none,
    phase: TripPhase.actual,
    timezone: _zone(timezone),
    notes:
        'Drove from ${countryName(from)} to ${countryName(to)} on ${date.iso}.',
    externalId: 'land:$from:$to:${date.iso}',
    source: RecordSource.manual,
  );
}

/// One confirmed stretch inside a drive gap. The stays on either side are
/// left as they are.
class GapSlice {
  const GapSlice({
    required this.countryCode,
    required this.start,
    required this.end,
  });

  final String countryCode;
  final LocalDate start;
  final LocalDate end;
}

/// Why [slices] cannot be saved over [gap], or null when they cover it.
///
/// The slices must meet, must not overlap, and must cover every blank day.
String? gapSliceProblem(DriveGap gap, List<GapSlice> slices) {
  if (slices.isEmpty) return 'Choose a country for these days.';
  final ordered = [...slices]..sort((a, b) => a.start.compareTo(b.start));
  if (ordered.first.start != gap.gapStart || ordered.last.end != gap.gapEnd) {
    return 'Cover every blank day.';
  }
  LocalDate? previousEnd;
  for (final slice in ordered) {
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(slice.countryCode)) {
      return 'Choose a country for each stretch.';
    }
    if (slice.end < slice.start) return 'A stretch ends before it starts.';
    if (slice.start < gap.gapStart || slice.end > gap.gapEnd) {
      return 'Stay inside the blank days.';
    }
    if (previousEnd != null && slice.start != previousEnd.addDays(1)) {
      return 'The stretches need to meet, with no blank day and no overlap.';
    }
    previousEnd = slice.end;
  }
  return null;
}

/// Confirmed wake-up stays for the blank days. Existing stays are not copied.
List<Stay> staysForGapSlices(DriveGap gap, List<GapSlice> slices) {
  return [
    for (final slice in slices)
      Stay(
        id: '',
        countryCode: slice.countryCode,
        start: slice.start,
        end: slice.end,
        role: PresenceRole.primary,
        evidenceStatus: 'confirmed',
        inference: InferenceKind.none,
        phase: TripPhase.actual,
        timezone: _zone(gap.laterTimezone),
        source: RecordSource.manual,
      ),
  ];
}

/// Remembers that this stretch is not a drive, without counting the days.
Stay landDismissalStay(DriveGap gap) {
  return Stay(
    id: '',
    countryCode: gap.fromCountry,
    start: gap.gapStart,
    end: gap.gapEnd,
    role: PresenceRole.layover,
    evidenceStatus: 'unknown',
    inference: InferenceKind.none,
    phase: TripPhase.actual,
    timezone: _zone(gap.earlierTimezone),
    notes:
        'Not recorded as a drive. The days between ${countryName(gap.fromCountry)} and ${countryName(gap.toCountry)} stay blank.',
    externalId: gap.dismissalId,
    source: RecordSource.manual,
  );
}

Stay _confirmedDays({
  required String country,
  required LocalDate start,
  required LocalDate end,
  required String timezone,
}) {
  return Stay(
    id: '',
    countryCode: country,
    start: start,
    end: end,
    role: PresenceRole.primary,
    evidenceStatus: 'confirmed',
    inference: InferenceKind.none,
    phase: TripPhase.actual,
    timezone: _zone(timezone),
    source: RecordSource.manual,
  );
}

String _zone(String timezone) {
  if (timezone.isEmpty ||
      timezone.length > 64 ||
      !timezonePattern.hasMatch(timezone)) {
    return 'Etc/UTC';
  }
  return timezone;
}

class _Span {
  _Span(Stay stay)
    : country = stay.countryCode,
      start = stay.start,
      end = stay.end,
      earliest = stay,
      latest = stay;

  final String country;
  LocalDate start;
  LocalDate end;
  Stay earliest;
  Stay latest;

  bool connects(Stay stay) =>
      stay.countryCode == country &&
      stay.start <= end.addDays(1) &&
      stay.end >= start.addDays(-1);

  void absorbStay(Stay stay) {
    _take(stay, stay.start, stay.end);
  }

  void absorbSpan(_Span other) {
    _take(other.earliest, other.start, other.end);
    _take(other.latest, other.start, other.end);
  }

  void _take(Stay stay, LocalDate spanStart, LocalDate spanEnd) {
    if (stay.start < earliest.start ||
        (stay.start == earliest.start && stay.end < earliest.end)) {
      earliest = stay;
    }
    if (stay.end > latest.end ||
        (stay.end == latest.end && stay.start > latest.start)) {
      latest = stay;
    }
    if (spanStart < start) start = spanStart;
    if (spanEnd > end) end = spanEnd;
  }
}

List<_Span> _spans(Iterable<Stay> stays) {
  final ordered = stays.toList()
    ..sort((a, b) {
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      return a.end.compareTo(b.end);
    });
  final spans = <_Span>[];
  for (final stay in ordered) {
    final connected = <int>[];
    for (var i = 0; i < spans.length; i++) {
      if (spans[i].connects(stay)) connected.add(i);
    }
    if (connected.isEmpty) {
      spans.add(_Span(stay));
      continue;
    }
    final host = spans[connected.first];
    host.absorbStay(stay);
    for (final index in connected.skip(1).toList().reversed) {
      host.absorbSpan(spans[index]);
      spans.removeAt(index);
    }
  }
  spans.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    return a.end.compareTo(b.end);
  });
  return spans;
}

bool _somethingBetween(List<_Span> spans, int earlier, int later) {
  final left = spans[earlier];
  final right = spans[later];
  final openStart = left.end.addDays(1);
  final openEnd = right.start.addDays(-1);
  for (var k = 0; k < spans.length; k++) {
    if (k == earlier || k == later) continue;
    final other = spans[k];
    if (other.start <= openEnd && other.end >= openStart) return true;
    if (other.start > left.end && other.start < right.start) return true;
  }
  return false;
}

bool _flightInWindow(
  List<FlightRecord> flights,
  LocalDate windowStart,
  LocalDate windowEnd,
) {
  for (final flight in flights) {
    if (flight.reviewState == FlightReviewState.rejected) continue;
    if (flight.arrive.date < flight.depart.date) continue;
    if (flight.fromCountry == flight.toCountry) continue;
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(flight.fromCountry)) continue;
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(flight.toCountry)) continue;
    if (flight.depart.date <= windowEnd && flight.arrive.date >= windowStart) {
      return true;
    }
  }
  return false;
}
