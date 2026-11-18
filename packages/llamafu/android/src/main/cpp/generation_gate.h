#ifndef LLAMAFU_GENERATION_GATE_H
#define LLAMAFU_GENERATION_GATE_H

#include <atomic>
#include <cstdint>

// Who currently owns the right to touch a handle's llama_context.
//
// The context is not safe for concurrent decode/sample calls. Blocking
// completion, streaming generation and the low-level inference helpers all
// mutate the same KV cache and sampler state, so exactly one of them may run at
// a time.
enum class GenerationOwner : int {
    none = 0,
    // A blocking inference call (llamafu_complete and its wrappers).
    completion = 1,
    // The native streaming worker. The start call acquires this token and the
    // worker thread releases it when the generation has fully finished.
    stream = 2,
};

// A per-handle mutual-exclusion token for inference.
//
// This is deliberately not a std::mutex: a streaming generation is acquired in
// the start call but released from the worker thread. std::mutex requires the
// unlocking thread to be the locking thread, which does not match that
// lifetime. An atomic owner token expresses the actual contract:
//
//  * acquisition is non-blocking, so a conflicting call is rejected with a
//    distinct status instead of silently queuing behind a long generation;
//  * release may happen on any thread;
//  * every acquisition returns an exact ticket, and release only succeeds when
//    that ticket still owns the gate. A stale or duplicated release is a no-op,
//    including a stale release of the *same* owner type as a newer generation.
//
// Ownership contract
// ------------------
//  1. `try_acquire(owner)` succeeds only when the gate is free. It returns a
//     Token whose `owner` is `GenerationOwner::none` and whose `ticket` is
//     nonzero on success. On failure `owner` is the current owner and `ticket`
//     is zero. `GenerationOwner::none` is not a valid acquisition argument.
//  2. A successful acquisition is owned by exactly one logical caller, even
//     when the thread that releases differs from the thread that acquired. The
//     ticket identifies that acquisition, not just the owner class.
//  3. Ownership is transferred to another thread only by `relinquish()` and
//     only after that thread has been given a release obligation (the stream
//     worker's GenerationOwnership). The relinquishing scope must not release.
//  4. `release(ticket)` clears the gate only when `ticket` still matches. Every
//     successful acquisition is released exactly once; a repeated, stale or
//     wrong-owner release returns false and changes nothing.
//  5. Ownership is held while the context is dereferenced and released on every
//     exit path, including exceptions, cancellation, worker failure and thread
//     join failure (the token is released by the worker's scope, not by the
//     joiner).
//
// Ticket layout: the low 8 bits hold the GenerationOwner and the high 56 bits
// hold a monotonically increasing generation counter. The counter is preserved
// across releases (only the owner bits are cleared), so two acquisitions never
// produce the same ticket. The counter wraps only after 2^56 successful
// acquisitions, which is unreachable for a process lifetime; even then the
// caller's join-before-start ordering remains the primary protection.
//
// Memory ordering: acquisition is acq_rel, so everything the previous owner
// wrote to the context is visible to the new owner. Release is acq_rel and the
// store publishes all writes made while owning the context. A reader that
// observes `none` synchronises with the releasing store.
class GenerationGate {
public:
    struct Token {
        GenerationOwner owner;
        uint64_t ticket;
    };

    // Attempts to become `requested`. On success returns {none, ticket} with a
    // nonzero ticket. On failure returns {current owner, 0}. `none` is rejected.
    Token try_acquire(GenerationOwner requested) noexcept {
        Token result{GenerationOwner::none, 0};
        if (requested == GenerationOwner::none) {
            result.owner = owner();
            return result;
        }

        uint64_t current = word_.load(std::memory_order_acquire);
        for (;;) {
            const uint64_t current_owner = current & kOwnerMask;
            if (current_owner != 0) {
                result.owner = static_cast<GenerationOwner>(current_owner);
                result.ticket = 0;
                return result;
            }
            const uint64_t generation = (current >> kOwnerShift) + 1u;
            const uint64_t next =
                (generation << kOwnerShift) |
                static_cast<uint64_t>(requested);
            if (word_.compare_exchange_weak(
                    current,
                    next,
                    std::memory_order_acq_rel,
                    std::memory_order_acquire)) {
                result.owner = GenerationOwner::none;
                result.ticket = next;
                return result;
            }
        }
    }

    // Clears the gate only when `ticket` is the exact ticket that owns it.
    // Returns true when this call performed the release. A stale ticket (for
    // example a worker that outlived its generation) cannot clear a newer
    // owner, even when both owners are the same GenerationOwner value.
    bool release(uint64_t ticket) noexcept {
        if (ticket == 0 || (ticket & kOwnerMask) == 0) {
            return false;
        }
        // Preserve the generation counter; clear only the owner bits.
        const uint64_t free_word = ticket & ~kOwnerMask;
        uint64_t expected = ticket;
        return word_.compare_exchange_strong(
            expected,
            free_word,
            std::memory_order_acq_rel,
            std::memory_order_acquire);
    }

    GenerationOwner owner() const noexcept {
        return static_cast<GenerationOwner>(
            word_.load(std::memory_order_acquire) & kOwnerMask);
    }

    bool free() const noexcept {
        return (word_.load(std::memory_order_acquire) & kOwnerMask) == 0;
    }

private:
    static constexpr uint64_t kOwnerShift = 8;
    static constexpr uint64_t kOwnerMask = (1ull << kOwnerShift) - 1ull;

    std::atomic<uint64_t> word_{0};
};

#endif // LLAMAFU_GENERATION_GATE_H
