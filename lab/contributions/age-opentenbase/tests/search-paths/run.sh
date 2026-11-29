#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( $# != 2 )); then
    printf 'Usage: %s PUBLIC_PACKAGE NEW_OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi
: "${LABULT_RUNTIME:?set to the prepared three-DN runtime root}"
public=$(cd "$1" && pwd)
controls=$(cd "$(dirname "$0")" && pwd)
mkdir -- "$2"
out=$(cd "$2" && pwd)
cd "$public"

run() {
    local stage=$1 status=0
    shift
    {
        printf 'date=%s\nworking_directory=%s\nLABULT_RUNTIME=%s\ncommand' "$(date -Iseconds)" "$PWD" "$LABULT_RUNTIME"
        printf ' %q' "$@"
        printf '\n'
    } > "$out/$stage.log"
    "$@" >> "$out/$stage.log" 2>&1 || status=$?
    printf '\nexit_code=%s\n' "$status" >> "$out/$stage.log"
    printf '%s exit_code=%s\n' "$stage" "$status" | tee -a "$out/status.log"
    return "$status"
}

run public-demo ./demo/multi-dn/run.sh "$out/public-demo"
db=$(sed -n 's/^database=//p' "$out/public-demo/summary.log")
[[ $db =~ ^labult_age_paths_[0-9]{8}_[0-9]{6}_[0-9]+$ ]]

for i in 1 2 3; do
    run "seed-dn$i" ./cluster.sh C psql "dn000$i" -d "$db" -a -v "dn_index=$i" -f "$controls/seed.sql"
done
run cn-positive ./cluster.sh C psql cn0001 -d "$db" -a -f "$controls/check.sql"

expect_error() {
    local key=$1 depth=$2 state=$3 message=$4 status=0
    run "$key" ./cluster.sh C psql cn0001 -d "$db" -a -v "start_key=$key" -v "depth=$depth" \
        -f "$controls/error.sql" || status=$?
    if [[ $status != 3 ]] || ! grep -Eq "ERROR:[[:space:]]+(\\($state\\)|$state:)[[:space:]]+$message" "$out/$key.log"; then
        printf 'Expected psql exit 3, SQLSTATE %s, and message matching %s\n' "$state" "$message" >&2
        return 1
    fi
    printf 'PASS %s SQLSTATE=%s\n' "$key" "$state" | tee -a "$out/status.log"
}

expect_error review_cap65 2 54000 'search_paths exceeds the 4096 path limit at hop 2'
expect_error review_fan 2 54000 'search_paths exceeds the 256 key frontier limit at hop 2'
expect_error review_dup 1 22000 'AGE graph age_demo_cluster on node dn0002 returned a duplicate edge key at hop 1'
printf 'PASS independent three-DN regression suite\n' | tee -a "$out/status.log"
