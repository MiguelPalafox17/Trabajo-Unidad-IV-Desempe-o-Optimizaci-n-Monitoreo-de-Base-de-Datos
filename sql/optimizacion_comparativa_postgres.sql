-- 1. Consulta sin optimizar (SELECT * y función aplicada sobre fecha_venta)
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM ventas
WHERE TO_CHAR(fecha_venta, 'YYYY-MM') = '2026-01'
  AND estado = 'Pagada';

-- 2. DESPUÉS: Filtro por rango de fechas y proyección limitada
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe
FROM ventas
WHERE fecha_venta >= DATE '2026-01-01'
  AND fecha_venta <  DATE '2026-02-01'
  AND estado = 'Pagada';

-- 3. Revisar estadísticas actuales del optimizador y actualizarlas con ANALYZE
SELECT relname, n_live_tup, n_dead_tup, last_analyze, last_autoanalyze
FROM pg_stat_user_tables
WHERE relname = 'ventas';

ANALYZE ventas;

SELECT relname, n_live_tup, n_dead_tup, last_analyze, last_autoanalyze
FROM pg_stat_user_tables
WHERE relname = 'ventas';

-- 4. Re-ejecutar consulta reescrita tras ANALYZE para comparar estimación de filas y tiempos
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe
FROM ventas
WHERE fecha_venta >= DATE '2026-01-01'
  AND fecha_venta <  DATE '2026-02-01'
  AND estado = 'Pagada';