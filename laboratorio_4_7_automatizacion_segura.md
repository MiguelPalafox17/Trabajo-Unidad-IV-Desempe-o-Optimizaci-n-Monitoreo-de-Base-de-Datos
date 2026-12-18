# Laboratorio 4.7 · Automatización segura (PostgreSQL y MongoDB)

## 1. Formato de registro de práctica

| Elemento | Registro del estudiante |
| :--- | :--- |
| **Motores y versiones** | PostgreSQL `16.16` (contenedor `laboratorio`, `pg_dump`/`pg_restore 16.16`) y MongoDB `7.0.43` (contenedor `laboratorio_02`, `mongodump`/`mongorestore 100.18.0`) |
| **Fecha / equipo** | 17-12-2026, Palafox Espinoza Miguel Angel & Guerrero Romero Jose Miguel |
| **Objetivo de la prueba** | Implementar scripts automatizados y seguros de respaldo para PostgreSQL y MongoDB en contenedores Docker, registrar métricas en bitácora, verificar la restauración en bases aisladas de prueba y probar alertas ante fallo o espacio bajo en disco. |
| **Comandos ejecutados** | `scripts/backup_postgres.ps1`, `scripts/backup_mongodb.ps1`, `scripts/restore_test.ps1`, `scripts/programar_respaldos.ps1` y simulaciones con `-SimulateLowDisk` / `-SimulateFailure`. |
| **Resultado antes** | Respaldos manuales sin bitácora centralizada, sin validación automática de restauración y sin alertas por fallo o capacidad de disco. |
| **Cambio aplicado** | Creación de scripts PowerShell modulares (`backup_common.ps1`, `backup_postgres.ps1`, `backup_mongodb.ps1`, `restore_test.ps1`, `programar_respaldos.ps1`) con manejo seguro de credenciales vía variables de entorno/`.env` (`.gitignore`), bitácora CSV, validación en bases temporales y alertas automáticas. |
| **Resultado después** | Respaldos exitosos (`codigo_salida = 0`): PostgreSQL `636.13 KB` (`15.553 s`) y MongoDB `782.42 KB` (`2.904 s`). Restauración verificada con **`50,000` registros/documentos** y **`3` índices** en cada motor. Alertas de espacio bajo y fallo registradas correctamente. |
| **Interpretación y conclusión** | La automatización encapsula las utilerías nativas dentro de los contenedores Docker sin exponer contraseñas en el código fuente, valida la recuperabilidad real mediante restauración de prueba y detecta incidentes operativos antes de comprometer la disponibilidad. |
| **Evidencia** | `automatizacion_respaldos_postgres.txt`, `automatizacion_respaldos_mongo.txt`, `bitacora_respaldos.csv`, `prueba_restauracion.txt`, `alertas_respaldo.log` |

---

## 2. Arquitectura de scripts y seguridad de credenciales

| Archivo | Función principal |
| :--- | :--- |
| `scripts/backup_common.ps1` | Carga de variables desde `.env`, inspección de espacio libre en host (`Get-PSDrive`) y contenedor (`df -P /`), registro en `bitacora_respaldos.csv` y emisión de alertas en `alertas_respaldo.log`. |
| `scripts/backup_postgres.ps1` | Ejecuta `pg_dump -U postgres -Fc -d bdventas` dentro del contenedor `laboratorio`, copia el `.dump` al host, limpia `/tmp`, registra métricas y dispara alertas. |
| `scripts/backup_mongodb.ps1` | Ejecuta `mongodump --archive --gzip` en `laboratorio_02` leyendo credenciales desde variables de entorno (`MONGO_PASSWORD`) o entrada segura (`Read-Host -AsSecureString`), sin contraseñas en texto plano. |
| `scripts/restore_test.ps1` | Restaura el último respaldo de cada motor en bases temporales (`bdventas_restore` y `BDventas_restore`), verifica conteo de registros e índices y elimina las bases de prueba al concluir. |
| `scripts/programar_respaldos.ps1` | Define o registra las tareas programadas diarias en el Programador de Tareas de Windows (`02:00` PostgreSQL, `02:15` MongoDB). |
| `.env.example` / `.gitignore` | Plantilla de configuración local y exclusión de `.env`, archivos `*.clixml` y binarios en `backups/`. |

---

## 3. Ejecución de respaldos y bitácora de auditoría

Los respaldos reales se ejecutaron contra los contenedores activos (`laboratorio` y `laboratorio_02`) y quedaron registrados en `logs/bitacora_respaldos.csv`:

| Motor | Contenedor | Base de datos | Fecha inicio | Duración (`s`) | Código de salida | Tamaño | Ubicación | Espacio libre host | Estado |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- | :---: | :--- |
| **PostgreSQL** | `laboratorio` | `bdventas` | `2026-12-17 23:31:06` | `15.553` | `0` | `636.13 KB` (`651,395 B`) | `backups/postgres/bdventas_20261217_233106.dump` | `18.92 %` (`80.32 GB` / `424.61 GB`) | `EXITO` |
| **MongoDB** | `laboratorio_02` | `BDventas` | `2026-12-17 23:31:23` | `2.904` | `0` | `782.42 KB` (`801,202 B`) | `backups/mongodb/BDventas_20261217_233123.archive.gz` | `18.91 %` (`80.31 GB` / `424.61 GB`) | `EXITO` |

* En ambos contenedores, el sistema de archivos interno (`/`) reportó **`97 %` de espacio libre** (`3 %` usado).

---

## 4. Programación de tareas (Windows Task Scheduler)

Dado que el proyecto opera sobre Windows conectándose a Docker Engine, la automatización horaria se diseñó con el **Programador de Tareas de Windows** mediante `scripts/programar_respaldos.ps1`:

* **Vista previa generada (`programar_respaldos.ps1` sin `-Apply`):**
  * `DBA_Backup_PostgreSQL_bdventas` → Diario a las `02:00` → `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\HP\Desktop\Laboratorio_FInal\scripts\backup_postgres.ps1"`
  * `DBA_Backup_MongoDB_BDventas` → Diario a las `02:15` → `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\HP\Desktop\Laboratorio_FInal\scripts\backup_mongodb.ps1"`
* Para aplicar el registro real en un entorno con permisos de programador se ejecuta `.\scripts\programar_respaldos.ps1 -Apply` (y `-Unregister -Apply` para retirarlo).

---

## 5. Prueba de restauración en bases temporales aisladas

Se ejecutó `scripts/restore_test.ps1` restaurando los respaldos recién generados sobre bases de prueba independientes (`bdventas_restore` y `BDventas_restore`), eliminadas automáticamente tras validar integridad:

| Criterio validado | PostgreSQL (`bdventas_restore`) | MongoDB (`BDventas_restore`) |
| :--- | :--- | :--- |
| **Archivo restaurado** | `bdventas_20261217_233106.dump` (`636.13 KB`) | `BDventas_20261217_233123.archive.gz` (`782.42 KB`) |
| **Herramienta y código de salida** | `pg_restore` → **`0`** | `mongorestore` (`--nsFrom="BDventas.*" --nsTo="BDventas_restore.*"`) → **`0`** |
| **Duración total (restauración + limpieza)** | `28.081 s` | `12.183 s` |
| **Registros / documentos restaurados** | **`50,000`** filas | **`50,000`** documentos |
| **Índices restaurados (`3`)** | `idx_ventas_cliente`, `idx_ventas_estado_fecha`, `ventas_pkey` | `_id_`, `idx_ventas_cliente`, `idx_ventas_estado_fecha` |
| **Tamaño en instancia de prueba** | `13 MB` | `3,252,224 bytes` (`3.10 MB`) |
| **Limpieza posterior** | `DROP DATABASE bdventas_restore` ejecutado | `dropDatabase()` ejecutado |

---

## 6. Diseño y pruebas de alertas automáticas

Se definieron umbrales preventivos (`BACKUP_MIN_FREE_PCT = 15 %`, `BACKUP_MIN_FREE_GB = 10 GB`) y monitoreo del código de salida. Las alertas se validaron mediante tres escenarios controlados registrados en `logs/alertas_respaldo.log` y `logs/bitacora_respaldos.csv`:

| Escenario probado | Condición disparada | Severidad | Resultado observado en bitácora / alerta |
| :--- | :--- | :---: | :--- |
| `backup_postgres.ps1 -SimulateLowDisk` | `ESPACIO_BAJO` (`8.5 %` / `5.2 GB` libres `< 15 %` / `10 GB`) | **CRÍTICA** | Emitió alerta `[ESPACIO_BAJO]`; estado `EXITO_CON_ALERTA` (`codigo_salida = 0`). |
| `backup_postgres.ps1 -SimulateFailure` | `RESPALDO_FALLIDO` (base inexistente simulada) | **CRÍTICA** | `pg_dump` falló (`FATAL: database "bd_inexistente_simulada" does not exist`); `codigo_salida = 1`, estado `FALLO`, `0 B`. |
| `backup_mongodb.ps1 -SimulateFailure` | `RESPALDO_FALLIDO` (autenticación fallida simulada) | **CRÍTICA** | `mongodump` falló (`AuthenticationFailed`); `codigo_salida = 1`, estado `FALLO`, `0 B`. |

---

## 7. Conclusión

La automatización administrativa implementada cumple con los criterios operativos de un DBA: genera respaldos comprimidos y consistentes de **PostgreSQL 16.16** (`636.13 KB`) y **MongoDB 7.0.43** (`782.42 KB`) dentro de sus respectivos contenedores Docker sin almacenar contraseñas en texto plano, documenta cada ejecución con fecha, duración, código de salida, tamaño y ruta, comprueba periódicamente la restaurabilidad íntegra de los **50,000 registros/documentos y sus 3 índices**, y activa alertas críticas inmediatas ante fallos de ejecución o espacio libre insuficiente.
