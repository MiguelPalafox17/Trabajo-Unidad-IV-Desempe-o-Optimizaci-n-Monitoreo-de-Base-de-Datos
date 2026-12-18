<#
.SYNOPSIS
    Funciones compartidas para automatizacion segura de respaldos, auditoria y alertas (Lab 4.7).
#>

function Import-ProjectEnv {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $envPath = Join-Path $ProjectRoot ".env"
    if (-not (Test-Path $envPath)) {
        return
    }

    foreach ($line in Get-Content -Path $envPath -Encoding UTF8) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed) -or $trimmed.StartsWith("#")) {
            continue
        }
        $parts = $trimmed -split "=", 2
        if ($parts.Count -eq 2) {
            $name = $parts[0].Trim()
            $val = $parts[1].Trim().Trim('"').Trim("'")
            if (-not [string]::IsNullOrWhiteSpace($name) -and [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name, "Process"))) {
                [Environment]::SetEnvironmentVariable($name, $val, "Process")
            }
        }
    }
}

function Format-ByteSize {
    [CmdletBinding()]
    param([long]$Bytes)

    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    return "$Bytes B"
}

function Get-HostDiskMetrics {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetPath,
        [double]$MinFreePct = 15.0,
        [double]$MinFreeGB = 10.0,
        [switch]$SimulateLowDisk
    )

    $root = [System.IO.Path]::GetPathRoot((Resolve-Path $TargetPath).Path)
    $driveLetter = $root.TrimEnd('\', ':')
    $drive = Get-PSDrive -Name $driveLetter -ErrorAction Stop

    $totalBytes = [double]($drive.Used + $drive.Free)
    $freeBytes = [double]$drive.Free
    $freeGB = [math]::Round($freeBytes / 1GB, 2)
    $totalGB = [math]::Round($totalBytes / 1GB, 2)
    $freePct = if ($totalBytes -gt 0) { [math]::Round(($freeBytes / $totalBytes) * 100, 2) } else { 0.0 }

    if ($SimulateLowDisk) {
        $freePct = 8.50
        $freeGB = 5.20
    }

    $isLow = ($freePct -lt $MinFreePct) -or ($freeGB -lt $MinFreeGB)

    return [PSCustomObject]@{
        Drive       = $driveLetter
        TotalGB     = $totalGB
        FreeGB      = $freeGB
        FreePct     = $freePct
        MinFreePct  = $MinFreePct
        MinFreeGB   = $MinFreeGB
        IsLowSpace  = $isLow
        Simulated   = [bool]$SimulateLowDisk
    }
}

function Get-ContainerDiskMetrics {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ContainerName
    )

    $dfRaw = docker exec $ContainerName df -P / 2>&1
    if ($LASTEXITCODE -ne 0) {
        return [PSCustomObject]@{
            Available  = $false
            UsePct     = $null
            FreePct    = $null
            Detail     = ($dfRaw -join " ")
        }
    }

    $lines = $dfRaw | Where-Object { $_ -match '\S' }
    $lastLine = ($lines | Select-Object -Last 1) -replace '\s+', ' '
    $cols = $lastLine.Split(' ')
    if ($cols.Count -ge 5) {
        $usePctVal = [double]($cols[4].TrimEnd('%'))
        return [PSCustomObject]@{
            Available = $true
            UsePct    = $usePctVal
            FreePct   = [math]::Round(100.0 - $usePctVal, 2)
            Detail    = $lastLine
        }
    }

    return [PSCustomObject]@{
        Available = $false
        UsePct    = $null
        FreePct   = $null
        Detail    = $lastLine
    }
}

function Test-DockerContainerRunning {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$ContainerName)

    $state = docker inspect -f "{{.State.Running}}" $ContainerName 2>&1
    return ($LASTEXITCODE -eq 0 -and ($state -join "").Trim() -eq "true")
}

function Send-BackupAlert {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$Motor,
        [Parameter(Mandatory = $true)][string]$Severity,
        [Parameter(Mandatory = $true)][string]$Condition,
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$ActionSuggested = "Revisar bitacora de respaldos, contenedor y espacio disponible en disco."
    )

    $logsDir = Join-Path $ProjectRoot "logs"
    if (-not (Test-Path $logsDir)) { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null }

    $alertLog = Join-Path $logsDir "alertas_respaldo.log"
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry = "[$ts] [$Severity] [$Motor] [$Condition] $Message | Accion: $ActionSuggested"

    Add-Content -Path $alertLog -Value $entry -Encoding UTF8
    Write-Warning $entry
    return $entry
}

function Write-BackupAudit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$Motor,
        [Parameter(Mandatory = $true)][string]$Container,
        [Parameter(Mandatory = $true)][string]$Database,
        [Parameter(Mandatory = $true)][datetime]$StartTime,
        [Parameter(Mandatory = $true)][datetime]$EndTime,
        [Parameter(Mandatory = $true)][int]$ExitCode,
        [Parameter(Mandatory = $true)][long]$SizeBytes,
        [Parameter(Mandatory = $true)][string]$BackupPath,
        [Parameter(Mandatory = $true)][double]$HostFreePct,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Notes = ""
    )

    $logsDir = Join-Path $ProjectRoot "logs"
    if (-not (Test-Path $logsDir)) { New-Item -ItemType Directory -Path $logsDir -Force | Out-Null }

    $csvPath = Join-Path $logsDir "bitacora_respaldos.csv"
    $durationSec = [math]::Round(($EndTime - $StartTime).TotalSeconds, 3)
    $sizeReadable = Format-ByteSize -Bytes $SizeBytes

    $record = [PSCustomObject]@{
        FechaInicio        = $StartTime.ToString("yyyy-MM-dd HH:mm:ss")
        FechaFin           = $EndTime.ToString("yyyy-MM-dd HH:mm:ss")
        Motor              = $Motor
        Contenedor         = $Container
        BaseDatos          = $Database
        DuracionSeg        = $durationSec
        CodigoSalida       = $ExitCode
        TamanoBytes        = $SizeBytes
        TamanoLegible      = $sizeReadable
        Ubicacion          = $BackupPath
        EspacioLibreHostPct = $HostFreePct
        Estado             = $Status
        Observaciones      = $Notes
    }

    $record | Export-Csv -Path $csvPath -Append -NoTypeInformation -Encoding UTF8
    return $record
}
