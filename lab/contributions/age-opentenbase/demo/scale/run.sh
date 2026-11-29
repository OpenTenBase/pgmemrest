#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( $# > 1 )); then
    printf 'Usage: %s [NEW_LOG_DIRECTORY]\n' "$0" >&2
    exit 2
fi

demo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
project_dir=$(cd -- "$demo_dir/../.." && pwd)
cluster="$project_dir/cluster.sh"
if [[ ! -x $cluster ]]; then
    cluster="$project_dir/../cluster.sh"
fi
if [[ ! -x $cluster ]]; then
    printf 'Cannot find the executable cluster.sh for %s\n' "$demo_dir" >&2
    exit 2
fi

if (( $# == 1 )); then
    mkdir -- "$1"
    log_dir=$(cd -- "$1" && pwd)
else
    log_dir=$(mktemp -d "${TMPDIR:-/tmp}/labult-age-nine-dn.XXXXXXXX")
fi

demo_db="labult_age_scale_$(date -u +%Y%m%d_%H%M%S)_$$"
fragment=age_demo_scale

summary() {
    printf '%s\n' "$1" | tee -a "$log_dir/summary.log"
}

finish() {
    local status=$?
    summary "exit_code=$status" || :
}
trap finish EXIT

run_psql() {
    local stage=$1 node=$2 database=$3
    shift 3
    local logfile="$log_dir/$stage.log"
    local -a command=(
        "$cluster" C psql "$node" -d "$database" -w -v VERBOSITY=verbose -P pager=off -a "$@"
    )
    local status=0
    local -a pipeline_status

    summary "$stage on $node in $database" || return
    {
        printf 'command'
        printf ' %q' "${command[@]}"
        printf '\n'
    } | tee "$logfile" || return
    "${command[@]}" 2>&1 | tee -a "$logfile" || {
        pipeline_status=("${PIPESTATUS[@]}")
        status=${pipeline_status[0]}
        if (( status == 0 )); then
            status=${pipeline_status[1]}
        fi
    }
    printf '\nexit_code=%d\n' "$status" | tee -a "$logfile" || return
    return "$status"
}

summary "started=$(date -Iseconds)"
summary "database=$demo_db"
summary "evidence_directory=$log_dir"

run_psql 00-cn-create-db cn0001 postgres -v expected_node=cn0001 -v expected_type=C \
    -f "$demo_dir/../endpoint.sql" -f "$demo_dir/topology.sql" \
    -c "CREATE DATABASE \"$demo_db\";"
run_psql 01-cn-install cn0001 "$demo_db" -c 'CREATE EXTENSION age;' \
    -f "$project_dir/distribution/two-hop.sql" -f "$project_dir/distribution/search-paths.sql"

for (( number = 1; number <= 9; number++ )); do
    printf -v node 'dn%04d' "$number"
    run_psql "02-$node-seed-verify" "$node" "$demo_db" -v "fragment=$fragment" \
        -v "node_number=$number" -v "expected_node=$node" -v "expected_port=$((26606 + number))" \
        -f "$demo_dir/seed-dn.sql"
done

run_psql 03-cn-verify cn0001 "$demo_db" -v "fragment=$fragment" -f "$demo_dir/verify-cn.sql"
summary 'PASS all AGE nine-DN path search checks'
