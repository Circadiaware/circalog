// Run with the app's package config, passing javac, java, and a fresh output directory.
import 'dart:io';
import 'dart:typed_data';

import 'package:circalog/data/pairing/pairing_qr.dart';
import 'package:qr/qr.dart';

void main(List<String> arguments) {
  if (arguments.length != 3) {
    throw ArgumentError('Expected javac, java, and a fresh output directory');
  }
  final output = Directory(arguments[2]).absolute;
  if (output.existsSync()) {
    throw ArgumentError('Output directory already exists');
  }
  output.createSync();
  final binding = Uint8List.fromList(List.generate(32, (i) => i * 17 & 255));
  final valid = pairingQr(binding);
  if (valid.moduleCount != 29) {
    throw StateError('Expected a 29 × 29 pairing QR');
  }
  final changed = Uint8List.fromList(binding)..[19] ^= 0x80;
  final mixed = QrPayload.fromTypedData(binding)..addNumeric('1');
  final frames = [valid, pairingQr(changed), QrImage(QrCode(payload: mixed))];
  for (var index = 0; index < frames.length; index++) {
    final qr = frames[index];
    if (qr.moduleCount != 29) {
      throw StateError('Fixture $index is not a version 3 QR');
    }
    // Five pixels per module and four light modules around the entire symbol.
    final luma = Uint8List(185 * 185)..fillRange(0, 185 * 185, 255);
    for (var row = 0; row < 29; row++) {
      for (var column = 0; column < 29; column++) {
        if (!qr.isDark(row, column)) continue;
        for (var pixelRow = row * 5 + 20; pixelRow < row * 5 + 25; pixelRow++) {
          final start = pixelRow * 185 + column * 5 + 20;
          luma.fillRange(start, start + 5, 0);
        }
      }
    }
    File('${output.path}/$index.y').writeAsBytesSync(luma);
  }
  final javaSources =
      Directory('third_party/zxing/core/src/main/java')
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .where((file) => file.path.endsWith('.java'))
          .map((file) => '"${file.path.replaceAll(r'\', '/')}"')
          .toList()
        ..sort();
  if (javaSources.length != 239) {
    throw StateError('Expected 239 pinned ZXing sources');
  }
  final sourceList = File('${output.path}/sources.txt')
    ..writeAsStringSync(javaSources.join('\n'));
  _run(arguments[0], [
    '--release',
    '8',
    '-encoding',
    'UTF-8',
    '-d',
    output.path,
    '@${sourceList.path}',
    'android/app/src/main/java/org/circalog/circalog/PairingQrFrame.java',
    'test/pairing/PairingQrInterop.java',
  ]);
  _run(arguments[1], [
    '-cp',
    output.path,
    'org.circalog.circalog.PairingQrInterop',
    output.path,
  ]);
}

void _run(String program, List<String> arguments) {
  final result = Process.runSync(program, arguments);
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  if (result.exitCode != 0) {
    throw StateError('$program exited ${result.exitCode}');
  }
}
