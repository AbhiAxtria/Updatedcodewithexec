// =====================================================================
//  plsqlmig - Knowledge-Layer Cypher Query Pack
//  Profiles for procedures/functions: calls, reads/writes, verdict,
//  coupling, constructs, and an estate-wide report.
//
//  Compatible with Neo4j 5.x (Desktop 2.2). Uses COUNT{} subqueries for
//  DISTINCT aggregation without row multiplication - no APOC required.
// =====================================================================


// ---------------------------------------------------------------------
// 1) FULL PROFILE OF ONE PROCEDURE  (the "everything about this node" query)
//    Set the name in $proc (or replace with a literal, e.g. 'run_all').
// ---------------------------------------------------------------------
MATCH (p:Procedure)
WHERE p.name = $proc                     // e.g. :param proc => 'RUN_AR_EXTRACT'
OPTIONAL MATCH (p)-[:ASSESSED_AS]->(a:MigrationAssessment)
RETURN
  coalesce(p.qualified, p.name)                                   AS procedure,
  a.decision                                                      AS verdict,
  a.confidence                                                    AS confidence,
  p.logic_pattern                                                 AS logic_pattern,
  p.loc                                                           AS lines_of_code,
  p.param_count                                                   AS parameters,
  p.entry_point                                                   AS is_entry_point,
  p.call_depth                                                    AS call_depth,

  // -- calls OUT (this procedure -> others) --
  COUNT { (p)-[:CALLS]->(x) WHERE x:Procedure OR x:Function }     AS calls_direct,
  COUNT { (p)-[:CALLS]->(x:External) }                            AS calls_external_unresolved,
  p.subtree_routines                                              AS calls_transitive,
  p.subtree_depth                                                 AS call_subtree_depth,

  // -- calls IN (fan-in: who depends on this procedure) --
  COUNT { (c)-[:CALLS]->(p) }                                     AS called_by_count,

  // -- data access (DIRECT: this procedure's own statements) --
  COUNT { (p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:READS]->(t:Table)  RETURN DISTINCT t } AS tables_read_direct,
  COUNT { (p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:WRITES]->(t:Table) RETURN DISTINCT t } AS tables_written_direct,
  COUNT { (p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(s:SqlStatement) }                    AS statements,

  // -- data access (TRANSITIVE: whole call subtree, from the rollup) --
  p.subtree_tables                                                AS tables_total_subtree,
  p.subtree_tables_read                                           AS tables_read_subtree,
  p.subtree_tables_written                                        AS tables_written_subtree,

  // -- verdict breakdown of everything this procedure pulls in --
  p.subtree_keep_in_oracle                                        AS subtree_keep_in_oracle,
  p.subtree_convert_to_pyspark                                    AS subtree_convert,
  p.subtree_rewrite_for_pyspark                                   AS subtree_rewrite,
  p.subtree_orchestration                                         AS subtree_orchestration,

  // -- migration difficulty signals --
  a.set_based                                                     AS spark_affinity_score,
  a.oracle_lock                                                   AS oracle_lock_score,
  a.n_direct                                                      AS constructs_direct_map,
  a.n_rewrite                                                     AS constructs_need_rewrite,
  a.n_unsupported                                                 AS constructs_unsupported,
  a.blocking                                                      AS blocking_constructs,

  // -- the actual lists (handy for a drill-down panel) --
  [(p)-[:CALLS]->(x) WHERE x:Procedure OR x:Function OR x:External | coalesce(x.qualified, x.name)]                    AS calls_list,
  [(c)-[:CALLS]->(p) | coalesce(c.qualified, c.name)]                                                                  AS called_by_list,
  [(p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:READS]->(t:Table)  | t.name]                              AS reads_tables,
  [(p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:WRITES]->(t:Table) | t.name]                              AS writes_tables,
  [(p)-[:HAS_FEATURE]->(f:Feature) | f.name]                                                                           AS oracle_features;


// ---------------------------------------------------------------------
// 2) ESTATE REPORT  (one row per procedure/function - the summary table)
// ---------------------------------------------------------------------
MATCH (p)
WHERE p:Procedure OR p:Function
OPTIONAL MATCH (p)-[:ASSESSED_AS]->(a:MigrationAssessment)
RETURN
  coalesce(p.qualified, p.name)                              AS routine,
  labels(p)[0]                                               AS type,
  a.decision                                                 AS verdict,
  a.confidence                                               AS confidence,
  p.logic_pattern                                            AS logic_pattern,
  p.entry_point                                              AS entry_point,
  COUNT { (p)-[:CALLS]->(x) }                                AS calls_out,
  COUNT { (c)-[:CALLS]->(p) }                                AS called_by,
  COUNT { (p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:READS]->(t:Table)  RETURN DISTINCT t } AS reads,
  COUNT { (p)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:WRITES]->(t:Table) RETURN DISTINCT t } AS writes,
  p.subtree_routines                                         AS subtree_routines,
  p.subtree_tables                                           AS subtree_tables,
  p.subtree_keep_in_oracle                                   AS keep,
  p.subtree_convert_to_pyspark                               AS convert,
  p.subtree_rewrite_for_pyspark                              AS rewrite
ORDER BY subtree_routines DESC, routine;


// ---------------------------------------------------------------------
// 3) VERDICT COUNT SUMMARY  (the estate at a glance)
// ---------------------------------------------------------------------
MATCH (r)-[:ASSESSED_AS]->(a:MigrationAssessment)
RETURN a.decision AS verdict, count(*) AS routines
ORDER BY routines DESC;


// ---------------------------------------------------------------------
// 4) ORDERED CALL FLOW FROM AN ENTRY POINT  (reads like the program does)
// ---------------------------------------------------------------------
MATCH (top:Procedure {entry_point:true})-[c:CALLS]->(callee)
OPTIONAL MATCH (callee)-[:ASSESSED_AS]->(a:MigrationAssessment)
RETURN coalesce(top.qualified, top.name) AS entry_point,
       c.seq                              AS step,
       coalesce(callee.qualified, callee.name) AS calls,
       labels(callee)[0]                  AS type,
       a.decision                         AS callee_verdict
ORDER BY entry_point, step;


// ---------------------------------------------------------------------
// 5) EXTRA INSIGHTS THE GRAPH CAN CALCULATE
// ---------------------------------------------------------------------

// 5a) COUPLING - fan-in vs fan-out. High called_by = a hub; changing it is risky.
MATCH (p:Procedure)
RETURN coalesce(p.qualified, p.name) AS routine,
       COUNT { (p)-[:CALLS]->() }     AS fan_out,
       COUNT { ()-[:CALLS]->(p) }     AS fan_in
ORDER BY fan_in DESC, fan_out DESC;

// 5b) CROSS-ENGINE HAND-OFF TABLES - written by a KEEP routine, read by a
//     CONVERT/REWRITE routine (or vice versa). These need a shared data layer.
MATCH (w)-[:ASSESSED_AS]->(wa:MigrationAssessment),
      (w)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:WRITES]->(t:Table),
      (r)-[:ASSESSED_AS]->(ra:MigrationAssessment),
      (r)-[:HAS_BLOCK]->(:Block)-[:EXECUTES]->(:SqlStatement)-[:READS]->(t)
WITH t.name AS handoff_table,
     collect(DISTINCT wa.decision) AS written_by,
     collect(DISTINCT ra.decision) AS read_by
WHERE any(x IN written_by WHERE x='KEEP_IN_ORACLE')
  AND any(x IN read_by   WHERE x IN ['CONVERT_TO_PYSPARK','REWRITE_FOR_PYSPARK'])
RETURN handoff_table, written_by, read_by
ORDER BY handoff_table;

// 5c) BLOCKED conversions - routines forced to KEEP by an unsupported construct.
MATCH (p)-[:ASSESSED_AS]->(a:MigrationAssessment)
WHERE a.n_unsupported > 0
RETURN coalesce(p.qualified, p.name) AS routine, a.decision, a.blocking
ORDER BY routine;

// 5d) SHARED TABLES - a table many routines write (contention / lineage risk).
MATCH (:SqlStatement)-[:WRITES]->(t:Table)<-[:WRITES]-(:SqlStatement)
WITH t, COUNT { (:SqlStatement)-[:WRITES]->(t) } AS writers
RETURN t.name AS table, writers ORDER BY writers DESC;

// 5e) DEEPEST CALL CHAINS - longest paths (complexity hotspots).
MATCH path = (top:Procedure {entry_point:true})-[:CALLS*1..12]->(leaf)
WHERE NOT (leaf)-[:CALLS]->()
RETURN coalesce(top.qualified, top.name) AS entry,
       length(path)                       AS depth,
       [n IN nodes(path) | coalesce(n.qualified, n.name)] AS chain
ORDER BY depth DESC LIMIT 20;

// 5f) DATA CROSSING A DATABASE LINK - governance / security signal.
MATCH (s:SqlStatement)-[:VIA_DBLINK]->(d:DatabaseLink)
RETURN d.name AS db_link, d.remote_db AS remote, count(s) AS statements
ORDER BY statements DESC;
