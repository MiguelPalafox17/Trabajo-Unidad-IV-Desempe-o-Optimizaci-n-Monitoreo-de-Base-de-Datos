# Laboratorio 4.2 · Optimización comparativa

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motor y versión** | PostgreSQL 16.16 (64-bit) y MongoDB 7.0.43 (WiredTiger) |
| **Fecha / equipo** | 16-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Comparar el rendimiento antes y después de reescribir una consulta con función sobre fecha y proyección completa hacia un filtro por rango con proyección limitada, y validar el efecto de actualizar estadísticas (`ANALYZE` / `stats()`) sobre 50,000 registros sin índices secundarios. |
| **Comando o consulta ejecutada** | **Antes:** filtro con `TO_CHAR(fecha_venta, 'YYYY-MM') = '2026-01'` (`SELECT *`) en PostgreSQL y `$expr` + `$dateToString` (sin proyección) en MongoDB.<br>**Después:** filtro por rango (`>= 2026-01-01` y `< 2026-02-01`) con proyección de 4 campos (`id`/`_id`, `idcliente`, `fecha_venta`, `importe`) y ejecución de `ANALYZE ventas;` / `db.Ventas.stats()`. |
| **Resultado antes** | **PostgreSQL:** `71.748 ms` (`Seq Scan`, `width=36`, estimación errónea de `125` filas vs `1,128` reales).<br>**MongoDB:** `53 ms` (`COLLSCAN`, `optimizationTimeMillis: 8`, `50,000` docs examinados, `1,550` devueltos). |
| **Cambio aplicado** | Sustitución de funciones evaluadas fila por fila por comparaciones directas de rango de fechas (*SARGable*), reducción de columnas/campos proyectados y actualización manual de estadísticas en PostgreSQL (`ANALYZE ventas`). |
| **Resultado después** | **PostgreSQL:** `13.880 ms` tras reescritura y **`8.540 ms`** tras `ANALYZE` (`width=19`, estimación ajustada a `1,078` filas).<br>**MongoDB:** **`37 ms`** (`PROJECTION_SIMPLE` + `COLLSCAN`, `optimizationTimeMillis: 0`). |
| **Interpretación y conclusión** | Eliminar funciones sobre columnas filtradas y proyectar solo los campos necesarios redujo la latencia un **88.1 %** en PostgreSQL y un **30.2 %** en MongoDB sin haber creado índices todavía, demostrando que reescribir consultas es el primer paso obligatorio antes de indexar. |
| **Evidencia** | `optimizacion_comparativa_postgres.txt`, `optimizacion_comparativa_mongo.txt` |

---

## 2. Tabla comparativa: Antes vs. Después (50,000 registros)

| Métrica | PostgreSQL (Antes) | PostgreSQL (Después + `ANALYZE`) | MongoDB (Antes) | MongoDB (Después) |
| :--- | :--- | :--- | :--- | :--- |
| **Plan / Etapas** | `Seq Scan` | `Seq Scan` | `COLLSCAN` | `PROJECTION_SIMPLE` $\rightarrow$ `COLLSCAN` |
| **Tiempo de planificación / optimización** | `1.437 ms` | `0.268 ms` | `8 ms` | `0 ms` |
| **Tiempo de ejecución** | `71.748 ms` | **`8.540 ms`** (`13.880 ms` pre-analyze) | `53 ms` | **`37 ms`** |
| **Reducción de latencia** | — | **-88.1 %** | — | **-30.2 %** |
| **Filas / Docs examinados** | `50,000` (`48,872` descartadas) | `50,000` (`48,872` descartadas) | `50,000` | `50,000` |
| **Filas / Docs devueltos** | `1,128` (estimadas: `125`) | `1,128` (estimadas: `1,078`) | `1,550` | `1,550` |
| **Ancho de proyección / Buffers** | `width=36` \| `shared hit=422` | `width=19` \| `shared hit=422` | Documento completo | Solo 4 campos (`_id`, `idcliente`, `fecha_venta`, `importe`) |
| **Claves de índice examinadas** | `0` | `0` | `0` | `0` |

---

## 3. Estadísticas del optimizador y de colección

### PostgreSQL (`pg_stat_user_tables` y `ANALYZE ventas`)
* **Antes de `ANALYZE`:** `n_live_tup = 50000`, `n_dead_tup = 0`, `last_analyze = NULL`, `last_autoanalyze = 2026-12-15 17:57:53.058819+00`.
* **Después de `ANALYZE ventas;`:** `last_analyze` actualizado a `2026-12-15 18:12:12.293237+00`.
* **Impacto en el optimizador:** Al existir la función `TO_CHAR(...)`, PostgreSQL no podía usar el histograma de distribución de `fecha_venta` y subestimaba drásticamente el resultado (`125` filas estimadas frente a `1,128` reales). Con el filtro de rango y las estadísticas actualizadas, la estimación se corrigió a `1,078` filas (precisión del **95.6 %**), lo cual será clave para que en el siguiente laboratorio el optimizador elija correctamente un índice en lugar de descartarlo.

### MongoDB (`db.Ventas.stats()`)
* **Documentos (`count`):** `50,000`
* **Tamaño lógico sin comprimir (`size`):** `5,394,994 bytes` (`5.14 MiB`)
* **Tamaño promedio por documento (`avgObjSize`):** `107 bytes`
* **Tamaño comprimido en almacenamiento (`storageSize`):** `1,826,816 bytes` (`1.74 MiB`, compresión `snappy` de WiredTiger)
* **Índices activos (`nindexes`):** `1` (`_id_`, tamaño `536,576 bytes`)

---

## 4. Explicación técnica y conclusión

1. **Eliminación de funciones no indexables (*Non-SARGable*):** En la consulta original, tanto `TO_CHAR(fecha_venta, 'YYYY-MM')` en PostgreSQL como `$dateToString` dentro de `$expr` en MongoDB obligaban al motor a convertir y formatear `50,000` fechas en tiempo de ejecución antes de poder compararlas. Al reescribir el predicado como un intervalo semiabierto (`>= 2026-01-01` y `< 2026-02-01`), ambos motores comparan valores nativos de fecha directamente, reduciendo de inmediato la carga de CPU y dejando la consulta lista para aprovechar un índice B-Tree.
2. **Proyección mínima:** Solicitar únicamente las 4 columnas/campos necesarios redujo casi a la mitad el tamaño de cada tupla transportada en PostgreSQL (`width` de `36` a `19` bytes) y activó la etapa `PROJECTION_SIMPLE` en MongoDB, disminuyendo el tráfico de memoria y red sin alterar la semántica del resultado (`1,128` filas en PostgreSQL y `1,550` documentos en MongoDB).
3. **Persistencia del escaneo completo:** Debido a que aún no existen índices secundarios en `fecha_venta` ni en `estado`, ambos motores continuaron realizando `Seq Scan` / `COLLSCAN` sobre los `50,000` registros. El siguiente paso lógico (Laboratorio 4.3) es crear índices simples y compuestos para evitar examinar los `48,872` / `48,450` registros que no cumplen el filtro.