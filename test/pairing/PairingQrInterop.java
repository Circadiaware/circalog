package org.circalog.circalog;

import com.google.zxing.BinaryBitmap;
import com.google.zxing.PlanarYUVLuminanceSource;
import com.google.zxing.Result;
import com.google.zxing.ResultMetadataType;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.List;

public final class PairingQrInterop {
  private static final int SIZE = 185;

  public static void main(String[] args) throws Exception {
    byte[] expected = {
      0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
      (byte) 0x88, (byte) 0x99, (byte) 0xaa, (byte) 0xbb,
      (byte) 0xcc, (byte) 0xdd, (byte) 0xee, (byte) 0xff,
      0x10, 0x21, 0x32, 0x43, 0x54, 0x65, 0x76, (byte) 0x87,
      (byte) 0x98, (byte) 0xa9, (byte) 0xba, (byte) 0xcb,
      (byte) 0xdc, (byte) 0xed, (byte) 0xfe, 0x0f
    };
    byte[] valid = read(args[0], 0);
    byte[] changed = read(args[0], 1);
    byte[] mixed = read(args[0], 2);
    require(Arrays.equals(expected, segment(valid)), "ZXing changed the binary bytes");
    require(!Arrays.equals(expected, segment(changed)), "Changed fixture encoded the same bytes");
    require(Arrays.equals(expected, segment(mixed)), "Mixed fixture lacks the same BYTE segment");
    require(Arrays.equals(expected, PairingQrFrame.decode(valid, SIZE, SIZE)),
        "Canonical decode did not return all 32 bytes");
    require(Arrays.equals(segment(changed), PairingQrFrame.decode(changed, SIZE, SIZE)),
        "Changed fixture decode did not preserve its own bytes");
    require(PairingQrFrame.decode(mixed, SIZE, SIZE) == null, "A mixed QR decoded");
    require(PairingQrFrame.decode(valid, SIZE, SIZE - 1) == null, "Invalid frame decoded");
    byte[] corrupt = valid.clone();
    for (int row = 0; row < 80; row++) {
      Arrays.fill(corrupt, row * SIZE, row * SIZE + 80, (byte) 0xff);
    }
    byte[] corruptDecoded = PairingQrFrame.decode(corrupt, SIZE, SIZE);
    require(corruptDecoded == null || !Arrays.equals(corruptDecoded, expected),
        "Corrupt frame matched the binding");
    require(PairingQrFrame.matches(valid, SIZE, SIZE, expected), "Canonical frame was refused");
    require(!PairingQrFrame.matches(changed, SIZE, SIZE, expected), "Changed binding was accepted");
    require(!PairingQrFrame.matches(mixed, SIZE, SIZE, expected), "A mixed QR was accepted");
    require(!PairingQrFrame.matches(valid, SIZE, SIZE - 1, expected), "An invalid frame was accepted");
    System.out.println("PASS: binary v3-M decode/compare matched; changed byte, mixed mode, corrupt and invalid frame refused");
  }

  private static byte[] read(String directory, int index) throws Exception {
    return Files.readAllBytes(Paths.get(directory, index + ".y"));
  }

  private static byte[] segment(byte[] pixels) throws Exception {
    Result decoded = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(
        new PlanarYUVLuminanceSource(pixels, SIZE, SIZE, 0, 0, SIZE, SIZE, false))));
    List<?> segments = (List<?>) decoded.getResultMetadata().get(ResultMetadataType.BYTE_SEGMENTS);
    require(segments != null && segments.size() == 1, "Fixture is not one BYTE segment");
    return (byte[]) segments.get(0);
  }

  private static void require(boolean passed, String failure) {
    if (!passed) throw new AssertionError(failure);
  }
}
