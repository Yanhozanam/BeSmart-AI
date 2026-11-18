// Host regression test for the production stream backpressure buffer.
//
// This compiles and runs the exact StreamState used by llamafu.cpp without
// llama.cpp or an Android toolchain. It is host evidence only; it is not an
// Android build and not device validation.
//
// Build (MSVC):
//   cl /nologo /std:c++17 /EHsc stream_buffer_test.cpp
// Run:
//   stream_buffer_test.exe

#include "../../android/src/main/cpp/stream_buffer.h"

#include <atomic>
#include <cassert>
#include <chrono>
#include <cstdio>
#include <string>
#include <thread>
#include <vector>

namespace {

using Clock = std::chrono::steady_clock;

const StreamBufferLimits kSmall{4, 8, 1024};

// Polls a property with a bounded deadline. The producer can never exceed the
// credit window, so "outstanding == window" is a stable state, not a race.
template <typename Predicate>
bool eventually(Predicate predicate, int timeout_ms = 2000) {
    const auto deadline = Clock::now() + std::chrono::milliseconds(timeout_ms);
    while (Clock::now() < deadline) {
        if (predicate()) {
            return true;
        }
        std::this_thread::yield();
    }
    return predicate();
}

std::string piece(int index) {
    return "t" + std::to_string(index);
}

void push_then_read_roundtrip() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("hello", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.outstanding() == 1);

    std::string token;
    bool completed = false;
    int error_code = 0;
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(token == "hello");
    assert(!completed);
    assert(buffer.outstanding() == 0);
    assert(buffer.queued_bytes() == 0);

    // Reading an empty, unfinished buffer must not invent a token or a credit.
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::not_ready);
    assert(buffer.outstanding() == 0);
}

void producer_never_exceeds_the_credit_window() {
    constexpr int kPieces = 32;
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};
    std::atomic<bool> producer_done{false};

    std::thread producer([&] {
        for (int i = 0; i < kPieces; ++i) {
            const StreamPushResult result =
                buffer.push(piece(i), cancelled, closing, 0);
            assert(result == StreamPushResult::queued);
        }
        producer_done.store(true);
    });

    // The producer must stop exactly at the window and stay there.
    assert(eventually([&] { return buffer.outstanding() == 4; }));
    assert(!producer_done.load());
    assert(buffer.outstanding() == 4);

    // Drain in order. Every read returns one credit, so the producer advances
    // one piece at a time and never overtakes the consumer by more than four.
    for (int i = 0; i < kPieces; ++i) {
        std::string token;
        bool completed = false;
        int error_code = 0;
        assert(eventually([&] {
            return buffer.outstanding() > 0;
        }));
        assert(buffer.read(token, completed, error_code) ==
               StreamReadResult::token);
        assert(token == piece(i));
        assert(buffer.outstanding() <= 4);
    }
    producer.join();
    assert(producer_done.load());
    assert(buffer.outstanding() == 0);
}

void consumer_stops_and_producer_blocks() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};
    std::atomic<bool> producer_done{false};
    std::atomic<int> pushed{0};

    std::thread producer([&] {
        for (int i = 0; i < 8; ++i) {
            if (buffer.push(piece(i), cancelled, closing, 0) !=
                StreamPushResult::queued) {
                break;
            }
            ++pushed;
        }
        producer_done.store(true);
    });

    assert(eventually([&] { return buffer.outstanding() == 4; }));
    // Give the producer a chance to run past the window if the bound were
    // broken. It must remain blocked.
    (void)eventually([] { return false; }, 20);
    assert(!producer_done.load());
    assert(pushed.load() == 4);
    assert(buffer.outstanding() == 4);

    // A permanent cancellation must unblock it.
    cancelled.store(true);
    buffer.wake_all();
    producer.join();
    assert(producer_done.load());
}

void cancellation_wakes_a_blocked_producer() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};
    std::atomic<StreamPushResult> result{StreamPushResult::queued};

    for (int i = 0; i < 4; ++i) {
        assert(buffer.push(piece(i), cancelled, closing, 0) ==
               StreamPushResult::queued);
    }

    std::thread producer([&] {
        result.store(buffer.push("blocked", cancelled, closing, 0));
    });

    // The producer is blocked on a full window. Cancellation plus the wake must
    // deterministically release it.
    assert(eventually([&] { return buffer.outstanding() == 4; }));
    cancelled.store(true);
    buffer.wake_all();
    producer.join();

    assert(result.load() == StreamPushResult::cancelled);
    assert(buffer.outstanding() == 4);
}

void close_wakes_a_blocked_producer() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};
    std::atomic<StreamPushResult> result{StreamPushResult::queued};

    for (int i = 0; i < 4; ++i) {
        assert(buffer.push(piece(i), cancelled, closing, 0) ==
               StreamPushResult::queued);
    }

    std::thread producer([&] {
        result.store(buffer.push("blocked", cancelled, closing, 0));
    });

    assert(eventually([&] { return buffer.outstanding() == 4; }));
    closing.store(true);
    buffer.wake_all();
    producer.join();

    assert(result.load() == StreamPushResult::cancelled);
}

void stalled_consumer_is_reported() {
    StreamState buffer(StreamBufferLimits{1, 4, 128});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("first", cancelled, closing, 0) ==
           StreamPushResult::queued);

    const auto start = Clock::now();
    const StreamPushResult result =
        buffer.push("second", cancelled, closing, 10);
    const auto elapsed = Clock::now() - start;

    assert(result == StreamPushResult::stalled);
    // The wait is bounded by the requested timeout, not by machine speed.
    assert(elapsed >= std::chrono::milliseconds(5));
    assert(buffer.outstanding() == 1);

    // The timeout is not a cancellation: the queued piece is still readable and
    // the producer can retry after a credit is returned.
    std::string token;
    bool completed = false;
    int error_code = 0;
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(token == "first");
    assert(buffer.push("second", cancelled, closing, 10) ==
           StreamPushResult::queued);
}

void byte_limit_is_a_hard_bound() {
    // A large window so the byte cap is the active bound.
    StreamState buffer(StreamBufferLimits{100, 100, 8});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("abcd", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.push("efgh", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.queued_bytes() == 8);

    // A third piece may not exceed the byte bound; it waits, then reports a
    // stall rather than growing the buffer.
    assert(buffer.push("ij", cancelled, closing, 10) ==
           StreamPushResult::stalled);
    assert(buffer.queued_bytes() == 8);
    assert(buffer.outstanding() == 2);
}

void oversized_piece_is_rejected_without_waiting() {
    StreamState buffer(StreamBufferLimits{4, 8, 4});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    // One piece alone exceeds the byte bound. Waiting cannot help, so the
    // result is immediate overflow (not a stall).
    const auto start = Clock::now();
    assert(buffer.push("12345", cancelled, closing, 5000) ==
           StreamPushResult::overflow);
    const auto elapsed = Clock::now() - start;
    assert(elapsed < std::chrono::milliseconds(1000));
    assert(buffer.outstanding() == 0);
}

void item_limit_is_a_backstop() {
    // A misconfigured window larger than max_items must still be capped.
    StreamState buffer(StreamBufferLimits{10, 2, 1024});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("a", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.push("b", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.push("c", cancelled, closing, 10) ==
           StreamPushResult::stalled);
    assert(buffer.outstanding() == 2);
}

void completion_while_full_is_not_lost() {
    StreamState buffer(StreamBufferLimits{2, 4, 1024});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("a", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(buffer.push("b", cancelled, closing, 0) ==
           StreamPushResult::queued);
    buffer.complete(0);

    std::string token;
    bool completed = false;
    int error_code = 0;
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(token == "a");
    assert(!completed);
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(token == "b");
    assert(completed);

    // The terminal state is visible after the queue drains and needs no credit.
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::completed);
    assert(completed);
    assert(error_code == 0);
}

void error_while_full_is_published_after_drain() {
    StreamState buffer(StreamBufferLimits{2, 4, 1024});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.push("a", cancelled, closing, 0) ==
           StreamPushResult::queued);
    buffer.complete(-42);

    std::string token;
    bool completed = false;
    int error_code = 0;
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(token == "a");
    assert(!completed);

    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::failed);
    assert(completed);
    assert(error_code == -42);
}

void reset_requires_a_drained_queue() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    assert(buffer.reset_if_drained());
    assert(buffer.push("a", cancelled, closing, 0) ==
           StreamPushResult::queued);
    assert(!buffer.reset_if_drained());
    buffer.complete(0);

    std::string token;
    bool completed = false;
    int error_code = 0;
    assert(buffer.read(token, completed, error_code) ==
           StreamReadResult::token);
    assert(buffer.reset_if_drained());
    assert(!buffer.completed());
    assert(buffer.queued_bytes() == 0);
}

void clear_reconciles_every_credit() {
    StreamState buffer(kSmall);
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    for (int i = 0; i < 4; ++i) {
        assert(buffer.push(piece(i), cancelled, closing, 0) ==
               StreamPushResult::queued);
    }
    assert(buffer.outstanding() == 4);

    buffer.clear();
    assert(buffer.outstanding() == 0);
    assert(buffer.queued_bytes() == 0);

    // Capacity is fully restored: exactly one window fits again.
    for (int i = 0; i < 4; ++i) {
        assert(buffer.push(piece(i), cancelled, closing, 0) ==
               StreamPushResult::queued);
    }
    assert(buffer.outstanding() == 4);
}

void repeated_pause_and_resume_cycles() {
    StreamState buffer(StreamBufferLimits{3, 6, 4096});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};

    for (int cycle = 0; cycle < 50; ++cycle) {
        for (int i = 0; i < 3; ++i) {
            assert(buffer.push(piece(i), cancelled, closing, 0) ==
                   StreamPushResult::queued);
        }
        assert(buffer.outstanding() == 3);
        for (int i = 0; i < 3; ++i) {
            std::string token;
            bool completed = false;
            int error_code = 0;
            assert(buffer.read(token, completed, error_code) ==
                   StreamReadResult::token);
            assert(token == piece(i));
        }
        assert(buffer.outstanding() == 0);
    }
}

void long_run_preserves_order_and_bound() {
    constexpr int kPieces = 2000;
    StreamState buffer(StreamBufferLimits{8, 16, 64 * 1024});
    std::atomic<bool> cancelled{false};
    std::atomic<bool> closing{false};
    std::atomic<bool> producer_done{false};

    std::thread producer([&] {
        for (int i = 0; i < kPieces; ++i) {
            assert(buffer.push(piece(i), cancelled, closing, 0) ==
                   StreamPushResult::queued);
        }
        producer_done.store(true);
    });

    for (int i = 0; i < kPieces; ++i) {
        std::string token;
        bool completed = false;
        int error_code = 0;
        bool read = false;
        for (int spin = 0; spin < 5000 && !read; ++spin) {
            if (buffer.outstanding() == 0) {
                std::this_thread::yield();
                continue;
            }
            read = buffer.read(token, completed, error_code) ==
                   StreamReadResult::token;
        }
        assert(read);
        assert(token == piece(i));
    }
    producer.join();
    assert(producer_done.load());
    assert(buffer.outstanding() == 0);
}

void bound_arithmetic_is_explicit() {
    // Production limits from llamafu.h.
    const StreamBufferLimits production{64, 4096, 1024u * 1024u};
    // The window is the active bound. With the native piece buffer of 255
    // bytes, the payload bound is 64 * 255 = 16320 bytes, far below 1 MiB.
    assert(production.credit_window < production.max_items);
    const size_t payload_bound =
        production.credit_window * 255u; // char piece[256], max 255 bytes
    assert(payload_bound < production.max_bytes);
    // One extra piece is held by the worker between generation and enqueue.
    assert((production.credit_window + 1) * 255u < production.max_bytes);
}

} // namespace

int main() {
    push_then_read_roundtrip();
    producer_never_exceeds_the_credit_window();
    consumer_stops_and_producer_blocks();
    cancellation_wakes_a_blocked_producer();
    close_wakes_a_blocked_producer();
    stalled_consumer_is_reported();
    byte_limit_is_a_hard_bound();
    oversized_piece_is_rejected_without_waiting();
    item_limit_is_a_backstop();
    completion_while_full_is_not_lost();
    error_while_full_is_published_after_drain();
    reset_requires_a_drained_queue();
    clear_reconciles_every_credit();
    repeated_pause_and_resume_cycles();
    long_run_preserves_order_and_bound();
    bound_arithmetic_is_explicit();
    std::printf("STREAM_BUFFER_TEST_OK\n");
    return 0;
}
