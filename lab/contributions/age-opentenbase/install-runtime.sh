#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
    printf 'Usage: %s PGXS_STAGING_DIRECTORY\n' "$0" >&2
    exit 2
fi
build=$(cd -- "$1" && pwd)
runtime=${LABULT_RUNTIME:-/tmp/labult-otb-$(id -u)}/C
prefix="$runtime/binpkg"
export LD_LIBRARY_PATH="$prefix/lib:$runtime/compat/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
pg_config="$prefix/bin/pg_config"
version=$("$pg_config" --version)
if [[ $version != *'OpenTenBase_v5.0 (commit: ac54d240f)'* ]]; then
    printf 'Unsupported PGXS version: %s\n' "$version" >&2
    exit 2
fi
libdir=$("$pg_config" --pkglibdir)
extensions=$("$pg_config" --sharedir)/extension
if [[ $libdir != "$prefix/"* || $extensions != "$prefix/"* ]]; then
    printf 'pg_config must point into the dedicated C installation.\n' >&2
    exit 2
fi
files=(age.so age.control age--1.5.0.sql)
paths=("$libdir" "$extensions" "$extensions")
for i in "${!files[@]}"; do
    target="${paths[i]}/${files[i]}"
    source_file="$build$target"
    if [[ ! -f $source_file ]]; then
        printf 'Missing build output: %s\n' "$source_file" >&2
        exit 2
    fi
    if [[ -e $target ]] && ! cmp -s -- "$source_file" "$target"; then
        printf 'A different build is installed at %s. Use a fresh C runtime.\n' "$target" >&2
        exit 2
    fi
done
for i in "${!files[@]}"; do
    target="${paths[i]}/${files[i]}"
    if [[ ! -e $target ]]; then
        install -m 0644 -- "$build$target" "$target"
    fi
    sha256sum -- "$target"
done
printf '%s\n' "$version"
