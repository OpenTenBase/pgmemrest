#!/usr/bin/env bash
set -euo pipefail

if (( $# != 3 )); then
    printf 'Usage: %s AGE_ARCHIVE PG_CONFIG STAGING_DIRECTORY\n' "$0" >&2
    exit 2
fi

port_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
age_archive="$(realpath "$1")"
pg_config="$(realpath "$2")"
mkdir -p "$3"
stage="$(realpath "$3")"

expected_sha="7c791c43bfef9c44187239812b3962e7a0e5a95ca98ead4855f103e89e41a512"
printf '%s  %s\n' "$expected_sha" "$age_archive" | sha256sum -c -
"$pg_config" --version

if [[ -n "$(find "$stage" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    printf 'Staging directory must be empty: %s\n' "$stage" >&2
    exit 2
fi

build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
tar -xzf "$age_archive" -C "$build_dir"
age_tree="$build_dir/age-PG11-v1.5.0-rc0"

for change in opentenbase.patch native-ddl.patch named-labels.patch scope-and-aliases.patch; do
    patch --batch --forward -d "$age_tree" -p1 < "$port_dir/$change"
done

make_args=(PG_CONFIG="$pg_config" BISON="${BISON:-bison}" FLEX="${FLEX:-flex}")
make -C "$age_tree" -j "${JOBS:-4}" "${make_args[@]}"
make -C "$age_tree" "${make_args[@]}" DESTDIR="$stage" install

sha256sum "$stage$("$pg_config" --pkglibdir)/age.so" \
    "$stage$("$pg_config" --sharedir)/extension/age.control" \
    "$stage$("$pg_config" --sharedir)/extension/age--1.5.0.sql"
