<#
.SYNOPSIS
    Registra tareas programadas en el Programador de Tareas de Windows para respaldos diarios (Lab 4.7).
    Por defecto usa -DryRun para mostrar la configuracion sin modificar el sistema.
#>
[CmdletBinding()]
param(
    [string]$HoraEjecucion = "02:00",
    [switch]$Apply,
    [switch]$Unregister
)

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$pgScript    = Join-Path $PSScriptRoot "backup_postgres.ps1"
$mongoScript = Join-Path $PSScriptRoot "backup_mongodb.ps1"

$tasks = @(
    @{
        Name        = "DBA_Backup_PostgreSQL_bdventas"
        Script      = $pgScript
        Description = "Respaldo automatico diario de PostgreSQL (contenedor laboratorio, bdventas)"
        At          = $HoraEjecucion
    },
    @{
        Name        = "DBA_Backup_MongoDB_BDventas"
        Script      = $mongoScript
        Description = "Respaldo automatico diario de MongoDB (contenedor laboratorio_02, BDventas)"
        At          = "02:15"
    }
)

if ($Unregister) {
    foreach ($t in $tasks) {
        if ($Apply) {
            Unregister-ScheduledTask -TaskName $t.Name -Confirm:$false -ErrorAction SilentlyContinue
            Write-Output "Tarea eliminada: $($t.Name)"
        } else {
            Write-Output "[SIMULACION] Unregister-ScheduledTask -TaskName $($t.Name)"
        }
    }
    exit 0
}

foreach ($t in $tasks) {
    $argLine = "-NoProfile -ExecutionPolicy Bypass -File `"$($t.Script)`""
    if ($Apply) {
        $action   = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $argLine -WorkingDirectory $ProjectRoot
        $trigger  = New-ScheduledTaskTrigger -Daily -At $t.At
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries
        Register-ScheduledTask -TaskName $t.Name -Action $action -Trigger $trigger -Settings $settings -Description $t.Description -Force | Out-Null
        Write-Output "Tarea registrada exitosamente: $($t.Name) (diaria a las $($t.At))"
    } else {
        Write-Output "[SIMULACION] TaskName=$($t.Name) | Hora=$($t.At) | Comando=powershell.exe $argLine"
    }
}
