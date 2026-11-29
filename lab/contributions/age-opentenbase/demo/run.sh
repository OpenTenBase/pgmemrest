#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( $# > 1 )); then
    printf 'Usage: %s [NEW_LOG_DIRECTORY]\n' "$0" >&2
    exit 2
fi

demo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${LABULT_RUNTIME:-/tmp/labult-otb-$(id -u)}/C
psql_bin=${AGE_DEMO_PSQL:-$runtime/binpkg/bin/psql}
if [[ -z ${AGE_DEMO_PSQL:-} ]]; then
    export LD_LIBRARY_PATH="$runtime/binpkg/lib:$runtime/compat/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
if ! command -v -- "$psql_bin" > /dev/null; then
    printf 'psql not found: %s\n' "$psql_bin" >&2
    exit 2
fi

export PGCONNECT_TIMEOUT=${PGCONNECT_TIMEOUT:-5}
unset PGOPTIONS PGSERVICE PGSERVICEFILE PGHOSTADDR
user=${AGE_DEMO_USER:-opentenbase}
maintenance_db=${AGE_DEMO_MAINTENANCE_DB:-postgres}
demo_db="labult_age_demo_$(date -u +%Y%m%d_%H%M%S)_$$"
if [[ ! $maintenance_db =~ ^[a-zA-Z_][a-zA-Z0-9_]{0,62}$ ]]; then
    printf 'AGE_DEMO_MAINTENANCE_DB must be a simple database name.\n' >&2
    exit 2
fi

declare -A names=(
    [cn]="${AGE_DEMO_CN_NAME:-cn0001}"
    [dn1]="${AGE_DEMO_DN1_NAME:-dn0001}"
    [dn2]="${AGE_DEMO_DN2_NAME:-dn0002}"
)
declare -A hosts=(
    [cn]="${AGE_DEMO_CN_HOST:-127.0.0.1}"
    [dn1]="${AGE_DEMO_DN1_HOST:-127.0.0.1}"
    [dn2]="${AGE_DEMO_DN2_HOST:-127.0.0.1}"
)
declare -A ports=(
    [cn]="${AGE_DEMO_CN_PORT:-26606}"
    [dn1]="${AGE_DEMO_DN1_PORT:-26607}"
    [dn2]="${AGE_DEMO_DN2_PORT:-26608}"
)
if [[ ${names[cn]} == "${names[dn1]}" || ${names[cn]} == "${names[dn2]}" ||
      ${names[dn1]} == "${names[dn2]}" ]]; then
    printf 'Expected three distinct node names.\n' >&2
    exit 2
fi

if (( $# == 1 )); then
    mkdir -- "$1"
    log_dir=$(cd -- "$1" && pwd)
else
    log_dir=$(mktemp -d "${TMPDIR:-/tmp}/labult-age-demo.XXXXXXXX")
fi

summary() {
    printf '%s\n' "$1" | tee -a "$log_dir/summary.log"
}

finish() {
    local status=$?
    summary "exit_code=$status" || :
}
trap finish EXIT

run_psql() {
    local stage=$1 endpoint=$2 database=$3
    shift 3
    local logfile="$log_dir/$stage.log"
    local -a command=(
        "$psql_bin" -X -w -h "${hosts[$endpoint]}" -p "${ports[$endpoint]}"
        -U "$user" -d "$database" -v ON_ERROR_STOP=1 -v VERBOSITY=verbose -P pager=off -a "$@"
    )
    local status=0
    local -a command_status

    summary "$stage on ${names[$endpoint]} in $database" || return
    {
        printf 'command'
        printf ' %q' "${command[@]}"
        printf '\n'
    } | tee "$logfile" || return
    "${command[@]}" 2>&1 | tee -a "$logfile" || {
        command_status=("${PIPESTATUS[@]}")
        status=${command_status[0]}
        if (( status == 0 )); then
            status=${command_status[1]}
        fi
    }
    printf '\nexit_code=%d\n' "$status" | tee -a "$logfile" || return
    return "$status"
}

check_hop_error() {
    local stage=$1 sqlstate=$2 left_node=$3 left_graph=$4 right_node=$5 right_graph=$6 start_key=$7
    local status=0
    run_psql "$stage" cn "$demo_db" -v "left_dn=$left_node" -v "left_graph=$left_graph" \
        -v "right_dn=$right_node" -v "right_graph=$right_graph" -v "start_key=$start_key" \
        -f "$demo_dir/call-two-hop.sql" || status=$?

    if (( status != 3 )) ||
        ! LC_ALL=C grep -Eq "ERROR:[[:space:]]+(\($sqlstate\)|$sqlstate:)" "$log_dir/$stage.log"; then
        summary "FAIL $stage expected psql exit 3 and SQLSTATE $sqlstate; got exit $status"
        return 1
    fi
    summary "PASS $stage with SQLSTATE $sqlstate"
}

summary "started=$(date -Iseconds)"
summary "database=$demo_db"
summary "evidence_directory=$log_dir"
run_psql 01-dn1-endpoint dn1 "$maintenance_db" -v "expected_node=${names[dn1]}" \
    -v expected_type=D -f "$demo_dir/endpoint.sql"
run_psql 02-dn2-endpoint dn2 "$maintenance_db" -v "expected_node=${names[dn2]}" \
    -v expected_type=D -f "$demo_dir/endpoint.sql"
run_psql 03-cn-create-db cn "$maintenance_db" -v "expected_node=${names[cn]}" \
    -v expected_type=C -f "$demo_dir/endpoint.sql" -c "CREATE DATABASE \"$demo_db\";"
run_psql 04-cn-install cn "$demo_db" -c 'CREATE EXTENSION age;' -f "$demo_dir/../distribution/two-hop.sql"
run_psql 05-dn1-seed dn1 "$demo_db" -f "$demo_dir/left.sql"
run_psql 06-dn2-seed dn2 "$demo_db" -f "$demo_dir/right.sql"
run_psql 07-dn1-proof dn1 "$demo_db" -v fragment=age_demo_left \
    -v 'expected_rows=[["start","left_a","bridge"],["start","left_b","bridge"],["start","left_dead_end","dead_end"],["left_target","left_local","bridge"],["stranded","left_stranded","dead_end"]]' \
    -f "$demo_dir/verify-dn.sql"
run_psql 08-dn2-proof dn2 "$demo_db" -v fragment=age_demo_right \
    -v 'expected_rows=[["bridge","right_a","finish_a"],["bridge","right_b","finish_b"],["bridge-extra","right_unrelated","dead_end"]]' \
    -f "$demo_dir/verify-dn.sql"
run_psql 09-cn-proof cn "$demo_db" -v "left_dn=${names[dn1]}" -v "right_dn=${names[dn2]}" \
    -f "$demo_dir/verify-cn.sql"
check_hop_error 10-cn-same-dn 22023 "${names[dn1]}" age_demo_left "${names[dn1]}" age_demo_right start
check_hop_error 11-cn-invalid-start 22023 "${names[dn1]}" age_demo_left "${names[dn2]}" age_demo_right 'has space'
check_hop_error 12-cn-invalid-node 42704 "${names[cn]}" age_demo_left "${names[dn2]}" age_demo_right start
check_hop_error 13-cn-missing-left-graph 3F000 "${names[dn1]}" age_demo_missing "${names[dn2]}" age_demo_right start
check_hop_error 14-cn-missing-right-graph-with-empty-hop 3F000 \
    "${names[dn1]}" age_demo_left "${names[dn2]}" age_demo_missing absent

run_psql 15-dn1-overflow-fixture dn1 "$demo_db" -v fragment=age_demo_limit_left \
    -v source_key=limit_start -v destination_key=bridge -f "$demo_dir/overflow.sql"
run_psql 16-dn2-overflow-fixture dn2 "$demo_db" -v fragment=age_demo_limit_right \
    -v source_key=bridge -v destination_key=limit_finish -f "$demo_dir/overflow.sql"
check_hop_error 17-cn-left-overflow 54000 \
    "${names[dn1]}" age_demo_limit_left "${names[dn2]}" age_demo_right limit_start
check_hop_error 18-cn-right-overflow 54000 \
    "${names[dn1]}" age_demo_left "${names[dn2]}" age_demo_limit_right start
summary 'PASS all AGE two-hop demo checks'
