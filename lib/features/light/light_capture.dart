import '../../app/format.dart';
import '../../domain/light.dart';

String lightLabel(LightReading reading, {bool hideTime = false}) {
  // Use the shortest round-tripping decimal. Rounding to a fixed number of places could turn a small positive measurement into darkness.
  final value = switch (reading.status) {
    LightStatus.ok =>
      '${reading.lux.toString().replaceFirst(RegExp(r'\.0$'), '')} lx',
    LightStatus.zero => '0 lx',
    LightStatus.unavailable => 'Light unavailable',
    LightStatus.denied => 'Light access denied',
    LightStatus.stale => 'Stale light reading',
    LightStatus.error => 'Light reading failed',
  };
  final summary = '$value · ${reading.source}';
  if (hideTime) return summary;
  final sample = reading.sampled;
  return sample == null
      ? '$summary · received ${clockLabel(reading.received)}'
      : '$summary · ${clockLabel(sample)}';
}
