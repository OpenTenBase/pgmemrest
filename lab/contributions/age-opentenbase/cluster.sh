#!/usr/bin/env bash
set -euo pipefail
umask 077

runtime=${LABULT_RUNTIME:-/tmp/labult-otb-$(id -u)}
layer=blobs/sha256/174f5685490326fc0a1c0f5570b8663732189b327007e47ff13d2ca59673db02

usage() {
    printf 'Usage: %s C {init|start|stop|psql cn0001|dn0001|dn0002 [psql options]}\n' "$0" >&2
    exit 2
}

case "${1:-}" in
    C) base=26600 ;;
    *) usage ;;
esac
cluster="$runtime/$1"
gtm_port=$((base + 4))
nodes=(dn0001 dn0002 cn0001)
declare -A port=( [cn0001]=$((base + 6)) [dn0001]=$((base + 7)) [dn0002]=$((base + 8)) )
declare -A type=( [cn0001]=coordinator [dn0001]=datanode [dn0002]=datanode )
export PATH="$cluster/binpkg/bin:$PATH"
export LD_LIBRARY_PATH="$cluster/binpkg/lib:$cluster/compat/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PGCONNECT_TIMEOUT=5
unset PGOPTIONS PGSERVICE PGSERVICEFILE PGHOSTADDR

client() {
    local node=$1
    shift
    psql -X -h 127.0.0.1 -p "${port[$node]}" -U opentenbase -d postgres -v ON_ERROR_STOP=1 "$@"
}

prepare() {
    local node node_port
    local package=${LABULT_OTB_PACKAGE:-}
    local centos=${LABULT_COMPAT_OCI:-}
    if [[ ! -r $package || ! -r $centos ]]; then
        printf 'Set LABULT_OTB_PACKAGE and LABULT_COMPAT_OCI to readable archive paths before init.\n' >&2
        return 1
    fi
    if [[ $runtime != /* || -L $runtime || -e $cluster || -L $cluster ]]; then
        printf 'Initialization requires an absolute runtime and a new cluster directory: %s\n' "$cluster" >&2
        return 1
    fi
    mkdir -p "$runtime"
    mkdir -m 700 "$cluster"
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
    local local_node node node_port forward_port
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
    client cn0001 -a <<'SQL'
CREATE DEFAULT NODE GROUP default_group WITH (dn0001, dn0002);
CREATE SHARDING GROUP TO GROUP default_group;
SELECT version();
SELECT * FROM pgxc_node ORDER BY node_name;
SQL
}

stop_nodes() {
    local node status=0
    for node in cn0001 dn0002 dn0001; do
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
        case "${3:-}" in cn0001|dn0001|dn0002) ;; *) usage ;; esac
        shift 2
        client "$@"
        ;;
    *) usage ;;
esac
