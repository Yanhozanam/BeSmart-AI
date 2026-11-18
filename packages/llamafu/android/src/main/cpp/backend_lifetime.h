#ifndef LLAMAFU_BACKEND_LIFETIME_H
#define LLAMAFU_BACKEND_LIFETIME_H

#include <mutex>

// Process-wide lifetime for the llama.cpp backend.
//
// llama_backend_init()/llama_backend_free() manage global state (backend
// registration, NUMA setup, timing tables). A handle must never free that state
// while another handle still owns a loaded model. The production app loads a
// replacement model before releasing the previous handle, so a per-handle free
// would tear down the backend underneath the newly loaded model.
//
// BackendLifetime reference-counts the users and invokes the free hook only when
// the last user releases. It deliberately depends on nothing but the standard
// library so the invariant can be compiled and executed by a host test without
// llama.cpp or an Android toolchain.
class BackendLifetime {
public:
    using InitFn = void (*)();
    using FreeFn = void (*)();

    BackendLifetime(InitFn init, FreeFn free) noexcept
        : init_(init), free_(free) {}

    BackendLifetime(const BackendLifetime&) = delete;
    BackendLifetime& operator=(const BackendLifetime&) = delete;

    // Adds one user. The init hook runs only for the first user, so a second
    // model load reuses the already initialized backend.
    void acquire() {
        std::lock_guard<std::mutex> lock(mtx_);
        if (refs_ == 0 && init_) {
            init_();
        }
        ++refs_;
    }

    // Drops one user. The free hook runs only when the last user drops, so a
    // model switch cannot free the backend used by the replacement handle.
    //
    // A release without a matching acquire is ignored rather than freeing a
    // backend that another handle may still be using.
    void release() noexcept {
        try {
            std::lock_guard<std::mutex> lock(mtx_);
            if (refs_ == 0) {
                return;
            }
            --refs_;
            if (refs_ == 0 && free_) {
                free_();
            }
        } catch (...) {
            // Leaving the reference held is the safe failure: the backend stays
            // initialized instead of being freed under a live model.
        }
    }

    // Current user count. Used by the host regression test and diagnostics.
    int refs() {
        std::lock_guard<std::mutex> lock(mtx_);
        return refs_;
    }

private:
    std::mutex mtx_;
    int refs_{0};
    InitFn init_;
    FreeFn free_;
};

#endif // LLAMAFU_BACKEND_LIFETIME_H
