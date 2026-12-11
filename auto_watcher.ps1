$ErrorActionPreference = "SilentlyContinue"

# Single-instance guard across the machine
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, "Global\ValorantCN2EN_AutoWatcher_v1", [ref]$createdNew)
if (-not $createdNew) {
    exit 0
}

function U([string]$s) {
    return [regex]::Unescape($s)
}

$STR_LAUNCHER_NAME = U "\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668"
$STR_LAUNCHER_EXE  = $STR_LAUNCHER_NAME + ".exe"

function Get-ConfigPaths {
    $mitmFile     = Join-Path $PSScriptRoot "mitm_path.txt"
    $launcherFile = Join-Path $PSScriptRoot "launcher_path.txt"
    $caDirFile    = Join-Path $PSScriptRoot "ca_dir.txt"
    $switchScript = Join-Path $PSScriptRoot "switch_language.py"

    $mitmExe = $null
    if (Test-Path $mitmFile) {
        $cand = (Get-Content $mitmFile -TotalCount 1).Trim()
        if ($cand -and (Test-Path $cand)) { $mitmExe = $cand }
    }
    if (-not $mitmExe) {
        $cmd = Get-Command "mitmdump.exe" -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) {
            $mitmExe = $cmd.Source
        } else {
            $pats = @(
                "$env:LOCALAPPDATA\Programs\Python\Python*\Scripts\mitmdump.exe",
                "C:\Program Files\Python*\Scripts\mitmdump.exe",
                "C:\Users\*\AppData\Local\Programs\Python\Python*\Scripts\mitmdump.exe",
                "C:\Program Files\mitmproxy\bin\mitmdump.exe"
            )
            foreach ($p in $pats) {
                $found = Get-Item -Path $p -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
                if ($found -and (Test-Path $found.FullName)) {
                    $mitmExe = $found.FullName
                    break
                }
            }
        }
    }

    $launcherExe = $null
    if (Test-Path $launcherFile) {
        $cand = (Get-Content $launcherFile -TotalCount 1).Trim()
        if ($cand -and (Test-Path $cand)) { $launcherExe = $cand }
    }
    if (-not $launcherExe) {
        $drives = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Z]:\\$' }
        foreach ($d in $drives) {
            foreach ($sub in @("ACLOS\aclos-launcher.exe", "Program Files\ACLOS\aclos-launcher.exe", "Tencent Games\ACLOS\aclos-launcher.exe")) {
                $c = Join-Path $d.Root $sub
                if (Test-Path $c) { $launcherExe = $c; break }
            }
            if ($launcherExe) { break }
        }
    }

    $caDir = $null
    if (Test-Path $caDirFile) {
        $cand = (Get-Content $caDirFile -TotalCount 1).Trim()
        if ($cand -and (Test-Path $cand)) { $caDir = $cand }
    }
    if (-not $caDir) {
        $defaultCa = Join-Path $env:USERPROFILE ".mitmproxy"
        if (Test-Path $defaultCa) { $caDir = $defaultCa }
    }

    return @{
        MitmExe      = $mitmExe
        LauncherExe  = $launcherExe
        CaDir        = $caDir
        SwitchScript = $switchScript
    }
}

function Test-GameRunning {
    $g = Get-Process -Name "VALORANT", "VALORANT-Win64-Shipping" -ErrorAction SilentlyContinue
    return ($null -ne $g)
}

function Test-LauncherRunning {
    $l = Get-Process -Name "aclos-launcher", $STR_LAUNCHER_NAME -ErrorAction SilentlyContinue
    return ($null -ne $l)
}

function Test-MitmRunning {
    $m = Get-Process -Name "mitmdump" -ErrorAction SilentlyContinue
    return ($null -ne $m)
}

function Stop-MitmProcesses {
    Get-Process -Name "mitmdump", "windows-redirector" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}

function Start-ScopedMitm([string]$mitmExe, [string]$aclosDir, [string]$switchScript, [string]$caDir, [string]$logPath) {
    if (-not $mitmExe -or -not (Test-Path $mitmExe)) { return }
    if (-not $switchScript -or -not (Test-Path $switchScript)) { return }
    if (Test-GameRunning) { return }
    if (Test-MitmRunning) { return }

    $env:PYTHONUTF8 = "1"
    $env:PYTHONIOENCODING = "utf-8"

    # Scope strictly to launcher directory while explicitly excluding VALORANT and ACE processes
    $modeSpec = "local:$aclosDir,!VALORANT,!SGuard,!ACE"
    $mitmArgs = @(
        "--mode", "`"$modeSpec`"",
        "-s", "`"$switchScript`"",
        "-k"
    )
    if ($caDir) {
        $mitmArgs += @("--set", "`"confdir=$caDir`"")
    }

    $errPath = $logPath + ".err"
    $null = Start-Process -FilePath $mitmExe -ArgumentList $mitmArgs -WindowStyle Hidden -RedirectStandardOutput $logPath -RedirectStandardError $errPath -PassThru
}

$logPath = Join-Path $PSScriptRoot "watcher_last_mitm.log"

# Subscribe to kernel WMI process start trace for instant (<50ms) reaction on BOTH launcher start AND game start
$wmiOk = $false
$srcId = "ValorantCN2EN_ProcStart"
Unregister-Event -SourceIdentifier $srcId -ErrorAction SilentlyContinue
try {
    $q = "SELECT * FROM Win32_ProcessStartTrace WHERE ProcessName = 'aclos-launcher.exe' OR ProcessName = '$STR_LAUNCHER_EXE' OR ProcessName = 'VALORANT.exe' OR ProcessName = 'VALORANT-Win64-Shipping.exe'"
    $null = Register-WmiEvent -Query $q -SourceIdentifier $srcId -ErrorAction Stop
    $wmiOk = $true
} catch {
    $wmiOk = $false
}

$lastStartAttempt = [DateTime]::MinValue
$wasGameRunning = $false

try {
    while ($true) {
        if ($wmiOk) {
            $ev = Wait-Event -SourceIdentifier $srcId -Timeout 1
            if ($ev) {
                Remove-Event -SourceIdentifier $srcId -ErrorAction SilentlyContinue
            }
        } else {
            Start-Sleep -Milliseconds 600
        }

        $gameRunning     = Test-GameRunning
        $launcherRunning = Test-LauncherRunning
        $mitmRunning     = Test-MitmRunning

        if ($gameRunning -or (-not $launcherRunning)) {
            if ($mitmRunning) {
                Stop-MitmProcesses
            }
            if ($gameRunning) {
                $wasGameRunning = $true
            }
            continue
        }

        # Here: Launcher IS running AND Game is NOT running.
        # If game just exited, pause briefly before re-arming launcher proxy for post-game account switches.
        if ($wasGameRunning) {
            $wasGameRunning = $false
            Start-Sleep -Seconds 3
            if ((Test-GameRunning) -or (-not (Test-LauncherRunning))) {
                continue
            }
        }

        if (-not $mitmRunning) {
            $sinceLast = ((Get-Date) - $lastStartAttempt).TotalSeconds
            if ($sinceLast -ge 3) {
                $lastStartAttempt = Get-Date
                $cfg = Get-ConfigPaths
                if ($cfg.MitmExe -and $cfg.LauncherExe) {
                    $aclosDir = Split-Path $cfg.LauncherExe -Parent
                    Start-ScopedMitm -mitmExe $cfg.MitmExe -aclosDir $aclosDir -switchScript $cfg.SwitchScript -caDir $cfg.CaDir -logPath $logPath
                }
            }
        }
    }
} finally {
    Stop-MitmProcesses
    Unregister-Event -SourceIdentifier $srcId -ErrorAction SilentlyContinue
    if ($mutex) {
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}
