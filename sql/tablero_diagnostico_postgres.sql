-- Tamaño de base, datos, índices y total de la tabla ventas
SELECT
  pg_size_pretty(pg_database_size(current_database())) AS tamano_bd,
  pg_size_pretty(pg_relation_size('ventas')) AS tamano_datos,
  pg_size_pretty(pg_indexes_size('ventas')) AS tamano_indices,
  pg_size_pretty(pg_total_relation_size('ventas')) AS tamano_total_tabla;

-- Límite de conexiones y conexiones actuales por estado
SHOW max_connections;

SELECT state, COUNT(*) AS conexiones
FROM pg_stat_activity
WHERE datname = current_database()
GROUP BY state;

-- Contadores de actividad, hit ratio de caché y deadlocks acumulados
SELECT
  datname,
  numbackends AS conexiones,
  xact_commit,
  xact_rollback,
  blks_hit,
  blks_read,
  ROUND(blks_hit::numeric / NULLIF(blks_hit + blks_read, 0) * 100, 2) AS cache_hit_pct,
  tup_inserted,
  tup_updated,
  tup_deleted,
  deadlocks
FROM pg_stat_database
WHERE datname = current_database();

-- Estadísticas de escaneo y mantenimiento de la tabla ventas
SELECT relname, seq_scan, idx_scan, n_live_tup, n_dead_tup, last_vacuum, last_analyze
FROM pg_stat_user_tables
WHERE relname = 'ventas';

-- Consultas activas en este momento
SELECT pid, now() - query_start AS duracion, state, wait_event_type, wait_event, query
FROM pg_stat_activity
WHERE datname = current_database()
  AND state <> 'idle'
ORDER BY duracion DESC;

-- Mantenimiento y validación lógica
VACUUM (VERBOSE, ANALYZE) ventas;



-- Simulacion de consulta lenta
SELECT pg_backend_pid();
SELECT pg_sleep(8), COUNT(*) FROM ventas WHERE TO_CHAR(fecha_venta, 'YYYY-MM') = '2026-01';

-- Detectar consulta lenta
SELECT pid, now() - query_start AS duracion, state, wait_event_type, wait_event, query
FROM pg_stat_activity
WHERE datname = current_database()
  AND state <> 'idle'
ORDER BY duracion DESC;