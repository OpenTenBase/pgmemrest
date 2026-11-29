#!/usr/bin/env bash
set -euo pipefail

if (( $# != 2 )); then
    printf 'Usage from package root: bash %s DEMO_DATABASE NEW_LOG_DIRECTORY\n' "$0" >&2
    exit 2
fi
database=$1
out=$2
if [[ ! $database =~ ^labult_age_demo_[0-9]{8}_[0-9]{6}_[0-9]+$ ]]; then
    printf 'Expected a database allocated by demo/run.sh.\n' >&2
    exit 2
fi
mkdir -- "$out"
run_sql() {
    local node=$1 source=$2 logfile="$out/$3.log" status=0
    local -a command=(./cluster.sh C psql "$node" -d "$database" -X -w -P pager=off -a -f "$source")
    {
        printf 'cwd=%s\nLABULT_RUNTIME=%s\ncommand=' "$PWD" "${LABULT_RUNTIME:-}"
        printf ' %q' "${command[@]}"
        printf '\n'
        "${command[@]}" || status=$?
        printf 'exit_code=%s\n' "$status"
    } > "$logfile" 2>&1
    printf '%s exit_code=%s\n' "$logfile" "$status"
    return "$status"
}
run_sql cn0001 official-port/smoke.sql native-smoke
run_sql dn0001 tests/limit-left.sql exact-left
run_sql dn0002 tests/limit-right.sql exact-right
run_sql cn0001 tests/limit-cn.sql exact-cn
