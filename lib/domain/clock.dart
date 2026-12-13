import 'instant.dart';

/// A port for the current instant. Tests substitute a deterministic clock.
abstract interface class Clock {
  Instant now();
}

/// Reads the host wall clock and keeps its current offset. The operating system
/// exposes an abbreviation, not an IANA zone, so the named zone stays unknown.
final class SystemClock implements Clock {
  const SystemClock();

  @override
  Instant now() {
    final local = DateTime.now();
    return Instant(
      utc: local.toUtc(),
      offsetMinutes: local.timeZoneOffset.inMinutes,
    );
  }
}
