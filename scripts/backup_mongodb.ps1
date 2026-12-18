<#
.SYNOPSIS
    Respaldo automatizado seguro de MongoDB (contenedor Docker) sin exponer credenciales en texto plano.
#>
[CmdletBinding()]
param(
    [string]$ContainerName,
    [string]$DatabaseName,
    [string]$MongoUser,
    [string]$AuthDatabase,
    [double]$MinFreePct = 15.0,
    [double]$MinFreeGB = 10.0,
    [switch]$SimulateLowDisk,
    [switch]$SimulateFailure
)

$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "backup_common.ps1")
Import-ProjectEnv -ProjectRoot $ProjectRoot

if (-not $ContainerName) { $ContainerName = if ($env:MONGO_CONTAINER) { $env:MONGO_CONTAINER } else { "laboratorio_02" } }
if (-not $DatabaseName)  { $DatabaseName  = if ($env:MONGO_DB)        { $env:MONGO_DB }        else { "BDventas" } }
if (-not $MongoUser)     { $MongoUser     = if ($env:MONGO_USER)      { $env:MONGO_USER }      else { "admin" } }
if (-not $AuthDatabase)  { $AuthDatabase  = if ($env:MONGO_AUTH_DB)   { $env:MONGO_AUTH_DB }   else { "admin" } }
if ($env:BACKUP_MIN_FREE_PCT) { $MinFreePct = [double]$env:BACKUP_MIN_FREE_PCT }
if ($env:BACKUP_MIN_FREE_GB)  { $MinFreeGB  = [double]$env:BACKUP_MIN_FREE_GB }

$mongoPassword = $env:MONGO_PASSWORD
if ([string]::IsNullOrWhiteSpace($mongoPassword) -and -not $SimulateFailure) {
    if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
        $sec = Read-Host "Contrasena de MongoDB para usuario '$MongoUser'" -AsSecureString
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
        try {
            $mongoPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
        } finally {
            [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
    } else {
        Write-Error "MONGO_PASSWORD no esta definida en variables de entorno ni en .env local."
        exit 3
    }
}

$backupDir = Join-Path $ProjectRoot "backups\mongodb"
$logsDir   = Join-Path $ProjectRoot "logs"
if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
if (-not (Test-Path $logsDir))   { New-Item -ItemType Directory -Path $logsDir -Force   | Out-Null }

$startTime = Get-Date
$stamp     = $startTime.ToString("yyyyMMdd_HHmmss")
$fileName  = "${DatabaseName}_${stamp}.archive.gz"
$hostFile  = Join-Path $backupDir $fileName
$contFile  = "/tmp/$fileName"
$logFile   = Join-Path $logsDir "automatizacion_respaldos_mongo.txt"

$exitCode    = 0
$sizeBytes   = 0
$status      = "EXITO"
$notesList   = [System.Collections.Generic.List[string]]::new()

# 1. Verificar espacio en disco (host y contenedor)
$hostDisk = Get-HostDiskMetrics -TargetPath $backupDir -MinFreePct $MinFreePct -MinFreeGB $MinFreeGB -SimulateLowDisk:$SimulateLowDisk
if ($hostDisk.IsLowSpace) {
    $msg = "Espacio libre bajo en unidad $($hostDisk.Drive): $($hostDisk.FreeGB) GB ($($hostDisk.FreePct)%). Umbral: >= $($MinFreePct)% y >= $($MinFreeGB) GB."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "MongoDB" -Severity "CRITICA" -Condition "ESPACIO_BAJO" -Message $msg -ActionSuggested "Liberar espacio en disco o rotar respaldos antiguos antes de continuar."
    $notesList.Add($msg)
}

$contDisk = Get-ContainerDiskMetrics -ContainerName $ContainerName
if ($contDisk.Available -and $contDisk.FreePct -lt $MinFreePct) {
    $msg = "Espacio libre bajo dentro del contenedor '$ContainerName': $($contDisk.FreePct)% libre ($($contDisk.Detail))."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "MongoDB" -Severity "ALTA" -Condition "ESPACIO_CONTENEDOR_BAJO" -Message $msg
    $notesList.Add($msg)
}

# 2. Verificar contenedor activo
if (-not (Test-DockerContainerRunning -ContainerName $ContainerName)) {
    $exitCode = 2
    $status = "FALLO"
    $msg = "El contenedor '$ContainerName' no esta en ejecucion."
    $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "MongoDB" -Severity "CRITICA" -Condition "CONTENEDOR_INACTIVO" -Message $msg -ActionSuggested "Iniciar el contenedor Docker '$ContainerName'."
    $notesList.Add($msg)
} else {
    $prevPref = $ErrorActionPreference
    $ErrorActionPreference = "Continue"

    if ($SimulateFailure) {
        $dumpOut = docker exec $ContainerName mongodump --host localhost --port 27017 --username $MongoUser --password "credencial_invalida_simulada" --authenticationDatabase $AuthDatabase --db $DatabaseName --archive=$contFile --gzip 2>&1
        $exitCode = $LASTEXITCODE
    } else {
        $dumpOut = docker exec `
            -e "M_USER=$MongoUser" `
            -e "M_PASS=$mongoPassword" `
            -e "M_AUTH=$AuthDatabase" `
            -e "M_DB=$DatabaseName" `
            -e "M_OUT=$contFile" `
            $ContainerName sh -c 'mongodump --host localhost --port 27017 --username "$M_USER" --password "$M_PASS" --authenticationDatabase "$M_AUTH" --db "$M_DB" --archive="$M_OUT" --gzip' 2>&1
        $exitCode = $LASTEXITCODE
    }

    if ($exitCode -eq 0) {
        $cpOut = docker cp "${ContainerName}:${contFile}" $hostFile 2>&1
        if ($LASTEXITCODE -ne 0) {
            $exitCode = $LASTEXITCODE
            $notesList.Add("Error al copiar respaldo desde contenedor: $($cpOut -join ' ')")
        }
    } else {
        $notesList.Add("Error en mongodump: $($dumpOut -join ' ')")
    }

    $null = docker exec $ContainerName rm -f $contFile 2>&1
    $ErrorActionPreference = $prevPref

    if ($exitCode -ne 0 -or -not (Test-Path $hostFile) -or (Get-Item $hostFile).Length -eq 0) {
        if ($exitCode -eq 0) { $exitCode = 1 }
        $status = "FALLO"
        $msg = "Fallo el respaldo de MongoDB '$DatabaseName' (codigo de salida: $exitCode). Detalle: $($notesList -join '; ')"
        $null = Send-BackupAlert -ProjectRoot $ProjectRoot -Motor "MongoDB" -Severity "CRITICA" -Condition "RESPALDO_FALLIDO" -Message $msg -ActionSuggested "Verificar credenciales en variables de entorno, estado de mongod y logs del contenedor."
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
    -Motor "MongoDB" `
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
RESPALDO MONGODB - $($record.FechaInicio)
============================================================
Contenedor        : $ContainerName
Base de datos     : $DatabaseName
Usuario / AuthDB  : $MongoUser / $AuthDatabase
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
