#ifndef LLAMAFU_HANDLE_REGISTRY_H
#define LLAMAFU_HANDLE_REGISTRY_H

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <unordered_map>

// Lifecycle state of a native handle.
//
//   live -> releasing -> released        (success)
//   live -> releasing -> live            (retryable failure)
//   live -> releasing -> consumed        (teardown started, not retryable)
//
// Released and consumed shells are quarantined by the owner (llamafu.cpp): the
// Llamafu_s allocation is never deleted after registration. That keeps a stale
// or repeated release unambiguous and stops allocator address reuse (ABA) from
// turning a stale pointer into a live handle. See the release policy in
// llamafu.h.
enum class HandleState { live, releasing, released, consumed };

enum class ClaimResult {
    // This call now owns the release transition.
    claimed,
    // The pointer was never registered.
    missing,
    // A previous release already completed.
    already_released,
    // Teardown has started and is irreversible.
    in_progress,
    // Another release is still in its bounded retryable phase. The caller must
    // not treat the handle as consumed; it may retry once the owner settles.
    busy,
};

// Registry of native handles and the leases that protect them from release.
//
// The registry is process-wide. Every exported call that dereferences a handle
// holds a lease; release claims the `releasing` state first, which blocks new
// leases, then waits for existing leases to drain.
//
// A concurrent release does not immediately report DESTROYING. If another call
// owns the transition, it waits (bounded) for that owner to settle:
//
//   * released  -> already_released (idempotent success)
//   * consumed  -> in_progress      (truthful: teardown began)
//   * live      -> this call claims the release and performs it
//   * timeout   -> busy             (truthful: ownership is still in progress)
//
// This is what stops a waiter from discarding a handle that the first release
// restored to `live` for a safe retry.
class HandleRegistry {
public:
    explicit HandleRegistry(
        uint32_t quiesce_timeout_ms = 5000,
        uint32_t release_wait_timeout_ms = 10000)
        : quiesce_timeout_ms_(quiesce_timeout_ms),
          release_wait_timeout_ms_(release_wait_timeout_ms) {}

    bool register_handle(const void* handle) noexcept {
        if (!handle) {
            return false;
        }
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            return entries_.emplace(handle, Entry{}).second;
        } catch (...) {
            return false;
        }
    }

    // Claims the release transition. Waits for a concurrent owner to settle so
    // the returned result describes the handle's actual final state.
    ClaimResult claim(const void* handle) noexcept {
        if (!handle) {
            return ClaimResult::missing;
        }
        try {
            std::unique_lock<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            if (it == entries_.end()) {
                return ClaimResult::missing;
            }

            if (it->second.state == HandleState::releasing) {
                const bool settled = cv_.wait_for(
                    lock,
                    std::chrono::milliseconds(release_wait_timeout_ms_),
                    [&] {
                        auto current = entries_.find(handle);
                        return current == entries_.end() ||
                               current->second.state != HandleState::releasing;
                    });
                if (!settled) {
                    // The owner is still deciding. Reporting DESTROYING here
                    // would be a guess: the owner may still restore the handle
                    // to live. Report the uncertainty instead.
                    return ClaimResult::busy;
                }
                it = entries_.find(handle);
                if (it == entries_.end()) {
                    return ClaimResult::missing;
                }
            }

            switch (it->second.state) {
                case HandleState::live:
                    it->second.state = HandleState::releasing;
                    return ClaimResult::claimed;
                case HandleState::released:
                    return ClaimResult::already_released;
                case HandleState::consumed:
                    return ClaimResult::in_progress;
                case HandleState::releasing:
                    // A release began between the wait and the switch.
                    return ClaimResult::busy;
            }
            return ClaimResult::missing;
        } catch (...) {
            // Without a provable registry answer the pointer must not be
            // dereferenced or released.
            return ClaimResult::missing;
        }
    }

    // Waits until every call that acquired a lease before the release began has
    // finished, or until the documented timeout expires. The caller must
    // already hold the `releasing` claim, so no new lease can be taken.
    bool wait_quiescent(const void* handle) noexcept {
        if (!handle) {
            return true;
        }
        try {
            std::unique_lock<std::mutex> lock(mtx_);
            if (entries_.find(handle) == entries_.end()) {
                return false;
            }
            const bool quiesced = cv_.wait_for(
                lock,
                std::chrono::milliseconds(quiesce_timeout_ms_),
                [&] {
                    auto current = entries_.find(handle);
                    return current == entries_.end() ||
                           current->second.active_calls == 0;
                });
            if (!quiesced) {
                return false;
            }
            return entries_.find(handle) != entries_.end();
        } catch (...) {
            return false;
        }
    }

    // Takes a lease. Returns false when the handle is unknown or no longer live.
    bool acquire_lease(const void* handle) noexcept {
        if (!handle) {
            return false;
        }
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            if (it == entries_.end() ||
                it->second.state != HandleState::live) {
                return false;
            }
            it->second.active_calls++;
            return true;
        } catch (...) {
            return false;
        }
    }

    void release_lease(const void* handle) noexcept {
        if (!handle) {
            return;
        }
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            if (it != entries_.end() && it->second.active_calls > 0) {
                it->second.active_calls--;
                if (it->second.active_calls == 0) {
                    cv_.notify_all();
                }
            }
        } catch (...) {
            // std::mutex::lock does not throw in normal operation. If it did,
            // the release would time out rather than free a handle still in
            // use, which is the safe direction.
        }
    }

    // Restores a claimed release to live. Only the `releasing` state is
    // affected; a released or consumed handle is never resurrected.
    void restore_live(const void* handle) noexcept {
        if (!handle) {
            return;
        }
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            if (it != entries_.end() &&
                it->second.state == HandleState::releasing) {
                it->second.state = HandleState::live;
                cv_.notify_all();
            }
        } catch (...) {
            // Leaving the handle in the releasing state is the safe failure
            // mode: later calls report DESTROYING/busy instead of freeing.
        }
    }

    void mark(const void* handle, HandleState state) noexcept {
        if (!handle) {
            return;
        }
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            if (it != entries_.end()) {
                it->second.state = state;
                cv_.notify_all();
            }
        } catch (...) {
            // The registry already records the handle as releasing in the paths
            // that matter, so a failed mark is not a second-free risk.
        }
    }

    // Inspection helpers. Used by the host regression test and diagnostics; not
    // part of the exported C API.
    HandleState state_of(const void* handle) noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            return it == entries_.end() ? HandleState::consumed
                                        : it->second.state;
        } catch (...) {
            return HandleState::consumed;
        }
    }

    int active_calls_of(const void* handle) noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            auto it = entries_.find(handle);
            return it == entries_.end() ? 0 : it->second.active_calls;
        } catch (...) {
            return 0;
        }
    }

private:
    struct Entry {
        HandleState state{HandleState::live};
        // Exported calls that are currently using the handle. Release flips the
        // state to `releasing`, which blocks new leases, then waits for this
        // count to reach zero before touching any resource.
        int active_calls{0};
    };

    std::mutex mtx_;
    std::condition_variable cv_;
    std::unordered_map<const void*, Entry> entries_;
    uint32_t quiesce_timeout_ms_;
    uint32_t release_wait_timeout_ms_;
};

#endif // LLAMAFU_HANDLE_REGISTRY_H
