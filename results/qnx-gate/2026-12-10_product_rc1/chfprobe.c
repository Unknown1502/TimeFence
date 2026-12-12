/* Diagnostic: which ChannelCreate flag combinations does QNX 8.0 accept? (EINVAL seen for the full set.) */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/neutrino.h>
static void t(const char *name, unsigned f)
{
    errno = 0;
    int c = ChannelCreate(f);
    printf("%-60s flags=0x%04x -> %s (errno=%d %s)\n", name, f, c == -1 ? "FAIL" : "ok", c == -1 ? errno : 0,
           c == -1 ? strerror(errno) : "");
    if (c != -1) {
        ChannelDestroy(c);
    }
}
int main(void)
{
    t("none", 0);
    t("FIXED_PRIORITY", _NTO_CHF_FIXED_PRIORITY);
    t("UNBLOCK", _NTO_CHF_UNBLOCK);
    t("DISCONNECT", _NTO_CHF_DISCONNECT);
    t("COID_DISCONNECT", _NTO_CHF_COID_DISCONNECT);
    t("SENDER_LEN", _NTO_CHF_SENDER_LEN);
    t("REPLY_LEN", _NTO_CHF_REPLY_LEN);
    t("FIXED|UNBLOCK|COID_DISCONNECT", _NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_COID_DISCONNECT);
    t("FIXED|UNBLOCK|DISCONNECT", _NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_DISCONNECT);
    t("FIXED|UNBLOCK|COID_DISCONNECT|REPLY_LEN|SENDER_LEN", _NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_COID_DISCONNECT | _NTO_CHF_REPLY_LEN | _NTO_CHF_SENDER_LEN);
    t("FIXED|UNBLOCK|DISCONNECT|COID_DISCONNECT", _NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_DISCONNECT | _NTO_CHF_COID_DISCONNECT);
    t("full set from timefenced", _NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_DISCONNECT | _NTO_CHF_COID_DISCONNECT | _NTO_CHF_REPLY_LEN | _NTO_CHF_SENDER_LEN);
    return 0;
}
