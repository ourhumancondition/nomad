import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomadic_residence/engine/day_engine.dart';
import 'package:nomadic_residence/engine/land_crossings.dart';
import 'package:nomadic_residence/engine/local_date.dart';
import 'package:nomadic_residence/engine/models.dart';
import 'package:nomadic_residence/state/app_controller.dart';
import 'package:nomadic_residence/ui/drive_gap_dialog.dart';
import 'package:nomadic_residence/ui/nomadic_app.dart';
import 'package:nomadic_residence/ui/theme.dart';

void main() {
  final today = LocalDate(2026, 6, 1);
  const rules = CountingRules.standard;
  final statuses = defaultEvidenceStatuses;

  Stay stay({
    required String id,
    required String country,
    required String start,
    required String end,
    String evidence = 'confirmed',
    InferenceKind inference = InferenceKind.none,
    TripPhase phase = TripPhase.actual,
    PresenceRole role = PresenceRole.primary,
    String externalId = '',
    String notes = '',
  }) {
    return Stay(
      id: id,
      countryCode: country,
      start: LocalDate.parse(start),
      end: LocalDate.parse(end),
      role: role,
      evidenceStatus: evidence,
      inference: inference,
      phase: phase,
      timezone: 'America/Toronto',
      notes: notes,
      externalId: externalId,
      source: RecordSource.manual,
    );
  }

  FlightRecord flight({
    required String id,
    required String from,
    required String to,
    required String depart,
    required String arrive,
    FlightReviewState review = FlightReviewState.accepted,
  }) {
    return FlightRecord(
      id: id,
      flightNumber: 'AC100',
      fromIata: 'YYZ',
      toIata: 'JFK',
      fromCountry: from,
      toCountry: to,
      depart: WallTime.parse(depart),
      arrive: WallTime.parse(arrive),
      departTimezone: 'America/Toronto',
      arriveTimezone: 'America/New_York',
      evidenceStatus: 'confirmed',
      inference: InferenceKind.none,
      reviewState: review,
      externalId: id,
    );
  }

  List<DriveGap> gaps(
    List<Stay> stays, [
    List<FlightRecord> flights = const [],
  ]) {
    return driveGaps(stays: stays, flights: flights, today: today);
  }

  test('a drive gap is the days between two countries with no flight', () {
    final rows = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(id: 'us', country: 'US', start: '2026-01-20', end: '2026-01-25'),
    ];
    final before = rows.map((item) => '${item.id}:${item.end.iso}').toList();
    final found = gaps(rows);
    expect(rows.map((item) => '${item.id}:${item.end.iso}'), before);
    expect(found, hasLength(1));
    expect(found.single.fromCountry, 'CA');
    expect(found.single.toCountry, 'US');
    expect(found.single.gapStart, LocalDate.parse('2026-01-11'));
    expect(found.single.gapEnd, LocalDate.parse('2026-01-19'));
    expect(found.single.id, 'drive:CA:US:2026-01-11:2026-01-19');
  });

  test(
    'the same rule finds a drive that is not Canada to the United States',
    () {
      final found = gaps([
        stay(id: 'fr', country: 'FR', start: '2026-03-01', end: '2026-03-04'),
        stay(id: 'de', country: 'DE', start: '2026-03-10', end: '2026-03-12'),
      ]);
      expect(found.single.fromCountry, 'FR');
      expect(found.single.toCountry, 'DE');
    },
  );

  test('a flight in the window, a same-country hole, and adjacent stays are not drives', () {
    final crossed = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(id: 'us', country: 'US', start: '2026-01-20', end: '2026-01-25'),
    ];
    expect(
      gaps(crossed, [
        flight(
          id: 'ticket',
          from: 'CA',
          to: 'US',
          depart: '2026-01-15T09:00',
          arrive: '2026-01-15T11:00',
        ),
      ]),
      isEmpty,
    );
    expect(
      gaps(crossed, [
        flight(
          id: 'third',
          from: 'CA',
          to: 'MX',
          depart: '2026-01-12T09:00',
          arrive: '2026-01-12T13:00',
        ),
      ]),
      isEmpty,
    );
    expect(
      gaps(crossed, [
        flight(
          id: 'rejected',
          from: 'CA',
          to: 'US',
          depart: '2026-01-15T09:00',
          arrive: '2026-01-15T11:00',
          review: FlightReviewState.rejected,
        ),
      ]),
      hasLength(1),
    );
    expect(
      gaps([
        stay(id: 'ca1', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
        stay(id: 'ca2', country: 'CA', start: '2026-01-20', end: '2026-01-25'),
      ]),
      isEmpty,
    );
    expect(
      gaps([
        stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
        stay(id: 'us', country: 'US', start: '2026-01-11', end: '2026-01-12'),
      ]),
      isEmpty,
    );
    expect(
      gaps([
        stay(
          id: 'later',
          country: 'US',
          start: '2026-12-01',
          end: '2026-12-05',
        ),
        stay(id: 'ca', country: 'CA', start: '2026-11-01', end: '2026-11-20'),
      ], const []),
      isEmpty,
      reason: 'the blank days are still in the future',
    );
  });

  test('a domestic flight does not hide the drive', () {
    final found = gaps(
      [
        stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
        stay(id: 'us', country: 'US', start: '2026-01-20', end: '2026-01-25'),
      ],
      [
        flight(
          id: 'domestic',
          from: 'CA',
          to: 'CA',
          depart: '2026-01-14T09:00',
          arrive: '2026-01-14T11:00',
        ),
      ],
    );
    expect(found, hasLength(1));
  });

  test('picking the crossing day assigns the days and records the drive', () {
    final canada = stay(
      id: 'ca',
      country: 'CA',
      start: '2026-01-01',
      end: '2026-01-10',
    );
    final united = stay(
      id: 'us',
      country: 'US',
      start: '2026-01-20',
      end: '2026-01-25',
      externalId: 'sheet-us',
    );
    final gap = gaps([canada, united]).single;
    final plan = planDriveSettlement(
      gap: gap,
      crossingDate: LocalDate.parse('2026-01-15'),
      stays: [canada, united],
      rules: rules,
      statuses: statuses,
    )!;
    expect(plan.earlierDays!.start, LocalDate.parse('2026-01-11'));
    expect(plan.earlierDays!.end, LocalDate.parse('2026-01-14'));
    expect(plan.laterDays!.start, LocalDate.parse('2026-01-15'));
    expect(plan.laterDays!.end, LocalDate.parse('2026-01-19'));
    final extended = plan.writes.singleWhere((item) => item.id == 'ca');
    expect(extended.end, LocalDate.parse('2026-01-14'));
    expect(extended.externalId, isEmpty);
    expect(extended.evidenceStatus, 'confirmed');
    final pulled = plan.writes.singleWhere((item) => item.id == 'us');
    expect(pulled.start, LocalDate.parse('2026-01-15'));
    expect(pulled.externalId, 'sheet-us');
    expect(pulled.notes, united.notes);
    final marker = plan.writes.singleWhere(isLandCrossing);
    expect(marker.evidenceStatus, 'unknown');
    expect(marker.role, PresenceRole.layover);
    expect(marker.externalId, 'land:CA:US:2026-01-15');
    expect(DayEngine.countsAsActual(marker, rules, statuses), isFalse);
  });

  test('an inferred stay is not rewritten when the gap is confirmed', () {
    final canada = stay(
      id: 'ca',
      country: 'CA',
      start: '2026-01-01',
      end: '2026-01-10',
      evidence: 'inferred',
      inference: InferenceKind.inferredGap,
    );
    final united = stay(
      id: 'us',
      country: 'US',
      start: '2026-01-20',
      end: '2026-01-25',
    );
    final gap = gaps([canada, united]).single;
    final plan = planDriveSettlement(
      gap: gap,
      crossingDate: gap.laterStart,
      stays: [canada, united],
      rules: rules,
      statuses: statuses,
    )!;
    expect(plan.writes.where((item) => item.id == 'ca'), isEmpty);
    expect(plan.writes.where((item) => item.id == 'us'), isEmpty);
    final added = plan.writes.singleWhere(
      (item) => item.role == PresenceRole.primary,
    );
    expect(added.id, isEmpty);
    expect(added.countryCode, 'CA');
    expect(added.evidenceStatus, 'confirmed');
    expect(added.inference, InferenceKind.none);
    expect(added.start, LocalDate.parse('2026-01-11'));
    expect(added.end, LocalDate.parse('2026-01-19'));
  });

  test('settling counts the days and leaves the other records alone', () async {
    final controller = AppController(clock: () => today);
    controller.openExample();
    final canada = stay(
      id: 'ca',
      country: 'CA',
      start: '2026-01-01',
      end: '2026-01-10',
    );
    final united = stay(
      id: 'us',
      country: 'US',
      start: '2026-01-20',
      end: '2026-01-25',
      externalId: 'sheet-us',
    );
    final ticket = flight(
      id: 'later',
      from: 'US',
      to: 'MX',
      depart: '2026-02-02T09:00',
      arrive: '2026-02-02T12:00',
    );
    controller.stays = [canada, united];
    controller.flights = [ticket];
    expect(controller.tally.primaryDays['CA'], 10);

    final gap = driveGaps(
      stays: controller.stays,
      flights: controller.flights,
      today: today,
    ).single;
    final result = await controller.settleDriveGap(
      gap,
      crossingDate: LocalDate.parse('2026-01-15'),
    );
    expect(result.failure, isNull);
    final savedCanada = controller.stays.singleWhere((item) => item.id == 'ca');
    expect(savedCanada.end, LocalDate.parse('2026-01-14'));
    expect(savedCanada.externalId, isEmpty);
    final savedUs = controller.stays.singleWhere((item) => item.id == 'us');
    expect(savedUs.start, LocalDate.parse('2026-01-15'));
    expect(savedUs.externalId, 'sheet-us');
    expect(savedUs.end, LocalDate.parse('2026-01-25'));
    expect(controller.stays.where(isLandCrossing), hasLength(1));
    expect(controller.flights.single.id, 'later');
    expect(controller.flights.single.reviewState, ticket.reviewState);
    final tally = DayEngine.tally(
      stays: controller.stays,
      flights: controller.flights,
      year: 2026,
      today: today,
      rules: rules,
      statuses: statuses,
    );
    expect(tally.primaryDays['CA'], 14);
    expect(tally.primaryDays['US'], 11);
    expect(
      driveGaps(
        stays: controller.stays,
        flights: controller.flights,
        today: today,
      ),
      isEmpty,
    );

    final undo = await result.undo!.call();
    expect(undo, isNull);
    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-01-10'),
    );
    expect(controller.stays.where(isLandCrossing), isEmpty);
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').start,
      LocalDate.parse('2026-01-20'),
    );
  });

  test('not right leaves the days unknown and drops the review item', () async {
    final controller = AppController(clock: () => today);
    controller.openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(id: 'us', country: 'US', start: '2026-01-20', end: '2026-01-25'),
    ];
    final gap = driveGaps(
      stays: controller.stays,
      flights: controller.flights,
      today: today,
    ).single;
    final result = await controller.dismissDriveGap(gap);
    expect(result.failure, isNull);
    expect(controller.stays.where(isLandDismissal), hasLength(1));
    expect(
      driveGaps(
        stays: controller.stays,
        flights: controller.flights,
        today: today,
      ),
      isEmpty,
    );
    final tally = DayEngine.tally(
      stays: controller.stays,
      year: 2026,
      today: today,
      rules: rules,
      statuses: statuses,
    );
    expect(tally.primaryDays['CA'], 10);
    expect(tally.primaryDays['US'], 6);
    expect(tally.gapDays, greaterThan(0));
  });

  testWidgets('the review card explains the gap and one tap fills it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(clock: () => today)..openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(
        id: 'us',
        country: 'US',
        start: '2026-01-20',
        end: '2026-01-25',
        externalId: 'sheet-us',
      ),
    ];
    controller.flights = [];
    await tester.pumpWidget(
      NomadicApp(controller: controller, initialSection: Section.days),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 thing needs a check'), findsOneWidget);
    final open = find.byKey(const Key('open-review-queue'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();

    expect(find.text('Drive from Canada to United States'), findsOneWidget);
    expect(find.text('Incorrect'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(
      find.textContaining(
        'You were in Canada through 10 Jan 2026. The next stay is United States, from 20 Jan 2026.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('11 Jan 2026 – 19 Jan 2026'), findsOneWidget);
    expect(find.textContaining('no flight'), findsOneWidget);
    expect(controller.tally.primaryDays['CA'], 10);

    final still = find.byKey(
      const Key('drive-still-drive:CA:US:2026-01-11:2026-01-19'),
    );
    await tester.ensureVisible(still);
    await tester.tap(still);
    await tester.pumpAndSettle();

    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-01-19'),
    );
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').externalId,
      'sheet-us',
    );
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').start,
      LocalDate.parse('2026-01-20'),
    );
    expect(controller.stays.where(isLandCrossing), hasLength(1));
    expect(controller.tally.primaryDays['CA'], 19);
    expect(controller.tally.primaryDays['US'], 6);
    expect(
      find.byKey(const Key('drive-card-drive:CA:US:2026-01-11:2026-01-19')),
      findsNothing,
    );
  });

  test('filling the gap counts a third country and leaves the stays', () async {
    final controller = AppController(clock: () => today)..openExample();
    final canada = stay(
      id: 'ca',
      country: 'CA',
      start: '2026-01-01',
      end: '2026-01-10',
    );
    final united = stay(
      id: 'us',
      country: 'US',
      start: '2026-01-20',
      end: '2026-01-25',
      externalId: 'sheet-us',
    );
    controller.stays = [canada, united];
    controller.flights = [];
    final gap = driveGaps(
      stays: controller.stays,
      flights: controller.flights,
      today: today,
    ).single;
    expect(
      gapSliceProblem(gap, [
        GapSlice(
          countryCode: 'MX',
          start: LocalDate.parse('2026-01-12'),
          end: LocalDate.parse('2026-01-19'),
        ),
      ]),
      isNotNull,
    );
    final slices = [
      GapSlice(
        countryCode: 'MX',
        start: LocalDate.parse('2026-01-11'),
        end: LocalDate.parse('2026-01-14'),
      ),
      GapSlice(
        countryCode: 'FR',
        start: LocalDate.parse('2026-01-15'),
        end: LocalDate.parse('2026-01-19'),
      ),
    ];
    expect(gapSliceProblem(gap, slices), isNull);
    final result = await controller.saveGapCountries(gap, slices);
    expect(result.failure, isNull);
    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      canada.end,
    );
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').start,
      united.start,
    );
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').externalId,
      'sheet-us',
    );
    final mexico = controller.stays.singleWhere(
      (item) => item.countryCode == 'MX',
    );
    expect(mexico.evidenceStatus, 'confirmed');
    expect(mexico.inference, InferenceKind.none);
    expect(mexico.phase, TripPhase.actual);
    expect(mexico.role, PresenceRole.primary);
    expect(controller.tally.primaryDays['MX'], 4);
    expect(controller.tally.primaryDays['FR'], 5);
    expect(controller.tally.primaryDays['CA'], 10);
    expect(controller.stays.where(isLandCrossing), isEmpty);
    expect(
      driveGaps(
        stays: controller.stays,
        flights: controller.flights,
        today: today,
      ),
      isEmpty,
    );
  });

  testWidgets('Incorrect asks where he was and Cancel changes nothing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(clock: () => today)..openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(
        id: 'us',
        country: 'US',
        start: '2026-01-20',
        end: '2026-01-25',
        externalId: 'sheet-us',
      ),
    ];
    controller.flights = [];
    await tester.pumpWidget(
      NomadicApp(controller: controller, initialSection: Section.flights),
    );
    await tester.pumpAndSettle();
    final incorrect = find.byKey(
      const Key('drive-incorrect-drive:CA:US:2026-01-11:2026-01-19'),
    );
    await tester.ensureVisible(incorrect);
    await tester.tap(incorrect);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('instead-dialog')), findsOneWidget);
    expect(find.text('Split'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    await tester.tap(find.byKey(const Key('instead-cancel')));
    await tester.pumpAndSettle();
    expect(controller.stays, hasLength(2));
    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-01-10'),
    );

    await tester.tap(incorrect);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('instead-search')), 'MX');
    await tester.pump();
    await tester.tap(find.byKey(const Key('instead-option-MX')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('instead-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('instead-dialog')), findsNothing);
    final mexico = controller.stays.singleWhere(
      (item) => item.countryCode == 'MX',
    );
    expect(mexico.start, LocalDate.parse('2026-01-11'));
    expect(mexico.end, LocalDate.parse('2026-01-19'));
    expect(mexico.evidenceStatus, 'confirmed');
    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-01-10'),
    );
    expect(
      controller.stays.singleWhere((item) => item.id == 'us').externalId,
      'sheet-us',
    );
    expect(controller.tally.primaryDays['MX'], 9);
    expect(
      driveGaps(
        stays: controller.stays,
        flights: controller.flights,
        today: today,
      ),
      isEmpty,
    );
  });

  testWidgets('adding a stay that leaves a gap asks to fill it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final clock = LocalDate(2026, 6, 1);
    final controller = AppController(clock: () => clock)..openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
    ];
    controller.flights = [];
    final added = stay(
      id: '',
      country: 'US',
      start: '2026-01-20',
      end: '2026-01-25',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => saveStayAndOfferGap(context, controller, added),
              child: const Text('Save the stay'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save the stay'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('gap-prompt')), findsOneWidget);
    expect(find.text('Still Canada'), findsOneWidget);
    expect(find.text('Already United States'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget);
    expect(find.text('Incorrect'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(
      find.textContaining(
        'You were in Canada through 10 Jan 2026. The next stay is United States, from 20 Jan 2026.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Saving that stay left days'), findsOneWidget);
    final saved = controller.stays.singleWhere((item) => item.id != 'ca');
    expect(saved.countryCode, 'US');
    expect(saved.evidenceStatus, 'confirmed');
    expect(controller.tally.primaryDays['US'], 6);
    expect(controller.tally.gapDays, greaterThan(0));

    await tester.tap(find.byKey(const Key('drive-still-country')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gap-prompt')), findsNothing);
    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-01-19'),
    );
    expect(controller.stays.where(isLandCrossing), hasLength(1));
    expect(controller.tally.primaryDays['CA'], 19);
    expect(
      driveGaps(
        stays: controller.stays,
        flights: controller.flights,
        today: clock,
      ),
      isEmpty,
    );
  });

  testWidgets('I drove across today records the crossing', (tester) async {
    final droveOn = LocalDate(2026, 3, 10);
    tester.view.physicalSize = const Size(1280, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = AppController(clock: () => droveOn)..openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-03-01', end: '2026-03-10'),
    ];
    controller.flights = [];
    await tester.pumpWidget(
      NomadicApp(controller: controller, initialSection: Section.days),
    );
    await tester.pumpAndSettle();
    final drove = find.byKey(const Key('drove-today'));
    await tester.ensureVisible(drove);
    await tester.tap(drove);
    await tester.pumpAndSettle();
    expect(find.text('I drove across today'), findsWidgets);
    await tester.enterText(find.byKey(const Key('drove-country')), 'US');
    await tester.pump();
    await tester.tap(find.byKey(const Key('drove-option-US')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today-replace-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('today-replace-confirm')));
    await tester.pumpAndSettle();

    expect(
      controller.stays.singleWhere((item) => item.id == 'ca').end,
      LocalDate.parse('2026-03-09'),
    );
    final todayStay = controller.stays.singleWhere(
      (item) => item.countryCode == 'US' && item.role == PresenceRole.primary,
    );
    expect(todayStay.start, droveOn);
    expect(todayStay.evidenceStatus, 'confirmed');
    final crossing = controller.stays.singleWhere(isLandCrossing);
    expect(crossing.externalId, 'land:CA:US:2026-03-10');
    expect(crossing.start, droveOn);
    expect(controller.today.countryCode, 'US');
    expect(controller.flights, isEmpty);
  });

  testWidgets('drive gap screenshots', (tester) async {
    await _loadInter();
    final controller = AppController(clock: () => today)..openExample();
    controller.stays = [
      stay(id: 'ca', country: 'CA', start: '2026-01-01', end: '2026-01-10'),
      stay(
        id: 'us',
        country: 'US',
        start: '2026-01-20',
        end: '2026-01-25',
        externalId: 'sheet-us',
      ),
    ];
    controller.flights = [];
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const Key('drive-shot'),
        child: NomadicApp(
          controller: controller,
          initialSection: Section.flights,
          fontFamily: 'Inter',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _capture(tester, 'drive-gap-review');
    expect(find.text('Edit'), findsNothing);
    await tester.tap(
      find.byKey(
        const Key('drive-incorrect-drive:CA:US:2026-01-11:2026-01-19'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('instead-dialog')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('instead-search')), 'Mexico');
    await tester.pump();
    await _capture(tester, 'drive-gap-instead');
    await tester.tap(find.byKey(const Key('instead-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('drive-confirm-drive:CA:US:2026-01-11:2026-01-19')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drive-dialog')), findsOneWidget);
    await _capture(tester, 'drive-gap-fill');
  });
}

Future<void> _loadInter() async {
  const paths = [
    '/usr/share/fonts/truetype/macos/Inter-Regular.ttf',
    '/usr/share/fonts/truetype/macos/Inter-Medium.ttf',
    '/usr/share/fonts/truetype/macos/Inter-SemiBold.ttf',
    '/usr/share/fonts/truetype/macos/Inter-Bold.ttf',
  ];
  if (!File(paths.first).existsSync()) return;
  final loader = FontLoader('Inter');
  for (final path in paths) {
    final bytes = File(path).readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject(
    find.byKey(const Key('drive-shot')),
  ) as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  if (image == null) return;
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  if (bytes == null) return;
  final dir = Directory('/opt/cursor/artifacts');
  try {
    dir.createSync(recursive: true);
  } catch (_) {
    return;
  }
  File('${dir.path}/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
}
