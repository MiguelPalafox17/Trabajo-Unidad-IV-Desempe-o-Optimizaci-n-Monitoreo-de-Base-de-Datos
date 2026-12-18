# Laboratorio 4.1 · Diagnóstico inicial

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante | 
| ----- | ----- | 
| **Motores y versiones** | PostgreSQL `16.16` (Debian 16.16-1.pgdg13+1, 64-bit) y MongoDB `7.0.43` (WiredTiger, contenedor Docker) | 
| **Fecha / equipo** | 16-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel | 
| **Objetivo de la prueba** | Obtener la línea base de rendimiento, planes de ejecución, sesiones/conexiones activas, actividad acumulada y almacenamiento de `bdventas.ventas` (PostgreSQL) y `BDventas.Ventas` (MongoDB) con 50,000 registros/documentos cada uno. | 
| **Comandos ejecutados** | **PostgreSQL:** `EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ventas WHERE idcliente = 1022;` (más vistas `pg_stat_database`, `pg_stat_activity` y `pg_database_size`).<br>**MongoDB:** `db.Ventas.find({ idcliente: 1022 }).explain("executionStats")` (más `serverStatus()`, `currentOp()`, `db.stats()` y `db.Ventas.stats()`). | 
| **Resultado antes** | **PostgreSQL:** `Seq Scan`, `93.809 ms`, `50,000` filas examinadas (`49,973` descartadas), `27` devueltas, `422` buffers en caché.<br>**MongoDB:** `COLLSCAN`, `36 ms`, `50,000` documentos examinados (`0` claves examinadas), `20` devueltos. | 
| **Cambio aplicado** | Ninguno | 
| **Resultado después** | N/A | 
| **Interpretación y conclusión** | Ambos motores operan de forma estable y con sus conjuntos de datos residentes en memoria caché, pero la ausencia de un índice sobre `idcliente` obliga a realizar escaneos completos (`Seq Scan` / `COLLSCAN`) del 100 % de los 50,000 registros para recuperar menos del 0.06 % de los datos. | 
| **Evidencia** | `diagnostico_inicial.txt`, `medicion_linea.txt`, `diagnostico_inicial_mongo.txt`. | 

## 2. Entorno y comandos ejecutados

### PostgreSQL (`bdventas`)

```sql
SELECT version();

-- Estructura e índices iniciales
SELECT column_name, data_type FROM information_schema.columns WHERE table_name = 'ventas' ORDER BY ordinal_position;
SELECT indexname, indexdef FROM pg_indexes WHERE tablename = 'ventas';
SELECT MIN(fecha_venta) AS fecha_min, MAX(fecha_venta) AS fecha_max, COUNT(*) AS total_filas FROM ventas;

-- Plan de ejecución, actividad, sesiones y tamaño
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM ventas WHERE idcliente = 1022;
SELECT datname, xact_commit, xact_rollback, tup_inserted, tup_updated, tup_deleted FROM pg_stat_database WHERE datname = current_database();
SELECT pid, usename, state, wait_event_type, wait_event, query FROM pg_stat_activity WHERE datname = current_database();
SELECT pg_size_pretty(pg_database_size(current_database())) AS tamano_bd, pg_size_pretty(pg_total_relation_size('ventas')) AS tamano_tabla_ventas;
```

**Salida clave (`EXPLAIN`):**

```text
Seq Scan on ventas  (cost=0.00..1047.00 rows=24 width=36) (actual time=0.065..92.759 rows=27 loops=1)
  Filter: (idcliente = 1022)
  Rows Removed by Filter: 49973
  Buffers: shared hit=422
Planning Time: 0.776 ms
Execution Time: 93.809 ms
```

### MongoDB (`BDventas`)

```javascript
use BDventas
db.version()

// Verificación de volumen, muestra e índices iniciales
db.Ventas.countDocuments()
db.Ventas.findOne()
db.Ventas.getIndexes()

// Plan de ejecución, recursos, conexiones y almacenamiento
db.Ventas.find({ idcliente: 1022 }).explain("executionStats")
db.serverStatus().mem
db.serverStatus().wiredTiger.cache
db.serverStatus().connections
db.currentOp({ active: true })
db.stats()
db.Ventas.stats()
```

**Salida clave (`executionStats`):**

```javascript
winningPlan: { stage: 'COLLSCAN', filter: { idcliente: { '$eq': 1022 } }, direction: 'forward' },
executionStats: {
  executionSuccess: true,
  nReturned: 20,
  executionTimeMillis: 36,
  totalKeysExamined: 0,
  totalDocsExamined: 50000
}
```

## 3. Tabla comparativa de métricas (PostgreSQL vs. MongoDB)

| Métrica | PostgreSQL (`bdventas.ventas`) | MongoDB (`BDventas.Ventas`) | 
| ----- | ----- | ----- | 
| **Versión del motor** | PostgreSQL `16.16` | MongoDB `7.0.43` (WiredTiger) | 
| **Total de registros / documentos** | `50,000` filas | `50,000` documentos (`avgObjSize: 107.9 B`) | 
| **Índices existentes** | 1 (`ventas_pkey` sobre `id`) | 1 (`_id_` sobre `_id`) | 
| **Estrategia de acceso** | `Seq Scan` | `COLLSCAN` | 
| **Tiempo de ejecución** | `93.809 ms` (Planning: `0.776 ms`) | `36 ms` (Optimization: `0 ms`) | 
| **Filas / documentos examinados** | `50,000` (`49,973` descartados por filtro) | `50,000` (`totalKeysExamined: 0`) | 
| **Filas / documentos devueltos** | `27` (estimados: `24`) | `20` | 
| **Uso de memoria / caché** | `shared hit=422` páginas (0 lecturas físicas en disco) | Memoria residente: `185 MB` \| Caché WiredTiger en uso: `14.74 MB` (`15,454,644 B`) de `3.21 GB` máx. | 
| **Sesiones / conexiones activas** | `1` sesión activa (`pid 44`, sin eventos de espera) | `5` conexiones abiertas (`2` activas, `97,377` disponibles, `waitingForLock: false`) | 
| **Actividad / cursores acumulados** | `xact_commit`: `20`, `xact_rollback`: `0`, `tup_inserted`: `50,052` | `insert calls`: `50,000`, `next calls`: `350,110`, `pages requested from cache`: `50,372` | 
| **Almacenamiento (BD / tabla o colección)** | BD `bdventas`: **`12 MB`**<br>Tabla `ventas`: **`4,520 kB`** (`4.41 MB`) | BD `BDventas` (`totalSize`): **`2.25 MB`** (`2,363,392 B`)<br>Colección `Ventas` sin comprimir (`dataSize`): `5.14 MB` (`5,394,994 B`)<br>Colección en disco comprimida (`storageSize`, Snappy): **`1.74 MB`** (`1,826,816 B`)<br>Tamaño índice `_id_`: `524 kB` (`536,576 B`) | 

## 4. Hipótesis de cuellos de botella

1. **Ausencia de índice en columna/campo de alta selectividad (`idcliente`):**

   * **Diagnóstico:** En ambos motores la búsqueda por `idcliente = 1022` realiza un recorrido completo (`Seq Scan` en PostgreSQL en `93.809 ms` y `COLLSCAN` en MongoDB en `36 ms`), examinando `50,000` registros para recuperar apenas `27` y `20` resultados respectivamente (selectividad inferior al 0.06 %). Bajo alta concurrencia de lecturas simultáneas, este trabajo redundante saturará rápidamente los núcleos de CPU.

   * **Evidencia que la confirmaría:** Crear un índice B-Tree sobre `idcliente` en ambos motores y comprobar mediante `EXPLAIN (ANALYZE, BUFFERS)` y `explain("executionStats")` la transición a `Index Scan` / `Bitmap Index Scan` y `IXSCAN`, reduciendo las filas/documentos examinados de `50,000` a ~`20–27` y llevando la latencia por debajo de `2 ms`.

2. **Contención de I/O y expulsión de páginas en caché al escalar el volumen de datos:**

   * **Diagnóstico:** Actualmente ambos conjuntos de datos caben íntegramente en memoria caché (`4.41 MB` en PostgreSQL y `14.74 MB` activos en caché WiredTiger de MongoDB), evitando lecturas físicas en disco (`shared read = 0`). Si el volumen histórico creciera hasta superar la RAM asignada a los buffers de caché, los escaneos secuenciales provocarían expulsión continua de páginas limpias/sucias y lectura constante desde disco, disparando la latencia en los percentiles `p95` y `p99`.

   * **Evidencia que la confirmaría:** Incremento de `shared read` y eventos de espera `IO` (`DataFileRead`) en PostgreSQL, o aumento de `pages read into cache` y `eviction worker thread evicting pages` en `db.serverStatus().wiredTiger.cache` de MongoDB, acompañado de alta latencia de disco en el sistema operativo.

## 5. Conclusión

El diagnóstico inicial en **PostgreSQL 16.16** y **MongoDB 7.0.43** demuestra que ambas instancias funcionan de manera estable, sin bloqueos ni errores de conexión, y mantienen los 50,000 registros en memoria caché. Destaca que MongoDB, gracias a la compresión por bloques *Snappy* de WiredTiger, reduce los `5.14 MB` de datos BSON sin comprimir a `1.74 MB` en disco (frente a los `4.41 MB` de la tabla en PostgreSQL). No obstante, en ambos motores la falta de un índice sobre `idcliente` obliga a escanear el 100 % de los datos para recuperar menos de 30 registros (`93.809 ms` en PostgreSQL y `36 ms` en MongoDB), estableciendo una línea base clara para medir el impacto de la reescritura de consultas y la indexación en los siguientes laboratorios.