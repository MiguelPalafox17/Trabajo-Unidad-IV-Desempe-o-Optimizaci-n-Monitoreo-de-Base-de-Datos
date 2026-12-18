# Laboratorio 4.5 · Concurrencia controlada (PostgreSQL y MongoDB)

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motores y versiones** | PostgreSQL 16.16 (64-bit) y MongoDB 7.0.43 (WiredTiger) |
| **Fecha / equipo** | 17-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Analizar el comportamiento de bloqueos de fila y detección de *deadlocks* en PostgreSQL mediante dos sesiones concurrentes, y validar la atomicidad a nivel de documento con `$inc` en MongoDB. |
| **Evidencia** | `concurrencia_controlada_postgres.txt`, `concurrencia_controlada_mongo_2.txt` |

---

## 2. PostgreSQL · Bloqueo de fila y cadena de espera

### Procedimiento ejecutado
* **Sesión A (`pid 44`):** consultó el importe inicial de la venta `id = 1` (`901.19`), inició una transacción con `BEGIN;` y ejecutó `UPDATE ventas SET importe = importe + 100 WHERE id = 1;` sin confirmar (`COMMIT` / `ROLLBACK`).
* **Otras sesiones concurrentes (`1116`, `1133`, `1146`):** intentaron ejecutar `UPDATE ventas SET importe = importe + 50 WHERE id = 1;` sobre la misma fila.

### Observación en `pg_stat_activity`

| `pid` | `state` | `wait_event_type` | `wait_event` | `bloqueado_por` | Consulta |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `44` | `active` | *(ninguno)* | *(ninguno)* | `{}` | `SELECT ... FROM pg_stat_activity ...` *(retiene el bloqueo en transacción abierta)* |
| `1116` | `active` | `Lock` | `transactionid` | `{44}` | `UPDATE ventas SET importe = importe + 50 WHERE id = 1;` |
| `1133` | `active` | `Lock` | `tuple` | `{1116}` | `UPDATE ventas SET importe = importe + 50 WHERE id = 1;` |
| `1146` | `active` | `Lock` | `tuple` | `{1116,1133}` | `UPDATE ventas SET importe = importe + 50 WHERE id = 1;` |

Mientras la **Sesión A (`pid 44`)** mantuvo abierta su transacción, la **sesión `1116`** quedó bloqueada esperando el fin de la transacción (`transactionid`), y las sesiones posteriores (`1133`, `1146`) se encolaron esperando la tupla (`tuple`). Esto demuestra que una sola transacción sin cerrar (`idle in transaction`) puede generar un bloqueo en cascada sobre múltiples usuarios.

---

## 3. PostgreSQL · Simulación controlada de *deadlock*

Se ejecutaron actualizaciones en **orden inverso** entre dos sesiones independientes:

1. **Sesión A (`pid 1230`):** `BEGIN;` → `UPDATE ventas SET importe = importe + 10 WHERE id = 1;` *(bloquea fila 1)*
2. **Sesión B (`pid 1254`):** `BEGIN;` → `UPDATE ventas SET importe = importe + 20 WHERE id = 2;` *(bloquea fila 2)*
3. **Sesión A (`pid 1230`):** `UPDATE ventas SET importe = importe + 10 WHERE id = 2;` *(espera a Sesión B)*
4. **Sesión B (`pid 1254`):** `UPDATE ventas SET importe = importe + 20 WHERE id = 1;` *(cierra el ciclo de espera circular)*

### Resultado detectado por PostgreSQL
```text
ERROR:  deadlock detected
DETAIL:  Process 1254 waits for ShareLock on transaction 896; blocked by process 1230.
Process 1230 waits for ShareLock on transaction 897; blocked by process 1254.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,1) in relation "ventas"
```

**Análisis:** PostgreSQL detectó automáticamente la espera circular entre los procesos `1230` y `1254`, eligió a la **Sesión B (`pid 1254`)** como víctima y abortó su transacción para liberar los bloqueos, permitiendo que el `UPDATE` de la **Sesión A** se completara. Al finalizar, ambas sesiones ejecutaron `ROLLBACK;` para mantener íntegros los datos de práctica.

---

## 4. MongoDB · Actualizaciones atómicas `$inc` con dos clientes

### Prueba secuencial sobre `BDventas.Ventas` (`_id: 1`)
* Ambas sesiones aplicaron incrementos atómicos `$inc` sobre `importe` partiendo de `911.9`, registrando `matchedCount: 1` y `modifiedCount: 1` en cada operación.

| Paso | Sesión | Operación | `importe` resultante |
| :--- | :--- | :--- | :--- |
| Inicial | Sesión A | `findOne({ _id: 1 })` | `911.9` |
| 1 | Sesión A | `$inc: { importe: 100 }` | `1011.9` |
| 2 | Sesión B | `$inc: { importe: 50 }` | `1061.9` *(confirmado por `matchedCount: 1`)* |
| 3 | Sesión A | `$inc: { importe: 100 }` | `1161.9` |
| 4 | Sesión A | `$inc: { importe: -150 }` | `1011.9000000000001` *(error de precisión de punto flotante IEEE 754)* |

### Prueba concurrente en paralelo sobre `BDventas.inventario_lab` (`_id: 1`)
Ambas sesiones ejecutaron un ciclo de **500 iteraciones** incrementando `stock` en `+1` (`$inc: { stock: 1 }`) de forma simultánea sobre el mismo documento (valor inicial: `stock: 0`):

| Sesión | Iteraciones | Tiempo total | Valor esperado (`stock`) | Valor final obtenido (`stock`) | Actualizaciones perdidas |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Sesión A** | `500` | `2,941 ms` | `1,000` *(combinado)* | **`1,000`** | **`0`** |
| **Sesión B** | `500` | `2,462 ms` | `1,000` *(combinado)* | **`1,000`** | **`0`** |

MongoDB garantiza atomicidad a nivel de un solo documento. Aunque dos clientes ejecutaron 500 escrituras simultáneas cada uno sobre el mismo registro, el operador `$inc` serializó internamente las modificaciones en el documento sin perder una sola actualización (`500 + 500 = 1000`).

---

## 5. Estrategias de prevención y conclusión

* **PostgreSQL:** Para evitar bloqueos prolongados y *deadlocks*, conviene mantener transacciones cortas, acceder a las filas siempre en un orden consistente (por ejemplo, `id` ascendente), evitar interacciones de usuario dentro de un bloque `BEGIN ... COMMIT` e implementar reintentos controlados ante errores `deadlock detected` (`SQLSTATE 40P01`).
* **MongoDB:** Cuando la lógica afecta a un único documento (contadores, stock, saldos), usar operadores atómicos como `$inc` elimina el riesgo de condiciones de carrera sin necesidad de abrir transacciones multidocumento.

En conclusión, ambos motores protegen la integridad ante accesos concurrentes mediante mecanismos distintos: **PostgreSQL** coordina transacciones ACID con bloqueos de fila y detección automática de *deadlocks*, mientras que **MongoDB** resuelve con alta eficiencia modificaciones concurrentes sobre un mismo documento usando operaciones atómicas.