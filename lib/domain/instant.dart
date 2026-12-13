/// A UTC instant plus the original local offset and, when known, the named
/// zone at that endpoint. Elapsed time is always computed on [utc]; the offset
/// and zone only describe how the instant was written down.
final class Instant {
  Instant({
    required this.utc,
    required this.offsetMinutes,
    this.zoneName,
  }) : assert(utc.isUtc, 'Instant.utc must be a UTC DateTime');

  /// The instant on the UTC timeline.
  final DateTime utc;

  /// Minutes east of UTC at the recorded endpoint, including 60 or 120 for a
  /// daylight-saving offset.
  final int offsetMinutes;

  /// Named zone when it is known, for example Europe/Paris. A null value means
  /// unknown, never UTC.
  final String? zoneName;

  /// The wall-clock reading at the recorded offset. This is for display only;
  /// it is never used to compute elapsed time.
  DateTime get local => utc.add(Duration(minutes: offsetMinutes));

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'utc': utc.toIso8601String(),
      'offsetMinutes': offsetMinutes,
      if (zoneName != null) 'zoneName': zoneName,
    };
  }

  static Instant fromJson(Map<String, Object?> json) {
    final rawUtc = json['utc'];
    final rawOffset = json['offsetMinutes'];
    if (rawUtc is! String || rawOffset is! int) {
      throw const FormatException('Instant JSON needs utc and offsetMinutes');
    }
    return Instant(
      utc: DateTime.parse(rawUtc).toUtc(),
      offsetMinutes: rawOffset,
      zoneName: json['zoneName'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is Instant &&
        other.utc == utc &&
        other.offsetMinutes == offsetMinutes &&
        other.zoneName == zoneName;
  }

  @override
  int get hashCode => Object.hash(utc, offsetMinutes, zoneName);

  @override
  String toString() => 'Instant(${utc.toIso8601String()}, '
      'offset=$offsetMinutes, zone=$zoneName)';
}
