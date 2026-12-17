import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import '../data/export_service.dart';
import '../domain/ids.dart';

/// Desktop choosers grant a folder for a new file, or an existing file for reading. Document providers return bytes while their one-time grant is valid. Tests substitute only the chooser.
final class ExchangeFiles {
  const ExchangeFiles({this.choose, this.openBytes});
  static const channel = MethodChannel('org.circalog/exchange');
  final String? Function(bool folder)? choose;
  final Future<Uint8List?> Function()? openBytes;

  Future<Uint8List?> open() async {
    final result = openBytes != null
        ? await openBytes!()
        : choose != null
        ? choose!(false)
        : await channel.invokeMethod<Object>('open');
    if (result == null) return null;
    if (result is Uint8List) {
      if (result.length > PortableSnapshot.maxBytes) {
        throw const FormatException('Choose a file up to 32 MiB.');
      }
      return result;
    }
    return _read(File(result as String));
  }

  Uint8List _read(File file) {
    final handle = file.openSync();
    try {
      final length = handle.lengthSync();
      if (length > PortableSnapshot.maxBytes) {
        throw const FormatException('Choose a file up to 32 MiB.');
      }
      final bytes = handle.readSync(length);
      if (bytes.length != length || handle.lengthSync() != length) {
        throw const FileSystemException('File changed');
      }
      return bytes;
    } finally {
      handle.closeSync();
    }
  }

  Future<String?> save(String extension, Uint8List bytes) async {
    if (!const ['sqlite', 'csv'].contains(extension)) {
      throw ArgumentError.value(extension);
    }
    if (bytes.length > PortableSnapshot.maxBytes) {
      throw const FormatException(
        'Export one person at a time to stay under 32 MiB.',
      );
    }
    final name = 'Circalog-${newId()}.$extension';
    final result = choose != null
        ? choose!(true)
        : await channel.invokeMethod<Object>('save', {
            'name': name,
            'bytes': bytes,
          });
    if (result == null) return null;
    if (result is Uint8List) {
      _verify(bytes, result);
      return 'selected document';
    }
    final file = File(path.join(result as String, name));
    final staging = File('${file.path}.part');
    staging.createSync(exclusive: true);
    try {
      staging.writeAsBytesSync(bytes, flush: true);
      _verify(bytes, _read(staging));
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FileSystemException('Choose another destination.');
      }
      staging.renameSync(file.path);
      _verify(bytes, _read(file));
      return file.path;
    } finally {
      if (staging.existsSync()) staging.deleteSync();
    }
  }

  void _verify(Uint8List original, Uint8List readBack) {
    if (!listEquals(original, readBack)) {
      throw const FileSystemException('Could not verify the saved file.');
    }
  }
}
