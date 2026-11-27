#!/usr/bin/env bash
# health-check.sh - fast, dependency-free health check for Linux servers.
#
# Checks disk and inode usage, memory, swap, load per CPU, failed systemd units and
# whether a reboot is pending. Prints a readable report or JSON, and exits with
# monitoring-friendly codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN (bad usage).
#
# Copyright (c) 2026 Yogish Baraskar. MIT licence - see LICENSE.
# https://github.com/yogishsea/linux-health-check

set -uo pipefail

VERSION="1.0.0"
PROG=${0##*/}

# ---------------------------------------------------------------- defaults
WARN=80            # % used: disk, inodes, memory
CRIT=90
SWAP_WARN=50       # % swap used
SWAP_CRIT=80
LOAD_WARN=1.5      # 1-minute load average per CPU
LOAD_CRIT=3.0
SKIP=""            # comma list: disk,inode,memory,swap,load,services,reboot
EXCLUDE_FS='^/(snap|run|sys|proc|dev)(/|$)'   # mount points to ignore (extended regex)
JSON=0
QUIET=0
CONFIG=""
DEFAULT_CONFIG="/etc/health-check.conf"

# Data sources - overridable for testing only (see tests/run-tests.sh)
MEMINFO=${HC_MEMINFO:-/proc/meminfo}
LOADAVG=${HC_LOADAVG:-/proc/loadavg}

# ---------------------------------------------------------------- results
declare -a R_CHECK=() R_TARGET=() R_STATUS=() R_VALUE=() R_MSG=()
WORST=0   # 0 OK, 1 WARNING, 2 CRITICAL

usage() {
    cat <<EOF
Usage: $PROG [options]

Checks disk, inodes, memory, swap, load, failed systemd units and pending reboot.

Options:
  -w, --warn PCT          warning threshold for disk/inode/memory use (default $WARN)
  -c, --crit PCT          critical threshold for disk/inode/memory use (default $CRIT)
      --swap-warn PCT     swap warning threshold (default $SWAP_WARN)
      --swap-crit PCT     swap critical threshold (default $SWAP_CRIT)
      --load-warn N       1-min load per CPU warning (default $LOAD_WARN)
      --load-crit N       1-min load per CPU critical (default $LOAD_CRIT)
      --skip LIST         skip checks: disk,inode,memory,swap,load,services,reboot
      --exclude-fs REGEX  ignore mount points matching REGEX (default '$EXCLUDE_FS')
  -j, --json              output JSON
  -q, --quiet             show only WARNING/CRITICAL lines (text mode)
      --config FILE       read settings from FILE (default $DEFAULT_CONFIG if it exists)
  -V, --version           print version
  -h, --help              show this help

Exit codes: 0 OK, 1 WARNING, 2 CRITICAL, 3 UNKNOWN (usage error)
EOF
}

die() { echo "$PROG: $*" >&2; exit 3; }

is_int()   { [[ $1 =~ ^[0-9]+$ ]]; }
is_num()   { [[ $1 =~ ^[0-9]+([.][0-9]+)?$ ]]; }
skipped()  { [[ ",$SKIP," == *",$1,"* ]]; }

# float_ge A B -> true if A >= B (awk, so no bc dependency)
float_ge() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'; }

add() {  # add <check> <target> <status> <value> <message>
    R_CHECK+=("$1"); R_TARGET+=("$2"); R_STATUS+=("$3"); R_VALUE+=("$4"); R_MSG+=("$5")
    case "$3" in
        CRITICAL) WORST=2 ;;
        WARNING)  (( WORST < 1 )) && WORST=1 ;;
    esac
}

level() {  # level <value> <warn> <crit> -> prints OK|WARNING|CRITICAL (integer compare)
    if   (( $1 >= $3 )); then echo CRITICAL
    elif (( $1 >= $2 )); then echo WARNING
    else echo OK; fi
}

# ---------------------------------------------------------------- config (parsed, never sourced)
load_config() {
    local file=$1 line key val
    [[ -r $file ]] || die "cannot read config file: $file"
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%%#*}                                    # strip comments
        line=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [[ -z $line ]] && continue
        [[ $line == *=* ]] || die "bad line in $file: '$line' (expected KEY=VALUE)"
        key=${line%%=*}; val=${line#*=}
        key=${key%"${key##*[![:space:]]}"}                 # trim spaces around '='
        val=${val#"${val%%[![:space:]]*}"}
        val=${val#\"}; val=${val%\"}; val=${val#\'}; val=${val%\'}
        case "$key" in
            WARN|CRIT|SWAP_WARN|SWAP_CRIT|LOAD_WARN|LOAD_CRIT|SKIP|EXCLUDE_FS)
                printf -v "$key" '%s' "$val" ;;
            *) die "unknown setting '$key' in $file" ;;
        esac
    done < "$file"
}

# ---------------------------------------------------------------- argument parsing
parse_args() {
    local opt
    while (( $# )); do
        opt=$1
        case "$opt" in
            -w|--warn|-c|--crit|--swap-warn|--swap-crit|--load-warn|--load-crit|--skip|--exclude-fs|--config)
                (( $# >= 2 )) || die "option $opt needs a value"
                case "$opt" in
                    -w|--warn)    WARN=$2 ;;
                    -c|--crit)    CRIT=$2 ;;
                    --swap-warn)  SWAP_WARN=$2 ;;
                    --swap-crit)  SWAP_CRIT=$2 ;;
                    --load-warn)  LOAD_WARN=$2 ;;
                    --load-crit)  LOAD_CRIT=$2 ;;
                    --skip)       SKIP=$2 ;;
                    --exclude-fs) EXCLUDE_FS=$2 ;;
                    --config)     ;;          # already loaded in main()
                esac
                shift 2 ;;
            -j|--json)      JSON=1;  shift ;;
            -q|--quiet)     QUIET=1; shift ;;
            -V|--version)   echo "$PROG $VERSION"; exit 0 ;;
            -h|--help)      usage; exit 0 ;;
            *)              usage >&2; die "unknown option: $opt" ;;
        esac
    done
}

validate() {
    local v
    for v in WARN CRIT SWAP_WARN SWAP_CRIT; do
        if ! is_int "${!v}" || (( ${!v} > 100 )); then
            die "$v must be an integer 0-100 (got '${!v}')"
        fi
    done
    for v in LOAD_WARN LOAD_CRIT; do
        is_num "${!v}" || die "$v must be a number (got '${!v}')"
    done
    (( WARN <= CRIT ))           || die "warning threshold ($WARN) must not exceed critical ($CRIT)"
    (( SWAP_WARN <= SWAP_CRIT )) || die "swap warning ($SWAP_WARN) must not exceed swap critical ($SWAP_CRIT)"
    float_ge "$LOAD_CRIT" "$LOAD_WARN" || die "load warning ($LOAD_WARN) must not exceed load critical ($LOAD_CRIT)"
    local c
    IFS=',' read -r -a _skips <<< "$SKIP"
    for c in "${_skips[@]}"; do
        case "$c" in disk|inode|memory|swap|load|services|reboot|"") ;; *) die "unknown check in --skip: $c" ;; esac
    done
}

# ---------------------------------------------------------------- checks
df_output() {  # df_output <-P|-Pi>  (honours HC_DF / HC_DF_INODES for tests)
    if [[ $1 == -P && -n ${HC_DF:-} ]]; then cat "$HC_DF"; return; fi
    if [[ $1 == -Pi && -n ${HC_DF_INODES:-} ]]; then cat "$HC_DF_INODES"; return; fi
    local opts=(-P); [[ $1 == -Pi ]] && opts=(-P -i)
    LC_ALL=C df "${opts[@]}" -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null
}

check_fs() {  # check_fs <disk|inode>
    local kind=$1 flag=-P label="used" line pct mount st
    [[ $kind == inode ]] && { flag=-Pi; label="inodes used"; }
    while IFS= read -r line; do
        # fields: filesystem blocks used avail capacity mountpoint (mount point may contain spaces)
        pct=$(awk '{print $5}' <<< "$line"); pct=${pct%\%}
        mount=$(awk '{ for (i = 6; i <= NF; i++) printf "%s%s", $i, (i < NF ? " " : "") }' <<< "$line")
        [[ -z $mount || $pct == "-" ]] && continue
        is_int "$pct" || continue
        [[ -n $EXCLUDE_FS && $mount =~ $EXCLUDE_FS ]] && continue
        st=$(level "$pct" "$WARN" "$CRIT")
        add "$kind" "$mount" "$st" "$pct" "$mount ${pct}% $label"
    done < <(df_output "$flag" | tail -n +2)
}

meminfo_kb() { awk -v k="$1:" '$1 == k { print $2; exit }' "$MEMINFO"; }

check_memory() {
    local total avail used st
    total=$(meminfo_kb MemTotal); avail=$(meminfo_kb MemAvailable)
    if [[ -z $total || -z $avail || $total -eq 0 ]]; then
        add memory "ram" OK "-" "memory: MemAvailable not reported, skipped"; return
    fi
    used=$(( (total - avail) * 100 / total ))
    st=$(level "$used" "$WARN" "$CRIT")
    add memory "ram" "$st" "$used" "memory ${used}% used ($(( avail / 1024 )) MiB available)"
}

check_swap() {
    local total free used st
    total=$(meminfo_kb SwapTotal); free=$(meminfo_kb SwapFree)
    if [[ -z $total || $total -eq 0 ]]; then
        add swap "swap" OK 0 "swap not configured"; return
    fi
    used=$(( (total - free) * 100 / total ))
    st=$(level "$used" "$SWAP_WARN" "$SWAP_CRIT")
    add swap "swap" "$st" "$used" "swap ${used}% used"
}

check_load() {
    local load1 cpus per st=OK
    read -r load1 _ < "$LOADAVG"
    cpus=${HC_NPROC:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo 1)}
    is_int "$cpus" && (( cpus > 0 )) || cpus=1
    per=$(awk -v l="$load1" -v c="$cpus" 'BEGIN { printf "%.2f", l / c }')
    if   float_ge "$per" "$LOAD_CRIT"; then st=CRITICAL
    elif float_ge "$per" "$LOAD_WARN"; then st=WARNING; fi
    add load "1min" "$st" "$per" "load ${load1} on ${cpus} CPU(s) = ${per} per CPU"
}

check_services() {
    local failed count
    if [[ -n ${HC_FAILED_UNITS:-} ]]; then
        failed=$(cat "$HC_FAILED_UNITS")
    elif command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
        failed=$(systemctl list-units --state=failed --no-legend --plain 2>/dev/null | awk '{print $1}')
    else
        add services "systemd" OK 0 "systemd not running, skipped"; return
    fi
    count=$(grep -c . <<< "$failed")
    if (( count > 0 )); then
        add services "systemd" WARNING "$count" "failed units: $(paste -sd' ' <<< "$failed")"
    else
        add services "systemd" OK 0 "no failed systemd units"
    fi
}

check_reboot() {
    local flag=${HC_REBOOT_FLAG:-/var/run/reboot-required}
    if [[ -e $flag ]]; then
        add reboot "os" WARNING 1 "reboot required (package updates)"; return
    fi
    if [[ -z ${HC_REBOOT_FLAG:-} ]] && command -v needs-restarting >/dev/null 2>&1; then
        if ! timeout 30 needs-restarting -r >/dev/null 2>&1; then
            add reboot "os" WARNING 1 "reboot required (needs-restarting -r)"; return
        fi
    fi
    add reboot "os" OK 0 "no reboot pending"
}

# ---------------------------------------------------------------- output
status_name() { case $1 in 0) echo OK ;; 1) echo WARNING ;; *) echo CRITICAL ;; esac; }

json_escape() { local s=$1; s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\t'/ }; s=${s//$'\n'/ }; printf '%s' "$s"; }

print_text() {
    local i host; host=$(hostname 2>/dev/null || echo unknown)
    for i in "${!R_CHECK[@]}"; do
        [[ $QUIET -eq 1 && ${R_STATUS[$i]} == OK ]] && continue
        printf '[%-8s] %-8s %s\n' "${R_STATUS[$i]}" "${R_CHECK[$i]}" "${R_MSG[$i]}"
    done
    printf 'SUMMARY: %s - %s on %s\n' "$(status_name "$WORST")" "${#R_CHECK[@]} checks" "$host"
}

print_json() {
    local i host sep=""; host=$(hostname 2>/dev/null || echo unknown)
    printf '{"host":"%s","version":"%s","status":"%s","checks":[' \
        "$(json_escape "$host")" "$VERSION" "$(status_name "$WORST")"
    for i in "${!R_CHECK[@]}"; do
        printf '%s{"check":"%s","target":"%s","status":"%s","value":"%s","message":"%s"}' "$sep" \
            "${R_CHECK[$i]}" "$(json_escape "${R_TARGET[$i]}")" "${R_STATUS[$i]}" \
            "$(json_escape "${R_VALUE[$i]}")" "$(json_escape "${R_MSG[$i]}")"
        sep=","
    done
    printf ']}\n'
}

# ---------------------------------------------------------------- main
main() {
    local i
    for (( i = 1; i <= $#; i++ )); do       # find --config first, so CLI options override the file
        if [[ ${!i} == --config ]]; then
            local n=$(( i + 1 )); CONFIG=${!n:-}; [[ -n $CONFIG ]] || die "--config needs a file"
        fi
    done
    if [[ -n $CONFIG ]]; then load_config "$CONFIG"
    elif [[ -r $DEFAULT_CONFIG ]]; then load_config "$DEFAULT_CONFIG"; fi

    parse_args "$@"
    validate

    skipped disk     || check_fs disk
    skipped inode    || check_fs inode
    skipped memory   || check_memory
    skipped swap     || check_swap
    skipped load     || check_load
    skipped services || check_services
    skipped reboot   || check_reboot

    if (( JSON )); then print_json; else print_text; fi
    exit "$WORST"
}

main "$@"
