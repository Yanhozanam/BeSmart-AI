import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../config/model_config.dart';
import '../utils/debug_logger.dart';
import 'device_info.dart';
import 'download_api.dart';
import 'llm_service.dart';
import 'model_integrity.dart';

enum ModelStatus {
  /// No model file is installed for the selected tier.
  missing,

  /// A model file exists, but no backend is loaded yet: the startup load is
  /// running, or the file was installed but never loaded.
  notLoaded,

  /// A model file is installed but failed the startup trust check: its size is
  /// not the exact catalog size, or its verification marker is missing or
  /// stale. It is deliberately not loaded; the user must download it again.
  unverified,

  downloading,
  ready,

  /// The last load attempt failed; the file may still be present.
  loadFailed,

  /// The downloaded bytes did not match the catalog digest. The file is
  /// deleted and never loaded.
  corrupted,

  /// A download (or another operation) failed.
  error,
}

/// Thrown when a caller tries to delete the tier whose service is live.
class ActiveModelDeletionRefused implements Exception {
  ActiveModelDeletionRefused(this.tier);

  final ModelTier tier;

  @override
  String toString() =>
      'ActiveModelDeletionRefused: $tier is the active model tier';
}

/// Thrown when an operation that would replace or remove the live model is
/// requested while a generation owns it.
///
/// A generation starts as soon as the chat claims its slot, before the first
/// token; the model must stay live for that whole window.
class ModelBusyException implements Exception {
  const ModelBusyException(this.operation);

  final String operation;

  @override
  String toString() =>
      'ModelBusyException: $operation refused while a generation is running';
}

/// Thrown when a delete could not remove every file it owns.
///
/// The delete is attempted marker-first, so a leftover model file is never
/// trusted: its marker is gone. The failure is still surfaced because the
/// caller must not report "deleted" for bytes that are still on disk.
class ModelDeletionFailed implements Exception {
  ModelDeletionFailed(this.tier, this.failures);

  final ModelTier tier;

  /// One entry per path that could not be removed, with the OS reason.
  final List<String> failures;

  @override
  String toString() =>
      'ModelDeletionFailed: could not remove ${failures.join('; ')}';
}

/// Removes one path. Injectable so a test can make a specific file fail.
typedef ModelFileDeleter = Future<void> Function(String path);

Future<void> _deletePathOnDisk(String path) => File(path).delete();

/// Hashes one file. Injectable so a test can simulate a read that fails or a
/// file that disappears part-way through verification.
typedef ModelHasher = Future<String> Function(
  File file, {
  void Function(int bytesHashed)? onProgress,
  bool Function()? shouldCancel,
});

Future<String> _hashFileOnDisk(
  File file, {
  void Function(int bytesHashed)? onProgress,
  bool Function()? shouldCancel,
}) =>
    ModelIntegrity.hashFile(
      file,
      onProgress: onProgress,
      shouldCancel: shouldCancel,
    );

/// Creates the concrete service for a model file. Injectable so tests can
/// drive success/failure deterministically without touching native loading.
typedef LLMServiceFactory = LLMService Function(
  String modelPath,
  int contextSize,
  ModelTier tier,
);

LLMService _defaultLLMServiceFactory(
  String modelPath,
  int contextSize,
  ModelTier tier,
) =>
    RealLLMService(
      modelPath: modelPath,
      contextSize: contextSize,
      tier: tier,
    );

/// Stands in for the model service when nothing is loaded.
///
/// It deliberately generates nothing: the absence of a model must surface as
/// an error, never as text that no model produced.
class _UnavailableLLMService implements LLMService {
  const _UnavailableLLMService();

  static StateError get _error => StateError('No model is loaded');

  @override
  bool get isAvailable => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<String> generateResponse(String input) => Future<String>.error(_error);

  @override
  Stream<String> generateStream(String prompt) => Stream<String>.error(_error);

  @override
  void cancel() {}

  @override
  void dispose() {}
}

class ModelInfo {
  final ModelStatus status;
  final String displayName;
  final double progress;
  final String? errorMessage;
  final ModelTier tier;

  const ModelInfo({
    this.status = ModelStatus.missing,
    this.displayName = '',
    this.progress = 0.0,
    this.errorMessage,
    this.tier = ModelTier.standard,
  });

  bool get isReady => status == ModelStatus.ready;

  /// The failure text, when [status] is [ModelStatus.error],
  /// [ModelStatus.loadFailed], [ModelStatus.corrupted] or
  /// [ModelStatus.unverified].
  String? get error => errorMessage;

  /// Download size of [tier] in decimal megabytes, from the catalog.
  int get sizeMB => ModelConfig.expectedSizeBytesForTier(tier) ~/ (1000 * 1000);

  /// The size text shown for [tier], derived from the catalog bytes.
  String get label =>
      '${tier == ModelTier.lite ? 'Lite' : 'Standard'} '
      '(${ModelConfig.displaySizeForTier(tier)})';

  ModelInfo copyWith({
    ModelStatus? status,
    String? displayName,
    double? progress,
    String? errorMessage,
    ModelTier? tier,
  }) {
    return ModelInfo(
      status: status ?? this.status,
      displayName: displayName ?? this.displayName,
      progress: progress ?? this.progress,
      errorMessage: errorMessage ?? this.errorMessage,
      tier: tier ?? this.tier,
    );
  }
}

class ModelManager implements DownloadApi {
  static final ModelManager _instance = ModelManager._internal();
  factory ModelManager() => _instance;

  final LLMServiceFactory _createService;
  final HttpClient Function() _createHttpClient;
  final ModelIntegrityConfig _integrity;

  /// Removes one file. Production deletes from disk; tests inject failures.
  final ModelFileDeleter _deleteFile;

  /// Hashes one file. Production uses [ModelIntegrity.hashFile].
  final ModelHasher _hashFile;

  /// Serializes native loads: only one [_loadModelNow] runs at a time, so two
  /// UI actions cannot initialize two backends against the same context.
  Future<void> _loadQueue = Future<void>.value();

  /// Loads already queued or running per tier. A duplicate request for the
  /// same tier joins the existing future instead of loading again.
  final Map<ModelTier, Future<void>> _pendingLoads = <ModelTier, Future<void>>{};

  /// Downloads already running per tier. A duplicate request for the same tier
  /// joins the running future: two writers must never open the same `.part`.
  final Map<ModelTier, Future<void>> _activeDownloads =
      <ModelTier, Future<void>>{};

  /// Marks a download refused for lack of space (the screen translates it).
  static const String lowStorageCode = 'low_storage';
  static const int _spaceMargin = 100 * 1000 * 1000;

  static Future<int?> _unknownFreeBytes(String path) async => null;
  final Future<int?> Function(String path) _freeBytes;

  ModelManager._internal()
      : _freeBytes = DeviceInfo.freeBytesAt,
        _createService = _defaultLLMServiceFactory,
        _createHttpClient = HttpClient.new,
        _integrity = productionModelIntegrity,
        _deleteFile = _deletePathOnDisk,
        _hashFile = _hashFileOnDisk,
        _skipModelVerification = false;

  /// Test-only instance whose model services come from [createService].
  /// Production code always uses the [ModelManager] singleton.
  @visibleForTesting
  ModelManager.forTesting({
    LLMServiceFactory? createService,
    bool skipModelVerification = false,
    HttpClient Function()? httpClientFactory,
    ModelIntegrityConfig? integrity,
    ModelFileDeleter? deleteFile,
    ModelHasher? hashFile,
    Future<int?> Function(String path)? freeBytes,
  })  : _freeBytes = freeBytes ?? _unknownFreeBytes,
        _createService = createService ?? _defaultLLMServiceFactory,
        _createHttpClient = httpClientFactory ?? HttpClient.new,
        _integrity = integrity ?? productionModelIntegrity,
        _deleteFile = deleteFile ?? _deletePathOnDisk,
        _hashFile = hashFile ?? _hashFileOnDisk,
        // Compile-time constant in release builds, so this test seam can never
        // be enabled by shipping code: model verification always runs there.
        _skipModelVerification = skipModelVerification && !kReleaseMode;

  /// True while a model is being loaded into memory (queued loads included).
  final ValueNotifier<bool> loading = ValueNotifier<bool>(false);

  final StreamController<ModelInfo> _statusController =
      StreamController<ModelInfo>.broadcast();

  LLMService _service = const _UnavailableLLMService();
  ModelInfo _info = const ModelInfo();
  String _modelDirPath = '';
  /// Longest silence from the server before a download is given up.
  Duration downloadIdleTimeout = const Duration(seconds: 60);

  bool _downloadCanceled = false;

  /// Completed by [cancelDownload], so Cancel works while no data arrives.
  Completer<void>? _cancelSignal;
  HttpClient? _activeClient;
  bool _verifyCanceled = false;
  ModelTier? _loadedTier;

  /// Tier a later download should install when it is not the live one.
  ModelTier? _pendingDownloadTier;
  /// True only in tests: skips the startup trust check. Always false in a
  /// release build, where the factory below forces it off.
  final bool _skipModelVerification;
  int _activeGenerations = 0;

  @override
  Stream<ModelInfo> get statusStream => _statusController.stream;
  @override
  ModelInfo get info => _info;
  @override
  bool get isReady => _info.isReady;

  /// The tier whose service is actually loaded, or null when nothing is.
  @override
  ModelTier? get activeTier => _loadedTier;

  /// The tier a later download should install when it differs from the live
  /// one, or null when no download target is pending.
  @override
  ModelTier? get pendingDownloadTier => _pendingDownloadTier;

  /// True while at least one generation stream is open. Tier switches are
  /// refused in that window so the model cannot be disposed mid-answer.
  bool get isGenerating => _activeGenerations > 0;

  /// Claims the generation slot synchronously, before the caller's first
  /// await. Pair every call with [endGeneration] in a `finally` block so the
  /// slot is released on success, failure, cancellation and disposal.
  ///
  /// This is the signal the chat uses between "the user pressed send" and "the
  /// backend stream exists"; without it a tier switch can slip into that
  /// window and dispose the service the answer is about to use.
  void beginGeneration() {
    _activeGenerations++;
  }

  /// Releases a slot claimed by [beginGeneration]. Extra calls are ignored so
  /// a defensive double-release cannot unlock a live generation.
  void endGeneration() {
    if (_activeGenerations > 0) _activeGenerations--;
  }

  String get _partialModelPath => '$_modelDirPath/${ModelConfig.fileNameForTier(_info.tier)}.part';

  Future<void> initialize({ModelTier tier = ModelTier.standard}) async {
    if (isGenerating) {
      throw const ModelBusyException('A tier switch');
    }
    final ModelTier? live = _loadedTier;
    final bool liveReady = live != null && _info.isReady;

    // Published synchronously, before the first await, so the first frame can
    // show a loading state instead of a "model missing" call to action. A live
    // model is never announced as gone: a switch that cannot complete leaves
    // it serving.
    if (!liveReady) {
      _updateStatus(_info.copyWith(status: ModelStatus.notLoaded));
    }

    _modelDirPath = await ModelConfig.modelDirectory;
    if (!liveReady) {
      _info = _info.copyWith(tier: tier);
    }

    final String requestedPath =
        '$_modelDirPath/${ModelConfig.fileNameForTier(tier)}';
    logDebug('[ModelManager] Model path: $requestedPath');
    final modelFile = File(requestedPath);
    logDebug('[ModelManager] File exists: ${await modelFile.exists()}');
    if (await modelFile.exists()) {
      logDebug('[ModelManager] File size: ${await modelFile.length()} bytes');
      logDebug('[ModelManager] Expected size: ${ModelConfig.expectedSizeBytesForTier(tier)} bytes');
    } else {
      logDebug('[ModelManager] Model file not found at $requestedPath');
    }

    if (await _modelAvailable(tier)) {
      try {
        await _loadModel(tier: tier);
        _loadedTier = tier;
      } catch (e) {
        logDebug('[ModelManager] Model load failed during init: $e');
      }
    } else if (live != null) {
      // The requested tier is not installed. Reloading the tier that is
      // already live would dispose a working service and put the whole app
      // back into a loading state for a switch that cannot succeed.
      _updateStatus(ModelInfo(
        status: ModelStatus.ready,
        displayName: ModelConfig.modelNameForTier(live),
        progress: 1.0,
        errorMessage:
            'The ${ModelConfig.modelNameForTier(tier)} model is not installed. '
            'Still using ${ModelConfig.modelNameForTier(live)}.',
        tier: live,
      ));
    } else if (await _modelAvailable(ModelTier.lite)) {
      try {
        await _loadModel(tier: ModelTier.lite);
        _loadedTier = ModelTier.lite;
      } catch (e) {
        logDebug('[ModelManager] Lite model load failed during init: $e');
      }
    } else {
      // A file that is installed but fails the trust check is not "missing".
      // Report it as unverified with the reason instead of silently
      // downloading again, so the student knows why the model was rejected.
      final reason = await _untrustedReason(tier) ??
          await _untrustedReason(ModelTier.lite);
      if (reason != null) {
        _updateStatus(ModelInfo(
          status: ModelStatus.unverified,
          displayName: ModelConfig.modelNameForTier(tier),
          errorMessage: reason,
          tier: tier,
        ));
      } else {
        _updateStatus(ModelInfo(
          status: ModelStatus.missing,
          tier: tier,
        ));
      }
    }
  }

  /// Test instances may skip the startup trust check so a switch can be driven
  /// entirely by fake services. Production always verifies the file.
  Future<bool> _modelAvailable(ModelTier tier) async {
    if (_skipModelVerification) return true;
    return _verifyModel(tier);
  }

  /// Startup trust: exact catalog size AND a matching verification marker.
  /// No hashing happens here; see [ModelIntegrity.trustFailure].
  Future<bool> _verifyModel(ModelTier tier) async {
    final modelPath = await ModelConfig.modelPathForTier(tier);
    return ModelIntegrity.isTrusted(
      File(modelPath),
      tierName: tier.name,
      expectedSize: _integrity.sizeForTier(tier),
      expectedSha256: _integrity.sha256ForTier(tier),
    );
  }

  /// Why an installed [tier] file will not be trusted at startup.
  ///
  /// Null means either no file is installed (a plain missing state, not a
  /// trust problem) or the file passes the trust check.
  Future<String?> _untrustedReason(ModelTier tier) async {
    if (_skipModelVerification) return null;
    final modelPath = await ModelConfig.modelPathForTier(tier);
    final modelFile = File(modelPath);
    if (!await modelFile.exists()) return null;

    final failure = await ModelIntegrity.trustFailure(
      modelFile,
      tierName: tier.name,
      expectedSize: _integrity.sizeForTier(tier),
      expectedSha256: _integrity.sha256ForTier(tier),
    );
    if (failure == null) return null;
    return 'The ${ModelConfig.modelNameForTier(tier)} model cannot be trusted: '
        '$failure. Download it again.';
  }

  /// Marks [tier] as the model a later download should install. The service
  /// that is currently live, and the tier it serves, are left untouched.
  void selectTier(ModelTier tier) {
    _pendingDownloadTier = tier;
  }

  @override
  Future<void> downloadModel({
    void Function(double progress, int received, int total)? onProgress,
    ModelTier tier = ModelTier.standard,
  }) {
    // A second caller joins the running transfer. Starting another one would
    // open a second writer on the same `.part` file, interleave bytes and
    // guarantee a checksum failure after re-downloading everything.
    final Future<void>? running = _activeDownloads[tier];
    if (running != null) return running;

    if (_activeDownloads.isNotEmpty) {
      return Future<void>.error(StateError(
        'A download for ${_activeDownloads.keys.first.name} is already '
        'running; only one model may be downloaded at a time.',
      ));
    }

    late final Future<void> future;
    future = _downloadModel(tier: tier, onProgress: onProgress).whenComplete(() {
      if (identical(_activeDownloads[tier], future)) {
        _activeDownloads.remove(tier);
      }
    });
    _activeDownloads[tier] = future;
    return future;
  }

  Future<void> _downloadModel({
    void Function(double progress, int received, int total)? onProgress,
    required ModelTier tier,
  }) async {
    _downloadCanceled = false;
    _cancelSignal = Completer<void>();
    _pendingDownloadTier = null;
    _info = _info.copyWith(tier: tier);
    _updateStatus(ModelInfo(
      status: ModelStatus.downloading,
      displayName: ModelConfig.modelNameForTier(tier),
      progress: 0.0,
      tier: tier,
    ));

    try {
      final modelPath = await ModelConfig.modelPathForTier(tier);
      final modelFile = File(modelPath);
      if (await modelFile.exists()) {
        // An installed file is reused only when startup would trust it. A file
        // that fails the trust check is replaced, never loaded.
        final bool trusted = await ModelIntegrity.isTrusted(
          modelFile,
          tierName: tier.name,
          expectedSize: _integrity.sizeForTier(tier),
          expectedSha256: _integrity.sha256ForTier(tier),
        );
        if (trusted) {
          await _loadModel(tier: tier);
          return;
        }
        await ModelIntegrity.deleteFileAndMarker(modelFile);
      }

      final partialPath = modelPath + '.part';
      final partialFile = File(partialPath);
      final int expectedSize = _integrity.sizeForTier(tier);
      int startByte = 0;
      if (await partialFile.exists()) {
        startByte = await partialFile.length();
        if (startByte > expectedSize) {
          // A prefix longer than the catalog file cannot be a prefix.
          await partialFile.delete();
          startByte = 0;
        } else if (startByte == expectedSize) {
          // The prefix was written by an earlier session, so it is hashed in
          // full before it is allowed to load, exactly like a fresh download.
          await partialFile.rename(modelFile.path);
          if (!await _verifyDownloaded(tier, modelFile)) {
            return;
          }
          await _loadModel(tier: tier);
          return;
        }
      }

      // A malformed 206, a 206 whose range does not continue the prefix, or a
      // server that answers with a partial range we cannot use is not a
      // corruption finding. Throw that response away and ask again without a
      // Range header, exactly once.
      bool restartFromZero = false;
      for (int attempt = 0; attempt < 2; attempt++) {
        if (restartFromZero) {
          if (await partialFile.exists()) {
            await partialFile.delete();
          }
          startByte = 0;
          restartFromZero = false;
        }

        // Check space first, so a download cannot fail near its end.
        // Unknown free space (null) does not block.
        final free = await _freeBytes(partialFile.parent.path);
        final needed = _integrity.sizeForTier(tier) - startByte + _spaceMargin;
        if (free != null && free < needed) {
          throw Exception('$lowStorageCode: $free bytes free, $needed needed');
        }

        final client = _createHttpClient();
        client.connectionTimeout = const Duration(seconds: 30);
        _activeClient = client;
        final request = await client
            .getUrl(
          Uri.parse(ModelConfig.downloadUrlForTier(tier)),
        )
            .timeout(downloadIdleTimeout);
        if (startByte > 0) {
          request.headers.set('Range', 'bytes=$startByte-');
        }
        final response = await request.close().timeout(downloadIdleTimeout);

        if (response.statusCode != 200 && response.statusCode != 206) {
          await response.drain<void>().catchError((Object _) {});
          throw Exception('Server returned status ${response.statusCode}');
        }

        int effectiveStartByte = 0;
        if (response.statusCode == 206) {
          final int? rangeStart =
              _contentRangeStart(response.headers.value('content-range'));
          if (rangeStart == null || rangeStart != startByte) {
            // Appending this body would corrupt the prefix. Discard the
            // response and retry from zero instead of reporting a checksum
            // failure for bytes that were never wrong.
            await response.drain<void>().catchError((Object _) {});
            restartFromZero = true;
            continue;
          }
          effectiveStartByte = startByte;
        } else {
          // A 200 means the server ignored Range and is sending the whole
          // file. Any prefix on disk is stale; write from byte zero.
          if (startByte > 0 && await partialFile.exists()) {
            await partialFile.delete();
          }
          startByte = 0;
        }

        final headerLength = response.headers.value('content-length');
        final int totalBytes = headerLength != null
            ? effectiveStartByte + int.parse(headerLength)
            : expectedSize;
        int receivedBytes = effectiveStartByte;

        final sink = partialFile.openWrite(
          mode: effectiveStartByte > 0 ? FileMode.append : FileMode.write,
        );

        try {
          // A silent server raises TimeoutException; Cancel wins at any time.
          final chunks = StreamIterator(response.timeout(downloadIdleTimeout));
          try {
            while (await Future.any<bool>([
              chunks.moveNext(),
              _cancelSignal!.future.then((_) => false),
            ])) {
              if (_downloadCanceled) {
                break;
              }
              final chunk = chunks.current;
              sink.add(chunk);
              receivedBytes += chunk.length;
              final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
              _updateStatus(ModelInfo(
                status: ModelStatus.downloading,
                displayName: ModelConfig.modelNameForTier(tier),
                progress: progress,
                tier: tier,
              ));
              onProgress?.call(progress, receivedBytes, totalBytes);
            }
          } finally {
            // Not awaited: a silent stream may never finish cancelling.
            unawaited(chunks.cancel());
          }
        } finally {
          await sink.close();
          client.close();
        }

        if (_downloadCanceled) {
          // Always publish the cancelled state, otherwise listeners stay on
          // 'downloading' until the app restarts.
          _updateStatus(ModelInfo(
            status: ModelStatus.missing,
            displayName: ModelConfig.modelNameForTier(tier),
            tier: tier,
          ));
          return;
        }

        final int fileSize = await partialFile.length();
        // No tolerance: a body one byte short is an incomplete transfer, not a
        // verified file. Keeping the prefix lets the next attempt resume.
        if (receivedBytes != totalBytes || fileSize != expectedSize) {
          throw Exception(
            'Download incomplete: $receivedBytes of $totalBytes bytes '
            '(file is $fileSize, expected $expectedSize)',
          );
        }
        if (fileSize < 1000000) {
          throw Exception(
            'Downloaded file is too small - download may have failed',
          );
        }

        await partialFile.rename(modelFile.path);
        // Every finished download is hashed before it is ever loaded, whether
        // the bytes came from one request or a resumed transfer.
        if (!await _verifyDownloaded(tier, modelFile)) {
          return;
        }
        await _loadModel(tier: tier);
        return;
      }

      throw Exception(
        'The server did not provide a usable resume or full download',
      );
    } catch (e) {
      if (_downloadCanceled) {
        // Closing the connection raises an error; that is still a cancel.
        _updateStatus(ModelInfo(
          status: ModelStatus.missing,
          displayName: ModelConfig.modelNameForTier(tier),
          tier: tier,
        ));
        return;
      }
      _updateStatus(ModelInfo(
        status: ModelStatus.error,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 0.0,
        errorMessage: e.toString(),
        tier: tier,
      ));
      rethrow;
    }
  }

  /// Start offset of `bytes <start>-<end>/<total>`, or null when absent or
  /// malformed. Only the start matters: the received length is checked against
  /// the catalog before anything is renamed.
  static int? _contentRangeStart(String? value) {
    if (value == null) return null;
    final RegExpMatch? match =
        RegExp(r'^\s*bytes\s+(\d+)-(\d+)/(\d+|\*)\s*$').firstMatch(value);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  /// Hashes [file] against the catalog digest.
  ///
  /// On a mismatch the file is deleted and the status becomes [corrupted], so
  /// corrupt bytes are never handed to the native loader. On a match a sidecar
  /// marker is written for the startup trust check.
  Future<bool> _verifyDownloaded(ModelTier tier, File file) async {
    final String expected = _integrity.sha256ForTier(tier);
    final String actual = await _hashFile(file);
    if (actual != expected) {
      await ModelIntegrity.deleteFileAndMarker(file);
      _updateStatus(ModelInfo(
        status: ModelStatus.corrupted,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 1.0,
        errorMessage:
            'The downloaded model failed its checksum and was deleted. '
            'Download it again.',
        tier: tier,
      ));
      return false;
    }

    await ModelIntegrity.writeMarker(
      file,
      tierName: tier.name,
      size: await file.length(),
      sha256Hex: actual,
    );
    return true;
  }

  /// True when [tier] has an installed file whose size is exactly the catalog
  /// size. Such a file can be verified in place instead of downloading it
  /// again; a wrong-size file cannot, because the check could never match.
  @override
  Future<bool> canVerifyModel(ModelTier tier) async {
    final modelPath = await ModelConfig.modelPathForTier(tier);
    final modelFile = File(modelPath);
    try {
      if (!await modelFile.exists()) return false;
      return await modelFile.length() == _integrity.sizeForTier(tier);
    } on FileSystemException {
      return false;
    }
  }

  /// Hashes an already-installed [tier] file against the catalog digest.
  ///
  /// This is the one-time escape hatch for the [ModelStatus.unverified] state:
  /// a file can be present and exactly the right size yet still have no marker.
  /// Hashing it in chunks decides whether those bytes are the catalog bytes.
  ///
  /// On a match a marker is written and the model is loaded. On a mismatch the
  /// file and its marker are deleted and the status becomes
  /// [ModelStatus.corrupted]. [cancelVerification] during the hash leaves the
  /// file untouched with no marker and returns false.
  ///
  /// [onProgress] receives the cumulative bytes hashed and the catalog size.
  @override
  Future<bool> verifyExistingModel({
    ModelTier tier = ModelTier.standard,
    void Function(int bytesHashed, int totalBytes)? onProgress,
  }) async {
    if (isGenerating) {
      // Hashing the file the live model is reading would compete with the
      // answer for the same bytes. Refuse without changing the status.
      return false;
    }
    _verifyCanceled = false;
    _info = _info.copyWith(tier: tier);
    final modelPath = await ModelConfig.modelPathForTier(tier);
    final modelFile = File(modelPath);
    final expectedSize = _integrity.sizeForTier(tier);
    final expectedSha256 = _integrity.sha256ForTier(tier);

    // The action is only offered for an exact-size file, but guard here too so
    // a direct call cannot spend minutes hashing a file that cannot match.
    if (!await modelFile.exists() || await modelFile.length() != expectedSize) {
      return false;
    }

    // Keep the user-facing trust reason while the hash runs, so cancelling
    // returns to the same unverified state instead of inventing a new error.
    final String pendingReason = _info.status == ModelStatus.unverified
        ? (_info.errorMessage ?? '')
        : 'The installed ${ModelConfig.modelNameForTier(tier)} model has not '
            'been verified yet.';

    void publishProgress(int bytesHashed) {
      _updateStatus(ModelInfo(
        status: ModelStatus.unverified,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: expectedSize == 0
            ? 1.0
            : (bytesHashed / expectedSize).clamp(0.0, 1.0),
        errorMessage: pendingReason,
        tier: tier,
      ));
    }

    publishProgress(0);

    final String actual;
    try {
      actual = await _hashFile(
        modelFile,
        onProgress: (int bytesHashed) {
          publishProgress(bytesHashed);
          onProgress?.call(bytesHashed, expectedSize);
        },
        shouldCancel: () => _verifyCanceled,
      );
    } on ModelIntegrityCancelled {
      // The bytes on disk are unchanged and no marker was written.
      _updateStatus(ModelInfo(
        status: ModelStatus.unverified,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 0.0,
        errorMessage: pendingReason,
        tier: tier,
      ));
      return false;
    } catch (e) {
      // A read failure is neither a cancellation nor a corruption finding: the
      // bytes may still be good. Surface the real reason instead of leaving
      // the UI on a stale "unverified" (which also offers Verify again) or
      // letting the screen mislabel it as a memory problem.
      _updateStatus(ModelInfo(
        status: ModelStatus.error,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 0.0,
        errorMessage:
            'The installed model could not be read while verifying it: $e',
        tier: tier,
      ));
      return false;
    }

    if (actual != expectedSha256) {
      await ModelIntegrity.deleteFileAndMarker(modelFile);
      _updateStatus(ModelInfo(
        status: ModelStatus.corrupted,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 1.0,
        errorMessage:
            'The installed model failed its checksum and was deleted. '
            'Download it again.',
        tier: tier,
      ));
      return false;
    }

    await ModelIntegrity.writeMarker(
      modelFile,
      tierName: tier.name,
      size: expectedSize,
      sha256Hex: actual,
    );
    await _loadModel(tier: tier);
    return true;
  }

  /// Stops an in-flight [verifyExistingModel] between chunks.
  @override
  void cancelVerification() {
    _verifyCanceled = true;
  }

  @override
  Future<void> cancelDownload() async {
    _downloadCanceled = true;
    final signal = _cancelSignal;
    if (signal != null && !signal.isCompleted) signal.complete();
    _activeClient?.close(force: true);
    try {
      final partial = File(_partialModelPath);
      if (await partial.exists()) {
        await partial.delete();
      }
    } catch (_) {
      // Best-effort cleanup; non-critical.
    }
  }

  /// Queues a native load. Duplicate requests for the same tier join the
  /// in-flight load, and every request waits for its predecessor to finish so
  /// two backends are never initialized at the same time.
  Future<void> _loadModel({ModelTier tier = ModelTier.standard, int? contextSize}) {
    final pending = _pendingLoads[tier];
    if (pending != null) return pending;

    final future = _enqueueLoad(
      () => _loadModelNow(tier: tier, contextSize: contextSize),
    );
    _pendingLoads[tier] = future;
    loading.value = true;
    void clear() {
      if (identical(_pendingLoads[tier], future)) {
        _pendingLoads.remove(tier);
      }
      loading.value = _pendingLoads.isNotEmpty;
    }

    future.then<void>((_) => clear(), onError: (Object _, StackTrace __) => clear());
    return future;
  }

  Future<void> _enqueueLoad(Future<void> Function() task) {
    final previous = _loadQueue;
    final gate = Completer<void>();
    _loadQueue = gate.future;
    return previous.then((_) async {
      try {
        await task();
      } finally {
        // Release the next queued load even when this one failed.
        gate.complete();
      }
    });
  }

  Future<void> _logDeviceInfo() async {
    final deviceInfo = await DeviceInfo.detect();
    logDebug('[ModelManager] Device RAM: ${deviceInfo.ramMB}MB, '
        'Free storage: ${deviceInfo.freeStorageMB}MB');
  }

  Future<void> _loadModelNow({ModelTier tier = ModelTier.standard, int? contextSize}) async {
    try {
      final modelPath = await ModelConfig.modelPathForTier(tier);
      logDebug('[ModelManager] Attempting to load model from: $modelPath');
      final file = File(modelPath);
      logDebug('[ModelManager] File exists: ${await file.exists()}');
      if (await file.exists()) {
        logDebug('[ModelManager] File size: ${await file.length()} bytes');
      }

      // Diagnostic only. Spawning `df` must never delay a model load, so this
      // is logged on a side task rather than awaited.
      unawaited(_logDeviceInfo());

      final real = _createService(
        modelPath,
        contextSize ?? ModelConfig.contextSizeForTier(tier),
        tier,
      );
      await real.initialize();
      // Only now that the replacement is live may the previous service be
      // released. A throwing initialize() leaves the old service untouched.
      final previous = _service;
      _service = real;
      _loadedTier = tier;
      previous.dispose();

      logDebug('[ModelManager] Model loaded successfully');
      _updateStatus(ModelInfo(
        status: ModelStatus.ready,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 1.0,
        tier: tier,
      ));
    } catch (e) {
      // A failed replacement must not destroy a model that is still working.
      // With nothing loaded, drop back to the service that refuses to generate.
      if (_loadedTier == null) {
        _service.dispose();
        _service = const _UnavailableLLMService();
      }

      if (contextSize == null && ModelConfig.contextSizeForTier(tier) > 512) {
        logDebug('[ModelManager] Failed with contextSize=${ModelConfig.contextSizeForTier(tier)}, retrying with 512...');
        try {
          await _loadModelNow(tier: tier, contextSize: 512);
          return;
        } catch (_) {
        }
      }

      logDebug('[ModelManager] Failed to load model: $e');
      logDebug('[ModelManager] Stack trace: ${StackTrace.current}');
      final activeTier = _loadedTier;
      if (activeTier != null) {
        // Keep the working model as the active one and surface the failure
        // through the existing error field.
        _updateStatus(ModelInfo(
          status: ModelStatus.ready,
          displayName: ModelConfig.modelNameForTier(activeTier),
          progress: 1.0,
          errorMessage: e.toString(),
          tier: activeTier,
        ));
      } else {
        _updateStatus(ModelInfo(
          status: ModelStatus.loadFailed,
          displayName: ModelConfig.modelNameForTier(tier),
          errorMessage: e.toString(),
          tier: tier,
        ));
      }
      rethrow;
    }
  }

  /// Test-only entry point that loads a model tier without the on-disk size
  /// verification performed by [initialize]. Production code never calls it.
  @visibleForTesting
  Future<void> loadModelForTesting({ModelTier tier = ModelTier.standard}) {
    return _loadModel(tier: tier);
  }

  Future<String> generateResponse(String input) async {
    return _service.generateResponse(input);
  }

  Stream<String> generateStream(String prompt) async* {
    _activeGenerations++;
    try {
      yield* _service.generateStream(prompt);
    } finally {
      _activeGenerations--;
    }
  }

  void cancelGeneration() {
    _service.cancel();
  }

  Future<bool> reloadModel({ModelTier tier = ModelTier.standard}) async {
    if (isGenerating) {
      // A reload disposes and rebuilds the service that is answering.
      return false;
    }
    // The previous service stays live until _loadModel swaps in the new one.
    if (await _modelAvailable(tier)) {
      try {
        await _loadModel(tier: tier);
      } catch (e) {
        logDebug('[ModelManager] Model reload failed: $e');
      }
    } else if (_loadedTier == null) {
      final reason = await _untrustedReason(tier) ??
          await _untrustedReason(ModelTier.lite);
      _updateStatus(ModelInfo(
        status: reason == null ? ModelStatus.missing : ModelStatus.unverified,
        errorMessage: reason,
        tier: tier,
      ));
    } else {
      // A missing file for the requested tier must not mark the model that is
      // still serving answers as unavailable.
      final active = _loadedTier!;
      _updateStatus(ModelInfo(
        status: ModelStatus.ready,
        displayName: ModelConfig.modelNameForTier(active),
        progress: 1.0,
        errorMessage: 'Model file for ${tier.name} is missing',
        tier: active,
      ));
    }
    // Only claim success when the requested tier is the one now loaded.
    return _loadedTier == tier && _info.isReady;
  }

  Future<void> deleteModel(ModelTier tier) async {
    if (isGenerating) {
      throw const ModelBusyException('A model delete');
    }
    // The live service must never be disposed while it can still answer.
    // Deleting its file would also leave the backend pointing at a missing
    // model, so refuse before touching the service or the filesystem.
    if (_loadedTier == tier) {
      throw ActiveModelDeletionRefused(tier);
    }

    final modelPath = await ModelConfig.modelPathForTier(tier);
    // Marker first: if the marker survives a failed delete, a later same-size
    // file at this path would be trusted without hashing.
    final List<String> paths = <String>[
      ModelIntegrity.markerPathFor(modelPath),
      modelPath,
      '$modelPath.part',
    ];

    final List<String> failures = <String>[];
    for (final String path in paths) {
      try {
        if (await File(path).exists()) {
          await _deleteFile(path);
        }
      } catch (e) {
        failures.add('$path ($e)');
      }
    }

    if (failures.isNotEmpty) {
      throw ModelDeletionFailed(tier, failures);
    }
  }

  Future<void> cleanup() async {
    try {
      final dir = Directory(_modelDirPath);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            if (name.endsWith('.part')) {
              await entity.delete();
            }
          }
        }
      }
    } catch (e) {
      logDebug('[ModelManager] Cleanup error: $e');
    }
  }

  void _updateStatus(ModelInfo info) {
    _info = info;
    if (!_statusController.isClosed) {
      _statusController.add(info);
    }
  }
}