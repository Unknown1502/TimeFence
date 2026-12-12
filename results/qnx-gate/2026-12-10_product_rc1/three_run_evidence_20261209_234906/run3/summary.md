| run | check | status | threshold | measured |
|---|---|---|---|---|
| run1 | I1_nodes_and_modes | PASS | ctl 0600, partitions/events 0444, owner root | ok |
| run1 | I2_daemon_priority_fixed | PASS | 40r before and after client messages | 40r/40r |
| run1 | I3_bad_commands_rejected | PASS | over-100%, sub-floor window, pid 1, no-such-pid, two-commands-in-one-write all refused | rc=1,1,1,1,1 |
| run1 | I4_nonroot_cannot_control | PASS | non-root create refused; non-root show allowed | create rc=2 show rc=0 |
| run1 | I5_clean_stop | PASS | SIGTERM: restore failures=0 and nodes removed | ok |
| run1 | S1_control_without_timefence_meaningful | PASS | miss_permille >= 500 | 905 |
| run1 | S1_adaptive_10ms_victim_miss | FAIL | pre-registered: miss_permille <= 10 (25%/10ms) | miss_permille=904 hog_util_pct=73.5 governor_cpu_pct=0.55 |
| run1 | S1_hard_10ms_victim_miss | FAIL | pre-registered: miss_permille <= 10 (25%/10ms) | miss_permille=897 hog_util_pct=72.3 governor_cpu_pct=0.50 |
| run1 | S1_adaptive_100ms_victim_miss | INFO | informational (not the pre-registered window) | miss_permille=407 hog_util_pct=77.9 governor_cpu_pct=0.39 |
| run1 | S1_hard_100ms_victim_miss | INFO | informational (not the pre-registered window) | miss_permille=273 hog_util_pct=30.2 governor_cpu_pct=0.15 |
| run1 | S2_overshoot_p99 | FAIL | p99 overshoot <= 2000000 ns (ncpu*(tick+1ms)); >= 20 windows | windows=99 p50=5289283 p99=9557815 max=16221908 ns |
| run1 | S3_adaptive_uses_idle_cpu | PASS | hog utilisation > 20% on an otherwise idle system (documented adaptive behaviour) | util_pct=96.9 |
| run1 | S3_hard_caps_utilisation | PASS | util <= 20% + measured max overshoot share | util_pct=25.1 limit_pct=37.3 max_overshoot_ns=17271254 |
| run1 | S4_modify_applies_next_window | PASS | 20->40% via tf modify without restart; new budget visible in WINDOW events after the MODIFY event; >=5 windows each | modify rc=0 windows_at_20=49 windows_at_40=47 |
| run1 | S4_no_restore_failures | PASS | restore failures=0 | ok |
| run1 | S5_escape_detected | PASS | >= 1 LEAK event with b=1 (thread re-raised its own priority); classification: DETECTED and re-demoted, NOT prevented | leak_events_escape=182 hog_util_pct=96.5 |
| run1 | S6_children_not_enrolled | INFO | documented limit: children are NOT enrolled automatically (not fork-proof) | partition members at end=0 (10 children were forked by the enrolled process) |
| run1 | S7_late_threads_demoted | PASS | some ENFORCE demotes >= 10 threads (main + 1 worker + 8 created after enrolment) | max threads demoted in one enforcement=10 |
| run1 | S8_sigterm_restores | PASS | caught enforced with a thread at prio 1; after SIGTERM no thread left at priority 1; restore failures=0 | enforced_seen=1 prio1_before=2 prios_before=[1r 1r ] prios_after=[40r 30r ] |
| run1 | S8_sigkill_outcome | INFO | documented: SIGKILL cannot restore | enforced_seen=1 prio1_before=2 prios_before=[1r 1r ] prios_after=[1r 1r ] threads_left_at_1=2 |
| run1 | S10_window_20ms | INFO | governor CPU > 5% of one CPU => not viable | governor_cpu_pct=0.67 pulses_per_s=47.0 hog_util_pct=95.9 |
| run1 | S10_window_50ms | INFO | governor CPU > 5% of one CPU => not viable | governor_cpu_pct=0.58 pulses_per_s=19.1 hog_util_pct=96.0 |
| run1 | S10_window_100ms | INFO | governor CPU > 5% of one CPU => not viable | governor_cpu_pct=0.38 pulses_per_s=9.6 hog_util_pct=96.9 |
| run1 | S10_window_200ms | INFO | governor CPU > 5% of one CPU => not viable | governor_cpu_pct=0.18 pulses_per_s=4.9 hog_util_pct=96.8 |
