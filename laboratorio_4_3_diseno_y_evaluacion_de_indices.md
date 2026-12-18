# Laboratorio 4.3 · Diseño y evaluación de índices

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motor y versión** | PostgreSQL 16.16 (64-bit) y MongoDB 7.0.43 (WiredTiger) |
| **Fecha / equipo** | 16-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Evaluar el impacto de índices simples y compuestos en lecturas, almacenamiento y costo de inserción (`5,000` registros) sobre un volumen de `50,000` ventas. |
| **Evidencia** | `diseno_evaluacion_indices_postgres.txt`, `diseno_evaluacion_indices_mongo.txt` |

---

## 2. Comparativa de lecturas: antes vs. después de índices

### Búsqueda por cliente (`idcliente = 1022`) — Índice simple `idx_ventas_cliente`

| Métrica | PostgreSQL (Antes) | PostgreSQL (Después) | MongoDB (Antes) | MongoDB (Después) |
| :--- | :---: | :---: | :---: | :---: |
| **Plan / Etapa** | `Seq Scan` | `Bitmap Heap/Index Scan` | `COLLSCAN` | `FETCH` + `IXSCAN` |
| **Tiempo de ejecución** | `86.238 ms` | **`3.014 ms`** (`-96.5 %`) | `75 ms` | **`2 ms`** (`-97.3 %`) |
| **Filas/Docs examinados** | `50,000` (`49,973` desc.) | `27` | `50,000` | `20` |
| **Claves de índice leídas** | `0` | N/A (`read=2` del índice) | `0` | `20` |
| **Bloques / Buffers** | `shared hit=422` | `shared hit=25 read=2` | N/A | N/A |
| **Resultados devueltos** | `27` | `27` | `20` | `20` |

### Búsqueda por estado y fecha (`Pagada`, enero 2026) — Índice compuesto `idx_ventas_estado_fecha`

| Métrica | PostgreSQL (Antes) | PostgreSQL (Después) | MongoDB (Antes) | MongoDB (Después) |
| :--- | :---: | :---: | :---: | :---: |
| **Plan / Etapa** | `Seq Scan` | `Bitmap Heap/Index Scan` | `PROJECTION_SIMPLE` + `COLLSCAN` | `PROJECTION_SIMPLE` + `FETCH` + `IXSCAN` |
| **Tiempo de ejecución** | `8.292 ms` | `17.236 ms` *(primera lectura física `read=3`)* | `32 ms` | **`10 ms`** (`-68.8 %`) |
| **Filas/Docs examinados** | `50,000` (`48,872` desc.) | `1,128` | `50,000` | `1,550` |
| **Claves de índice leídas** | `0` | N/A (`read=3` del índice) | `0` | `1,550` |
| **Resultados devueltos** | `1,128` | `1,128` | `1,550` | `1,550` |

---

## 3. Costo de escritura y tamaño de índices (`5,000` inserciones)

### Impacto en tiempo de inserción

| Motor | Sin índices secundarios (solo PK/`_id`) | Con 4 índices secundarios | Incremento de tiempo |
| :--- | :---: | :---: | :---: |
| **PostgreSQL (`INSERT`)** | `158.640 ms` | **`298.333 ms`** | **`+139.693 ms` (`+88.1 %`)** |
| **MongoDB (`insertMany`)** | `82 ms` | **`143 ms`** | **`+61 ms` (`+74.4 %`)** |

### Almacenamiento ocupado por cada índice

| Índice | PostgreSQL (`pg_relation_size`) | MongoDB (`indexSizes`) | Decisión |
| :--- | :---: | :---: | :--- |
| **`ventas_pkey` / `_id_`** | `1,224 kB` | `614,400 bytes` (`600 KB`) | **Conservar** (obligatorio, llave primaria) |
| **`idx_ventas_cliente`** | `392 kB` | `299,008 bytes` (`292 KB`) | **Conservar** (alta selectividad) |
| **`idx_ventas_estado_fecha`** | `392 kB` | `589,824 bytes` (`576 KB`) | **Conservar** (filtro compuesto y orden) |
| **`idx_ventas_ciudad`** | `360 kB` | `286,720 bytes` (`280 KB`) | **Eliminado** (baja cardinalidad: 5 valores) |
| **`idx_ventas_importe`** | `1,256 kB` | `864,256 bytes` (`844 KB`) | **Eliminado** (muy pesado y sin consultas frecuentes) |

---

## Conjunto mínimo propuesto y justificación

* **Índices que SÍ se conservan:**
  1. `ventas_pkey` (`id`) / `_id_`: Garantiza unicidad e integridad de cada venta.
  2. `idx_ventas_cliente` (`idcliente`): Presenta alta selectividad (`20–27` filas de `50,000`) y redujo la latencia en más del **96 %** en ambos motores.
  3. `idx_ventas_estado_fecha` (`estado, fecha_venta`): Cubre reportes operativos filtrados por estado y rango de fechas, reduciendo el escaneo en MongoDB de `50,000` a `1,550` documentos (`-68.8 %` en tiempo).
* **Índices que NO se crearían (y fueron eliminados):**
  1. `idx_ventas_ciudad` (`ciudad`): Solo existen 5 ciudades posibles (baja selectividad), por lo que un escaneo de índice rara vez mejora frente a un escaneo secuencial y añade trabajo en cada escritura.
  2. `idx_ventas_importe` (`importe`): Por su alta variedad de decimales, resultó ser el índice más grande de la tabla (`1,256 kB` en PostgreSQL y `844 KB` en MongoDB). No se justifica mantener ese peso en memoria y disco si no existen consultas críticas frecuentes por importe exacto.

---

## 5. Conclusión
Los índices transforman búsquedas selectivas de decenas de milisegundos en operaciones casi instantáneas (`2–3 ms`), pero no son gratuitos: mantener 4 índices secundarios casi duplicó el tiempo de inserción en ambos gestores (**+88.1 %** en PostgreSQL y **+74.4 %** en MongoDB). Un criterio de DBA consiste en conservar únicamente el conjunto mínimo de índices alineado con las consultas reales.