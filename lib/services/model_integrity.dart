import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../config/model_config.dart';

/// The catalog values integrity checks compare against.
///
/// Production uses [productionModelIntegrity] (the single model catalog).
/// Tests inject tiny fixture values; nothing else may supply these numbers.
class ModelIntegrityConfig {
  const ModelIntegrityConfig({
    required this.sizeForTier,
    required this.sha256ForTier,
  });

  final int Function(ModelTier tier) sizeForTier;
  final String Function(ModelTier tier) sha256ForTier;
}

/// Production: url, size and digest all live in [ModelConfig].
const ModelIntegrityConfig productionModelIntegrity = ModelIntegrityConfig(
  sizeForTier: ModelConfig.expectedSizeBytesForTier,
  sha256ForTier: ModelConfig.sha256ForTier,
);

/// Thrown when a caller cancels an in-progress hash.
///
/// Cancellation is not a corruption finding: the file is left exactly as it
/// was and no marker is written.
class ModelIntegrityCancelled implements Exception {
  const ModelIntegrityCancelled();

  @override
  String toString() => 'ModelIntegrityCancelled: hashing was cancelled';
}

/// Chunked SHA-256 and the sidecar that lets startup trust a verified file.
class ModelIntegrity {
  /// SHA-256 of [file] as lowercase hex.
  ///
  /// The file is streamed through the chunked conversion, so its bytes are
  /// never all resident in memory. This is what keeps a 1.7 GB model from
  /// exhausting a 4 GB phone during verification.
  ///
  /// [onProgress] receives the cumulative number of bytes hashed, so a caller
  /// can show progress without buffering the file. [shouldCancel] is polled
  /// between chunks; when it returns true this throws [ModelIntegrityCancelled].
  static Future<String> hashFile(
    File file, {
    void Function(int bytesHashed)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final _DigestSink sink = _DigestSink();
    final ByteConversionSink input = sha256.startChunkedConversion(sink);
    int bytesHashed = 0;
    await for (final List<int> chunk in file.openRead()) {
      if (shouldCancel?.call() ?? false) {
        throw const ModelIntegrityCancelled();
      }
      input.add(chunk);
      bytesHashed += chunk.length;
      onProgress?.call(bytesHashed);
    }
    // A cancel requested during the final chunk must still win.
    if (shouldCancel?.call() ?? false) {
      throw const ModelIntegrityCancelled();
    }
    input.close();
    final Digest? digest = sink.value;
    if (digest == null) {
      throw StateError('Hashing ${file.path} produced no digest');
    }
    return digest.toString();
  }

  /// Sidecar written next to a verified model file.
  static String markerPathFor(String modelPath) => '$modelPath.verified.json';

  /// Records the verification result so startup does not need to re-hash.
  static Future<void> writeMarker(
    File file, {
    required String tierName,
    required int size,
    required String sha256Hex,
    DateTime? verifiedAt,
  }) async {
    final File marker = File(markerPathFor(file.path));
    final String body = jsonEncode(<String, Object>{
      'tier': tierName,
      'size': size,
      'sha256': sha256Hex,
      'verifiedAt': (verifiedAt ?? DateTime.now()).toUtc().toIso8601String(),
    });
    await marker.writeAsString(body, flush: true);
  }

  /// Startup trust rule, deliberately without hashing.
  ///
  /// Hashing 1.7 GB on every launch would be far too slow on the phones this
  /// app targets, so startup trusts a file only when BOTH hold:
  ///   1. its size equals the catalog size exactly, and
  ///   2. a sidecar written by [writeMarker] exists and names the same tier,
  ///      the same size and the catalog digest.
  /// Anything else (missing marker, unreadable/malformed marker, a stale
  /// digest, or a size that differs by even one byte) is not trusted: the
  /// file is left alone by startup but never loaded.
  ///
  /// Returns why the file cannot be trusted, or null when it can.
  static Future<String?> trustFailure(
    File file, {
    required String tierName,
    required int expectedSize,
    required String expectedSha256,
  }) async {
    if (!await file.exists()) return 'it is not on disk';

    final int size;
    try {
      size = await file.length();
    } on FileSystemException catch (e) {
      return 'its size could not be read ($e)';
    }
    if (size != expectedSize) {
      return 'it is $size bytes, but the catalog says $expectedSize';
    }

    final File marker = File(markerPathFor(file.path));
    if (!await marker.exists()) {
      return 'there is no verification record for it';
    }

    try {
      final Object? decoded = jsonDecode(await marker.readAsString());
      if (decoded is! Map) {
        return 'its verification record is malformed';
      }
      final bool matches = decoded['tier'] == tierName &&
          decoded['size'] == size &&
          decoded['sha256'] == expectedSha256 &&
          decoded['verifiedAt'] is String;
      return matches ? null : 'its verification record does not match the catalog';
    } on FormatException {
      return 'its verification record is malformed';
    } on FileSystemException catch (e) {
      return 'its verification record could not be read ($e)';
    }
  }

  /// True when [trustFailure] allows startup to trust [file].
  static Future<bool> isTrusted(
    File file, {
    required String tierName,
    required int expectedSize,
    required String expectedSha256,
  }) async =>
      await trustFailure(
        file,
        tierName: tierName,
        expectedSize: expectedSize,
        expectedSha256: expectedSha256,
      ) ==
      null;

  /// Removes a model file and its marker, tolerating either being absent.
  static Future<void> deleteFileAndMarker(File file) async {
    for (final File target in <File>[file, File(markerPathFor(file.path))]) {
      try {
        if (await target.exists()) {
          await target.delete();
        }
      } on FileSystemException {
        // Best effort: a leftover file is caught by the size/marker check.
      }
    }
  }
}

/// Collects the single digest produced by the chunked conversion.
class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
