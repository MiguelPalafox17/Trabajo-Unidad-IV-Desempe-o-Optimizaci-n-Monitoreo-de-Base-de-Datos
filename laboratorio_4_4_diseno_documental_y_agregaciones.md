# Laboratorio 4.4 · Diseño documental y agregaciones (MongoDB)

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motor y versión** | MongoDB 7.0.43 (WiredTiger) |
| **Fecha / equipo** | 17-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Validar el uso del índice compuesto `idx_ventas_estado_fecha` en filtros con ordenamiento, construir y perfilar un pipeline de agregación agrupado por cliente y comparar el diseño referenciado frente al desnormalizado. |
| **Evidencia** | `diseno_documental_y_agregaciones_mongo.txt`. |

---

## 2. Índice compuesto en consulta filtrada y ordenada

Se evaluó el índice compuesto `idx_ventas_estado_fecha` (`{ estado: 1, fecha_venta: -1 }`) con dos variantes de la misma consulta: devolviendo todos los documentos coincidentes y limitando a los 10 más recientes.

| Métrica | Sin `.limit(10)` | Con `.limit(10)` |
| :--- | :--- | :--- |
| **Plan ganador (`winningPlan`)** | `FETCH` ← `IXSCAN` | `LIMIT` ← `FETCH` ← `IXSCAN` |
| **Índice utilizado** | `idx_ventas_estado_fecha` | `idx_ventas_estado_fecha` |
| **Etapa `SORT` en memoria** | **No** (el índice entrega el orden) | **No** (el índice entrega el orden) |
| **Tiempo de ejecución** | `136 ms` | **`0 ms`** |
| **Claves examinadas (`totalKeysExamined`)** | `35,002` | **`10`** |
| **Documentos examinados (`totalDocsExamined`)** | `35,002` | **`10`** |
| **Documentos devueltos (`nReturned`)** | `35,002` | **`10`** |

El prefijo `{ estado: 1, fecha_venta: -1 }` permite tanto filtrar por igualdad (`estado: "Pagada"`) como recorrer las fechas en orden descendente sin necesidad de una etapa `SORT` adicional en memoria. Al combinarlo con `.limit(10)`, MongoDB aplica una lectura mínima de apenas `10` claves y `10` documentos, reduciendo el tiempo de `136 ms` a `0 ms`.

---

## 3. Pipeline de agregación: Top 10 de clientes con ventas pagadas

### Consulta ejecutada
```javascript
db.Ventas.aggregate([
  { $match: { estado: "Pagada" } },
  {
    $group: {
      _id: "$idcliente",
      totalVentas: { $sum: "$importe" },
      operaciones: { $sum: 1 }
    }
  },
  { $sort: { totalVentas: -1 } },
  { $limit: 10 }
])
```

### Resultados obtenidos (Top 10)

| Posición | `idcliente` (`_id`) | `totalVentas` | `operaciones` |
| :---: | :---: | :---: | :---: |
| 1 | `81` | `164,180` | `20` |
| 2 | `2491` | `163,360` | `20` |
| 3 | `2051` | `162,960` | `20` |
| 4 | `341` | `162,940` | `20` |
| 5 | `2401` | `162,540` | `20` |
| 6 | `1961` | `162,140` | `20` |
| 7 | `251` | `162,120` | `20` |
| 8 | `2311` | `161,720` | `20` |
| 9 | `601` | `161,700` | `20` |
| 10 | `1871` | `161,320` | `20` |

### Análisis del plan de ejecución (`explain("executionStats")`)

| Etapa del pipeline | Comportamiento observado | Documentos salientes (`nReturned`) | Memoria / Disco |
| :--- | :--- | :---: | :--- |
| **1. `$cursor` (`$match` + proyección automática)** | `PROJECTION_SIMPLE` (`idcliente`, `importe`, `_id: 0`) ← `FETCH` ← `IXSCAN` en `idx_ventas_estado_fecha` (`105 ms`) | `35,002` | `0` en disco |
| **2. `$group`** | Agrupa por `$idcliente` sumando `importe` y contando operaciones | `2,500` | `usedDisk: false`, `spills: 0`, `692,500 bytes` de salida |
| **3. `$sort` + `$limit`** | Ordenamiento descendente por `totalVentas` truncado a 10 | `10` | `usedDisk: false`, `spills: 0`, `2,850 bytes` ordenados |

Colocar `$match` al inicio del pipeline permitió que MongoDB aprovechara automáticamente `idx_ventas_estado_fecha` para descartar las ventas pendientes y además aplicara una proyección interna (`PROJECTION_SIMPLE`) que solo envió `idcliente` e `importe` hacia `$group`. Toda la agregación se resolvió en memoria sin derrames a disco (`usedDisk: false`, `spills: 0`) en aproximadamente `100 ms`.

---

## 4. Diseño documental: versión referenciada vs. desnormalizada

### Referenciada (normalizada)
```json
// Colección: clientes
{
  "_id": 1022,
  "nombre": "María López",
  "correo": "maria.lopez@ejemplo.com",
  "ciudad": "Los Mochis"
}

// Colección: Ventas (estructura actual)
{
  "_id": 3,
  "idcliente": 1022,
  "fecha_venta": "2025-11-24T00:00:00.000Z",
  "importe": 13188.11,
  "estado": "Pagada",
  "ciudad": "Los Mochis"
}
```

### Desnormalizada (datos del cliente incrustados)
```json
// Colección: Ventas_desnormalizadas
{
  "_id": 3,
  "fecha_venta": "2025-11-24T00:00:00.000Z",
  "importe": 13188.11,
  "estado": "Pagada",
  "ciudad": "Los Mochis",
  "cliente": {
    "idcliente": 1022,
    "nombre": "María López",
    "correo": "maria.lopez@ejemplo.com"
  }
}
```

### Comparativa de operaciones y riesgos

| Criterio | Referenciada (Normalizada) | Desnormalizada (Incrustada) |
| :--- | :--- | :--- |
| **Lectura de ventas con datos del cliente** | Requiere `$lookup` o una segunda consulta por `idcliente`. | Una sola lectura directa, sin joins adicionales. |
| **Actualización de datos del cliente** | Se actualiza **un solo documento** en `clientes`. | Requiere actualizar múltiples documentos en `Ventas` o aceptar copias históricas desactualizadas. |
| **Consistencia de datos** | Alta (fuente única de verdad). | Riesgo de inconsistencia si se omiten actualizaciones en cadena. |
| **Tamaño del documento** | Mínimo (`~108 bytes` promedio en `Ventas`). | Mayor por duplicación; debe cuidarse no incrustar arreglos sin límite para evitar acercarse al máximo de `16 MiB`. |

---

## 5. Decisión de diseño y conclusión

Para el escenario de esta tienda, se recomienda un **enfoque híbrido**: mantener el **modelo referenciado** (`idcliente`) para la colección principal `Ventas` cuando los datos maestros del cliente cambian con frecuencia (garantizando consistencia y documentos ligeros), e incrustar únicamente una **copia mínima histórica** (por ejemplo, nombre y correo al momento de emitir un ticket/factura) solo en colecciones de consulta intensiva de lectura que no deban modificarse después.

En conjunto, el índice compuesto `idx_ventas_estado_fecha` demostró ser altamente rentable en MongoDB: eliminó el ordenamiento en memoria en consultas filtradas/ordenadas (`0 ms` con `.limit(10)`) y aceleró el `$match` inicial del pipeline de agregación.