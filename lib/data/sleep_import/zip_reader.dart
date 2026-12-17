part of 'reader.dart';

/// Only reads named members. No path is ever passed to the filesystem. Central
/// directory sizes are checked up front and independently during inflation.
final class _SleepZip {
  _SleepZip(this.bytes) : view = ByteData.sublistView(bytes) {
    var eocd = bytes.length - 22;
    final floor = eocd > 65535 ? eocd - 65535 : 0;
    for (; eocd >= floor; eocd--) {
      if (_u32(eocd) == 0x06054b50 &&
          eocd + 22 + _u16(eocd + 20) == bytes.length) {
        break;
      }
    }
    if (eocd < floor || _u16(eocd + 4) != 0 || _u16(eocd + 6) != 0) _badZip();
    final count = _u16(eocd + 10);
    final size = _u32(eocd + 12);
    final start = _u32(eocd + 16);
    if (count != _u16(eocd + 8) || count > 4096 || start + size != eocd) {
      _badZip();
    }
    _directoryStart = start;
    var cursor = start;
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > eocd ||
          _u32(cursor) != 0x02014b50 ||
          _u16(cursor + 34) != 0) {
        _badZip();
      }
      final nameLength = _u16(cursor + 28);
      final next =
          cursor + 46 + nameLength + _u16(cursor + 30) + _u16(cursor + 32);
      if (nameLength == 0 || next > eocd) _badZip();
      final name = String.fromCharCodes(
        bytes,
        cursor + 46,
        cursor + 46 + nameLength,
      );
      if (_entries.containsKey(name)) _badZip();
      _entries[name] = (
        flags: _u16(cursor + 8),
        method: _u16(cursor + 10),
        crc: _u32(cursor + 16),
        packed: _u32(cursor + 20),
        size: _u32(cursor + 24),
        offset: _u32(cursor + 42),
      );
      cursor = next;
    }
    if (cursor != eocd) _badZip();
  }

  final Uint8List bytes;
  final ByteData view;
  late final int _directoryStart;
  final _entries =
      <
        String,
        ({int flags, int method, int crc, int packed, int size, int offset})
      >{};
  int _readBytes = 0;
  int get entryCount => _entries.length;
  bool has(String name) => _entries.containsKey(name);
  int _u16(int offset) => view.getUint16(offset, Endian.little);
  int _u32(int offset) => view.getUint32(offset, Endian.little);

  Uint8List read(String name) {
    final entry = _entries[name];
    if (entry == null) {
      throw const FormatException(
        'A required diary archive member is missing.',
      );
    }
    final (:flags, :method, :crc, :packed, :size, :offset) = entry;
    if (size > maxSleepImportBytes || _readBytes + size > 24 * 1024 * 1024) {
      throw const FormatException('The expanded diary archive is too large.');
    }
    if (flags & 0x2061 != 0 || (method != 0 && method != 8)) {
      throw const FormatException(
        'Use an unencrypted ZIP with standard compression.',
      );
    }
    if (offset + 30 > _directoryStart ||
        _u32(offset) != 0x04034b50 ||
        _u16(offset + 6) != flags ||
        _u16(offset + 8) != method) {
      _badZip();
    }
    final nameEnd = offset + 30 + _u16(offset + 26);
    final start = nameEnd + _u16(offset + 28);
    if (start + packed > _directoryStart ||
        String.fromCharCodes(bytes, offset + 30, nameEnd) != name) {
      _badZip();
    }
    if (flags & 8 == 0 &&
        (_u32(offset + 14) != crc ||
            _u32(offset + 18) != packed ||
            _u32(offset + 22) != size)) {
      _badZip();
    }
    final data = Uint8List.sublistView(bytes, start, start + packed);
    final Uint8List output;
    if (method == 0) {
      output = data;
    } else {
      final sink = _BoundedBytes(size);
      try {
        final inflate = ZLibDecoder(raw: true).startChunkedConversion(sink);
        for (var position = 0; position < data.length; position += 16384) {
          final end = position + 16384;
          inflate.add(
            Uint8List.sublistView(
              data,
              position,
              end < data.length ? end : data.length,
            ),
          );
        }
        inflate.close();
      } on FormatException {
        _badZip();
      }
      output = sink.data.takeBytes();
    }
    if (output.length != size || _zipCrc(output) != crc) _badZip();
    _readBytes += size;
    return output;
  }
}

Never _badZip() => throw const FormatException(
  'The diary ZIP is corrupt or uses an unsupported ZIP layout.',
);

final class _BoundedBytes implements Sink<List<int>> {
  _BoundedBytes(this.limit);
  final int limit;
  final data = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (data.length + chunk.length > limit) _badZip();
    data.add(chunk);
  }

  @override
  void close() {}
}

final _zipCrcTable = List<int>.generate(256, (byte) {
  var value = byte;
  for (var bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ (value.isOdd ? 0xedb88320 : 0);
  }
  return value;
});

int _zipCrc(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc = _zipCrcTable[(crc ^ byte) & 255] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}
