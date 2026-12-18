# Laboratorio 4.6 · Tablero y diagnóstico (PostgreSQL y MongoDB)

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motores y versiones** | PostgreSQL 16.16 (64-bit) y MongoDB 7.0.43 (WiredTiger) |
| **Fecha / equipo** | 17-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Recopilar métricas de almacenamiento, conexiones, operaciones y salud estructural en ambos motores; diseñar un tablero de monitoreo y alertas operativas; y documentar el diagnóstico de una consulta lenta simulada. |
| **Evidencia** | `tablero_diagnostico_postgres.txt`, `tablero_diagnostico_mongo.txt` |

---

## 2. Tabla comparativa de métricas base

| Categoría | Métrica | PostgreSQL (`bdventas`) | MongoDB (`BDventas`) |
| :--- | :--- | :--- | :--- |
| **Almacenamiento** | Tamaño de datos | `3,376 kB` (`ventas`) | `5,394,994 bytes` (`5.14 MB` lógico / `3.07 MB` en disco con Snappy) |
| **Almacenamiento** | Tamaño de índices | `2,224 kB` (`3` índices) | `2,441,216 bytes` (`2.33 MB`, `3` índices) |
| **Almacenamiento** | Tamaño total | `5,632 kB` (`ventas`) / `13 MB` (BD) | `5,656,576 bytes` (`5.39 MB`) |
| **Conexiones** | Conexiones activas / actuales | `8` (`1 active`, `6 idle`) | `23` actuales (`6 active`, `97,359` disponibles) |
| **Operaciones** | Inserciones acumuladas | `60,070` (`tup_inserted`) | `60,003` (`opcounters.insert`) |
| **Operaciones** | Actualizaciones acumuladas | `34` (`tup_updated`) | `2,032` (`opcounters.update`) |
| **Operaciones** | Eliminaciones acumuladas | `10,008` (`tup_deleted`) | `2` (`opcounters.delete`) |
| **Operaciones** | Transacciones / Consultas | `1,448` commit / `20` rollback / `1` deadlock | `109` query / `11,458` command |
| **Memoria / Caché** | Eficiencia de caché | **`99.92 %`** (`355,062` hits / `267` reads) | `192 MB` residente (`21.52 MB` en caché WiredTiger de `3.21 GB`) |
| **Validación / Salud** | Integridad lógica y limpieza | `VACUUM (VERBOSE, ANALYZE)`: `7` tuplas muertas removidas, `50,000` vivas, `0` errores | `validate`: `valid: true`, `0` corruptos, `0` errores, `50,000` docs |

---

## 3. Diseño de tablero de monitoreo (8 indicadores)

| # | Indicador (Panel) | Motor | Unidad | Valor actual (Línea base) | Objetivo / Estado |
| :-: | :--- | :--- | :--- | :--- | :--- |
| 1 | **Tasa de acierto de caché (`cache_hit_pct`)** | PostgreSQL | `%` | `99.92 %` | Óptimo (`> 99 %`) |
| 2 | **Uso de caché WiredTiger** | MongoDB | `MB` (`%`) | `21.52 MB` (`0.65 %`) | Óptimo (`< 80 %`) |
| 3 | **Conexiones activas / totales** | Ambos | `conexiones` | PG: `8` / Mongo: `23` | Óptimo |
| 4 | **Consultas activas lentas (`> 1 s`)** | Ambos | `consultas` | `0` en reposo (`1` en prueba) | Óptimo |
| 5 | **Operaciones por segundo (Throughput)** | Ambos | `ops/s` | Variable (acumulado en contadores) | Monitoreo continuo |
| 6 | **Tuplas muertas pendientes (`n_dead_tup`)** | PostgreSQL | `filas` | `7` (limpiadas con `VACUUM`) | Óptimo |
| 7 | **Deadlocks acumulados** | PostgreSQL | `eventos` | `1` (de simulación Lab 4.5) | Atención si incrementa |
| 8 | **Espacio total utilizado (BD / Disco)** | Ambos | `MB` / `GB` | PG: `13 MB` / Mongo: `5.39 MB` (`70.4 GB` disco usado de `1 TB`) | Óptimo (`< 75 %`) |

---

## 4. Definición de alertas operativas

| # | Alerta | Condición y umbral | Duración mínima | Severidad | Acción sugerida |
| :-: | :--- | :--- | :--- | :--- | :--- |
| 1 | **Consulta lenta prolongada** | PostgreSQL: `duracion > 5 s` en `pg_stat_activity` \| MongoDB: `millis > 500 ms` en profiler | `2` muestras consecutivas (`30 s`) | **Alta (Warning)** | Revisar `query` / `command`, ejecutar `EXPLAIN` y verificar uso de índices o bloqueos (`pg_blocking_pids`). |
| 2 | **Saturación de conexiones** | Conexiones actuales `> 80 %` de `max_connections` (PG) o `available` `< 20 %` (Mongo) | `5 min` | **Crítica** | Revisar fugas en el *pool* de la aplicación, cerrar sesiones `idle in transaction` y escalar capacidad si aplica. |
| 3 | **Espacio en disco bajo** | Uso del sistema de archivos `> 85 %` (o crecimiento diario anómalo) | `15 min` | **Crítica** | Liberar archivos temporales/logs antiguos, ejecutar mantenimiento controlado y planificar expansión de almacenamiento. |

---

## 5. Reporte de incidente simulado (Diagnóstico de consulta lenta)

### En PostgreSQL (`bdventas`)
* **Síntoma detectado:** La **Sesión B (`pid 1552`)** consultó `pg_stat_activity` y detectó una consulta activa de larga duración en la **Sesión A (`pid 1532`)**.
* **Evidencia capturada:**
  * `pid`: `1532`
  * `duracion`: `00:00:03.188436` (`> 3.1 s` y aumentando)
  * `state`: `active` | `wait_event_type`: `Timeout` | `wait_event`: `PgSleep`
  * `query`: `SELECT pg_sleep(8), COUNT(*) FROM ventas WHERE TO_CHAR(fecha_venta, 'YYYY-MM') = '2026-01';`
* **Causa raíz:** Además de la pausa intencional (`pg_sleep(8)`), el filtro aplica la función `TO_CHAR(...)` sobre `fecha_venta`, lo que impide aprovechar el índice compuesto y obliga a un escaneo secuencial.
* **Mitigación:** Identificar el proceso, verificar si bloquea a otras sesiones y reescribir la consulta con filtro por rango (`>= DATE '2026-01-01' AND < DATE '2026-02-01'`).

### En MongoDB (`BDventas`)
* **Síntoma detectado:** Al activar el *Database Profiler* con umbral de `10 ms` (`db.setProfilingLevel(1, { slowms: 10 })`), se capturó la consulta sin optimizar usando `$expr` y `$dateToString`.
* **Evidencia capturada en `db.system.profile`:**
  * `find` inicial: **`68 ms`** (`docsExamined: 15,280`, `keysExamined: 15,280`, `nreturned: 101`)
  * `getMore` posterior: **`43 ms`** (`docsExamined: 19,722`, `keysExamined: 19,722`, `nreturned: 1,449`)
  * **Total combinado:** **`111 ms`**, examinando `35,002` documentos para devolver `1,550`.
* **Causa raíz:** La expresión `$expr` + `$dateToString` impide que MongoDB acote el rango de `fecha_venta` dentro del índice compuesto `idx_ventas_estado_fecha`, forzándolo a leer las `35,002` entradas `"Pagada"`.
* **Mitigación:** Sustituir `$expr` por rango nativo (`$gte`/`$lt`) sobre `fecha_venta` y restaurar el profiler (`slowms: 100`) tras concluir el diagnóstico.

---

## 6. Conclusión

El monitoreo continuo con vistas de catálogo (`pg_stat_*`) en PostgreSQL y comandos de diagnóstico (`serverStatus`, `stats`, `currentOp`, `system.profile`) en MongoDB permite detectar a tiempo cuellos de botella antes de que afecten a los usuarios. Ambos motores operan en estado saludable (`cache_hit_pct` de `99.92 %` en PostgreSQL y `validate` sin errores en MongoDB), y la simulación demostró que el diagnóstico basado en evidencia (duración, eventos de espera y documentos examinados) guía de forma directa la optimización de consultas.