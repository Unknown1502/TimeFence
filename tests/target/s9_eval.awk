# S9 verdict (docs/TEST_PLAN.md S9: "Server-side CPU billed to the server, not the client partition. Measured and documented
# as a known escape."). Input: whitespace-separated key=value tokens (made by s9_collect.sh). Output: ONE line
#   VERDICT <PASS|FAIL|INCOMPLETE> <reason> | escape=<what was observed about the server's priority>
# Only quantities named in that sentence are tested; there are no free thresholds:
#   INCOMPLETE  a value is missing or not a plain number, the server did not serve every request, or no request arrived from a
#               demoted sender (then the scenario did not set up "demoted client -> server")
#   FAIL        (A) the server's own CPU clock shows less than the work its requests asked for, or
#               (B) the partition was accounted MORE CPU than the client process itself used (the sum of per-window partition
#               consumption is a telescoping sum of the CLIENT's CPU-clock readings, so it can never exceed the client's final
#               CPU clock; exceeding it means other CPU was billed to the client partition)
#   PASS        neither
# Awk numbers are doubles: every value is an integer below 2^53 (CPU nanoseconds), so the comparisons are exact.
BEGIN { RS = "[ \t\r\n]+" }
NF > 0 {
    i = index($0, "=")
    if (i > 1) { v[substr($0, 1, i - 1)] = substr($0, i + 1) }
}
function isnum(s) { return s ~ /^[0-9]+$/ }
END {
    n = split("requests served work_ms_total server_cpu_ns client_cpu_ns part_consumed_ns demoted_seen demoted_prio_max", need, " ")
    for (k = 1; k <= n; k++) {
        if (!(need[k] in v)) { print "VERDICT INCOMPLETE missing " need[k] " | escape=unknown"; exit }
        if (!(need[k] == "demoted_prio_max" ? v[need[k]] ~ /^-?[0-9]+$/ : isnum(v[need[k]]))) { print "VERDICT INCOMPLETE not a number: " need[k] "=" v[need[k]] " | escape=unknown"; exit }
    }
    esc = "unknown"
    if (v["demoted_prio_max"] + 0 > 1) { esc = "server worked at priority up to " v["demoted_prio_max"] " while its sender was demoted (the demotion did not follow the request: known escape)" }
    else { esc = "server worked at priority " v["demoted_prio_max"] " while its sender was demoted (demotion followed the request)" }
    if (v["served"] + 0 != v["requests"] + 0) { print "VERDICT INCOMPLETE server served " v["served"] " of " v["requests"] " requests | escape=" esc; exit }
    if (v["demoted_seen"] + 0 < 1) { print "VERDICT INCOMPLETE no request was sent by a demoted client | escape=" esc; exit }
    bad = ""
    if (v["server_cpu_ns"] + 0 < (v["work_ms_total"] + 0) * 1000000) { bad = bad "(A) server CPU clock " v["server_cpu_ns"] " ns is below the requested work " (v["work_ms_total"] + 0) * 1000000 " ns; " }
    if (v["part_consumed_ns"] + 0 > v["client_cpu_ns"] + 0) { bad = bad "(B) partition accounted " v["part_consumed_ns"] " ns, more than the client's own CPU " v["client_cpu_ns"] " ns (server CPU billed to the client partition); " }
    if (bad != "") { print "VERDICT FAIL " bad "| escape=" esc; exit }
    print "VERDICT PASS server CPU " v["server_cpu_ns"] " ns on the server clock; partition accounted " v["part_consumed_ns"] " ns <= client CPU " v["client_cpu_ns"] " ns | escape=" esc
}
