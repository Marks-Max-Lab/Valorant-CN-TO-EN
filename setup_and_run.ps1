param(
    [string]$UserHome = $env:USERPROFILE,
    [switch]$CheckOnly,
    [switch]$InstallWatcherOnly
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

function U([string]$s) {
    return [regex]::Unescape($s)
}

$STR_VALORANT       = U "\u65e0\u754f\u5951\u7ea6"
$STR_ORIG_LNK       = U "\u65e0\u754f\u5951\u7ea6.lnk"
$STR_LAUNCHER_CN    = U "\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668.exe"
$STR_CN2EN_LNK      = U "\u65e0\u754f\u5951\u7ea6 (\u8bed\u8a00\u5207\u6362).lnk"
$STR_CN2EN_DESC     = U "\u542f\u52a8\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668\u5e76\u5f00\u542f\u591a\u8bed\u8a00\u5207\u6362\u652f\u6301"

function Find-Mitmdump {
    $cmd = Get-Command "mitmdump.exe" -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) {
        return $cmd.Source
    }

    $patterns = @(
        "$UserHome\AppData\Local\Programs\Python\Python*\Scripts\mitmdump.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python*\Scripts\mitmdump.exe",
        "$UserHome\AppData\Roaming\Python\Python*\Scripts\mitmdump.exe",
        "$env:APPDATA\Python\Python*\Scripts\mitmdump.exe",
        "C:\Program Files\Python*\Scripts\mitmdump.exe",
        "C:\Program Files (x86)\Python*\Scripts\mitmdump.exe",
        "C:\Python*\Scripts\mitmdump.exe",
        "C:\Program Files\mitmproxy\bin\mitmdump.exe",
        "$UserHome\AppData\Local\Programs\mitmproxy\bin\mitmdump.exe",
        "$env:LOCALAPPDATA\Programs\mitmproxy\bin\mitmdump.exe"
    )

    foreach ($pat in $patterns) {
        $found = Get-Item -Path $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
        if ($found -and (Test-Path $found.FullName)) {
            return $found.FullName
        }
    }
    return $null
}

function Test-ValidPython([string]$exePath) {
    if (-not $exePath -or -not (Test-Path $exePath)) { return $false }
    if ($exePath -like "*\WindowsApps\*") { return $false }
    try {
        $p = Start-Process -FilePath $exePath -ArgumentList '-c', '"import sys; raise SystemExit(0 if sys.version_info >= (3,10) else 1)"' -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        return ($p.ExitCode -eq 0)
    } catch {
        return $false
    }
}

function Find-Python {
    $cmd = Get-Command "python.exe" -ErrorAction SilentlyContinue
    if ($cmd -and (Test-ValidPython $cmd.Source)) {
        return $cmd.Source
    }

    $patterns = @(
        "C:\Program Files\Python3*\python.exe",
        "C:\Program Files (x86)\Python3*\python.exe",
        "$UserHome\AppData\Local\Programs\Python\Python3*\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe",
        "C:\Python3*\python.exe"
    )
    foreach ($pat in $patterns) {
        $items = Get-Item -Path $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending
        foreach ($it in $items) {
            if (Test-ValidPython $it.FullName) {
                return $it.FullName
            }
        }
    }
    return $null
}

function Install-Python312 {
    Write-Host (U "  -> \u672a\u68c0\u6d4b\u5230 Python 3.10+\uff0c\u6b63\u5728\u81ea\u52a8\u4e0b\u8f7d\u5b89\u88c5 Python 3.12...") -ForegroundColor Yellow
    $urls = @(
        "https://repo.huaweicloud.com/python/3.12.10/python-3.12.10-amd64.exe",
        "https://registry.npmmirror.com/-/binary/python/3.12.10/python-3.12.10-amd64.exe",
        "https://www.python.org/ftp/python/3.12.10/python-3.12.10-amd64.exe"
    )
    $installer = Join-Path $env:TEMP "python-3.12.10-amd64.exe"
    Remove-Item $installer -Force -ErrorAction SilentlyContinue

    $downloaded = $false
    foreach ($url in $urls) {
        try {
            Write-Host ((U "  -> \u6b63\u5728\u4ece\u955c\u50cf\u4e0b\u8f7d: ") + $url)
            Invoke-WebRequest -Uri $url -OutFile $installer -UseBasicParsing -TimeoutSec 120
            if ((Test-Path $installer) -and ((Get-Item $installer).Length -gt 15000000)) {
                $downloaded = $true
                break
            }
        } catch {
            Remove-Item $installer -Force -ErrorAction SilentlyContinue
        }
    }

    if (-not $downloaded) {
        throw "Python 3.12 installer download failed. Please check internet connection."
    }

    Write-Host (U "  -> \u6b63\u5728\u9759\u9ed8\u5b89\u88c5 Python 3.12 (\u8bf7\u7a0d\u5019\u7ea6 30-60 \u79d2)...") -ForegroundColor Yellow
    $proc = Start-Process -FilePath $installer -ArgumentList '/quiet','InstallAllUsers=1','PrependPath=1','Include_pip=1','Include_test=0' -Wait -PassThru
    if ($proc.ExitCode -ne 0) {
        $proc = Start-Process -FilePath $installer -ArgumentList '/quiet','InstallAllUsers=0','PrependPath=1','Include_pip=1','Include_test=0' -Wait -PassThru
    }
    Remove-Item $installer -Force -ErrorAction SilentlyContinue

    $py = Find-Python
    if (-not $py) {
        throw "Python 3.12 installed, but python.exe could not be located."
    }
    Write-Host ((U "  -> Python \u5b89\u88c5\u6210\u529f: ") + $py) -ForegroundColor Green
    return $py
}

function Install-Mitmproxy([string]$pyExe) {
    Write-Host (U "  -> \u6b63\u5728\u901a\u8fc7 pip \u5b89\u88c5 mitmproxy (\u9996\u6b21\u5b89\u88c5\u7ea6\u9700 1-2 \u5206\u949f)...") -ForegroundColor Yellow
    $mirrors = @(
        ,@("-i", "https://pypi.tuna.tsinghua.edu.cn/simple", "--trusted-host", "pypi.tuna.tsinghua.edu.cn")
        ,@("-i", "https://mirrors.aliyun.com/pypi/simple/", "--trusted-host", "mirrors.aliyun.com")
        ,@()
    )

    foreach ($mArgs in $mirrors) {
        $argList = @("-m", "pip", "install", "--disable-pip-version-check", "mitmproxy") + $mArgs
        $p = Start-Process -FilePath $pyExe -ArgumentList $argList -NoNewWindow -Wait -PassThru
        if ($p.ExitCode -eq 0) {
            $found = Find-Mitmdump
            if (-not $found) {
                $pyDir = Split-Path $pyExe -Parent
                $candidate = Join-Path $pyDir "Scripts\mitmdump.exe"
                if (Test-Path $candidate) { $found = $candidate }
            }
            if ($found) {
                Write-Host (U "  -> mitmproxy \u5b89\u88c5\u5b8c\u6210\uff01") -ForegroundColor Green
                return $found
            }
        }
    }
    throw "pip install mitmproxy failed."
}

function Ensure-MitmCertificate([string]$mitmExe) {
    $caCertPath = Join-Path $env:USERPROFILE ".mitmproxy\mitmproxy-ca-cert.cer"
    if (-not (Test-Path $caCertPath)) {
        Write-Host (U "  -> \u9996\u6b21\u8fd0\u884c\uff0c\u6b63\u5728\u521d\u59cb\u5316\u751f\u6210 mitmproxy \u6839\u8bc1\u4e66...") -ForegroundColor Yellow
        $boot = Start-Process -FilePath $mitmExe -ArgumentList '-n' -WindowStyle Hidden -PassThru
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Milliseconds 500
            if ((Test-Path $caCertPath) -and ((Get-Item $caCertPath).Length -gt 500)) {
                break
            }
        }
        if ($boot -and -not $boot.HasExited) {
            Stop-Process -Id $boot.Id -Force -ErrorAction SilentlyContinue
        }
    }

    if (-not (Test-Path $caCertPath)) {
        throw "Failed to generate mitmproxy CA certificate at $caCertPath"
    }

    $certObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($caCertPath)
    $thumb = $certObj.Thumbprint
    if ($thumb -and (Test-Path "Cert:\LocalMachine\Root\$thumb")) {
        Write-Host (U "  -> \u6839\u8bc1\u4e66\u5df2\u4fe1\u4efb\uff0c\u65e0\u9700\u91cd\u590d\u5bfc\u5165\u3002") -ForegroundColor Green
        return
    }

    Write-Host (U "  -> \u6b63\u5728\u5c06\u6839\u8bc1\u4e66\u5bfc\u5165\u7cfb\u7edf[\u53d7\u4fe1\u4efb\u7684\u6839\u8bc1\u4e66\u9881\u53d1\u673a\u6784]...") -ForegroundColor Yellow
    $cp = Start-Process -FilePath "certutil.exe" -ArgumentList '-addstore','Root',"`"$caCertPath`"" -NoNewWindow -Wait -PassThru
    if ($cp.ExitCode -ne 0) {
        throw "certutil failed with exit code $($cp.ExitCode)"
    }
    Write-Host (U "  -> \u6839\u8bc1\u4e66\u5bfc\u5165\u6210\u529f\uff01") -ForegroundColor Green
}

function Resolve-AclosLauncherFromAnyPath([string]$p) {
    if (-not $p) { return $null }
    $clean = $p.Trim('"').Trim()
    if (-not $clean) { return $null }
    if ((Test-Path $clean) -and ($clean -like "*\aclos-launcher.exe")) {
        return $clean
    }
    if (Test-Path $clean) {
        $dir = if ((Get-Item $clean).PSIsContainer) { $clean } else { Split-Path $clean -Parent }
        for ($depth = 0; $depth -lt 3 -and $dir; $depth++) {
            $cand = Join-Path $dir "aclos-launcher.exe"
            if (Test-Path $cand) { return $cand }
            $dir = Split-Path $dir -Parent
        }
    }
    return $null
}

function Find-ValorantLauncher {
    $cacheFile = Join-Path $PSScriptRoot "launcher_path.txt"
    if (Test-Path $cacheFile) {
        $cached = (Get-Content $cacheFile -TotalCount 1 -ErrorAction SilentlyContinue)
        $res = Resolve-AclosLauncherFromAnyPath $cached
        if ($res) { return $res }
    }

    # 1. Check Desktop & Start Menu shortcuts
    $sh = New-Object -ComObject WScript.Shell
    $lnkCandidates = @(
        "C:\Users\Public\Desktop\$STR_ORIG_LNK",
        "$UserHome\Desktop\$STR_ORIG_LNK",
        "$env:USERPROFILE\Desktop\$STR_ORIG_LNK",
        "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\$STR_VALORANT\$STR_ORIG_LNK",
        "$UserHome\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\$STR_VALORANT\$STR_ORIG_LNK"
    )
    foreach ($lnk in $lnkCandidates) {
        if (Test-Path $lnk) {
            try {
                $target = $sh.CreateShortcut($lnk).TargetPath
                $res = Resolve-AclosLauncherFromAnyPath $target
                if ($res) {
                    Set-Content -Path $cacheFile -Value $res -Encoding UTF8
                    return $res
                }
            } catch {}
        }
    }

    # 2. Check running processes
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "*aclos*" -or $_.Path -like "*$STR_LAUNCHER_CN" }
    foreach ($pr in $procs) {
        $res = Resolve-AclosLauncherFromAnyPath $pr.Path
        if ($res) {
            Set-Content -Path $cacheFile -Value $res -Encoding UTF8
            return $res
        }
    }

    # 3. Check Windows Uninstall Registry
    $regRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rk in $regRoots) {
        $entries = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
        foreach ($ent in $entries) {
            foreach ($prop in @($ent.InstallLocation, $ent.DisplayIcon, $ent.UninstallString)) {
                if ($prop -and ($prop -match "ACLOS" -or $ent.DisplayName -eq $STR_VALORANT)) {
                    $cleanProp = ($prop -split ',')[0].Trim('"')
                    $res = Resolve-AclosLauncherFromAnyPath $cleanProp
                    if ($res) {
                        Set-Content -Path $cacheFile -Value $res -Encoding UTF8
                        return $res
                    }
                }
            }
        }
    }

    # 4. Scan common folders on all local drives
    $drives = Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | Where-Object { $_.Root -match '^[A-Z]:\\$' }
    $subPaths = @(
        "ACLOS\aclos-launcher.exe",
        "Program Files\ACLOS\aclos-launcher.exe",
        "Program Files (x86)\ACLOS\aclos-launcher.exe",
        "Tencent Games\ACLOS\aclos-launcher.exe",
        "WeGameApps\ACLOS\aclos-launcher.exe",
        "Games\ACLOS\aclos-launcher.exe"
    )
    foreach ($drv in $drives) {
        foreach ($sub in $subPaths) {
            $cand = Join-Path $drv.Root $sub
            if (Test-Path $cand) {
                Set-Content -Path $cacheFile -Value $cand -Encoding UTF8
                return $cand
            }
        }
    }

    # 5. Manual file picker fallback
    Write-Host (U "  -> \u672a\u81ea\u52a8\u627e\u5230\u767b\u5f55\u5668\uff0c\u8bf7\u5728\u5f39\u51fa\u7684\u7a97\u53e3\u4e2d\u624b\u52a8\u9009\u62e9 aclos-launcher.exe") -ForegroundColor Yellow
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = (U "\u8bf7\u9009\u62e9\u65e0\u754f\u5951\u7ea6\u5b89\u88c5\u76ee\u5f55\u4e0b\u7684 aclos-launcher.exe")
    $dlg.Filter = "Valorant Launcher (aclos-launcher.exe)|aclos-launcher.exe|Executable (*.exe)|*.exe"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $selected = $dlg.FileName
        if (Test-Path $selected) {
            Set-Content -Path $cacheFile -Value $selected -Encoding UTF8
            return $selected
        }
    }

    throw "Could not locate aclos-launcher.exe."
}

function Register-AutoWatcherService([string]$mitmExe, [string]$launcherExe) {
    Set-Content -Path (Join-Path $PSScriptRoot "mitm_path.txt") -Value $mitmExe -Encoding UTF8
    Set-Content -Path (Join-Path $PSScriptRoot "launcher_path.txt") -Value $launcherExe -Encoding UTF8
    Set-Content -Path (Join-Path $PSScriptRoot "ca_dir.txt") -Value (Join-Path $env:USERPROFILE ".mitmproxy") -Encoding UTF8

    $watcherScript = Join-Path $PSScriptRoot "auto_watcher.ps1"
    $taskName = "Valorant-CN2EN-AutoWatcher"

    $actionArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$watcherScript`""
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument $actionArgs -WorkingDirectory $PSScriptRoot
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew

    $null = Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force
    Start-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue

    Write-Host (U "  -> \u5df2\u6ce8\u518c\u5e76\u542f\u52a8\u5f00\u673a\u540e\u53f0\u81ea\u52a8\u5b88\u62a4\u670d\u52a1: Valorant-CN2EN-AutoWatcher") -ForegroundColor Green
    Write-Host (U "  -> \u4ee5\u540e\u76f4\u63a5\u53cc\u51fb\u539f\u7248\u3010\u65e0\u754f\u5951\u7ea6\u3011\u56fe\u6807(\u6216\u4eceWeGame\u542f\u52a8)\u5373\u53ef\u81ea\u52a8\u751f\u6548\uff0c\u65e0\u9700\u518d\u70b9\u4efb\u4f55\u811a\u672c\uff01") -ForegroundColor Green
}

try {
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host (U "  \u65e0\u754f\u5951\u7ea6 (\u56fd\u670d) \u8bed\u8a00\u5207\u6362\u4e00\u952e\u5168\u81ea\u52a8\u5de5\u5177") -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    # Step 1: Python & mitmproxy
    Write-Host (U "[1/5] \u68c0\u67e5 Python \u4e0e mitmproxy \u8fd0\u884c\u73af\u5883...") -ForegroundColor Cyan
    $mitmExe = Find-Mitmdump
    if (-not $mitmExe) {
        $pyExe = Find-Python
        if (-not $pyExe) {
            $pyExe = Install-Python312
        }
        $mitmExe = Install-Mitmproxy -pyExe $pyExe
    } else {
        Write-Host ((U "  -> \u5df2\u627e\u5230 mitmdump: ") + $mitmExe) -ForegroundColor Green
    }

    # Step 2: CA Root Certificate
    Write-Host (U "[2/5] \u68c0\u67e5\u5e76\u914d\u7f6e mitmproxy \u7cfb\u7edf\u53d7\u4fe1\u4efb\u6839\u8bc1\u4e66...") -ForegroundColor Cyan
    Ensure-MitmCertificate -mitmExe $mitmExe

    # Step 3: Locate Valorant Launcher
    Write-Host (U "[3/5] \u6b63\u5728\u81ea\u52a8\u5b9a\u4f4d\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668\u5b89\u88c5\u8def\u5f84...") -ForegroundColor Cyan
    $launcherExe = Find-ValorantLauncher
    $aclosDir = Split-Path $launcherExe -Parent
    Write-Host ((U "  -> \u5df2\u5b9a\u4f4d\u767b\u5f55\u5668: ") + $launcherExe) -ForegroundColor Green

    # Step 4: Register Background Auto-Watcher Service
    if ($CheckOnly) {
        Write-Host "CheckOnly mode completed successfully." -ForegroundColor Green
        exit 0
    }

    Write-Host (U "[4/5] \u6b63\u5728\u6ce8\u518c\u5f00\u673a\u65e0\u611f\u81ea\u52a8\u751f\u6548\u670d\u52a1 (\u8ba1\u5212\u4efb\u52a1)...") -ForegroundColor Cyan
    Register-AutoWatcherService -mitmExe $mitmExe -launcherExe $launcherExe

    if ($InstallWatcherOnly) {
        Write-Host (U "\u5168\u90e8\u5b8c\u6210\uff01\u540e\u53f0\u65e0\u611f\u5b88\u62a4\u5df2\u5f00\u542f\uff0c\u4ee5\u540e\u76f4\u63a5\u6b63\u5e38\u6253\u5f00\u539f\u7248\u65e0\u754f\u5951\u7ea6\u5373\u53ef\u81ea\u52a8\u4fdd\u6301\u5916\u670d\u8bed\u8a00\u3002") -ForegroundColor Green
        exit 0
    }

    # Step 5: Restart Valorant Launcher once (auto-watcher handles proxy automatically)
    Write-Host (U "[5/5] \u6b63\u5728\u91cd\u542f\u4ee3\u7406\u4e0e\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668...") -ForegroundColor Cyan
    Write-Host (U "  -> \u6b63\u5728\u5173\u95ed\u65e7\u7684\u767b\u5f55\u5668\u4e0e\u6b8b\u7559\u4ee3\u7406\u8fdb\u7a0b...")
    $aclosPrefix = ($aclosDir.TrimEnd('\') + '\')
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        ($_.Path -and $_.Path.StartsWith($aclosPrefix, [System.StringComparison]::OrdinalIgnoreCase)) -or
        ($_.ProcessName -in @("mitmdump", "windows-redirector"))
    } | Stop-Process -Force -ErrorAction SilentlyContinue

    Start-Sleep -Seconds 3

    Write-Host (U "  -> \u6b63\u5728\u542f\u52a8\u65e0\u754f\u5951\u7ea6\u767b\u5f55\u5668...")
    Start-Process -FilePath $launcherExe

    Write-Host ""
    Write-Host (U "\u5168\u90e8\u5b8c\u6210\uff01\u540e\u53f0\u65e0\u611f\u5b88\u62a4\u5df2\u5f00\u542f\uff0c\u4ee5\u540e\u76f4\u63a5\u6b63\u5e38\u6253\u5f00\u539f\u7248\u65e0\u754f\u5951\u7ea6\u5373\u53ef\u81ea\u52a8\u4fdd\u6301\u5916\u670d\u8bed\u8a00\u3002") -ForegroundColor Green
    Start-Sleep -Seconds 3
    exit 0
} catch {
    Write-Host ""
    Write-Host ((U "[\u9519\u8bef] \u65e0\u6cd5\u5b8c\u6210\u5b89\u88c5\u6216\u542f\u52a8: ") + $_.Exception.Message) -ForegroundColor Red
    Read-Host (U "\u6309\u56de\u8f66\u952e\u9000\u51fa...") | Out-Null
    exit 1
}
