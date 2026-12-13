import 'dart:math';

/// Random identifiers are 128 bits from a cryptographically secure source and
/// are rendered as 32 lowercase hexadecimal characters. Names and timestamp
/// hashes cannot distinguish simultaneous records; stable random IDs can.
String newId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write(_hexDigits[byte >> 4]);
    buffer.write(_hexDigits[byte & 0x0f]);
  }
  return buffer.toString();
}

const String _hexDigits = '0123456789abcdef';

extension type const PersonId(String value) {
  static PersonId fromJson(Object? json) => PersonId(json! as String);
}

extension type const EventTypeId(String value) {
  static EventTypeId fromJson(Object? json) => EventTypeId(json! as String);
}

extension type const EventId(String value) {
  static EventId fromJson(Object? json) => EventId(json! as String);
}

extension type const OperationId(String value) {
  static OperationId fromJson(Object? json) => OperationId(json! as String);
}

extension type const RevisionId(String value) {
  static RevisionId fromJson(Object? json) => RevisionId(json! as String);
}

extension type const DeviceId(String value) {
  static DeviceId fromJson(Object? json) => DeviceId(json! as String);
}

extension type const ObservationId(String value) {
  static ObservationId fromJson(Object? json) => ObservationId(json! as String);
}

extension type const TagId(String value) {
  static TagId fromJson(Object? json) => TagId(json! as String);
}

extension type const QuestionId(String value) {
  static QuestionId fromJson(Object? json) => QuestionId(json! as String);
}

extension type const EventLinkId(String value) {
  static EventLinkId fromJson(Object? json) => EventLinkId(json! as String);
}

extension type const StageId(String value) {
  static StageId fromJson(Object? json) => StageId(json! as String);
}

extension type const InterruptionId(String value) {
  static InterruptionId fromJson(Object? json) =>
      InterruptionId(json! as String);
}

extension type const SessionLinkId(String value) {
  static SessionLinkId fromJson(Object? json) => SessionLinkId(json! as String);
}
