# Knowledge-Layer Cypher — what each query and metric means

A pack of Cypher queries that read a **profile** off any procedure/function in
the loaded graph — how much it calls, reads, writes, its migration verdict, and
several derived insights. Runs on Neo4j 5.x (Desktop 2.2); no APOC needed.

Set the target with a parameter before query #1:

```
:param proc => 'RUN_AR_EXTRACT'
```

## The queries

| # | Query | Gives you |
|---|---|---|
| 1 | **Full profile of one procedure** | The single "everything about this node" query — every metric below for one routine |
| 2 | **Estate report** | One row per routine (the summary table / CSV) |
| 3 | **Verdict summary** | Count of routines per decision |
| 4 | **Ordered call flow** | Each entry point's calls in source order, with each callee's verdict |
| 5a | **Coupling** | fan-in vs fan-out per routine |
| 5b | **Cross-engine hand-off tables** | Tables written by a KEEP routine and read by a CONVERT/REWRITE one — the ones needing a shared data layer |
| 5c | **Blocked conversions** | Routines forced to KEEP by an unsupported construct |
| 5d | **Shared tables** | Tables many routines write (contention / lineage risk) |
| 5e | **Deepest call chains** | Longest call paths — complexity hotspots |
| 5f | **Data over a DB link** | Statements crossing a database link (governance signal) |

## Metric meanings (query #1)

| Field | Meaning |
|---|---|
| `verdict`, `confidence` | The migration decision and how much to trust it |
| `logic_pattern` | The shape of the logic that drove the verdict |
| `calls_direct` | Distinct procedures/functions this routine calls directly (fan-out) |
| `calls_external_unresolved` | Calls to routines not found in the parsed files (boundary of knowledge) |
| `calls_transitive` | Total routines reachable through the whole call subtree |
| `called_by_count` | How many routines call THIS one (fan-in — high = a hub, risky to change) |
| `tables_read_direct` / `tables_written_direct` | Distinct tables this routine's own statements read / write |
| `tables_*_subtree` | The same, but across everything it transitively calls |
| `statements` | Count of SQL statements in its body |
| `subtree_keep_in_oracle` / `_convert` / `_rewrite` / `_orchestration` | Verdict split of everything beneath it — "of what this pulls in, N keep, N convert, N rewrite" |
| `spark_affinity_score` / `oracle_lock_score` | The two scores behind the verdict (higher Spark = better fit; higher lock = keep) |
| `constructs_direct_map` / `_need_rewrite` / `_unsupported` | Oracle→Spark construct counts by convertibility |
| `blocking_constructs` | The specific constructs (autonomous txn, savepoint) that force KEEP |
| `calls_list` / `called_by_list` / `reads_tables` / `writes_tables` / `oracle_features` | The actual names, for a drill-down panel |

## What else the graph can calculate (beyond this pack)

- **Minimum migratable unit** — strongly-connected components of the CALLS graph (a mutually-recursive cluster must move together).
- **Migration wave ordering** — topological levels of the CALLS/READS/WRITES DAG (what can go first).
- **Blast radius** — everything reachable *backwards* from a table or routine (impact analysis before a change).
- **Dead code** — routines with `entry_point:true` that no schedule/app references (needs an external call list).
- **Effort estimate** — weight each routine by `loc`, `constructs_need_rewrite`, and `subtree_tables`, then sum per wave.

These are natural next additions if you want them materialized as queries or as node properties.
