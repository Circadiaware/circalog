import 'package:flutter/foundation.dart';

import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/correction.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/person.dart';
import '../../domain/sleep_report.dart';
import '../../domain/stats.dart';
import '../../domain/wake_series.dart';

/// The four analysis views available from the analysis screen. Daily is the
/// default wake-series mode inside [AnalysisView.wakeChange].
enum AnalysisView { sleepClock, wakeChange, durationTrend, lightSessions }

/// Loads one filtered diary series for the current person and derives every
/// analysis view, the wake series and settled statistics from that same list.
/// Switching a view or the Daily/Episodes mode only changes display state; it
/// never writes to the store or alters a record.
class AnalysisController extends ChangeNotifier {
  AnalysisController({
    required this.store,
    required this.person,
    required List<EventType> types,
    required this.clock,
    GraphZone? zone,
    this.window,
    this.filters = const GraphFilters(),
  }) : types = List<EventType>.unmodifiable(types),
       zone = window?.zone ?? zone ?? _defaultZone(clock) {
    _rebuildDerived();
  }

  final LocalStore store;
  final Person person;
  final Clock clock;
  final GraphZone zone;
  final GraphWindow? window;
  final GraphFilters filters;

  List<EventType> types;
  bool loading = true;
  String? error;
  AnalysisView view = AnalysisView.sleepClock;
  WakeSeriesMode wakeMode = WakeSeriesMode.daily;

  List<EventRecord> filteredEvents = const <EventRecord>[];
  List<EventSessionLink> _sessionLinks = const [];
  Map<EventId, SleepReport> _wakeReports = const {};
  Set<EventId> disputedIds = const <EventId>{};
  Map<EventId, SleepReport> sleepReports = const {};
  Map<DateTime, EventId> chosenByDay = const <DateTime, EventId>{};
  Map<EventId, List<String>> tagsByEvent = const <EventId, List<String>>{};

  WakeSeries _wakeSeries = _emptySeries();
  StatsResult _stats = _emptyStats();

  static GraphZone _defaultZone(Clock clock) {
    final now = clock.now();
    if (clock is SystemClock) {
      return platformLocalZone(aroundUtc: now.utc);
    }
    return GraphZone(offsetMinutes: now.offsetMinutes, zoneName: now.zoneName);
  }

  static WakeSeries _emptySeriesFor(Clock clock) {
    return dailySeries(
      person: const PersonId(''),
      events: const <EventRecord>[],
      zone: _defaultZone(clock),
    );
  }

  static WakeSeries _emptySeries() => _emptySeriesFor(const SystemClock());

  static StatsResult _emptyStats() {
    return computeStats(
      person: const PersonId(''),
      events: const <EventRecord>[],
      types: const <EventType>[],
    );
  }

  /// One wake series shared by the wake chart and the clock-change summary.
  WakeSeries get wakeSeries => _wakeSeries;

  /// One settled statistics result shared by the whole analysis panel.
  StatsResult get stats => _stats;

  EventTypeId get sleepTypeId {
    for (final type in types) {
      if (type.id == const EventTypeId('t-sleep')) {
        return type.id;
      }
    }
    for (final type in types) {
      if (type.name.toLowerCase() == 'sleep') {
        return type.id;
      }
    }
    return const EventTypeId('t-sleep');
  }

  EventType? typeFor(EventTypeId typeId) {
    for (final type in types) {
      if (type.id == typeId) {
        return type;
      }
    }
    return null;
  }

  EventRecord? eventFor(EventId eventId) {
    for (final event in filteredEvents) {
      if (event.id == eventId) {
        return event;
      }
    }
    return null;
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      types = List<EventType>.unmodifiable(await store.types());
      // Requery the same half-open graph window after a correction. A crossing interval contributes its full recorded duration once, even if it appears in multiple rows.
      final range = window;
      final rawEvents = range == null
          ? await store.history(person.id)
          : await store.eventsInRange(
              person.id,
              range.rangeStartUtc,
              range.rangeEndUtc,
            );
      final tags = <EventId, List<String>>{};
      final answerMaps = <EventId, Map<QuestionId, String>>{};
      for (final event in rawEvents) {
        final details = await store.detailsFor(event);
        final tagNames = <String>[for (final tag in details.tags) tag.name];
        tags[event.id] = List<String>.unmodifiable(tagNames);
        answerMaps[event.id] = details.answers;
      }
      final matches = <EventRecord>[];
      for (final event in rawEvents) {
        if (event.isDeleted) {
          continue;
        }
        if (filters.matches(
          event,
          tags: <String>{...(tags[event.id] ?? const <String>[])},
          answerValues: answerMaps[event.id] ?? const <QuestionId, String>{},
        )) {
          matches.add(event);
        }
      }
      matches.sort((a, b) {
        final byStart = a.start.utc.compareTo(b.start.utc);
        if (byStart != 0) {
          return byStart;
        }
        return a.id.value.compareTo(b.id.value);
      });
      final disputed = await store.disputedEventIds(person.id);
      // Traverse from every matching sleep once, following indexed links in either direction even across a tag or window boundary. Only matching records can become chart or statistics contributions.
      final links = <SessionLinkId, EventSessionLink>{};
      final reports = <EventId, SleepReport>{};
      final sleepId = sleepTypeId;
      final known = {for (final event in rawEvents) event.id: event};
      final visible = {for (final event in matches) event.id};
      final pending = matches.where((e) => e.typeId == sleepId).toList();
      final seen = {for (final event in pending) event.id};
      while (pending.isNotEmpty) {
        final event = pending.removeLast();
        if (!disputed.contains(event.id)) {
          reports[event.id] = SleepReport.from(
            event,
            stages: await store.stagesFor(event.id),
            interruptions: visible.contains(event.id)
                ? await store.interruptionsFor(event.id)
                : const [],
          );
        }
        for (final link in await store.sessionLinksFor(event.id)) {
          links[link.id] = link;
          final id = link.earlierId == event.id ? link.laterId : link.earlierId;
          if (!seen.add(id)) continue;
          final other = known[id] ?? await store.eventById(id);
          if (other != null &&
              other.personId == person.id &&
              !other.isDeleted &&
              other.typeId == sleepId) {
            pending.add(other);
          }
        }
      }
      filteredEvents = List<EventRecord>.unmodifiable(matches);
      _wakeReports = Map.unmodifiable(reports);
      sleepReports = Map.unmodifiable({
        for (final id in visible) id: ?reports[id],
      });
      tagsByEvent = Map.unmodifiable({for (final id in visible) id: tags[id]!});
      disputedIds = Set<EventId>.unmodifiable(disputed);
      _lightReadingCheck = null;
      _sessionLinks = List.unmodifiable(links.values);
      _rebuildDerived();
      loading = false;
      notifyListeners();
    } catch (_) {
      loading = false;
      error = CircalogStrings.localStoreUnavailable;
      notifyListeners();
    }
  }

  void setView(AnalysisView next) {
    if (view == next) {
      return;
    }
    view = next;
    _lightReadingCheck = null;
    notifyListeners();
  }

  void setWakeMode(WakeSeriesMode next) {
    if (wakeMode == next) {
      return;
    }
    wakeMode = next;
    _rebuildDerived();
    notifyListeners();
  }

  void chooseWake(DateTime day, EventId eventId) {
    final normalized = DateTime.utc(day.year, day.month, day.day);
    chosenByDay = Map<DateTime, EventId>.unmodifiable(<DateTime, EventId>{
      ...chosenByDay,
      normalized: eventId,
    });
    _rebuildDerived();
    notifyListeners();
  }

  void _rebuildDerived() {
    _wakeSeries = wakeMode == WakeSeriesMode.daily
        ? dailySeries(
            person: person.id,
            events: filteredEvents,
            disputedIds: disputedIds,
            sleepReports: _wakeReports,
            links: _sessionLinks,
            zone: zone,
            chosenByDay: chosenByDay,
            sleepTypeId: sleepTypeId,
          )
        : episodesSeries(
            person: person.id,
            events: filteredEvents,
            disputedIds: disputedIds,
            sleepReports: _wakeReports,
            links: _sessionLinks,
            zone: zone,
            sleepTypeId: sleepTypeId,
          );
    _stats = computeStats(
      person: person.id,
      events: filteredEvents,
      types: types,
      tagsByEvent: tagsByEvent,
      disputedEventIds: disputedIds,
      sleepReports: sleepReports,
      wakeSeries: _wakeSeries,
    );
  }

  /// Closed, non-disputed interval events in the filtered series. Durations
  /// are complete only when an end exists; open intervals are reported
  /// separately and never invented.
  List<EventRecord> get closedIntervals {
    return <EventRecord>[
      for (final event in filteredEvents)
        if (!disputedIds.contains(event.id) && event.end != null) event,
    ];
  }

  /// Open intervals in the filtered series (including disputed/open).
  List<EventRecord> get openIntervals {
    return <EventRecord>[
      for (final event in filteredEvents)
        if (!disputedIds.contains(event.id) &&
            typeFor(event.typeId)?.kind == EventTypeKind.interval &&
            event.end == null)
          event,
    ];
  }

  /// Day-milestone events in the filtered series, in the same committed order
  /// used by the graph and accessible lists.
  List<EventRecord> get dayMilestones {
    return <EventRecord>[
      for (final event in filteredEvents)
        if (typeFor(event.typeId)?.isDayMilestone == true) event,
    ];
  }

  /// Light-therapy sessions in the filtered series. No light reading is
  /// synthesised here; this list contains only recorded events.
  List<EventRecord> get lightSessions {
    return <EventRecord>[
      for (final event in filteredEvents)
        if (!disputedIds.contains(event.id) &&
            (event.typeId == const EventTypeId('t-light-therapy') ||
                (typeFor(event.typeId)?.name.toLowerCase() == 'light therapy')))
          event,
    ];
  }

  Future<bool>? _lightReadingCheck;

  /// Only check the selected series when the light view is opened. Stop at the first measurement, including zero; a missing status cannot establish one.
  Future<bool> get hasLightSessionReading =>
      _lightReadingCheck ??= _checkLightSessions();

  Future<bool> _checkLightSessions() async {
    for (final event in lightSessions) {
      final observations = await store.observationsFor(person.id, eventId: event.id);
      if (observations.any((row) => row.reading.lux != null)) return true;
    }
    return false;
  }
}
