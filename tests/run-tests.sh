#!/usr/bin/env bash
# run-tests.sh - tests for bin/health-check.sh using fixture files (no root, no real system state needed).
# Usage: bash tests/run-tests.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HC="$here/../bin/health-check.sh"
F="$here/fixtures"
pass=0 fail=0

# Baseline environment: everything healthy, no real system data used.
base_env() {
    export HC_DF="$F/df_ok.txt" HC_DF_INODES="$F/df_inodes.txt" HC_MEMINFO="$F/meminfo_ok.txt"
    export HC_LOADAVG="$F/load_ok.txt" HC_NPROC=2 HC_FAILED_UNITS="$F/units_none.txt"
    export HC_REBOOT_FLAG="$F/does-not-exist"
}

# t <name> <expected-exit> <expected-output-regex|""> -- command...
t() {
    local name=$1 want=$2 pattern=$3; shift 4
    local out rc
    out=$("$@" 2>&1); rc=$?
    if [[ $rc -eq $want && ( -z $pattern || $out =~ $pattern ) ]]; then
        pass=$((pass + 1)); printf 'ok   %s\n' "$name"
    else
        fail=$((fail + 1)); printf 'FAIL %s (exit %s, want %s)\n%s\n' "$name" "$rc" "$want" "$out"
    fi
}

base_env
t "all healthy -> OK"                     0 "SUMMARY: OK"              -- "$HC"
t "snap mounts ignored by default"        0 ""                         -- bash -c "! \"$HC\" | grep -q /snap"
t "mount point with spaces handled"       0 "/data/my files 21% used"  -- "$HC"
t "inode '-' value skipped"               0 ""                         -- bash -c "! \"$HC\" | grep -q 'my files -'"
t "version flag"                          0 "health-check.sh 1\\."     -- "$HC" --version

HC_DF="$F/df_warn.txt"  t "disk 85% -> WARNING"   1 "WARNING.*/ 85% used"      -- "$HC"
HC_DF="$F/df_crit.txt"  t "disk 96% -> CRITICAL"  2 "CRITICAL.*/boot 96% used" -- "$HC"
HC_DF="$F/df_warn.txt"  t "custom thresholds"     0 "SUMMARY: OK"              -- "$HC" --warn 90 --crit 95
HC_MEMINFO="$F/meminfo_crit.txt" t "memory 95% -> CRITICAL" 2 "memory 95% used" -- "$HC"
HC_LOADAVG="$F/load_high.txt"    t "load 4.5/CPU -> CRITICAL" 2 "4.50 per CPU"  -- "$HC"
HC_LOADAVG="$F/load_high.txt"    t "load threshold override"  1 "WARNING.*load" -- "$HC" --load-warn 4 --load-crit 5
HC_FAILED_UNITS="$F/units_failed.txt" t "failed units -> WARNING" 1 "failed units: nginx.service backup.timer" -- "$HC"
HC_REBOOT_FLAG="$F/reboot_flag"  t "reboot pending -> WARNING" 1 "reboot required" -- "$HC"
HC_DF="$F/df_crit.txt"  t "skip disk"            0 "SUMMARY: OK"              -- "$HC" --skip disk
HC_DF="$F/df_warn.txt"  t "quiet shows only problems" 1 "^\\[WARNING" -- "$HC" -q

t "JSON is valid and has status"          0 '"status": "OK"' -- bash -c "\"$HC\" --json | python3 -m json.tool"

conf=$(mktemp); printf 'WARN=50\nCRIT = 60\nSKIP="reboot"\n' > "$conf"
HC_DF="$F/df_ok.txt"    t "config file applied" 0 "SUMMARY: OK" -- "$HC" --config "$conf"
# shellcheck disable=SC2016  # intentional: this string must NOT expand
printf 'WARN=$(touch /tmp/hc-pwned)\n' > "$conf"
t "config is parsed, never executed"       3 "WARN must be an integer" -- "$HC" --config "$conf"
t "no command injection via config"        0 "" -- bash -c "[ ! -e /tmp/hc-pwned ]"
rm -f "$conf"

t "unknown option -> exit 3"              3 "unknown option" -- "$HC" --bogus
t "missing value -> exit 3"               3 "needs a value"  -- "$HC" --warn
t "warn > crit -> exit 3"                 3 "must not exceed" -- "$HC" --warn 95 --crit 90
t "bad skip name -> exit 3"               3 "unknown check"  -- "$HC" --skip cpu

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
