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

String _two(int value) => value.toString().padLeft(2, '0');
