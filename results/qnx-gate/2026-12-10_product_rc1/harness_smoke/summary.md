| run | check | status | threshold | measured |
|---|---|---|---|---|
| run1 | I1_nodes_and_modes | PASS | ctl 0600, partitions/events 0444, owner root | ok |
| run1 | I2_daemon_priority_fixed | PASS | 40r before and after client messages | 40r/40r |
| run1 | I3_bad_commands_rejected | PASS | over-100%, sub-floor window, pid 1, no-such-pid, two-commands-in-one-write all refused | rc=1,1,1,1,1 |
| run1 | I4_nonroot_cannot_control | PASS | non-root create refused; non-root show allowed | create rc=2 show rc=0 |
| run1 | I5_clean_stop | PASS | SIGTERM: restore failures=0 and nodes removed | ok |
