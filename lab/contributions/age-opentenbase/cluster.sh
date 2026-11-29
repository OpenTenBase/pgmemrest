#!/usr/bin/env bash
set -euo pipefail
umask 077

runtime=${LABULT_RUNTIME:-/tmp/labult-otb-$(id -u)}
layer=blobs/sha256/174f5685490326fc0a1c0f5570b8663732189b327007e47ff13d2ca59673db02

usage() {
    printf 'Usage: %s C {init|start|stop|psql NODE [psql options]}\n' "$0" >&2
    printf 'NODE is cn0001 or a configured datanode. C init accepts LABULT_C_DN_COUNT=2–9 (default 2).\n' >&2
    exit 2
}

profile=${1:-}
case "$profile" in
    C) base=26600 ;;
    *) usage ;;
esac
cluster="$runtime/$profile"
gtm_port=$((base + 4))
dn_count=2
if [[ $profile == C ]]; then
    if [[ ${2:-} == init ]]; then
        dn_count=${LABULT_C_DN_COUNT:-2}
    elif [[ -e $cluster/dn-count ]]; then
        if [[ ! -f $cluster/dn-count || ! -r $cluster/dn-count ]]; then
            printf 'Cannot read the C datanode count from %s/dn-count\n' "$cluster" >&2
            exit 1
        fi
        dn_count=$(<"$cluster/dn-count")
    fi
    if [[ ! $dn_count =~ ^[2-9]$ ]]; then
        printf 'C datanode count must be an integer from 2 to 9. Got %q\n' "$dn_count" >&2
        exit 2
    fi
fi

datanodes=()
declare -A port=( [cn0001]=$((base + 6)) )
declare -A type=( [cn0001]=coordinator )
for ((i = 1; i <= dn_count; i++)); do
    printf -v node 'dn%04d' "$i"
    datanodes+=("$node")
    # Keep SQL at offsets 6–15, pooler at 16–25, and forward at 26–35.
    port[$node]=$((base + 6 + i))
    type[$node]=datanode
done
nodes=("${datanodes[@]}" cn0001)
export PATH="$cluster/binpkg/bin:$PATH"
export LD_LIBRARY_PATH="$cluster/binpkg/lib:$cluster/compat/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PGCONNECT_TIMEOUT=5
unset PGOPTIONS PGSERVICE PGSERVICEFILE PGHOSTADDR

client() {
    local node=$1
    shift
    psql -X -h 127.0.0.1 -p "${port[$node]}" -U opentenbase -d postgres -v ON_ERROR_STOP=1 "$@"
}

check_port() {
    if (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; then
        printf 'C init requires port 127.0.0.1:%s to be free (%s).\n' "$1" "$2" >&2
        return 1
    fi
}

check_c_ports() {
    local node node_port
    check_port "$gtm_port" gtm0001 || return 1
    printf 'C init GTM gtm0001 uses port %s\n' "$gtm_port"
    for node in "${nodes[@]}"; do
        node_port=${port[$node]}
        check_port "$node_port" "$node SQL" || return 1
        check_port "$((node_port + 10))" "$node pooler" || return 1
        check_port "$((node_port + 20))" "$node forward" || return 1
        printf 'C init %s uses SQL %s, pooler %s, forward %s\n' \
            "$node" "$node_port" "$((node_port + 10))" "$((node_port + 20))"
    done
}

prepare() {
    local node node_port
    local package=${LABULT_OTB_PACKAGE:-}
    local centos=${LABULT_COMPAT_OCI:-}
    if [[ $runtime != /* || -L $runtime || -e $cluster || -L $cluster ]]; then
        printf 'Initialization requires an absolute runtime and a new cluster directory: %s\n' "$cluster" >&2
        return 1
    fi
    if [[ $profile == C ]]; then
        if [[ ! -r $package || ! -r $centos ]]; then
            printf 'Set LABULT_OTB_PACKAGE and LABULT_COMPAT_OCI to readable archive paths before init.\n' >&2
            return 1
        fi
        check_c_ports || return 1
    fi
    mkdir -p "$runtime"
    mkdir -m 700 "$cluster"
    if [[ $profile == C ]]; then
        printf '%s\n' "$dn_count" > "$cluster/dn-count"
    fi
    mkdir -m 700 "$cluster"/{binpkg,compat,socket}
    sha256sum "$package" "$centos"
    tar -xzf "$package" -C "$cluster/binpkg"
    tar -xOf "$centos" "$layer" |
        tar -xf - -C "$cluster/compat" --wildcards \
            'usr/lib64/libssl.so.10' 'usr/lib64/libssl.so.1.0.2k' \
            'usr/lib64/libcrypto.so.10' 'usr/lib64/libcrypto.so.1.0.2k' \
            'usr/lib64/libreadline.so.6*' 'usr/lib64/libtinfo.so.5*'
    postgres --version
    initgtm -Z gtm -D "$cluster/gtm" > "$cluster/gtm-init.log" 2>&1
    cat >> "$cluster/gtm/gtm.conf" <<CONF
nodename = 'gtm0001'
listen_addresses = '127.0.0.1'
port = $gtm_port
startup = ACT
CONF
    for node in "${nodes[@]}"; do
        node_port=${port[$node]}
        initdb -D "$cluster/$node" -U opentenbase -A trust -E UTF8 --no-locale \
            --nodename="$node" --nodetype="${type[$node]}" --master_gtm_nodename gtm0001 \
            --master_gtm_ip 127.0.0.1 --master_gtm_port "$gtm_port" \
            > "$cluster/$node-init.log" 2>&1
        cat >> "$cluster/$node/postgresql.conf" <<CONF
listen_addresses = '127.0.0.1'
port = $node_port
pooler_port = $((node_port + 10))
forward_port = $((node_port + 20))
unix_socket_directories = '$cluster/socket'
unix_socket_permissions = 0700
shared_buffers = '128MB'
log_min_messages = warning
CONF
    done
}

start_nodes() {
    local node
    gtm_ctl start -Z gtm -w -t 20 -D "$cluster/gtm" -l "$cluster/gtm-start.log"
    for node in "${nodes[@]}"; do
        pg_ctl start -Z "${type[$node]}" -w -t 25 -D "$cluster/$node" -l "$cluster/$node-server.log"
    done
}

register_nodes() {
    local local_node node node_port forward_port members
    for local_node in "${nodes[@]}"; do
        {
            for node in "${nodes[@]}"; do
                node_port=${port[$node]}
                forward_port=$((node_port + 20))
                if [[ $node == "$local_node" ]]; then
                    printf "ALTER NODE %s WITH (HOST='127.0.0.1', PORT=%s, FORWARD=%s);\n" \
                        "$node" "$node_port" "$forward_port"
                else
                    printf "CREATE NODE %s WITH (TYPE='%s', HOST='127.0.0.1', PORT=%s, FORWARD=%s);\n" \
                        "$node" "${type[$node]}" "$node_port" "$forward_port"
                fi
            done
            printf 'SELECT pgxc_pool_reload();\n'
        } | client "$local_node" -a
    done
    printf -v members '%s, ' "${datanodes[@]}"
    client cn0001 -a <<SQL
CREATE DEFAULT NODE GROUP default_group WITH (${members%, });
CREATE SHARDING GROUP TO GROUP default_group;
SELECT version();
SELECT * FROM pgxc_node ORDER BY node_name;
SQL
}

stop_nodes() {
    local node i status=0
    for ((i = ${#nodes[@]} - 1; i >= 0; i--)); do
        node=${nodes[i]}
        if [[ -s $cluster/$node/postmaster.pid ]]; then
            pg_ctl stop -D "$cluster/$node" -m fast -w || status=1
        fi
    done
    if [[ -s $cluster/gtm/gtm.pid ]]; then
        gtm_ctl stop -Z gtm -D "$cluster/gtm" -m fast -w || status=1
    fi
    return "$status"
}

case "${2:-}" in
    init) prepare; start_nodes; register_nodes ;;
    start) start_nodes ;;
    stop) stop_nodes ;;
    psql)
        case "${3:-}" in cn0001|dn000[1-9]) ;; *) usage ;; esac
        [[ ${port[$3]+configured} ]] || usage
        shift 2
        client "$@"
        ;;
    *) usage ;;
esac
