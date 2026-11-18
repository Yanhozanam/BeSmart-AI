#ifndef LLAMAFU_STREAM_BUFFER_H
#define LLAMAFU_STREAM_BUFFER_H

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <queue>
#include <string>

// Bounded producer/consumer buffer for generated stream pieces.
//
// This is the production backpressure primitive: the native generation worker
// can only run ahead of the Dart consumer by at most `credit_window` pieces.
// A credit is consumed when a piece is enqueued and returned when the consumer
// reads a piece (or when the buffer is cleared on release). Credits therefore
// cannot be duplicated and an acknowledgement can never exceed delivered data:
// both operations mutate the same queue under the same mutex.
//
// The hard `max_items`/`max_bytes` limits are a backstop against a
// misconfigured window or a single oversized piece. They are never reachable in
// the normal path because `credit_window <= max_items` and the worker waits for
// room before enqueuing.
//
// Liveness contract:
//  * `push` waits only while the window is full, and wakes on cancellation,
//    close (release), or consumer reads;
//  * a bounded stall timeout turns a consumer that neither reads nor cancels
//    into a truthful `stalled` result instead of a permanently blocked worker;
//  * `complete` and `wake_all` notify without needing a credit, so a terminal
//    state is never queued behind token delivery.
//
// The header intentionally depends only on the standard library so the exact
// logic can be compiled and exercised by a host test without llama.cpp or an
// Android toolchain.
struct StreamBufferLimits {
    // Maximum number of unread pieces the producer may run ahead by.
    size_t credit_window;
    // Hard caps. Kept as a defensive backstop; see the class comment.
    size_t max_items;
    size_t max_bytes;
};

enum class StreamPushResult {
    queued,
    // Cancellation or close was observed before a credit became available.
    cancelled,
    // The piece cannot be queued without exceeding a hard limit.
    overflow,
    // No credit became available within the stall timeout.
    stalled,
};

enum class StreamReadResult {
    token,
    // Nothing is queued and the generation has not finished.
    not_ready,
    // The generation finished successfully and the queue is drained.
    completed,
    // The generation finished with an error and the queue is drained.
    failed,
};

class StreamState {
public:
    explicit StreamState(StreamBufferLimits limits) noexcept : limits_(limits) {}

    StreamState(const StreamState&) = delete;
    StreamState& operator=(const StreamState&) = delete;

    // Producer side. Blocks until a credit is available, cancellation/close is
    // observed, or `stall_timeout_ms` elapses (0 disables the timeout).
    StreamPushResult push(
        const std::string& piece,
        const std::atomic<bool>& cancelled,
        const std::atomic<bool>& closing,
        uint32_t stall_timeout_ms
    ) noexcept {
        const size_t piece_bytes = piece.size();
        if (piece_bytes > limits_.max_bytes) {
            // No amount of waiting can make a single piece fit.
            return StreamPushResult::overflow;
        }
        std::unique_lock<std::mutex> lock(mtx_);
        auto has_credit = [&] {
            return cancelled.load(std::memory_order_acquire) ||
                   closing.load(std::memory_order_acquire) ||
                   (tokens_.size() < limits_.credit_window &&
                    tokens_.size() < limits_.max_items &&
                    queued_bytes_ + piece_bytes <= limits_.max_bytes);
        };
        if (stall_timeout_ms == 0) {
            cv_.wait(lock, has_credit);
        } else if (!cv_.wait_for(
                       lock,
                       std::chrono::milliseconds(stall_timeout_ms),
                       has_credit)) {
            return StreamPushResult::stalled;
        }
        if (cancelled.load(std::memory_order_acquire) ||
            closing.load(std::memory_order_acquire)) {
            return StreamPushResult::cancelled;
        }
        if (tokens_.size() >= limits_.credit_window ||
            tokens_.size() >= limits_.max_items ||
            queued_bytes_ + piece_bytes > limits_.max_bytes) {
            return StreamPushResult::overflow;
        }
        try {
            tokens_.push(piece);
        } catch (...) {
            return StreamPushResult::overflow;
        }
        queued_bytes_ += piece_bytes;
        return StreamPushResult::queued;
    }

    // Consumer side. Returns one piece and whether the generation is now
    // complete. A credit is returned only when a piece is actually popped.
    StreamReadResult read(
        std::string& out,
        bool& completed,
        int& error_code
    ) noexcept {
        std::lock_guard<std::mutex> lock(mtx_);
        completed = false;
        error_code = 0;
        if (!tokens_.empty()) {
            try {
                out = tokens_.front();
            } catch (...) {
                return StreamReadResult::failed;
            }
            tokens_.pop();
            queued_bytes_ -= out.size();
            // One credit returned. notify_all is required because the producer
            // waits on a predicate, not on a specific token.
            cv_.notify_all();
            completed = completed_ && !error_ && tokens_.empty();
            return StreamReadResult::token;
        }
        if (!completed_) {
            return StreamReadResult::not_ready;
        }
        completed = true;
        error_code = error_code_;
        return error_ ? StreamReadResult::failed : StreamReadResult::completed;
    }

    // Publishes the terminal state. Deliberately independent of the credit
    // window: the worker never needs a credit to finish.
    void complete(int error_code) noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            completed_ = true;
            error_ = error_code != 0;
            error_code_ = error_code;
            cv_.notify_all();
        } catch (...) {
            // Completion publication must never terminate the worker thread.
        }
    }

    // Clears the terminal flags and byte accounting only when every piece has
    // been consumed. Returns false when undrained pieces remain.
    bool reset_if_drained() noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            if (!tokens_.empty()) {
                return false;
            }
            queued_bytes_ = 0;
            completed_ = false;
            error_ = false;
            error_code_ = 0;
            cv_.notify_all();
            return true;
        } catch (...) {
            return false;
        }
    }

    // Drops any queued pieces and wakes a producer waiting for credit. Used
    // only after the worker has been joined, when no consumer can read them.
    void clear() noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            while (!tokens_.empty()) {
                tokens_.pop();
            }
            queued_bytes_ = 0;
            cv_.notify_all();
        } catch (...) {
            // The mutex is not expected to throw. Leaving the queue intact is
            // the safe direction for a joined worker's leftovers.
        }
    }

    // Wakes a producer that is waiting for credit without changing the queue.
    // Cancellation and close use this so a blocked worker re-observes the
    // atomic request instead of waiting for a consumer that will never read.
    void wake_all() noexcept {
        cv_.notify_all();
    }

    // Inspection helpers. Used by the host regression test and diagnostics.
    size_t outstanding() const noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            return tokens_.size();
        } catch (...) {
            return 0;
        }
    }

    size_t queued_bytes() const noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            return queued_bytes_;
        } catch (...) {
            return 0;
        }
    }

    bool completed() const noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            return completed_;
        } catch (...) {
            return false;
        }
    }

    StreamBufferLimits limits() const noexcept { return limits_; }

private:
    const StreamBufferLimits limits_;
    mutable std::mutex mtx_;
    std::condition_variable cv_;
    std::queue<std::string> tokens_;
    size_t queued_bytes_{0};
    bool completed_{false};
    bool error_{false};
    int error_code_{0};
};

#endif // LLAMAFU_STREAM_BUFFER_H
