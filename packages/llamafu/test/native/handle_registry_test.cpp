// Host regression test for the native handle release registry.
//
// This compiles and runs the exact state machine used by llamafu.cpp without
// llama.cpp or an Android toolchain. It is host evidence only; it is not an
// Android build and not device validation.
//
// Build (MSVC):
//   cl /nologo /std:c++17 /EHsc handle_registry_test.cpp
// Run:
//   handle_registry_test.exe

#include "../../android/src/main/cpp/handle_registry.h"

#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <mutex>
#include <thread>

namespace {

const void* const kHandleA = reinterpret_cast<const void*>(0x1000);
const void* const kHandleB = reinterpret_cast<const void*>(0x2000);

void registration_and_unknown_handles() {
    HandleRegistry registry;
    assert(registry.register_handle(nullptr) == false);
    assert(registry.register_handle(kHandleA) == true);
    assert(registry.register_handle(kHandleA) == false);
    assert(registry.claim(kHandleB) == ClaimResult::missing);
    assert(registry.claim(nullptr) == ClaimResult::missing);
    assert(registry.acquire_lease(kHandleB) == false);
}

void lease_blocks_teardown_until_released() {
    // Short quiescence timeout keeps the timeout path fast and deterministic.
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    assert(registry.acquire_lease(kHandleA));
    assert(registry.active_calls_of(kHandleA) == 1);

    // Release claims the transition and blocks new leases.
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    assert(registry.acquire_lease(kHandleA) == false);

    // The existing lease prevents quiescence.
    assert(registry.wait_quiescent(kHandleA) == false);

    // A retryable failure restores live and lets leases in again. The original
    // lease is released before the retry so the counts are unambiguous.
    registry.release_lease(kHandleA);
    registry.restore_live(kHandleA);
    assert(registry.state_of(kHandleA) == HandleState::live);
    assert(registry.acquire_lease(kHandleA));
    registry.release_lease(kHandleA);
    assert(registry.active_calls_of(kHandleA) == 0);

    // Next attempt succeeds and quiesces.
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    assert(registry.wait_quiescent(kHandleA) == true);
    registry.mark(kHandleA, HandleState::released);

    // Repeated release is an idempotent success.
    assert(registry.claim(kHandleA) == ClaimResult::already_released);
    assert(registry.state_of(kHandleA) == HandleState::released);
}

void first_release_succeeds_second_is_idempotent() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);

    assert(registry.claim(kHandleA) == ClaimResult::already_released);
    assert(registry.acquire_lease(kHandleA) == false);
}

void waiter_observes_restored_live_and_claims() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    // First release owns the transition.
    assert(registry.claim(kHandleA) == ClaimResult::claimed);

    ClaimResult second = ClaimResult::missing;
    std::thread waiter([&] { second = registry.claim(kHandleA); });

    // The first attempt fails in a retryable way. Whether the waiter has
    // reached the wait or not, it must observe live and claim the release
    // itself, never a premature DESTROYING/busy.
    registry.restore_live(kHandleA);
    waiter.join();

    assert(second == ClaimResult::claimed);
    assert(registry.state_of(kHandleA) == HandleState::releasing);
    registry.mark(kHandleA, HandleState::released);
}

void waiter_observes_released_not_destroying() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);

    ClaimResult second = ClaimResult::missing;
    std::thread waiter([&] { second = registry.claim(kHandleA); });

    registry.mark(kHandleA, HandleState::released);
    waiter.join();

    assert(second == ClaimResult::already_released);
}

void waiter_observes_consumed_after_teardown_started() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);

    ClaimResult second = ClaimResult::missing;
    std::thread waiter([&] { second = registry.claim(kHandleA); });

    registry.mark(kHandleA, HandleState::consumed);
    waiter.join();

    assert(second == ClaimResult::in_progress);
}

void join_failure_restores_live_and_is_retryable() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    // A join failure leaves the handle fully usable; the release path restores
    // live instead of consuming it.
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.restore_live(kHandleA);

    assert(registry.state_of(kHandleA) == HandleState::live);
    assert(registry.acquire_lease(kHandleA));
    registry.release_lease(kHandleA);

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);
}

void unsettled_owner_reports_busy_not_destroying() {
    // The waiter's timeout is deliberately shorter than the owner's work.
    HandleRegistry registry(20, 30);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    assert(registry.claim(kHandleA) == ClaimResult::busy);

    // The handle is not consumed: the owner can still restore it.
    registry.restore_live(kHandleA);
    assert(registry.state_of(kHandleA) == HandleState::live);
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);
}

// Releases that race must produce exactly one owner. The other either waits for
// the owner's final state or reports busy; it must never claim a second
// teardown.
void concurrent_release_has_exactly_one_owner() {
    for (int round = 0; round < 100; ++round) {
        HandleRegistry registry(50, 2000);
        assert(registry.register_handle(kHandleA));

        std::atomic<int> claimed{0};
        std::atomic<int> already{0};
        std::atomic<int> other{0};
        std::mutex mtx;
        std::condition_variable cv;
        int arrived = 0;
        const int participants = 2;

        auto claim_once = [&] {
            {
                std::unique_lock<std::mutex> lock(mtx);
                ++arrived;
                if (arrived == participants) {
                    cv.notify_all();
                } else {
                    cv.wait(lock, [&] { return arrived == participants; });
                }
            }
            const ClaimResult result = registry.claim(kHandleA);
            if (result == ClaimResult::claimed) {
                // The winner completes the teardown immediately so the waiter
                // observes a settled state rather than a timeout.
                ++claimed;
                registry.mark(kHandleA, HandleState::released);
            } else if (result == ClaimResult::already_released) {
                ++already;
            } else {
                ++other;
            }
        };

        std::thread first(claim_once);
        std::thread second(claim_once);
        first.join();
        second.join();

        assert(claimed.load() == 1);
        assert(already.load() == 1);
        assert(other.load() == 0);
        assert(registry.state_of(kHandleA) == HandleState::released);
        // A released handle can never be leased again.
        assert(registry.acquire_lease(kHandleA) == false);

        // Repeated release stays an idempotent success.
        assert(registry.claim(kHandleA) == ClaimResult::already_released);
    }
}

// A release claim must wait for an in-flight generation (a lease) to finish and
// must not tear the handle down while the lease is held.
void release_races_generation_completion() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));

    std::atomic<bool> generation_running{true};
    std::atomic<bool> generation_leased{false};
    std::thread generation([&] {
        assert(registry.acquire_lease(kHandleA));
        generation_leased.store(true);
        while (generation_running.load()) {
            std::this_thread::yield();
        }
        registry.release_lease(kHandleA);
    });

    while (!generation_leased.load()) {
        std::this_thread::yield();
    }

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    // New leases are blocked while the generation finishes.
    assert(registry.acquire_lease(kHandleA) == false);
    assert(registry.wait_quiescent(kHandleA) == false);

    generation_running.store(false);
    // Bounded wait for the generation's lease to drain.
    bool quiescent = false;
    for (int i = 0; i < 2000 && !quiescent; ++i) {
        quiescent = registry.wait_quiescent(kHandleA);
        if (!quiescent) {
            std::this_thread::yield();
        }
    }
    generation.join();

    assert(quiescent);
    registry.mark(kHandleA, HandleState::released);
    assert(registry.state_of(kHandleA) == HandleState::released);
    assert(registry.acquire_lease(kHandleA) == false);
}

// Cancellation is a short-lived lease. A concurrent release must not observe
// it as a consumed handle and must remain able to complete.
void release_races_cancellation() {
    HandleRegistry registry(50, 2000);
    assert(registry.register_handle(kHandleA));

    std::atomic<bool> cancel_started{false};
    std::thread cancel([&] {
        assert(registry.acquire_lease(kHandleA));
        cancel_started.store(true);
        std::this_thread::yield();
        registry.release_lease(kHandleA);
    });

    while (!cancel_started.load()) {
        std::this_thread::yield();
    }
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    assert(registry.wait_quiescent(kHandleA));
    cancel.join();

    registry.mark(kHandleA, HandleState::released);
    assert(registry.claim(kHandleA) == ClaimResult::already_released);
}

// A declared handle is usable; after release every entry point (lease or claim)
// is answered from the registry without dereferencing the pointer.
void stale_access_after_release_is_rejected() {
    HandleRegistry registry(20, 2000);
    assert(registry.register_handle(kHandleA));
    assert(registry.acquire_lease(kHandleA));
    registry.release_lease(kHandleA);

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);

    assert(registry.acquire_lease(kHandleA) == false);
    assert(registry.claim(kHandleA) == ClaimResult::already_released);
    assert(registry.wait_quiescent(kHandleA) == true);
}

// A waiter that timed out must never be told the handle is consumed. The owner
// still decides, and the handle remains retryable afterwards.
void timed_out_waiter_keeps_the_handle_retryable() {
    HandleRegistry registry(20, 20);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    assert(registry.claim(kHandleA) == ClaimResult::busy);
    // Not consumed, not released: a later release can still claim it.
    assert(registry.state_of(kHandleA) == HandleState::releasing);
    registry.restore_live(kHandleA);
    assert(registry.state_of(kHandleA) == HandleState::live);
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);
}

// A concurrent waiter that reaches its bounded timeout must report busy. The
// owner can then restore live, and the handle is still retryable. Joining the
// waiter before restoring makes this ordering deterministic.
void waiter_times_out_before_owner_restores_live() {
    HandleRegistry registry(20, 30);
    assert(registry.register_handle(kHandleA));

    assert(registry.claim(kHandleA) == ClaimResult::claimed);

    ClaimResult second = ClaimResult::missing;
    std::thread waiter([&] { second = registry.claim(kHandleA); });
    waiter.join();

    assert(second == ClaimResult::busy);
    assert(registry.state_of(kHandleA) == HandleState::releasing);

    registry.restore_live(kHandleA);
    assert(registry.state_of(kHandleA) == HandleState::live);
    assert(registry.claim(kHandleA) == ClaimResult::claimed);
    registry.mark(kHandleA, HandleState::released);
}

} // namespace

int main() {
    registration_and_unknown_handles();
    lease_blocks_teardown_until_released();
    first_release_succeeds_second_is_idempotent();
    waiter_observes_restored_live_and_claims();
    waiter_observes_released_not_destroying();
    waiter_observes_consumed_after_teardown_started();
    join_failure_restores_live_and_is_retryable();
    unsettled_owner_reports_busy_not_destroying();
    concurrent_release_has_exactly_one_owner();
    release_races_generation_completion();
    release_races_cancellation();
    stale_access_after_release_is_rejected();
    timed_out_waiter_keeps_the_handle_retryable();
    waiter_times_out_before_owner_restores_live();
    std::printf("HANDLE_REGISTRY_TEST_OK\n");
    return 0;
}
