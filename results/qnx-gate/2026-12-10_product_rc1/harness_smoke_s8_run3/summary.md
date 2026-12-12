| run | check | status | threshold | measured |
|---|---|---|---|---|
| run1 | S8_sigterm_restores | PASS | caught enforced with a thread at prio 1; after SIGTERM no thread left at priority 1; restore failures=0 | enforced_seen=1 prio1_before=2 prios_before=[1r 1r ] prios_after=[40r 30r ] |
| run1 | S8_sigkill_outcome | INFO | documented: SIGKILL cannot restore | enforced_seen=1 prio1_before=2 prios_before=[1r 1r ] prios_after=[1r 1r ] threads_left_at_1=2 |
