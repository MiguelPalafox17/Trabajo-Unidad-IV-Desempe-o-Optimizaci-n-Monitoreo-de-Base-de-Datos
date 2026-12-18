-- Activar medición de tiempo en psql
\timing on

-- Búsqueda por cliente SIN índice
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe, estado, ciudad
FROM ventas
WHERE idcliente = 1022;

-- Búsqueda por estado y fecha SIN índice
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe
FROM ventas
WHERE estado = 'Pagada'
  AND fecha_venta >= DATE '2026-01-01'
  AND fecha_venta <  DATE '2026-02-01';

-- Inserción de prueba (5,000 registros) ANTES de crear índices secundarios
INSERT INTO ventas (id, idcliente, fecha_venta, importe, estado, ciudad)
SELECT
  50000 + g,
  ((g * 73) % 2500) + 1,
  DATE '2025-01-01' + ((g * 397) % 699),
  ROUND((120.0 + (((g * 7919) % 148800) / 10.0))::numeric, 2),
  CASE WHEN (g % 10) < 7 THEN 'Pagada' ELSE 'Pendiente' END,
  (ARRAY['Culiacan','Los Mochis','Guasave','Guamuchil','Mazatlan'])[1 + (g % 5)]
FROM generate_series(1, 5000) AS g;

-- Limpiar las 5,000 filas de prueba para mantener la tabla en 50,000 registros]
DELETE FROM ventas WHERE id > 50000;


--Índice simple (búsquedas por cliente)
CREATE INDEX idx_ventas_cliente ON ventas(idcliente);

-- Índice compuesto (filtros por estado y rango de fecha)
CREATE INDEX idx_ventas_estado_fecha ON ventas(estado, fecha_venta);

-- Actualizar estadísticas del optimizador
ANALYZE ventas;

-- Repetir búsqueda por cliente CON índice simple
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe, estado, ciudad
FROM ventas
WHERE idcliente = 1022;

-- Repetir búsqueda por estado y fecha CON índice compuesto
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, idcliente, fecha_venta, importe
FROM ventas
WHERE estado = 'Pagada'
  AND fecha_venta >= DATE '2026-01-01'
  AND fecha_venta <  DATE '2026-02-01';


-- Agregar 2 índices adicionales para simular sobre-indexación (4 índices secundarios en total)
CREATE INDEX idx_ventas_ciudad ON ventas(ciudad);
CREATE INDEX idx_ventas_importe ON ventas(importe);

-- Revisar tamaño de cada índice
SELECT indexname, pg_size_pretty(pg_relation_size(indexname::regclass)) AS tamano
FROM pg_indexes
WHERE tablename = 'ventas';

-- Repetir inserción de 5,000 registros DESPUÉS de agregar varios índices
INSERT INTO ventas (id, idcliente, fecha_venta, importe, estado, ciudad)
SELECT
  50000 + g,
  ((g * 73) % 2500) + 1,
  DATE '2025-01-01' + ((g * 397) % 699),
  ROUND((120.0 + (((g * 7919) % 148800) / 10.0))::numeric, 2),
  CASE WHEN (g % 10) < 7 THEN 'Pagada' ELSE 'Pendiente' END,
  (ARRAY['Culiacan','Los Mochis','Guasave','Guamuchil','Mazatlan'])[1 + (g % 5)]
FROM generate_series(1, 5000) AS g;

-- Limpiar filas de prueba y eliminar índices innecesarios (conservar conjunto mínimo)
DELETE FROM ventas WHERE id > 50000;
DROP INDEX idx_ventas_ciudad;
DROP INDEX idx_ventas_importe;
VACUUM ANALYZE ventas;