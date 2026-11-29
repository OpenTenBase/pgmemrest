param(
    [string]$RunId = 'b20261129_202639'
)

$ErrorActionPreference = 'Stop'
$dockerPath = 'C:/Program Files/Docker/Docker/resources/bin/docker.exe'
$psqlPath = '/data/opentenbase/install/opentenbase/5.21.8/bin/psql'
$runFile = Join-Path $PSScriptRoot "benchmark-$RunId.json"
$singleTable = "memory_bench_single_$RunId"
$shardTable = "memory_bench_shard_$RunId"

if (-not (Test-Path -LiteralPath $runFile)) {
    throw "Benchmark result not found: $runFile"
}

$result = Get-Content -LiteralPath $runFile -Raw -Encoding UTF8 | ConvertFrom-Json

Write-Host 'Benchmark latency summary'
@(
    [pscustomobject]@{
        Layout = 'Replicated'
        NormalSamples = $result.normal_user_latency.single.samples
        NormalMedianMs = $result.normal_user_latency.single.median_ms
        NormalP95Ms = $result.normal_user_latency.single.p95_ms
        HotSamples = $result.hot_user_latency.single.samples
        HotMedianMs = $result.hot_user_latency.single.median_ms
        HotP95Ms = $result.hot_user_latency.single.p95_ms
    }
    [pscustomobject]@{
        Layout = 'SHARD(user_id)'
        NormalSamples = $result.normal_user_latency.shard.samples
        NormalMedianMs = $result.normal_user_latency.shard.median_ms
        NormalP95Ms = $result.normal_user_latency.shard.p95_ms
        HotSamples = $result.hot_user_latency.shard.samples
        HotMedianMs = $result.hot_user_latency.shard.median_ms
        HotP95Ms = $result.hot_user_latency.shard.p95_ms
    }
) | Format-Table -AutoSize

$layoutSql = @"
\pset pager off
\pset border 2
SELECT 'replicated' AS layout, count(*) AS rows, count(DISTINCT user_id) AS users,
       pg_size_pretty(pg_total_relation_size('public.$singleTable'::regclass)) AS size,
       (SELECT pclocatortype FROM pgxc_class WHERE pcrelid='public.$singleTable'::regclass) AS locator
FROM public.$singleTable
UNION ALL
SELECT 'shard', count(*), count(DISTINCT user_id),
       pg_size_pretty(pg_total_relation_size('public.$shardTable'::regclass)),
       (SELECT pclocatortype FROM pgxc_class WHERE pcrelid='public.$shardTable'::regclass)
FROM public.$shardTable;

SELECT xc_node_id::text AS node_id, count(*) AS shard_rows
FROM public.$shardTable GROUP BY xc_node_id ORDER BY xc_node_id;

SELECT memory_embedding('memory fact topic 3')::text AS query_vec \gset

EXPLAIN ANALYZE
SELECT id,memory FROM public.$singleTable
WHERE user_id='user-000123'
ORDER BY embedding <=> :'query_vec'::vector LIMIT 3;

EXPLAIN ANALYZE
SELECT id,memory FROM public.$shardTable
WHERE user_id='user-000123'
ORDER BY embedding <=> :'query_vec'::vector LIMIT 3;

EXPLAIN ANALYZE
SELECT id,memory FROM public.$singleTable
WHERE user_id='user-000001'
ORDER BY embedding <=> :'query_vec'::vector LIMIT 3;

EXPLAIN ANALYZE
SELECT id,memory FROM public.$shardTable
WHERE user_id='user-000001'
ORDER BY embedding <=> :'query_vec'::vector LIMIT 3;
"@

Write-Host 'CN query plans and logical table summary'
$layoutSql | & $dockerPath exec -i -e 'LD_LIBRARY_PATH=/data/opentenbase/install/opentenbase/5.21.8/lib' -u opentenbase otb-node1 $psqlPath -X -w -v ON_ERROR_STOP=1 -p 11003 -d lab
if ($LASTEXITCODE -ne 0) {
    throw "CN evidence query failed with exit code $LASTEXITCODE"
}

$nodeSql = @"
\pset pager off
SELECT 'replicated' AS layout, count(*) AS rows FROM public.$singleTable
UNION ALL
SELECT 'shard',count(*) FROM public.$shardTable;
"@

foreach ($node in @('otb-node1','otb-node2')) {
    Write-Host "Direct DN row counts on $node port 11006"
    $nodeSql | & $dockerPath exec -i -e 'LD_LIBRARY_PATH=/data/opentenbase/install/opentenbase/5.21.8/lib' -u opentenbase $node $psqlPath -X -w -v ON_ERROR_STOP=1 -p 11006 -d lab
    if ($LASTEXITCODE -ne 0) {
        throw "DN evidence query failed on $node with exit code $LASTEXITCODE"
    }
}
