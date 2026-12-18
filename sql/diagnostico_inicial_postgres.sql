-- Version de PostgreSQL
SELECT version();

-- Estructura de la tabla ventas
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_name = 'ventas'
ORDER BY ordinal_position;

-- Índices actuales (confirmar si solo existe la llave primaria)
SELECT indexname, indexdef
FROM pg_indexes
WHERE tablename = 'ventas';

-- Muestra de 5 registros y rango de fechas reales
SELECT * FROM ventas LIMIT 5;
SELECT MIN(fecha_venta) AS fecha_min, MAX(fecha_venta) AS fecha_max, COUNT(*) AS total_filas
FROM ventas;