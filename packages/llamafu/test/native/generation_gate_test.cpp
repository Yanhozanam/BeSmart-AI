// Host regression test for the per-handle generation token.
//
// This compiles and runs the exact helper used by llamafu.cpp without llama.cpp
// or an Android toolchain. It is host evidence only; it is not an Android build
// and not device validation.
//
// Build (MSVC):
//   cl /nologo /std:c++17 /EHsc generation_gate_test.cpp
// Run:
//   generation_gate_test.exe

#include "../../android/src/main/cpp/generation_gate.h"

#include <cassert>
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <mutex>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {

// Reusable C++17 barrier. std::barrier is C++20, and the Android toolchain is
// not guaranteed to provide it.
class Barrier {
public:
    explicit Barrier(int participants) : participants_(participants) {}

    void arrive_and_wait() {
        std::unique_lock<std::mutex> lock(mtx_);
        const int generation = generation_;
        if (++arrived_ == participants_) {
            arrived_ = 0;
            ++generation_;
            cv_.notify_all();
            return;
        }
        cv_.wait(lock, [&] { return generation_ != generation; });
    }

private:
    std::mutex mtx_;
    std::condition_variable cv_;
    const int participants_;
    int arrived_{0};
    int generation_{0};
};

// Mirrors GenerationLock/GenerationOwnership: ownership is released on every
// scope exit, including exceptional ones, using the exact ticket.
class OwnerScope {
public:
    OwnerScope(GenerationGate& gate, GenerationOwner owner)
        : gate_(gate) {
        const GenerationGate::Token token = gate_.try_acquire(owner);
        ticket_ = token.ticket;
    }

    ~OwnerScope() {
        if (ticket_ != 0) {
            gate_.release(ticket_);
        }
    }

    bool acquired() const { return ticket_ != 0; }
    uint64_t ticket() const { return ticket_; }

private:
    GenerationGate& gate_;
    uint64_t ticket_{0};
};

GenerationGate::Token acquire(GenerationGate& gate, GenerationOwner owner) {
    return gate.try_acquire(owner);
}

void basic_acquire_release() {
    GenerationGate gate;
    assert(gate.free());
    assert(gate.owner() == GenerationOwner::none);

    const GenerationGate::Token first =
        acquire(gate, GenerationOwner::completion);
    assert(first.owner == GenerationOwner::none);
    assert(first.ticket != 0);
    assert(gate.owner() == GenerationOwner::completion);

    // A second owner sees who holds the token; the gate is not stolen and the
    // rejected attempt does not receive a ticket.
    const GenerationGate::Token rejected =
        acquire(gate, GenerationOwner::stream);
    assert(rejected.owner == GenerationOwner::completion);
    assert(rejected.ticket == 0);
    assert(gate.owner() == GenerationOwner::completion);

    assert(gate.release(first.ticket));
    assert(gate.free());

    // Recovery after a rejection: the same gate is immediately usable and the
    // new acquisition gets a distinct ticket.
    const GenerationGate::Token second =
        acquire(gate, GenerationOwner::stream);
    assert(second.owner == GenerationOwner::none);
    assert(second.ticket != 0);
    assert(second.ticket != first.ticket);
    assert(gate.try_acquire(GenerationOwner::completion).owner ==
           GenerationOwner::stream);
    assert(gate.release(second.ticket));
    assert(gate.free());
}

void release_is_owner_checked() {
    GenerationGate gate;
    const GenerationGate::Token token =
        acquire(gate, GenerationOwner::stream);
    assert(token.ticket != 0);

    // A fabricated ticket with the wrong owner bits cannot clear the token.
    const uint64_t wrong_owner =
        (token.ticket & ~0xFFull) | static_cast<uint64_t>(
            GenerationOwner::completion);
    assert(!gate.release(wrong_owner));
    assert(gate.owner() == GenerationOwner::stream);

    // The correct ticket can.
    assert(gate.release(token.ticket));
    assert(gate.free());

    // Releasing again is a no-op, not a success.
    assert(!gate.release(token.ticket));
    assert(gate.free());

    // Releasing a never-owned ticket is a no-op.
    assert(!gate.release(0));
    assert(!gate.release(static_cast<uint64_t>(
        GenerationOwner::completion)));
    assert(gate.free());
}

void stale_owner_cannot_release_a_new_generation() {
    GenerationGate gate;

    // Generation 1 is a stream owned by worker A.
    const GenerationGate::Token stream_token =
        acquire(gate, GenerationOwner::stream);
    assert(stream_token.ticket != 0);
    // The worker finishes and releases, then a new generation starts.
    assert(gate.release(stream_token.ticket));
    const GenerationGate::Token completion_token =
        acquire(gate, GenerationOwner::completion);
    assert(completion_token.ticket != 0);

    // A stale duplicate release from the old worker must not free the newer
    // completion's token (the cross-owner ABA case).
    assert(!gate.release(stream_token.ticket));
    assert(gate.owner() == GenerationOwner::completion);

    // A new stream cannot start while the completion owns it.
    assert(gate.try_acquire(GenerationOwner::stream).owner ==
           GenerationOwner::completion);

    assert(gate.release(completion_token.ticket));
    assert(gate.free());
}

void stale_same_owner_cannot_release_a_new_generation() {
    // The original owner-value-only design could not distinguish two stream
    // generations: a delayed release from worker A would match worker B's
    // token because both are GenerationOwner::stream. Exact tickets close that
    // hole, which the caller's join-before-start ordering also relies on.
    GenerationGate gate;

    const GenerationGate::Token first =
        acquire(gate, GenerationOwner::stream);
    assert(first.ticket != 0);
    assert(gate.release(first.ticket));

    const GenerationGate::Token second =
        acquire(gate, GenerationOwner::stream);
    assert(second.ticket != 0);
    assert(second.ticket != first.ticket);

    // A stale same-owner release must be rejected.
    assert(!gate.release(first.ticket));
    assert(gate.owner() == GenerationOwner::stream);
    assert(!gate.free());

    // Only the current ticket can release it.
    assert(gate.release(second.ticket));
    assert(gate.free());
}

void release_may_happen_on_another_thread() {
    GenerationGate gate;
    const GenerationGate::Token token =
        acquire(gate, GenerationOwner::stream);
    assert(token.ticket != 0);

    std::thread worker([&] { assert(gate.release(token.ticket)); });
    worker.join();

    assert(gate.free());
    const GenerationGate::Token next =
        acquire(gate, GenerationOwner::completion);
    assert(next.ticket != 0);
    assert(gate.release(next.ticket));
}

void handoff_releases_once() {
    // A stream start acquires the token in the caller and hands it to the
    // worker. The relinquishing scope must not release; only the worker does.
    GenerationGate gate;
    const GenerationGate::Token token =
        acquire(gate, GenerationOwner::stream);
    assert(token.ticket != 0);

    // Worker release.
    assert(gate.release(token.ticket));
    assert(gate.free());

    // A duplicated release from the old start scope is rejected rather than
    // clearing a token a newer generation may already hold.
    const GenerationGate::Token newer =
        acquire(gate, GenerationOwner::stream);
    assert(newer.ticket != 0);
    assert(!gate.release(token.ticket));
    assert(gate.owner() == GenerationOwner::stream);
    assert(gate.release(newer.ticket));
}

void failure_while_owner_releases_exactly_once() {
    GenerationGate gate;
    try {
        OwnerScope scope(gate, GenerationOwner::stream);
        assert(scope.acquired());
        throw std::runtime_error("worker failure");
    } catch (const std::runtime_error&) {
        // Expected.
    }
    assert(gate.free());

    // A second unwind must not disturb a newer owner.
    uint64_t stale_ticket = 0;
    GenerationGate::Token stream_token{GenerationOwner::none, 0};
    try {
        OwnerScope scope(gate, GenerationOwner::completion);
        assert(scope.acquired());
        stale_ticket = scope.ticket();
        assert(gate.release(stale_ticket));
        stream_token = acquire(gate, GenerationOwner::stream);
        assert(stream_token.ticket != 0);
        throw std::runtime_error("cancellation");
    } catch (const std::runtime_error&) {
        // Expected. The scope's release is stale after the explicit release.
    }
    // The scope destructor ran during unwinding and its stale ticket could not
    // clear the newer stream token.
    assert(gate.owner() == GenerationOwner::stream);
    assert(!gate.release(stale_ticket));
    assert(gate.owner() == GenerationOwner::stream);
    assert(gate.release(stream_token.ticket));
    assert(gate.free());
}

void repeated_generation_cycles() {
    GenerationGate gate;
    uint64_t previous_ticket = 0;
    for (int i = 0; i < 100; ++i) {
        const GenerationOwner owner = (i % 2 == 0)
            ? GenerationOwner::completion
            : GenerationOwner::stream;
        const GenerationGate::Token token = acquire(gate, owner);
        assert(token.owner == GenerationOwner::none);
        assert(token.ticket != 0);
        assert(token.ticket != previous_ticket);
        previous_ticket = token.ticket;
        assert(gate.owner() == owner);
        assert(gate.release(token.ticket));
        assert(gate.free());
    }
}

void exactly_one_owner_per_round() {
    constexpr int kThreads = 8;
    constexpr int kRounds = 200;

    GenerationGate gate;
    for (int round = 0; round < kRounds; ++round) {
        Barrier barrier(kThreads);
        std::vector<std::thread> threads;
        threads.reserve(kThreads);
        std::atomic<int> successes{0};
        std::atomic<uint64_t> winner_ticket{0};

        for (int i = 0; i < kThreads; ++i) {
            const GenerationOwner requested =
                (i % 2 == 0) ? GenerationOwner::completion
                             : GenerationOwner::stream;
            threads.emplace_back([&, requested] {
                barrier.arrive_and_wait();
                const GenerationGate::Token token =
                    gate.try_acquire(requested);
                if (token.ticket != 0) {
                    winner_ticket.store(token.ticket);
                    ++successes;
                }
            });
        }
        for (std::thread& thread : threads) {
            thread.join();
        }

        assert(successes.load() == 1);
        assert(winner_ticket.load() != 0);
        assert(gate.owner() != GenerationOwner::none);
        // Release with the actual winner's exact ticket. A loser's ticket is
        // zero, and a stale ticket from a previous round is rejected.
        assert(gate.release(winner_ticket.load()));
        assert(gate.free());
    }
}

void simultaneous_acquire_and_stale_release() {
    // One thread acquires; another stale owner tries to release. The acquire
    // must win or the stale release must be rejected, never both accepted.
    for (int round = 0; round < 200; ++round) {
        GenerationGate gate;
        const GenerationGate::Token old_token =
            acquire(gate, GenerationOwner::completion);
        assert(old_token.ticket != 0);
        assert(gate.release(old_token.ticket));
        assert(gate.free());

        Barrier barrier(2);
        std::atomic<uint64_t> acquired_ticket{0};
        std::atomic<bool> stale_released{false};
        std::thread acquirer([&] {
            barrier.arrive_and_wait();
            const GenerationGate::Token token =
                gate.try_acquire(GenerationOwner::stream);
            acquired_ticket.store(token.ticket);
        });
        std::thread stale([&] {
            barrier.arrive_and_wait();
            stale_released = gate.release(old_token.ticket);
        });
        acquirer.join();
        stale.join();

        assert(!stale_released.load());
        assert(acquired_ticket.load() != 0);
        assert(gate.owner() == GenerationOwner::stream);
        assert(gate.release(acquired_ticket.load()));
        assert(gate.free());
    }
}

} // namespace

int main() {
    basic_acquire_release();
    release_is_owner_checked();
    stale_owner_cannot_release_a_new_generation();
    stale_same_owner_cannot_release_a_new_generation();
    release_may_happen_on_another_thread();
    handoff_releases_once();
    failure_while_owner_releases_exactly_once();
    repeated_generation_cycles();
    exactly_one_owner_per_round();
    simultaneous_acquire_and_stale_release();
    std::printf("GENERATION_GATE_TEST_OK\n");
    return 0;
}
