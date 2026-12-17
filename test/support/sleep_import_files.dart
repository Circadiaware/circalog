import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const androidSleepHeader =
    'Id,Tz,From,To,Sched,Hours,Rating,Comment,Framerate,Snore,Noise,Cycles,DeepSleep,LenAdjust,Geo';
const androidSleepFixture =
    '$androidSleepHeader,"1:30","Event","Event"\r\n'
    '"1729985400000","Europe/Paris","27. 10. 2024 1:30","27. 10. 2024 3:30","27. 10. 2024 7:00","3.000","3.25","Quiet, ""synthetic"" #test","10000","-1","-1.0","2","0.2","-10","private-location-token","0.1","AWAKE_START-1729992600000","AWAKE_END-1729993200000"\r\n'
    ',,,,,,,,,,,,,"0.4"\r\n';

Uint8List sleepText(String input) => Uint8List.fromList(utf8.encode(input));

/// Tiny synthetic standard ZIP fixtures, independent of the application reader.
Uint8List sleepZip(Map<String, String> members, {bool deflate = true}) {
  final body = BytesBuilder();
  final directory = BytesBuilder();
  int crc32(List<int> data) {
    var crc = 0xffffffff;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc >>> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    return crc ^ 0xffffffff;
  }

  for (final entry in members.entries) {
    final name = utf8.encode(entry.key);
    final data = utf8.encode(entry.value);
    final content = deflate ? ZLibEncoder(raw: true).convert(data) : data;
    final crc = crc32(data);
    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, content.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, name.length, Endian.little);
    final central = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, content.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(42, body.length, Endian.little);
    directory
      ..add(central.buffer.asUint8List())
      ..add(name);
    body
      ..add(local.buffer.asUint8List())
      ..add(name)
      ..add(content);
  }
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, members.length, Endian.little)
    ..setUint16(10, members.length, Endian.little)
    ..setUint32(12, directory.length, Endian.little)
    ..setUint32(16, body.length, Endian.little);
  return (body
        ..add(directory.takeBytes())
        ..add(end.buffer.asUint8List()))
      .takeBytes();
}
