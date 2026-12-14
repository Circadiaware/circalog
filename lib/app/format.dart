import '../domain/instant.dart';

/// Clock labels use tabular figures later in the screen; the value is always
/// the local wall-clock reading at the recorded offset.
String clockLabel(Instant instant) {
  final local = instant.local;
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// A short date label, for example 11 Dec.
String dateLabel(Instant instant) {
  const months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final local = instant.local;
  return '${local.day} ${months[local.month - 1]}';
}

/// The English weekday of the local reading, used by spoken labels such as
/// `started Friday 23:10`.
String weekdayLabel(Instant instant) {
  const weekdays = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  return weekdays[instant.local.weekday - 1];
}

/// The spoken start form: weekday and clock reading, for example
/// `Friday 23:10`. It deliberately omits the date, matching the approved
/// screen-reader label.
String spokenClockLabel(Instant instant) {
  return '${weekdayLabel(instant)} ${clockLabel(instant)}';
}

/// Duration as hours and minutes, never a decimal hour. A six-minute interval
/// stays 0 h 06.
String durationLabel(Duration duration) {
  final totalMinutes = duration.inMinutes;
  final sign = totalMinutes < 0 ? '-' : '';
  final absolute = totalMinutes.abs();
  final hours = absolute ~/ 60;
  final minutes = absolute % 60;
  if (minutes == 0) {
    return '$sign$hours h';
  }
  return '$sign$hours h ${_two(minutes)}';
}

String dateTimeLabel(Instant instant) {
  final local = instant.local;
  return '${local.year}-${_two(local.month)}-${_two(local.day)} '
      '${_two(local.hour)}:${_two(local.minute)}';
}

/// Parses YYYY-MM-DD HH:MM as a wall-clock reading and rejects values that
/// would be normalized silently, such as month 13. The caller chooses the
/// offset and zone that turn the reading into an instant.
DateTime? parseWallClock(String text) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})$',
  ).firstMatch(text.trim());
  if (match == null) {
    return null;
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final parsed = DateTime.utc(year, month, day, hour, minute);
  if (parsed.year != year ||
      parsed.month != month ||
      parsed.day != day ||
      parsed.hour != hour ||
      parsed.minute != minute) {
    return null;
  }
  return parsed;
}

/// Parses a date-only YYYY-MM-DD field without normalizing impossible dates.
DateTime? parseDateOnly(String text) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text.trim());
  if (match == null) {
    return null;
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

/// Parses a time-only HH:MM field. The date is supplied by the caller so one
/// field can never silently change the other.
({int hour, int minute})? parseTimeOnly(String text) {
  final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(text.trim());
  if (match == null) {
    return null;
  }
  final hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return null;
  }
  return (hour: hour, minute: minute);
}

String dateOnlyLabel(Instant instant) =>
    dateTimeLabel(instant).substring(0, 10);

String timeOnlyLabel(Instant instant) =>
    dateTimeLabel(instant).substring(11, 16);

String _two(int value) => value.toString().padLeft(2, '0');
