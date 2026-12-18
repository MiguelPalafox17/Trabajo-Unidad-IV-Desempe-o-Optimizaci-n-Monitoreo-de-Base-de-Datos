<#
.SYNOPSIS
    Prueba automatizada de restauracion de respaldos en bases de datos aisladas de prueba (Lab 4.7).
#>
[CmdletBinding()]
param(
    [string]$PgContainer = "laboratorio",
    [string]$PgUser = "postgres",
    [string]$PgTestDb = "bdventas_restore",
    [string]$MongoContainer = "laboratorio_02",
    [string]$MongoUser = "admin",
    [string]$MongoAuthDb = "admin",
    [string]$MongoSourceDb = "BDventas",
    [string]$MongoTestDb = "BDventas_restore",
    [switch]$KeepTestDatabases
)

$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "backup_common.ps1")
Import-ProjectEnv -ProjectRoot $ProjectRoot

if ($env:PG_CONTAINER)    { $PgContainer    = $env:PG_CONTAINER }
if ($env:PG_USER)         { $PgUser         = $env:PG_USER }
if ($env:MONGO_CONTAINER) { $MongoContainer = $env:MONGO_CONTAINER }
if ($env:MONGO_USER)      { $MongoUser      = $env:MONGO_USER }
if ($env:MONGO_AUTH_DB)   { $MongoAuthDb    = $env:MONGO_AUTH_DB }
if ($env:MONGO_DB)        { $MongoSourceDb  = $env:MONGO_DB }

$mongoPassword = $env:MONGO_PASSWORD
if ([string]::IsNullOrWhiteSpace($mongoPassword)) {
    Write-Error "MONGO_PASSWORD no esta definida en variables de entorno ni en .env local."
    exit 3
}

$pgBackupDir    = Join-Path $ProjectRoot "backups\postgres"
$mongoBackupDir = Join-Path $ProjectRoot "backups\mongodb"
$logFile        = Join-Path $ProjectRoot "logs\prueba_restauracion.txt"

$latestPg = Get-ChildItem -Path $pgBackupDir -Filter "*.dump" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$latestMongo = Get-ChildItem -Path $mongoBackupDir -Filter "*.archive.gz" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1

if (-not $latestPg)    { Write-Error "No se encontro ningun respaldo .dump en $pgBackupDir"; exit 1 }
if (-not $latestMongo) { Write-Error "No se encontro ningun respaldo .archive.gz en $mongoBackupDir"; exit 1 }

$prevPref = $ErrorActionPreference
$ErrorActionPreference = "Continue"

$report = [System.Text.StringBuilder]::new()
$null = $report.AppendLine("============================================================")
$null = $report.AppendLine("PRUEBA DE RESTAURACION - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
$null = $report.AppendLine("============================================================")

# --- 1. Restauracion PostgreSQL ---
$pgStart = Get-Date
$pgContTmp = "/tmp/restore_test.dump"

$null = docker exec $PgContainer psql -U $PgUser -d postgres -c "DROP DATABASE IF EXISTS $PgTestDb;" 2>&1
$null = docker exec $PgContainer psql -U $PgUser -d postgres -c "CREATE DATABASE $PgTestDb;" 2>&1
$null = docker cp $latestPg.FullName "${PgContainer}:${pgContTmp}" 2>&1
$pgRestoreOut = docker exec $PgContainer pg_restore -U $PgUser -d $PgTestDb --no-owner $pgContTmp 2>&1
$pgExit = $LASTEXITCODE
$null = docker exec $PgContainer rm -f $pgContTmp 2>&1

$pgVerifyOut = docker exec $PgContainer psql -U $PgUser -d $PgTestDb -t -A -c "SELECT COUNT(*) FROM ventas;" 2>&1
$pgIdxOut    = docker exec $PgContainer psql -U $PgUser -d $PgTestDb -t -A -c "SELECT string_agg(indexname, ', ' ORDER BY indexname) FROM pg_indexes WHERE tablename = 'ventas';" 2>&1
$pgSizeOut   = docker exec $PgContainer psql -U $PgUser -d $PgTestDb -t -A -c "SELECT pg_size_pretty(pg_database_size('$PgTestDb'));" 2>&1

if (-not $KeepTestDatabases) {
    $null = docker exec $PgContainer psql -U $PgUser -d postgres -c "DROP DATABASE IF EXISTS $PgTestDb;" 2>&1
}
$pgEnd = Get-Date
$pgDur = [math]::Round(($pgEnd - $pgStart).TotalSeconds, 3)

$null = $report.AppendLine("[PostgreSQL]")
$null = $report.AppendLine("Archivo origen    : $($latestPg.FullName) ($(Format-ByteSize -Bytes $latestPg.Length))")
$null = $report.AppendLine("BD prueba         : $PgTestDb (eliminada tras verificar: $(-not $KeepTestDatabases))")
$null = $report.AppendLine("Codigo pg_restore : $pgExit")
$null = $report.AppendLine("Duracion (s)      : $pgDur")
$null = $report.AppendLine("Filas restauradas : $($pgVerifyOut -join '')")
$null = $report.AppendLine("Indices restaurados: $($pgIdxOut -join '')")
$null = $report.AppendLine("Tamano BD prueba  : $($pgSizeOut -join '')")
$null = $report.AppendLine("")

# --- 2. Restauracion MongoDB ---
$mgStart = Get-Date
$mgContTmp = "/tmp/restore_test.archive.gz"

$mgDropJs = "db.getSiblingDB('$MongoTestDb').dropDatabase();"
$null = $mgDropJs | docker exec -i -e "M_USER=$MongoUser" -e "M_PASS=$mongoPassword" -e "M_AUTH=$MongoAuthDb" $MongoContainer sh -c 'mongosh --quiet --username "$M_USER" --password "$M_PASS" --authenticationDatabase "$M_AUTH"' 2>&1
$null = docker cp $latestMongo.FullName "${MongoContainer}:${mgContTmp}" 2>&1

$mgRestoreOut = docker exec `
    -e "M_USER=$MongoUser" `
    -e "M_PASS=$mongoPassword" `
    -e "M_AUTH=$MongoAuthDb" `
    -e "M_SRC=$MongoSourceDb" `
    -e "M_DST=$MongoTestDb" `
    -e "M_ARC=$mgContTmp" `
    $MongoContainer sh -c 'mongorestore --host localhost --port 27017 --username "$M_USER" --password "$M_PASS" --authenticationDatabase "$M_AUTH" --gzip --archive="$M_ARC" --nsFrom="${M_SRC}.*" --nsTo="${M_DST}.*"' 2>&1
$mgExit = $LASTEXITCODE
$null = docker exec $MongoContainer rm -f $mgContTmp 2>&1

$mgVerifyJs = "const d = db.getSiblingDB('$MongoTestDb'); printjson({ docs: d.Ventas.countDocuments(), indexes: d.Ventas.getIndexes().map(i => i.name), totalSizeBytes: Number(d.stats().totalSize) });"
$mgVerifyOut = $mgVerifyJs | docker exec -i -e "M_USER=$MongoUser" -e "M_PASS=$mongoPassword" -e "M_AUTH=$MongoAuthDb" $MongoContainer sh -c 'mongosh --quiet --username "$M_USER" --password "$M_PASS" --authenticationDatabase "$M_AUTH"' 2>&1

if (-not $KeepTestDatabases) {
    $null = $mgDropJs | docker exec -i -e "M_USER=$MongoUser" -e "M_PASS=$mongoPassword" -e "M_AUTH=$MongoAuthDb" $MongoContainer sh -c 'mongosh --quiet --username "$M_USER" --password "$M_PASS" --authenticationDatabase "$M_AUTH"' 2>&1
}
$mgEnd = Get-Date
$mgDur = [math]::Round(($mgEnd - $mgStart).TotalSeconds, 3)

$ErrorActionPreference = $prevPref

$null = $report.AppendLine("[MongoDB]")
$null = $report.AppendLine("Archivo origen    : $($latestMongo.FullName) ($(Format-ByteSize -Bytes $latestMongo.Length))")
$null = $report.AppendLine("BD prueba         : $MongoTestDb (eliminada tras verificar: $(-not $KeepTestDatabases))")
$null = $report.AppendLine("Codigo mongorestore: $mgExit")
$null = $report.AppendLine("Duracion (s)      : $mgDur")
$null = $report.AppendLine("Verificacion JSON : $($mgVerifyOut -join "`n")")
$null = $report.AppendLine("")

$finalText = $report.ToString()
Set-Content -Path $logFile -Value $finalText -Encoding UTF8
Write-Output $finalText

if ($pgExit -ne 0 -or $mgExit -ne 0) {
    exit 1
}
