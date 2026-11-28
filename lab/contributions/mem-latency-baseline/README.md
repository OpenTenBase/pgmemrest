# mem-latency-baseline —— 检索/写入延迟基线

`mem_server` 的 `search()` 是把某个用户的记忆全部取出来，逐行算余弦再排序；
`upsert()` 也是逐行比对。所以记忆越多越慢，但仓库里没有量化的数字。

这个小工具补上基线：按不同的记忆总量预置数据，直接调用 `search()` / `upsert()`，
测 p50 / p95 延迟，用来回答"记忆涨到多少会开始难受"。

## 运行

```bash
cd lab/contributions/mem-latency-baseline
python3 bench/bench.py                       # 默认 100 / 500 / 2000
python3 bench/bench.py --sizes 100,1000,5000
python3 bench/bench.py --json out.json
```

只依赖标准库；用临时库，不影响 `memories.db`。

## 结果（本地 hashing embedding，256 维）

```
  N=100   search p50=   4.46ms p95=   5.57ms | upsert p50=  11.80ms p95=  15.48ms
  N=500   search p50=  21.87ms p95=  22.29ms | upsert p50=  48.03ms p95=  50.93ms
  N=2000  search p50=  86.00ms p95=  86.43ms | upsert p50= 181.60ms p95= 185.70ms
记忆量 x20 时，search p50 变为 x19.3 —— 接近线性
```

完整输出见 [evidence/run.txt](evidence/run.txt)，分析见 [REPORT.md](REPORT.md)。

## 说明

- 预置数据用直接 INSERT（不经过 `upsert`），否则预置本身是 O(N²)。
- `upsert` 的测量用"重复写一条已存在的记忆"，走 NOOP 分支，但同样会做全量比对，
  所以测的是比对开销而不是写入开销。
