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
demo_db="labult_age_paths_$(date -u +%Y%m%d_%H%M%S)_$$"
fragment=age_demo_cluster
partial_fragment=age_demo_partial
if [[ ! $maintenance_db =~ ^[a-zA-Z_][a-zA-Z0-9_]{0,62}$ ]]; then
    printf 'AGE_DEMO_MAINTENANCE_DB must be a simple database name.\n' >&2
    exit 2
fi

declare -A names=(
    [cn]="${AGE_DEMO_CN_NAME:-cn0001}"
    [dn1]="${AGE_DEMO_DN1_NAME:-dn0001}"
    [dn2]="${AGE_DEMO_DN2_NAME:-dn0002}"
    [dn3]="${AGE_DEMO_DN3_NAME:-dn0003}"
)
declare -A hosts=(
    [cn]="${AGE_DEMO_CN_HOST:-127.0.0.1}"
    [dn1]="${AGE_DEMO_DN1_HOST:-127.0.0.1}"
    [dn2]="${AGE_DEMO_DN2_HOST:-127.0.0.1}"
    [dn3]="${AGE_DEMO_DN3_HOST:-127.0.0.1}"
)
declare -A ports=(
    [cn]="${AGE_DEMO_CN_PORT:-26606}"
    [dn1]="${AGE_DEMO_DN1_PORT:-26607}"
    [dn2]="${AGE_DEMO_DN2_PORT:-26608}"
    [dn3]="${AGE_DEMO_DN3_PORT:-26609}"
)
declare -A expected_rows=(
    [dn1]='[["start","first_b","bridge"],["long_start","long_a","long1"],["long3","long_d","long4"],["finish","return_to_start","start"],["start","shared","bridge"],["stranded","stranded_link","dead_end"]]'
    [dn2]='[["long1","long_b","long2"],["long4","long_e","long5"],["bridge","shared","relay"],["bridge-extra","wrong_graphid","dead_end"]]'
    [dn3]='[["long2","long_c","long3"],["long5","long_f","long_finish"],["relay","third","finish"],["Bridge","wrong_case","wrong_case"]]'
)

if (( $# == 1 )); then
    mkdir -- "$1"
    log_dir=$(cd -- "$1" && pwd)
else
    log_dir=$(mktemp -d "${TMPDIR:-/tmp}/labult-age-multi-dn.XXXXXXXX")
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

check_search_error() {
    local stage=$1 sqlstate=$2 graph=$3 start_key=$4 hops=$5
    local missing_node=${6:-}
    local status=0
    run_psql "$stage" cn "$demo_db" -A -t -v "fragment=$graph" -v "start_key=$start_key" \
        -v "hop_count=$hops" -f "$demo_dir/call-search.sql" || status=$?

    local logfile="$log_dir/$stage.log" diagnostic
    if (( status != 3 )) ||
        ! diagnostic=$(LC_ALL=C grep -E "ERROR:[[:space:]]+(\($sqlstate\)|$sqlstate:)" "$logfile"); then
        summary "FAIL $stage expected psql exit 3 and SQLSTATE $sqlstate, got exit $status"
        return 1
    fi
    if [[ -n $missing_node && $diagnostic != *"AGE graph $graph is missing on node $missing_node"* ]]; then
        summary "FAIL $stage expected missing graph $graph on $missing_node"
        return 1
    fi
    if LC_ALL=C grep -q '^AGE_PATH_RESULT|' "$logfile"; then
        summary "FAIL $stage returned a row before reporting SQLSTATE $sqlstate"
        return 1
    fi
    summary "PASS $stage with SQLSTATE $sqlstate and no result rows"
}

summary "started=$(date -Iseconds)"
summary "database=$demo_db"
summary "evidence_directory=$log_dir"

for number in 1 2 3; do
    endpoint="dn$number"
    run_psql "0$number-$endpoint-endpoint" "$endpoint" "$maintenance_db" \
        -v "expected_node=${names[$endpoint]}" -v expected_type=D -f "$demo_dir/../endpoint.sql"
done

node_vars=(-v "dn1=${names[dn1]}" -v "dn2=${names[dn2]}" -v "dn3=${names[dn3]}")
run_psql 04-cn-create-db cn "$maintenance_db" -v "expected_node=${names[cn]}" -v expected_type=C \
    "${node_vars[@]}" -f "$demo_dir/../endpoint.sql" -f "$demo_dir/topology.sql" \
    -c "CREATE DATABASE \"$demo_db\";"
run_psql 05-cn-install cn "$demo_db" -c 'CREATE EXTENSION age;' \
    -f "$demo_dir/../../distribution/two-hop.sql" -f "$demo_dir/../../distribution/search-paths.sql"

for number in 1 2 3; do
    endpoint="dn$number"
    run_psql "06-$endpoint-seed" "$endpoint" "$demo_db" -v "fragment=$fragment" \
        -v "fragment_id=$number" -f "$demo_dir/seed.sql"
    if (( number < 3 )); then
        run_psql "07-$endpoint-seed-partial" "$endpoint" "$demo_db" -v "fragment=$partial_fragment" \
            -v "fragment_id=$number" -f "$demo_dir/seed.sql"
    fi
done

for number in 1 2 3; do
    endpoint="dn$number"
    extra_vars=()
    if (( number == 3 )); then
        extra_vars=(-v "missing_fragment=$partial_fragment")
    fi
    run_psql "08-$endpoint-proof" "$endpoint" "$demo_db" -v "fragment=$fragment" \
        -v "expected_rows=${expected_rows[$endpoint]}" "${extra_vars[@]}" -f "$demo_dir/verify-dn.sql"
    if (( number < 3 )); then
        run_psql "09-$endpoint-proof-partial" "$endpoint" "$demo_db" -v "fragment=$partial_fragment" \
            -v "expected_rows=${expected_rows[$endpoint]}" -f "$demo_dir/verify-dn.sql"
    fi
done

run_psql 10-cn-proof cn "$demo_db" "${node_vars[@]}" -v "fragment=$fragment" \
    -v "partial_fragment=$partial_fragment" -f "$demo_dir/verify-cn.sql"
check_search_error 11-cn-missing-dn3 3F000 "$partial_fragment" start 1 "${names[dn3]}"
check_search_error 12-cn-missing-dn3-from-absent-start 3F000 "$partial_fragment" absent 1 "${names[dn3]}"
check_search_error 13-cn-hop-zero 22023 "$fragment" start 0
check_search_error 14-cn-hop-seven 22023 "$fragment" start 7

summary 'PASS all AGE three-DN path search demo checks'
