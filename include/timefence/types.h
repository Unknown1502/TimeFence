/* Core types shared by the pure-C accounting core. No QNX dependencies. */
#ifndef TIMEFENCE_TYPES_H
#define TIMEFENCE_TYPES_H

#include <stdint.h>

/* Nanoseconds. Unsigned 64-bit: 584 years of CPU time before wrap. */
typedef uint64_t tf_ns_t;

#define TF_NS_PER_US 1000ull
#define TF_NS_PER_MS 1000000ull
#define TF_NS_PER_S  1000000000ull

typedef enum {
    TF_OK = 0,
    TF_EINVAL = -1, /* malformed or out-of-domain argument */
    TF_ERANGE = -2, /* value valid in form but outside configured limits */
    TF_ENOSPC = -3, /* table full or total budget would exceed 100% */
    TF_EEXIST = -4, /* name or pid already registered */
    TF_ENOENT = -5, /* no such partition or member */
    TF_EBUSY = -6   /* refused: object still has members/users; release them first */
} tf_status_t;

const char *tf_status_str(tf_status_t s);

#endif /* TIMEFENCE_TYPES_H */
