#ifndef TINYASR_BRIDGE_H
#define TINYASR_BRIDGE_H

#include <dispatch/dispatch.h>
#include "../../tinyasr-src/include/tinyasr.h"
#include "../../tinyasr-src/include/tinylid.h"

static inline void tinycaption_gcd_parallel_for(void *user, size_t n, tinyasr_task task, void *ctx) {
    (void)user;
    dispatch_apply_f(n, DISPATCH_APPLY_AUTO, ctx, task);
}

static inline void tinycaption_enable_gcd_asr(tinyasr_models *m, uint32_t threads) {
    if (m != NULL && threads > 1) {
        tinyasr_set_parallel_for(m, tinycaption_gcd_parallel_for, NULL, threads);
    }
}

static inline void tinycaption_enable_gcd_lid(TinylidModel *m, uint32_t threads) {
    if (m != NULL && threads > 1) {
        tinylid_set_parallel_for(m, tinycaption_gcd_parallel_for, NULL, threads);
    }
}

#endif /* TINYASR_BRIDGE_H */
