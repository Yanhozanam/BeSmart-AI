import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/download_controller.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/download_fake.dart';

void main() {
  late FakeDownloadApi api;
  late DownloadController controller;

  setUp(() {
    api = FakeDownloadApi();
  });

  tearDown(() {
    controller.dispose();
    api.dispose();
  });

  DownloadController build({
    Future<int?> Function(ModelTier tier)? partialSize,
    DateTime Function()? clock,
  }) {
    controller = DownloadController(
      manager: api,
      partialSize: partialSize,
      clock: clock,
    );
    return controller;
  }

  test('a ready model marks ready and the signal fires once', () async {
    api
      ..info = const ModelInfo(status: ModelStatus.ready, tier: ModelTier.lite)
      ..isReady = true
      ..activeTier = ModelTier.lite;
    build();

    await controller.start();

    expect(controller.state.isReady, isTrue);
    expect(controller.consumeReady(), isTrue);
    expect(controller.consumeReady(), isFalse);
    expect(api.downloadCalls, 0);
  });

  test('a partial file seeds progress before the transfer starts', () async {
    api.info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite);
    api.downloadGate = Completer<void>();
    final total = ModelConfig.expectedSizeBytesForTier(ModelTier.lite);
    build(partialSize: (tier) async => 100);

    final starting = controller.start();
    await pumpEventQueue();

    expect(api.downloadCalls, 1);
    expect(api.lastDownloadTier, ModelTier.lite);
    expect(controller.state.isDownloading, isTrue);
    expect(controller.state.received, 100);
    expect(controller.state.progress, closeTo(100 / total, 0.000001));

    api.downloadGate!.complete();
    await starting;
  });

  test('progress computes speed and ETA after a one-second window', () async {
    api.info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite);
    api.downloadGate = Completer<void>();
    var now = DateTime(2026, 1, 1, 12);
    build(
      partialSize: (tier) async => null,
      clock: () => now,
    );

    final starting = controller.start();
    await pumpEventQueue();

    api.onProgress!(0.1, 100, 1000);
    now = now.add(const Duration(seconds: 1));
    api.onProgress!(0.3, 300, 1000);

    expect(controller.state.received, 300);
    expect(controller.state.total, 1000);
    expect(controller.state.speedBytesPerSec, 200);
    expect(controller.state.etaSeconds, 4);

    api.downloadGate!.complete();
    await starting;
  });

  test('an unverified start shows the trust error and canVerify', () async {
    api
      ..info = const ModelInfo(
        status: ModelStatus.unverified,
        tier: ModelTier.lite,
        errorMessage: 'size mismatch',
      )
      ..canVerify = true;
    build();

    await controller.start();

    expect(controller.state.hasError, isTrue);
    expect(controller.state.isTrustError, isTrue);
    expect(controller.state.errorMessage, 'size mismatch');
    expect(controller.state.canVerify, isTrue);
    expect(api.downloadCalls, 0);
  });

  test('an error before completion is a download error, at 100% a load error',
      () async {
    api.info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite);
    api.downloadGate = Completer<void>();
    build(partialSize: (tier) async => null);

    final starting = controller.start();
    await pumpEventQueue();

    api.emit(const ModelInfo(
      status: ModelStatus.error,
      tier: ModelTier.lite,
      progress: 0.5,
      errorMessage: 'network lost',
    ));
    await pumpEventQueue();
    expect(controller.state.isLoadError, isFalse);
    expect(controller.state.errorKind, DownloadErrorKind.download);
    expect(controller.state.errorMessage, 'network lost');

    api.emit(const ModelInfo(
      status: ModelStatus.error,
      tier: ModelTier.lite,
      progress: 1.0,
      errorMessage: 'cannot load',
    ));
    await pumpEventQueue();
    expect(controller.state.isLoadError, isTrue);
    expect(controller.state.errorMessage, 'cannot load');

    api.downloadGate!.complete();
    await starting;
  });

  test('retry starts a second transfer after a failure', () async {
    api.info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite);
    api.downloadError = StateError('offline');
    build(partialSize: (tier) async => null);

    await controller.start();
    expect(controller.state.hasError, isTrue);
    expect(api.downloadCalls, 1);

    api.downloadError = null;
    await controller.retry();

    expect(api.downloadCalls, 2);
    expect(controller.state.isDownloading, isTrue);
  });

  test('cancel while downloading reports a download error', () async {
    api.info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite);
    api.downloadGate = Completer<void>();
    build(partialSize: (tier) async => null);

    final starting = controller.start();
    await pumpEventQueue();

    await controller.cancel();

    expect(api.cancelDownloadCalls, 1);
    expect(controller.state.hasError, isTrue);
    expect(controller.state.errorKind, DownloadErrorKind.download);
    expect(controller.state.errorMessage, 'Download cancelled by user.');

    api.downloadGate!.complete();
    await starting;
  });

  test('verification success becomes ready; failure keeps the trust error',
      () async {
    api
      ..info = const ModelInfo(
        status: ModelStatus.unverified,
        tier: ModelTier.lite,
        errorMessage: 'bad file',
      )
      ..canVerify = true
      ..verifyResult = true;
    build();
    await controller.start();

    // A successful verification makes the manager report ready.
    api.verifyGate = Completer<void>();
    final verifying = controller.verify();
    await pumpEventQueue();
    expect(controller.state.isVerifying, isTrue);
    api.emit(const ModelInfo(status: ModelStatus.ready, tier: ModelTier.lite));
    api.verifyGate!.complete();
    await verifying;

    expect(controller.state.isReady, isTrue);
    expect(controller.consumeReady(), isTrue);

    // A second controller starts from the unverified state again.
    api
      ..info = const ModelInfo(
        status: ModelStatus.unverified,
        tier: ModelTier.lite,
        errorMessage: 'still bad',
      )
      ..verifyResult = false;
    controller.dispose();
    build();
    await controller.start();
    await controller.verify();

    expect(controller.state.isTrustError, isTrue);
    expect(controller.state.errorMessage, 'still bad');
  });

  test('verification failure with an exception is a load error', () async {
    api
      ..info = const ModelInfo(
        status: ModelStatus.unverified,
        tier: ModelTier.lite,
        errorMessage: 'bad file',
      )
      ..verifyError = StateError('hash failed');
    build();
    await controller.start();

    await controller.verify();

    expect(controller.state.isLoadError, isTrue);
    expect(controller.state.errorMessage, contains('hash failed'));
  });
}
