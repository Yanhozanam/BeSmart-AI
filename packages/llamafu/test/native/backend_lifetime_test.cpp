// Host regression test for the llama backend reference count.
//
// This compiles and runs the exact helper used by llamafu.cpp without llama.cpp
// or an Android toolchain. It is host evidence only; it is not an Android build
// and not device validation.
//
// Build (MSVC):
//   cl /nologo /std:c++17 /EHsc backend_lifetime_test.cpp
// Run:
//   backend_lifetime_test.exe

#include "../../android/src/main/cpp/backend_lifetime.h"

#include <cassert>
#include <cstdio>
#include <stdexcept>

namespace {

int g_inits = 0;
int g_frees = 0;
int g_throwing_inits = 0;

void on_init() { ++g_inits; }

void on_free() { ++g_frees; }

void throwing_init() {
    ++g_throwing_inits;
    throw std::runtime_error("init failed");
}

} // namespace

int main() {
    BackendLifetime lifetime(on_init, on_free);
    assert(lifetime.refs() == 0);

    // First handle initializes the backend.
    lifetime.acquire();
    assert(g_inits == 1);
    assert(g_frees == 0);
    assert(lifetime.refs() == 1);

    // Model switching loads the replacement handle before releasing the old
    // one. The second acquire must not reinitialize the backend.
    lifetime.acquire();
    assert(g_inits == 1);
    assert(g_frees == 0);
    assert(lifetime.refs() == 2);

    // Releasing the old handle must not free the backend the replacement uses.
    lifetime.release();
    assert(g_frees == 0);
    assert(lifetime.refs() == 1);

    // Only the last release frees the backend.
    lifetime.release();
    assert(g_frees == 1);
    assert(lifetime.refs() == 0);

    // An unmatched release must never free a backend it did not acquire.
    lifetime.release();
    assert(g_frees == 1);
    assert(lifetime.refs() == 0);

    // A later load reinitializes the backend.
    lifetime.acquire();
    assert(g_inits == 2);
    assert(lifetime.refs() == 1);
    lifetime.release();
    assert(g_frees == 2);
    assert(lifetime.refs() == 0);

    // A failed initialization must not leave a reference behind.
    BackendLifetime failing(throwing_init, on_free);
    bool threw = false;
    try {
        failing.acquire();
    } catch (const std::runtime_error&) {
        threw = true;
    }
    assert(threw);
    assert(g_throwing_inits == 1);
    assert(failing.refs() == 0);
    // No free hook for an init that never completed.
    assert(g_frees == 2);
    failing.release();
    assert(g_frees == 2);

    std::printf("BACKEND_LIFETIME_TEST_OK\n");
    return 0;
}
