import 'dart:io';

import 'package:test/test.dart';

/// Source-shape guards for invariants that the Dart test host cannot execute.
///
/// No native toolchain or llama.cpp checkout is available here, so these tests
/// are **not** evidence that the native library builds or runs. They only fail
/// when the reviewed C++/Dart source loses a property that was deliberately
/// added: handle leases, the extracted release state machine, the per-handle
/// generation gate, the bounded queue, deep-copied grammar parameters, deferred
/// stream start, and exception-safe allocation cleanup.
///
/// The concurrency behaviour behind `handle_registry.h`,
/// `generation_gate.h` and `backend_lifetime.h` is compiled and executed by the
/// host tests in `test/native/`. Those are host evidence, not Android
/// validation.
void main() {
  late String cpp;
  late String header;
  late String registry;
  late String gate;
  late String streamBuffer;
  late String base;
  late String bindings;

  String read(String path) =>
      File(path).readAsStringSync().replaceAll('\r\n', '\n');

  setUpAll(() {
    cpp = read('android/src/main/cpp/llamafu.cpp');
    header = read('android/src/main/cpp/llamafu.h');
    registry = read('android/src/main/cpp/handle_registry.h');
    gate = read('android/src/main/cpp/generation_gate.h');
    streamBuffer = read('android/src/main/cpp/stream_buffer.h');
    base = read('lib/src/llamafu_base.dart');
    bindings = read('lib/src/llamafu_bindings.dart');
  });

  test('every exported handle function leases before dereferencing', () {
    final RegExp definition = RegExp(
      r'^[ \t]*(?:LlamafuError|void|bool|int32_t|size_t|float|double|int64_t|'
      r'LlamafuToken|const char\s*\*|char\s*\*|LlamafuSampler|LlamafuBatch|'
      r'LlamafuLoraAdapter|LlamafuGrammarSampler|LlamafuMemory)\s+'
      r'(llamafu_[A-Za-z0-9_]+)\s*\(',
      multiLine: true,
    );

    // Release owns the registry transition itself; the wrappers only forward to
    // it. `llamafu_complete` is not excluded: its lease simply appears after
    // parameter validation but before its first dereference.
    const Set<String> releaseFunctions = <String>{
      'llamafu_free_checked_ex',
      'llamafu_free_checked',
      'llamafu_free',
    };

    final Set<String> checked = <String>{};
    for (final RegExpMatch match in definition.allMatches(cpp)) {
      final String name = match.group(1)!;
      final int brace = cpp.indexOf('{', match.start);
      if (brace < 0) {
        fail('$name has no body');
      }
      final String signature = cpp.substring(match.start, brace);
      if (!signature.contains('Llamafu llamafu')) {
        continue;
      }
      if (releaseFunctions.contains(name)) {
        continue;
      }

      // Top-level definitions end at the next closing brace in column 0.
      final int end = cpp.indexOf(RegExp(r'^\}', multiLine: true), brace);
      if (end < 0) {
        fail('$name has no closing brace');
      }
      final String body = cpp.substring(brace, end);
      final int lease = body.indexOf('HandleLease lease(llamafu)');
      final int dereference = body.indexOf('llamafu->');

      if (dereference >= 0) {
        expect(lease, isNonNegative,
            reason: '$name dereferences an unleased handle');
        expect(lease, lessThan(dereference),
            reason: '$name dereferences llamafu before leasing it');
      }
      checked.add(name);
    }

    // Guard against a silent regex failure: the audit covered far more than a
    // handful of functions.
    expect(checked.length, greaterThan(100));
    expect(checked, contains('llamafu_kv_cache_clear'));
    expect(checked, contains('llamafu_state_get_size'));
    expect(checked, contains('llamafu_read_stream_token'));
  });

  test('the stream queue bounds both pieces and payload bytes', () {
    // The limits are declared once in the public header and enforced by the
    // production credit-window buffer, not by an ad-hoc check in the worker.
    expect(header, contains('#define LLAMAFU_STREAM_CREDIT_WINDOW 64'));
    expect(header,
        contains('#define LLAMAFU_STREAM_MAX_QUEUED_TOKENS 4096'));
    expect(header,
        contains('#define LLAMAFU_STREAM_MAX_QUEUED_BYTES (1024u * 1024u)'));
    expect(header,
        contains('#define LLAMAFU_STREAM_CREDIT_WAIT_TIMEOUT_MS 30000'));

    expect(streamBuffer, contains('struct StreamBufferLimits'));
    expect(streamBuffer, contains('size_t credit_window;'));
    expect(streamBuffer, contains('size_t max_items;'));
    expect(streamBuffer, contains('size_t max_bytes;'));

    // A single piece larger than the byte cap is refused immediately: waiting
    // for a credit can never make it fit.
    expect(streamBuffer, contains('piece_bytes > limits_.max_bytes'));
    expect(streamBuffer, contains('StreamPushResult::overflow'));

    // The producer blocks while any of the three bounds is reached and only
    // enqueues after re-checking all of them under the same mutex.
    expect(streamBuffer,
        contains('tokens_.size() < limits_.credit_window'));
    expect(streamBuffer, contains('tokens_.size() < limits_.max_items'));
    expect(streamBuffer,
        contains('queued_bytes_ + piece_bytes <= limits_.max_bytes'));
    expect(streamBuffer, contains('cv_.wait_for('));
    expect(streamBuffer, contains('StreamPushResult::stalled'));
    expect(streamBuffer, contains('StreamPushResult::cancelled'));

    // llamafu.cpp must construct the buffer with the header constants and pass
    // the cancellation/close flags plus the bounded wait timeout.
    expect(cpp, contains('stream_state(StreamBufferLimits{'));
    expect(cpp, contains('LLAMAFU_STREAM_CREDIT_WINDOW,'));
    expect(cpp, contains('LLAMAFU_STREAM_MAX_QUEUED_TOKENS,'));
    expect(cpp, contains('LLAMAFU_STREAM_MAX_QUEUED_BYTES})'));

    final int start = cpp.indexOf('static StreamPushResult push_stream_token');
    expect(start, isNonNegative);
    final String body = cpp.substring(start, cpp.indexOf('\n}', start));
    expect(body, contains('stream_state.push('));
    expect(body, contains('stream_cancel_requested'));
    expect(body, contains('stream_closing'));
    expect(body, contains('LLAMAFU_STREAM_CREDIT_WAIT_TIMEOUT_MS'));
  });

  test('a worker exit always publishes completion and clears stream_active',
      () {
    final int start = cpp.indexOf('static void finish_stream');
    expect(start, isNonNegative);
    final String body = cpp.substring(start, cpp.indexOf('\n}', start));
    expect(body, contains('stream_active.store(false'));
    // Completion is published by the buffer itself, independently of the
    // credit window, so a full queue can never swallow the terminal state.
    expect(body, contains('stream_state.complete('));

    expect(streamBuffer, contains('void complete(int error_code)'));
    expect(streamBuffer, contains('completed_ = true;'));
    expect(streamBuffer, contains('error_ = error_code != 0;'));
    expect(streamBuffer, contains('error_code_ = error_code;'));

    // The worker body must catch every exception and still publish a terminal
    // state. The catch is the last statement before the lambda closes.
    expect(
      cpp,
      contains('} catch (...) {\n'
          '                finish_stream(llamafu, LLAMAFU_ERROR_UNKNOWN);'),
    );
  });

  test('grammar parameters are deep-copied for the stream worker', () {
    expect(cpp, contains('params_copy->grammar_str ='));
    expect(cpp, contains('strdup(params->grammar_str)'));
    expect(cpp, contains('params_copy->grammar_root ='));
    expect(cpp, contains('strdup(params->grammar_root)'));

    // One call in the blocking completion path, one in the worker path.
    final int calls = RegExp(r'add_grammar_sampler\(').allMatches(cpp).length;
    expect(calls, greaterThanOrEqualTo(3),
        reason: 'definition plus blocking and streaming call sites');
  });

  test('grammar is inserted before the terminal sampler selector', () {
    // The filter-only builder must not select a token itself.
    final int buildStart =
        cpp.indexOf('static llama_sampler* build_sampler_chain');
    final int buildEnd = cpp.indexOf('\n}', buildStart);
    expect(buildStart, isNonNegative);
    final String buildBody = cpp.substring(buildStart, buildEnd);
    expect(buildBody, isNot(contains('llama_sampler_init_greedy')));
    expect(buildBody, isNot(contains('llama_sampler_init_dist')));

    // The terminal selector lives in its own helper.
    final int finalStart = cpp.indexOf('static LlamafuError add_final_sampler');
    final int finalEnd = cpp.indexOf('\n}', finalStart);
    expect(finalStart, isNonNegative);
    final String finalBody = cpp.substring(finalStart, finalEnd);
    expect(finalBody, contains('llama_sampler_init_greedy'));
    expect(finalBody, contains('llama_sampler_init_dist'));
    expect(finalBody, contains('llama_sampler_chain_add'));

    // Every generation path must add grammar before the selector.
    for (final String marker in <String>[
      'params->grammar_str, params->grammar_root',
      'params_copy->grammar_str,',
    ]) {
      final int grammarCall = cpp.indexOf(marker);
      expect(grammarCall, isNonNegative);
      final int finalCall =
          cpp.indexOf('add_final_sampler(', grammarCall);
      expect(finalCall, isNonNegative,
          reason: 'grammar call site must also add a final sampler');
    }
  });

  test('a busy start is refused before any blocking join', () {
    final int start = cpp.indexOf('static LlamafuError complete_stream_impl');
    expect(start, isNonNegative);
    final int end = cpp.indexOf('\n}', start);
    final String body = cpp.substring(start, end);

    final int busy = body.indexOf('LLAMAFU_ERROR_STREAM_BUSY');
    final int join = body.indexOf('join_stream_worker_locked');
    expect(busy, isNonNegative);
    expect(join, isNonNegative);
    expect(busy, lessThan(join),
        reason: 'checking stream_active before joining prevents a long block');
  });

  test('release delegates to the extracted registry and quarantines shells',
      () {
    // The state machine is host-testable: llamafu.cpp must not keep a second
    // inline copy that could drift from handle_registry.h.
    expect(cpp, contains('handle_registry().claim(handle)'));
    expect(cpp, contains('handle_registry().wait_quiescent(handle)'));
    expect(cpp, contains('handle_registry().acquire_lease(handle)'));
    expect(cpp, isNot(contains('std::unordered_map<Llamafu, HandleEntry>')));

    expect(registry, contains('enum class HandleState'));
    expect(registry, contains('enum class ClaimResult'));
    expect(registry, contains('busy,'));
    expect(registry, contains('already_released'));
    expect(registry, contains('in_progress'));
    expect(registry, contains('release_wait_timeout_ms_'));
    expect(registry, contains('quiesce_timeout_ms_'));

    // The waiter timeout must exceed the quiescence timeout so a concurrent
    // release can observe the owner's final decision instead of guessing.
    expect(header,
        contains('#define LLAMAFU_RELEASE_QUIESCE_TIMEOUT_MS 5000'));
    expect(header,
        contains('#define LLAMAFU_RELEASE_WAIT_TIMEOUT_MS 10000'));
    expect(header, contains('LLAMAFU_RELEASE_BUSY = 6'));

    final int start = cpp.indexOf('LlamafuError llamafu_free_checked_ex');
    expect(start, isNonNegative);
    final int end = cpp.indexOf('\n}', start);
    final String body = cpp.substring(start, end);

    // The shell must be marked released and never deleted: deleting it would
    // let the allocator reuse the address while a stale pointer still exists.
    expect(body, contains('mark_handle(llamafu, HandleState::released)'));
    expect(body, isNot(contains('delete llamafu')));
    expect(body, isNot(contains('free(llamafu)')));

    // A wait timeout restores live for a safe retry; a teardown failure is
    // consumed. Neither path reports the handle as released.
    expect(body, contains('restore_handle_live(llamafu)'));
    expect(body, contains('HandleState::consumed'));
    expect(body, contains('ClaimResult::busy'));
  });

  test('one generation token protects the shared context', () {
    expect(gate, contains('enum class GenerationOwner'));
    expect(gate, contains('try_acquire'));
    expect(gate, contains('struct Token'));
    expect(gate, contains('uint64_t ticket;'));
    expect(gate, contains('bool release(uint64_t ticket)'));
    expect(gate, contains('compare_exchange_weak'));
    expect(gate, contains('compare_exchange_strong'));
    expect(gate, contains('std::atomic<uint64_t> word_'));

    // The ticket must carry a generation counter so two acquisitions by the
    // same owner type cannot be confused. Releasing preserves the counter.
    expect(gate, contains('kOwnerShift = 8'));
    expect(gate, contains('kOwnerMask'));
    expect(gate, contains('const uint64_t free_word = ticket & ~kOwnerMask;'));

    // The token is acquired by the start call and released by the worker, so
    // the helper must not require the releasing thread to be the acquiring one.
    expect(cpp, contains('GenerationLock generation(llamafu, '
        'GenerationOwner::completion)'));
    expect(cpp, contains('GenerationLock generation(llamafu, '
        'GenerationOwner::stream)'));
    expect(cpp, contains('GenerationOwnership generation_ownership('));
    expect(cpp, contains('generation_ticket'));
    expect(cpp, contains('generation.ticket()'));

    // Every blocking inference entry point that decodes into the context takes
    // the token. Counting guards against one path silently losing its guard.
    final int completionLocks =
        RegExp(r'GenerationLock generation\(llamafu, GenerationOwner::completion\)')
            .allMatches(cpp)
            .length;
    expect(completionLocks, greaterThanOrEqualTo(5),
        reason: 'complete, generate_text, embeddings, benchmark and decode');

    for (final String function in <String>[
      'LlamafuError llamafu_complete(',
      'LlamafuError llamafu_generate_text(',
      'LlamafuError llamafu_get_embeddings(',
      'LlamafuError llamafu_bench_model(',
      'LlamafuError llamafu_decode(',
    ]) {
      final int start = cpp.indexOf(function);
      expect(start, isNonNegative, reason: '$function not found');
      final int brace = cpp.indexOf('{', start);
      final int end = cpp.indexOf(RegExp(r'^\}', multiLine: true), brace);
      final String body = cpp.substring(brace, end);
      expect(body, contains('GenerationLock generation(llamafu,'),
          reason: '$function does not take the generation token');
      expect(body, contains('generation_conflict_error(generation.conflict())'),
          reason: '$function does not reject a conflicting owner');
    }

    // The distinct statuses exist so callers can tell which operation owns the
    // context. A missing token must never fall back to a generic error.
    expect(header, contains('LLAMAFU_ERROR_STREAM_BUSY = -43'));
    expect(header, contains('LLAMAFU_ERROR_COMPLETION_BUSY = -44'));
    expect(cpp, contains('generation_conflict_error'));
    expect(cpp, contains('LLAMAFU_ERROR_COMPLETION_BUSY'));
    expect(bindings, contains('LLAMAFU_ERROR_COMPLETION_BUSY = -44'));
  });

  test('blocking completion frees its sampler on every return path', () {
    final int start = cpp.indexOf('LlamafuError llamafu_complete(');
    expect(start, isNonNegative);
    final int brace = cpp.indexOf('{', start);
    final int end = cpp.indexOf(RegExp(r'^\}', multiLine: true), brace);
    final String body = cpp.substring(brace, end);

    final int raii = body.indexOf('std::unique_ptr<llama_sampler');
    expect(raii, isNonNegative, reason: 'sampler is not owned by RAII');
    expect(body, contains('sampler.get()'));
    expect(body, isNot(contains('llama_sampler_free(smpl)')),
        reason: 'raw frees would double-free with the RAII owner');
    expect(body, contains('result.data(), result.length()'));
    expect(body, contains("output[result.length()] = '\\0'"));
    expect(body, isNot(contains('strcpy(')));
  });

  test('the removed default sampler is not silently reintroduced', () {
    expect(cpp, isNot(contains('default_sampler')));
    expect(header, isNot(contains('default_sampler')));
    expect(cpp, contains('llamafu->samplers.clear()'));
  });

  test('stream start is deferred until the first listener', () {
    final int listen = base.indexOf('onListen: () {');
    final int enqueue = base.indexOf('void _enqueueStreamStart(');
    expect(listen, isNonNegative,
        reason: 'completeStream must create its controller with onListen');
    expect(enqueue, isNonNegative);
    expect(listen, lessThan(enqueue));

    // The controller must not start native work at creation time: the native
    // start call belongs to the listener path only.
    final int completeStream = base.indexOf('Stream<String> completeStream(');
    expect(completeStream, isNonNegative);
    final int controller = base.indexOf('StreamController<String>(',
        completeStream);
    expect(controller, isNonNegative);
    final String beforeListen =
        base.substring(controller, base.indexOf('onListen:', controller));
    expect(beforeListen, isNot(contains('_runStreamWhenReady(')));
    expect(beforeListen, isNot(contains('llamafuCompleteStreamEx(')));

    // A cancel before the first token or before the queued start runs must
    // leave the native library untouched.
    expect(base, contains('epoch != _generationEpoch'));
    expect(base, contains('unawaited(controller.close())'));
  });

  test('complete cleans up allocations on failure and success', () {
    final int start = base.indexOf('Future<String> complete(');
    expect(start, isNonNegative);
    final int end = base.indexOf('Stream<String> completeStream(', start);
    expect(end, isNonNegative);
    final String body = base.substring(start, end);

    expect(body, contains('} finally {'));
    expect(body, contains('malloc.free(params)'));
    expect(body, contains('malloc.free(promptPtr)'));
    expect(body, contains('malloc.free(outResult)'));
    expect(body, contains('resultPtr.address != 0'),
        reason: 'a zero-address Pointer is not a Dart null');
    expect(body, contains('llamafuFreeString'));
  });

  test('release has no older-library missing-symbol fallback', () {
    final int start = base.indexOf('void _releaseNative(');
    expect(start, isNonNegative);
    final int end = base.indexOf('\n  }', start);
    final String body = base.substring(start, end);

    expect(body, contains('llamafuFreeCheckedEx'));
    // The legacy void release must never be used as a fallback: it cannot
    // report whether the handle was retained or consumed.
    expect(body, isNot(contains('llamafuFree(')));
    expect(body, contains('finally {'));

    expect(bindings, contains('llamafu_free_checked_ex'));
    expect(bindings, contains('There is intentionally no'));
    expect(bindings, contains('mandatory'));
  });

  test('one pinned llama.cpp checkout serves Gradle, CMake and CI', () {
    // The pin is the single source of truth: a repository-root checkout shared
    // by the Android/Gradle build, the desktop CMake build and CI.
    final String pin = read('../../llama.cpp.pin').trim();
    expect(RegExp(r'^[0-9a-f]{40}$').hasMatch(pin), isTrue,
        reason: 'llama.cpp.pin must contain one 40-character commit hash');

    final String androidCmake = read('android/src/main/cpp/CMakeLists.txt');
    final String desktopCmake = read('CMakeLists.txt');
    final String workflow = read('../../.github/workflows/build-apk.yml');

    expect(androidCmake, contains('llama.cpp.pin'));
    expect(desktopCmake, contains('llama.cpp.pin'));
    expect(workflow, contains('llama.cpp.pin'));
    expect(workflow, isNot(contains('LLAMA_COMMIT="b96b82')));

    // Android uses the same CMake version Gradle requests and an explicit
    // C++17 standard.
    expect(androidCmake, contains('cmake_minimum_required(VERSION 3.22.1)'));
    expect(androidCmake, contains('set(CMAKE_CXX_STANDARD 17)'));
    expect(androidCmake, contains('set(CMAKE_CXX_STANDARD_REQUIRED ON)'));

    // No configure-time network access and no dead submodule instruction.
    // Comments may explain that the checkout is not a submodule; the actual
    // commands must be absent.
    expect(androidCmake, isNot(contains('git submodule update')));
    expect(androidCmake, isNot(contains('git submodule add')));
    expect(desktopCmake, isNot(contains('submodule update')));
    expect(desktopCmake, isNot(contains('find_package(Git')));

    // Both builds resolve the same repository-root checkout by default and
    // fail with an actionable message when it is missing.
    expect(androidCmake,
        contains(r'${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../llama.cpp'));
    expect(desktopCmake,
        contains(r'${CMAKE_CURRENT_SOURCE_DIR}/../../llama.cpp'));
    expect(androidCmake, contains('tools/mtmd/models/qwen3vl.cpp'));
    expect(desktopCmake, contains(r'${LLAMA_CPP_DIR}/tools/mtmd/mtmd.cpp'));

    // The host smoke-test executable must not be built into the Android APK.
    expect(androidCmake, contains('if(NOT ANDROID)'));
  });
}
