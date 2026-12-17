#include <rmgr/ssim_parallel.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <thread>
#include <vector>

namespace {

rmgr_int32_t dispatch_ssim_jobs(
    void*,
    rmgr_ssim_ThreadFct job,
    void* const args[],
    rmgr_uint32_t thread_count,
    rmgr_uint32_t job_count) noexcept {
    try {
        std::atomic<rmgr_uint32_t> next_job{0};
        std::vector<std::thread> threads;
        threads.reserve(thread_count);
        for (rmgr_uint32_t thread_index = 0; thread_index < thread_count; ++thread_index) {
            threads.emplace_back([&next_job, job, job_count, arg = args[thread_index]]() {
                for (auto job_index = next_job.fetch_add(1, std::memory_order_relaxed);
                     job_index < job_count;
                     job_index = next_job.fetch_add(1, std::memory_order_relaxed)) {
                    job(arg, job_index);
                }
            });
        }
        for (auto& thread : threads) {
            thread.join();
        }
        return 0;
    } catch (...) {
        return ECHILD;
    }
}

}  // namespace

extern "C" rmgr_int32_t rmgr_ssim_compute_parallel(
    float* ssim,
    const rmgr_ssim_Params* params,
    rmgr_uint32_t thread_count) RMGR_NOEXCEPT {
    if (params == nullptr) {
        return EINVAL;
    }
    if (thread_count <= 1) {
        return rmgr_ssim_compute_ssim(ssim, params, nullptr);
    }

    rmgr_ssim_ThreadPool pool{};
    pool.dispatch = dispatch_ssim_jobs;
    pool.context = nullptr;
    pool.threadCount = std::max<rmgr_uint32_t>(1, thread_count);
    return rmgr_ssim_compute_ssim(ssim, params, &pool);
}
