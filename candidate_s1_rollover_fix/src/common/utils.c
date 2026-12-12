#include "timefence/types.h"

const char *tf_status_str(tf_status_t s)
{
    switch (s) {
    case TF_OK:
        return "ok";
    case TF_EINVAL:
        return "invalid argument";
    case TF_ERANGE:
        return "out of range";
    case TF_ENOSPC:
        return "no space (table full or total budget > 100%)";
    case TF_EEXIST:
        return "already exists";
    case TF_ENOENT:
        return "not found";
    case TF_EBUSY:
        return "busy (still has members)";
    }
    return "unknown status";
}
