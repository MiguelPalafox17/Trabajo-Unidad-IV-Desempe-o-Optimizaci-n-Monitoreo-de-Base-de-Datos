<#
.SYNOPSIS
    Respaldo automatizado seguro de PostgreSQL (contenedor Docker) con verificacion de espacio y alertas.
#>
[CmdletBinding()]
param(
    [string]$ContainerName,
    [string]$DatabaseName,
    [string]$PgUser,
    [double]$MinFreePct = 15.0,
    [double]$MinFreeGB = 10.0,
    [switch]$SimulateLowDisk,
    [switch]$SimulateFailure
)

$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "backup_common.ps1")
Import-ProjectEnv -ProjectRoot $ProjectRoot

if (-not $ContainerName) { $ContainerName = if ($env:PG_CONTAINER) { $env:PG_CONTAINER } else { "laboratorio" } }
if (-not $DatabaseName)  { $DatabaseName  = if ($env:PG_DB)        { $env:PG_DB }        else { "bdventas" } }
if (-not $PgUser)        { $PgUser        = if ($env:PG_USER)      { $env:PG_USER }      else { "postgres" } }
if ($env:BACKUP_MIN_FREE_PCT) { $MinFreePct = [double]$env:BACKUP_MIN_FREE_PCT }
if ($env:BACKUP_MIN_FREE_GB)  { $MinFreeGB  = [double]$env:BACKUP_MIN_FREE_GB }

$backupDir = Join-Path $ProjectRoot "backups\postgres"
$logsDir   = Join-Path $ProjectRoot "logs"
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
if (-not (Test-Path $logsDir))   { New-Item -ItemType Directory -Path $logsDir -Force   | Out-Null }

$startTime = Get-Date
$stamp     = $startTime.ToString("yyyyMMdd_HHmmss")
$fileName  = "${DatabaseName}_${stamp}.dump"
$hostFile  = Join-Path $backupDir $fileName
$contFile  = "/tmp/$fileName"
$logFile   = Join-Path $logsDir "automatizacion_respaldos_postgres.txt"

$exitCode    = 0
$sizeBytes   = 0
$status      = "EXITO"
$notesList   = [System.Collections.Generic.List[string]]::new()

# 1. Verificar espacio en disco (host y contenedor)
$hostDisk = Get-HostDiskMetrics -TargetPath $backupDir -MinFreePct $MinFreePct -MinFreeGB $MinFreeGB -SimulateLowDisk:$SimulateLowDisk
if ($hostDisk.IsLowSpace) {
    $msg = "Espacio libre bajo en unidad $($hostDisk.Drive): $($hostDisk.FreeGB) GB ($($hostDisk.FreePct)%). Umbral: >= $($MinFreePct)% y >= $($MinFreeGB) GB."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "PostgreSQL" -Severity "CRITICA" -Condition "ESPACIO_BAJO" -Message $msg -ActionSuggested "Liberar espacio en disco o rotar respaldos antiguos antes de continuar."
    $notesList.Add($msg)
}

$contDisk = Get-ContainerDiskMetrics -ContainerName $ContainerName
if ($contDisk.Available -and $contDisk.FreePct -lt $MinFreePct) {
    $msg = "Espacio libre bajo dentro del contenedor '$ContainerName': $($contDisk.FreePct)% libre ($($contDisk.Detail))."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "PostgreSQL" -Severity "ALTA" -Condition "ESPACIO_CONTENEDOR_BAJO" -Message $msg
    $notesList.Add($msg)
}

# 2. Verificar contenedor activo
if (-not (Test-DockerContainerRunning -ContainerName $ContainerName)) {
    $exitCode = 2
    $status = "FALLO"
    $msg = "El contenedor '$ContainerName' no esta en ejecucion."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "PostgreSQL" -Severity "CRITICA" -Condition "CONTENEDOR_INACTIVO" -Message $msg -ActionSuggested "Iniciar el contenedor Docker '$ContainerName'."
    $notesList.Add($msg)
} else {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"

    if ($SimulateFailure) {
        $dumpOut = docker exec $ContainerName pg_dump -U $PgUser -Fc -d "bd_inexistente_simulada" -f $contFile 2>&1
        $exitCode = $LASTEXITCODE
    } else {
        $pgArgs = @("exec")
        if (-not [string]::IsNullOrWhiteSpace($env:PG_PASSWORD)) {
            $pgArgs += @("-e", "PGPASSWORD=$($env:PG_PASSWORD)")
        }
        $pgArgs += @($ContainerName, "pg_dump", "-U", $PgUser, "-Fc", "-d", $DatabaseName, "-f", $contFile)
        $dumpOut = & docker @pgArgs 2>&1
        $exitCode = $LASTEXITCODE
    }

    if ($exitCode -eq 0) {
        $cpOut = docker cp "${ContainerName}:${contFile}" $hostFile 2>&1
        if ($LASTEXITCODE -ne 0) {
            $exitCode = $LASTEXITCODE
            $notesList.Add("Error al copiar respaldo desde contenedor: $($cpOut -join ' ')")
        }
    } else {
        $notesList.Add("Error en pg_dump: $($dumpOut -join ' ')")
    }

    # Limpieza de archivo temporal dentro del contenedor
    $null = docker exec $ContainerName rm -f $contFile 2>&1
    $ErrorActionPreference = $prevPref

    if ($exitCode -ne 0 -or -not (Test-Path $hostFile) -or (Get-Item $hostFile).Length -eq 0) {
        if ($exitCode -eq 0) { $exitCode = 1 }
        $status = "FALLO"
        $msg = "Fallo el respaldo de PostgreSQL '$DatabaseName' (codigo de salida: $exitCode). Detalle: $($notesList -join '; ')"
        $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "PostgreSQL" -Severity "CRITICA" -Condition "RESPALDO_FALLIDO" -Message $msg -ActionSuggested "Revisar estado de PostgreSQL, permisos del usuario '$PgUser' y logs del contenedor."
    } else {
        $sizeBytes = (Get-Item $hostFile).Length
        if ($hostDisk.IsLowSpace) {
            $status = "EXITO_CON_ALERTA"
        }
    }
}

$endTime = Get-Date
$record = Write-BackupAudit `
    -ProjectRoot $ProjectRoot `
    -Motor "PostgreSQL" `
    -Container $ContainerName `
    -Database $DatabaseName `
    -StartTime $startTime `
    -EndTime $endTime `
    -ExitCode $exitCode `
    -SizeBytes $sizeBytes `
    -BackupPath $hostFile `
    -HostFreePct $hostDisk.FreePct `
    -Status $status `
    -Notes ($notesList -join " | ")

$summaryBlock = @"
============================================================
RESPALDO POSTGRESQL - $($record.FechaInicio)
============================================================
Contenedor        : $ContainerName
Base de datos     : $DatabaseName
Usuario           : $PgUser
Estado            : $($record.Estado)
Codigo de salida  : $($record.CodigoSalida)
Duracion (s)      : $($record.DuracionSeg)
Tamano            : $($record.TamanoLegible) ($($record.TamanoBytes) bytes)
Ubicacion         : $($record.Ubicacion)
Disco Host        : $($hostDisk.FreeGB) GB libres de $($hostDisk.TotalGB) GB ($($hostDisk.FreePct)% libre)
Disco Contenedor  : $($contDisk.FreePct)% libre ($($contDisk.Detail))
Observaciones     : $($record.Observaciones)

"@

Add-Content -Path $logFile -Value $summaryBlock -Encoding UTF8
Write-Output $summaryBlock

if ($exitCode -ne 0) {
    exit $exitCode
}
