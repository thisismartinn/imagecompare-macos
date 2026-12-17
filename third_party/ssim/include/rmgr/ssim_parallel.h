#ifndef RMGR_SSIM_PARALLEL_H
#define RMGR_SSIM_PARALLEL_H

#include <rmgr/ssim.h>

#ifdef __cplusplus
extern "C" {
#endif

rmgr_int32_t rmgr_ssim_compute_parallel(
    float* ssim,
    const rmgr_ssim_Params* params,
    rmgr_uint32_t thread_count) RMGR_NOEXCEPT;

#ifdef __cplusplus
}
#endif

#endif // RMGR_SSIM_PARALLEL_H
