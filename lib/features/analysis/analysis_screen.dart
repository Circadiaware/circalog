import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/format.dart';
import '../../app/strings.dart';
import '../../data/local_store.dart';
import '../../domain/clock.dart';
import '../../domain/event.dart';
import '../../domain/event_type.dart';
import '../../domain/graph_model.dart';
import '../../domain/ids.dart';
import '../../domain/person.dart';
import '../../domain/stats.dart';
import '../../domain/wake_series.dart';
import '../editor/editor_controller.dart';
import '../editor/event_editor.dart';
import 'analysis_controller.dart';
import 'wake_chart.dart';

/// Analysis host for the filtered diary series: statistical summaries with
/// explicit units and exclusions now, and the additional wake views added by
/// Task 6.3. Every contributing entry opens its shared editor.
class AnalysisScreen extends StatefulWidget {
  const AnalysisScreen({
    super.key,
    required this.store,
    required this.person,
    required this.types,
    required this.clock,
    this.zone,
    this.window,
    this.filters = const GraphFilters(),
    this.onChanged,
  });

  final LocalStore store;
  final Person person;
  final List<EventType> types;
  final Clock clock;
  final GraphZone? zone;
  final GraphWindow? window;
  final GraphFilters filters;
  final VoidCallback? onChanged;

  @override
  State<AnalysisScreen> createState() => AnalysisScreenState();
}

class AnalysisScreenState extends State<AnalysisScreen> {
  late AnalysisController _controller;

  AnalysisController get controller => _controller;

  @override
  void initState() {
    super.initState();
    _controller = _createController();
    unawaited(_controller.load());
  }

  AnalysisController _createController() {
    return AnalysisController(
      store: widget.store,
      person: widget.person,
      types: widget.types,
      clock: widget.clock,
      zone: widget.zone,
      window: widget.window,
      filters: widget.filters,
    );
  }

  @override
  void didUpdateWidget(covariant AnalysisScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person.id != widget.person.id ||
        oldWidget.store != widget.store ||
        oldWidget.zone != widget.zone ||
        oldWidget.window != widget.window ||
        oldWidget.filters != widget.filters) {
      _controller.dispose();
      _controller = _createController();
      unawaited(_controller.load());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(CircalogStrings.analysisTitle),
        key: const Key('analysis-title'),
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final controller = _controller;
          if (controller.loading &&
              controller.filteredEvents.isEmpty &&
              controller.error == null) {
            return const Center(child: Text(CircalogStrings.loading));
          }
          if (controller.error != null) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(controller.error!),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => unawaited(controller.load()),
                    child: const Text(CircalogStrings.retry),
                  ),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    widget.person.displayName,
                    key: const Key('analysis-person'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${CircalogStrings.analysisGraphZone}: '
                    '${controller.zone.label}',
                    key: const Key('analysis-zone'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              Text(
                _scopeLabel(controller),
                key: const Key('analysis-scope'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    CircalogStrings.analysisViewsTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  _viewChip(
                    controller,
                    AnalysisView.sleepClock,
                    CircalogStrings.viewSleepClock,
                    const Key('analysis-view-sleep-clock'),
                  ),
                  _viewChip(
                    controller,
                    AnalysisView.wakeChange,
                    CircalogStrings.viewWakeChange,
                    const Key('analysis-view-wake-change'),
                  ),
                  _viewChip(
                    controller,
                    AnalysisView.durationTrend,
                    CircalogStrings.viewDurationTrend,
                    const Key('analysis-view-duration-trend'),
                  ),
                  _viewChip(
                    controller,
                    AnalysisView.lightSessions,
                    CircalogStrings.viewLightSessions,
                    const Key('analysis-view-light-sessions'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildView(context, controller),
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 8),
              _StatsPanel(controller: controller, onOpenEntry: _openEntry),
            ],
          );
        },
      ),
    );
  }

  Widget _viewChip(
    AnalysisController controller,
    AnalysisView view,
    String label,
    Key key,
  ) {
    return ChoiceChip(
      key: key,
      label: Text(label),
      selected: controller.view == view,
      onSelected: (_) => controller.setView(view),
    );
  }

  String _scopeLabel(AnalysisController controller) {
    final range = controller.window;
    final zone = controller.zone;
    String boundary(DateTime utc) =>
        '${shortDateAt(zone, utc)} ${zone.localAt(utc).year} ${clockTextAt(zone, utc)}';
    final filters = controller.filters;
    final selected = [
      for (final id in filters.typeIds)
        controller.typeFor(id)?.name ?? CircalogStrings.entry,
      for (final tag in filters.tagNames) '#$tag',
      for (final value in filters.answers.values) 'Answer: $value',
    ];
    return [
      if (range == null)
        'All dates'
      else
        'From ${boundary(range.rangeStartUtc)} until ${boundary(range.rangeEndUtc)} (end excluded). Overlapping intervals count in full.',
      if (selected.isNotEmpty) 'Filters: ${selected.join(', ')}',
    ].join('\n');
  }

  Widget _buildView(BuildContext context, AnalysisController controller) {
    switch (controller.view) {
      case AnalysisView.sleepClock:
        return SleepClockChart(
          events: controller.filteredEvents,
          sleepReports: controller.sleepReports,
          types: controller.types,
          disputedIds: controller.disputedIds,
          zone: controller.zone,
          sleepTypeId: controller.sleepTypeId,
          onOpenEntry: (event) => unawaited(_openEntry(event)),
        );
      case AnalysisView.wakeChange:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                ChoiceChip(
                  key: const Key('wake-mode-daily'),
                  label: const Text(CircalogStrings.wakeSeriesDaily),
                  selected: controller.wakeMode == WakeSeriesMode.daily,
                  onSelected: (_) =>
                      controller.setWakeMode(WakeSeriesMode.daily),
                ),
                ChoiceChip(
                  key: const Key('wake-mode-episodes'),
                  label: const Text(CircalogStrings.wakeSeriesEpisodes),
                  selected: controller.wakeMode == WakeSeriesMode.episodes,
                  onSelected: (_) =>
                      controller.setWakeMode(WakeSeriesMode.episodes),
                ),
              ],
            ),
            const SizedBox(height: 8),
            WakeChangeChart(
              series: controller.wakeSeries,
              onChooseWake: (sample) =>
                  controller.chooseWake(sample.diaryDay, sample.eventId),
            ),
          ],
        );
      case AnalysisView.durationTrend:
        return DurationTrendChart(
          events: controller.filteredEvents,
          sleepReports: controller.sleepReports,
          types: controller.types,
          disputedIds: controller.disputedIds,
          zone: controller.zone,
        );
      case AnalysisView.lightSessions:
        return LightSessionsChart(
          hasReading: controller.hasLightSessionReading,
          events: controller.filteredEvents,
          types: controller.types,
          disputedIds: controller.disputedIds,
          zone: controller.zone,
          onOpenEntry: (event) => unawaited(_openEntry(event)),
        );
    }
  }

  Future<void> _openEntry(EventRecord event) async {
    final type = _controller.typeFor(event.typeId);
    if (type == null) {
      return;
    }
    final editor = EditorController(
      store: widget.store,
      event: event,
      type: type,
      person: widget.person,
      clock: widget.clock,
      zone: _controller.zone,
    );
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => EventEditor(controller: editor),
      ),
    );
    editor.dispose();
    if (saved == true && mounted) {
      await _controller.load();
      widget.onChanged?.call();
    }
  }
}

class _StatsPanel extends StatelessWidget {
  const _StatsPanel({required this.controller, required this.onOpenEntry});

  final AnalysisController controller;
  final Future<void> Function(EventRecord event) onOpenEntry;

  @override
  Widget build(BuildContext context) {
    final stats = controller.stats;
    final theme = Theme.of(context);
    final typesWithData = <EventType>[
      for (final type in controller.types)
        if ((stats.countsByType[type.id] ?? 0) > 0 ||
            stats.durationByType.containsKey(type.id))
          type,
    ];
    final tagNames = <String>{
      ...stats.countsByTag.keys,
      ...stats.durationByTag.keys,
    }.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          CircalogStrings.statisticsTitle,
          key: const Key('stats-title'),
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          CircalogStrings.dayMilestonesTitle,
          key: const Key('stats-milestones-title'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        if (controller.dayMilestones.isEmpty)
          const Text(
            CircalogStrings.statsNoDayMilestones,
            key: Key('stats-milestones-empty'),
          )
        else
          for (final event in controller.dayMilestones)
            ListTile(
              key: Key('stats-milestone-${event.id.value}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.flag_outlined),
              title: Text(
                '${controller.typeFor(event.typeId)?.name ?? CircalogStrings.entry}'
                ' · ${dateLabel(event.start)} ${clockLabel(event.start)}',
              ),
              subtitle: const Text(CircalogStrings.dayMilestone),
              onTap: () => unawaited(onOpenEntry(event)),
            ),
        const SizedBox(height: 8),
        if (stats.contributions.isEmpty) ...<Widget>[
          const Text(CircalogStrings.statsNoEntries),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              CircalogStrings.statsDurationsTitle,
              style: theme.textTheme.titleMedium,
            ),
            _UnitLabel(
              key: const Key('stats-unit-hours'),
              label: CircalogStrings.statsUnitHours,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (typesWithData.isEmpty && tagNames.isEmpty)
          const Text(CircalogStrings.statsNoDurationData),
        if (typesWithData.isNotEmpty) ...<Widget>[
          Text(
            CircalogStrings.statsByTypeTitle,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          for (final type in typesWithData)
            _TypeStatsCard(
              controller: controller,
              type: type,
              stats: stats,
              onOpenEntry: onOpenEntry,
            ),
        ],
        if (tagNames.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            CircalogStrings.statsByTagTitle,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          for (final tag in tagNames)
            _TagStatsCard(
              controller: controller,
              tag: tag,
              stats: stats,
              onOpenEntry: onOpenEntry,
            ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              CircalogStrings.statsWakeChangeTitle,
              style: theme.textTheme.titleMedium,
            ),
            _UnitLabel(
              key: const Key('stats-unit-clock-change'),
              label: CircalogStrings.statsUnitClockChange,
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (stats.clockChange == null)
          const Text(
            CircalogStrings.statsNoClockChanges,
            key: Key('stats-no-clock-change'),
          )
        else ...<Widget>[
          Text(
            CircalogStrings.clockChangeSummary(
              stats.clockChange!.meanMinutes,
              stats.clockChange!.medianMinutes,
              stats.clockChange!.iqrMinutes,
            ),
            key: const Key('stats-clock-change-summary'),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final contribution in stats.clockChange!.contributions)
                _contributionButton(
                  key: Key('stats-clock-entry-${contribution.eventId.value}'),
                  label: _clockContributionLabel(contribution),
                  eventId: contribution.eventId,
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        Text(
          CircalogStrings.statsExcludedTitle(stats.excludedCount),
          key: const Key('stats-excluded-title'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        if (stats.exclusions.isEmpty)
          const Text(
            CircalogStrings.statsNoExclusions,
            key: Key('stats-no-exclusions'),
          )
        else
          for (final exclusion in stats.exclusions)
            _ExclusionTile(
              controller: controller,
              exclusion: exclusion,
              onOpenEntry: onOpenEntry,
            ),
      ],
    );
  }

  Widget _contributionButton({
    required Key key,
    required String label,
    required EventId eventId,
  }) {
    return OutlinedButton(
      key: key,
      onPressed: () {
        final event = controller.eventFor(eventId);
        if (event != null) {
          unawaited(onOpenEntry(event));
        }
      },
      child: Text(label),
    );
  }

  String _clockContributionLabel(StatsContribution contribution) {
    final event = controller.eventFor(contribution.eventId);
    final delta = contribution.localClockDelta;
    final deltaText = delta == null
        ? ''
        : CircalogStrings.formatSignedMinutes(
            delta.inMicroseconds / Duration.microsecondsPerMinute,
          );
    if (event == null) {
      return deltaText;
    }
    final type = controller.typeFor(event.typeId);
    final end = controller.sleepReports[event.id]?.wake ?? event.end!;
    final when =
        '${shortDateAt(controller.zone, end.utc)} ${clockTextAt(controller.zone, end.utc)}';
    return '${type?.name ?? CircalogStrings.entry} $when · Local clock: $deltaText';
  }
}

String _contributionLabel(
  AnalysisController controller,
  StatsContribution contribution,
) {
  final event = controller.eventFor(contribution.eventId)!;
  final type = controller.typeFor(event.typeId);
  final zone = controller.zone;
  final report = controller.sleepReports[event.id];
  final duration = contribution.duration;
  return [
    '${type?.name ?? CircalogStrings.entry} ${shortDateAt(zone, event.start.utc)} ${clockTextAt(zone, event.start.utc)}',
    if (report != null) ...[
      if (duration == null)
        'Asleep unknown · omitted from duration totals'
      else
        'Asleep ${analysisDuration(duration)}',
      if (report.inBed != null) 'In bed ${analysisDuration(report.inBed!)}',
      if (report.unplaced > Duration.zero)
        CircalogStrings.uncertainGapLabel(report.unplaced.inMinutes),
    ] else if (duration != null)
      analysisDuration(duration),
  ].join(' · ');
}

class _UnitLabel extends StatelessWidget {
  const _UnitLabel({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

class _TypeStatsCard extends StatelessWidget {
  const _TypeStatsCard({
    required this.controller,
    required this.type,
    required this.stats,
    required this.onOpenEntry,
  });

  final AnalysisController controller;
  final EventType type;
  final StatsResult stats;
  final Future<void> Function(EventRecord event) onOpenEntry;

  @override
  Widget build(BuildContext context) {
    final count = stats.countsByType[type.id] ?? 0;
    final duration = stats.durationByType[type.id];
    final contributions = stats.contributionsForType(type.id).toList();
    return Card(
      key: Key('stats-type-${type.id.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              CircalogStrings.statsEntryCount(type.name, count),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (duration != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                CircalogStrings.hoursSummary(
                  duration.meanHours,
                  duration.medianHours,
                  duration.iqrHours,
                ),
                key: Key('stats-duration-type-${type.id.value}'),
              ),
            ],
            if (contributions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final contribution in contributions)
                    OutlinedButton(
                      key: Key(
                        'stats-type-${type.id.value}-entry-'
                        '${contribution.eventId.value}',
                      ),
                      onPressed: () {
                        final event = controller.eventFor(contribution.eventId);
                        if (event != null) {
                          unawaited(onOpenEntry(event));
                        }
                      },
                      child: Text(_contributionLabel(controller, contribution)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TagStatsCard extends StatelessWidget {
  const _TagStatsCard({
    required this.controller,
    required this.tag,
    required this.stats,
    required this.onOpenEntry,
  });

  final AnalysisController controller;
  final String tag;
  final StatsResult stats;
  final Future<void> Function(EventRecord event) onOpenEntry;

  @override
  Widget build(BuildContext context) {
    final count = stats.countsByTag[tag] ?? 0;
    final duration = stats.durationByTag[tag];
    final contributions = stats.contributionsForTag(tag).toList();
    return Card(
      key: Key('stats-tag-$tag'),
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              CircalogStrings.statsEntryCount(tag, count),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (duration != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                CircalogStrings.hoursSummary(
                  duration.meanHours,
                  duration.medianHours,
                  duration.iqrHours,
                ),
                key: Key('stats-duration-tag-$tag'),
              ),
            ],
            if (contributions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final contribution in contributions)
                    OutlinedButton(
                      key: Key(
                        'stats-tag-$tag-entry-${contribution.eventId.value}',
                      ),
                      onPressed: () {
                        final event = controller.eventFor(contribution.eventId);
                        if (event != null) {
                          unawaited(onOpenEntry(event));
                        }
                      },
                      child: Text(_contributionLabel(controller, contribution)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ExclusionTile extends StatelessWidget {
  const _ExclusionTile({
    required this.controller,
    required this.exclusion,
    required this.onOpenEntry,
  });

  final AnalysisController controller;
  final StatsExclusion exclusion;
  final Future<void> Function(EventRecord event) onOpenEntry;

  @override
  Widget build(BuildContext context) {
    final event = controller.eventFor(exclusion.eventId);
    final type = controller.typeFor(exclusion.typeId);
    final reason = switch (exclusion.reason) {
      StatsExclusionReason.openInterval => CircalogStrings.statsExclusionOpen,
      StatsExclusionReason.disputedNight =>
        CircalogStrings.statsExclusionDisputed,
    };
    final when = '${dateLabel(exclusion.start)} ${clockLabel(exclusion.start)}';
    final title = '${type?.name ?? CircalogStrings.entry} · $when';
    return Card(
      key: Key('stats-excluded-${exclusion.eventId.value}'),
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(title),
        subtitle: Text(reason),
        trailing: const Icon(Icons.chevron_right),
        onTap: event == null ? null : () => unawaited(onOpenEntry(event)),
      ),
    );
  }
}
