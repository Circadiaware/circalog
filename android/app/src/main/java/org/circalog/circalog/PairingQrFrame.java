package org.circalog.circalog;

import com.google.zxing.BarcodeFormat;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.PlanarYUVLuminanceSource;
import com.google.zxing.ReaderException;
import com.google.zxing.Result;
import com.google.zxing.ResultMetadataType;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;

import java.util.Arrays;
import java.util.List;
import java.util.Map;

/** Compares a packed, caller-owned luma frame with this device's finished binding. */
final class PairingQrFrame {
  private static final int BINDING_BYTES = 32;
  static final int MAX_FRAME_BYTES = 4 * 1024 * 1024;

  private PairingQrFrame() {}

  /**
   * Decodes only the canonical binary v3-M envelope and returns its single
   * 32-byte BYTE_SEGMENTS value. The caller compares the full returned value
   * with its own completed live session; wrong/mixed/text/corrupt frames are null.
   */
  static byte[] decode(byte[] luma, int width, int height) {
    Object scanned = scan(luma, width, height);
    return scanned instanceof byte[] ? (byte[]) scanned : null;
  }

  /**
   * Returns a 32-byte array for a canonical binary v3-M frame, "invalid" when
   * a QR code was found but is text/mixed/wrong-envelope, or null for no QR.
   */
  static Object scan(byte[] luma, int width, int height) {
    if (luma == null || width <= 0 || height <= 0
        || (long) width * height != luma.length || luma.length > MAX_FRAME_BYTES) {
      return null;
    }

    Result result;
    try {
      PlanarYUVLuminanceSource source =
          new PlanarYUVLuminanceSource(luma, width, height, 0, 0, width, height, false);
      result = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(source)));
    } catch (ReaderException failure) {
      return null;
    }
    Map<ResultMetadataType, Object> metadata = result.getResultMetadata();
    if (result.getBarcodeFormat() != BarcodeFormat.QR_CODE || metadata == null
        || !"M".equals(metadata.get(ResultMetadataType.ERROR_CORRECTION_LEVEL))
        || metadata.containsKey(ResultMetadataType.STRUCTURED_APPEND_SEQUENCE)
        || !isCanonicalEnvelope(result.getRawBytes())) {
      return "invalid";
    }
    Object segments = metadata.get(ResultMetadataType.BYTE_SEGMENTS);
    if (!(segments instanceof List<?>)) return "invalid";
    List<?> bytes = (List<?>) segments;
    if (bytes.size() != 1 || !(bytes.get(0) instanceof byte[])
        || ((byte[]) bytes.get(0)).length != BINDING_BYTES) {
      return "invalid";
    }
    return ((byte[]) bytes.get(0)).clone();
  }

  /** A match is a local observation, not approval to pair or disclose data. */
  static boolean matches(byte[] luma, int width, int height, byte[] binding) {
    if (binding == null || binding.length != BINDING_BYTES) return false;
    byte[] decoded = decode(luma, width, height);
    return decoded != null && Arrays.equals(binding, decoded);
  }

  private static boolean isCanonicalEnvelope(byte[] raw) {
    // At level M only version 3 has 44 corrected data bytes. The leading
    // 12 bits specify BYTE mode and 32 bytes; the low nibble after them is
    // the terminator. A second mode (even without a BYTE segment) is invalid.
    if (raw == null || raw.length != 44 || raw[0] != 0x42
        || (raw[1] & 0xf0) != 0 || (raw[33] & 0x0f) != 0) {
      return false;
    }
    for (int i = 34; i < raw.length; i++) {
      int padding = i % 2 == 0 ? 0xec : 0x11;
      if ((raw[i] & 0xff) != padding) return false;
    }
    return true;
  }
}
