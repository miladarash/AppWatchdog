param(
    [Parameter(Mandatory = $true)][string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public class WinInfo {
    public IntPtr Handle; public int ProcessId; public string Title; public string ClassName; public bool Owned;
}

public static class Native {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, StringBuilder l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();

    static string Text(IntPtr h) {
        StringBuilder s = new StringBuilder(8192);
        IntPtr r;
        SendMessageTimeout(h, 0x000D, (IntPtr)s.Capacity, s, 2, 200, out r); // WM_GETTEXT
        return s.ToString();
    }

    public static List<WinInfo> Windows(int[] pids) {
        List<WinInfo> list = new List<WinInfo>();
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (Array.IndexOf(pids, (int)pid) >= 0 && IsWindowVisible(h)) {
                StringBuilder c = new StringBuilder(256); GetClassName(h, c, 256);
                WinInfo w = new WinInfo();
                w.Handle = h; w.ProcessId = (int)pid; w.Title = Text(h);
                w.ClassName = c.ToString(); w.Owned = GetWindow(h, 4) != IntPtr.Zero;
                list.Add(w);
            }
            return true;
        }, IntPtr.Zero);
        return list;
    }

    public static string ChildText(IntPtr h) {
        StringBuilder all = new StringBuilder();
        EnumChildWindows(h, delegate(IntPtr c, IntPtr l) { all.AppendLine(Text(c)); return true; }, IntPtr.Zero);
        return all.ToString();
    }
}
'@

# ---------- Config ----------
$ConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path
$configDir = Split-Path -Parent $ConfigPath

$cfg = @{
    AppPath = ''; AppArguments = ''; ProcessName = ''; WindowTitle = ''; ErrorTextContains = ''
    SplashImage = ''; SplashFullScreen = 'false'
    DbHost = ''; DbPort = '1433'; ConnectTimeoutMs = '3000'; CheckIntervalSeconds = '3'
    RequiredSuccesses = '2'; MonitorIntervalMs = '1000'; AppStartTimeoutSeconds = '30'
    LogFile = 'watchdog.log'
}
foreach ($line in Get-Content -LiteralPath $ConfigPath -Encoding UTF8) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $pair = $t -split '=', 2
    if ($pair.Count -eq 2) { $cfg[$pair[0].Trim()] = $pair[1].Trim().Trim('"') }
}

function Resolve-CfgPath([string]$p) {
    if ($p -eq '') { return '' }
    $p = [Environment]::ExpandEnvironmentVariables($p)
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return Join-Path $configDir $p
}
$cfg.AppPath = Resolve-CfgPath $cfg.AppPath
$cfg.SplashImage = Resolve-CfgPath $cfg.SplashImage
$cfg.LogFile = Resolve-CfgPath $cfg.LogFile

function Write-Log([string]$msg) {
    if ($cfg.LogFile -eq '') { return }
    try { Add-Content -LiteralPath $cfg.LogFile -Value ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $msg) -Encoding UTF8 } catch {}
}

# ---------- Splash ----------
$script:splash = $null
$script:status = $null
$script:abort = $false
$script:closingByScript = $false

function Show-Splash([string]$text) {
    if ($script:splash) { $script:status.Text = $text; return }
    $form = New-Object Windows.Forms.Form
    $form.FormBorderStyle = 'None'
    $form.StartPosition = 'CenterScreen'
    $form.TopMost = $true
    $form.BackColor = [Drawing.Color]::Black
    $form.KeyPreview = $true
    $form.Size = New-Object Drawing.Size(500, 300)

    $pic = New-Object Windows.Forms.PictureBox
    $pic.Dock = 'Fill'
    $pic.SizeMode = 'Zoom'
    if ($cfg.SplashImage -ne '' -and (Test-Path -LiteralPath $cfg.SplashImage)) {
        $img = [Drawing.Image]::FromFile($cfg.SplashImage)
        $pic.Image = $img
        $area = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $scale = [Math]::Min(1.0, [Math]::Min($area.Width * 0.8 / $img.Width, $area.Height * 0.8 / $img.Height))
        $form.ClientSize = New-Object Drawing.Size([int]($img.Width * $scale), ([int]($img.Height * $scale) + 30))
    }

    $label = New-Object Windows.Forms.Label
    $label.Dock = 'Bottom'
    $label.Height = 30
    $label.TextAlign = 'MiddleCenter'
    $label.ForeColor = [Drawing.Color]::White
    $label.Text = $text

    $form.Controls.Add($pic)
    $form.Controls.Add($label)
    if ($cfg.SplashFullScreen -eq 'true') { $form.WindowState = 'Maximized' }

    # Esc or Alt+F4 stops the watchdog
    $form.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Escape') { $s.Close() } })
    $form.Add_FormClosing({ if (-not $script:closingByScript) { $script:abort = $true } })

    $script:splash = $form
    $script:status = $label
    $form.Show()
    $form.Activate()
    [Windows.Forms.Application]::DoEvents()
}

function Close-Splash {
    if (-not $script:splash) { return }
    $script:closingByScript = $true
    $script:splash.Close()
    $script:splash.Dispose()
    $script:splash = $null
    $script:closingByScript = $false
}

# Sleep while keeping the splash responsive
function Wait-Ui([int]$ms) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    do {
        [Windows.Forms.Application]::DoEvents()
        if ($script:abort) { Write-Log 'Stopped by user.'; exit }
        Start-Sleep -Milliseconds 50
    } while ($sw.ElapsedMilliseconds -lt $ms)
}

# ---------- Database ----------
function Test-Db {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($cfg.DbHost, [int]$cfg.DbPort, $null, $null)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $async.IsCompleted -and $sw.ElapsedMilliseconds -lt [int]$cfg.ConnectTimeoutMs) { Wait-Ui 50 }
        if (-not $async.IsCompleted) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false }
    finally { $client.Close() }
}

function Wait-Db {
    $ok = 0
    $attempt = 0
    while ($ok -lt [int]$cfg.RequiredSuccesses) {
        $attempt++
        if (Test-Db) { $ok++ }
        else {
            $ok = 0
            $script:status.Text = "Waiting for database server... (attempt $attempt)"
        }
        if ($ok -lt [int]$cfg.RequiredSuccesses) { Wait-Ui ([int]$cfg.CheckIntervalSeconds * 1000) }
    }
    Write-Log "Database reachable after $attempt attempt(s)."
}

# ---------- Application ----------
$session = (Get-Process -Id $PID).SessionId

function Get-AppProcesses {
    @(Get-Process -Name $cfg.ProcessName -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session })
}

function Get-AppWindows {
    $procs = Get-AppProcesses
    if ($procs.Count -eq 0) { return @() }
    @([Native]::Windows([int[]]@($procs | ForEach-Object { $_.Id })))
}

function Test-ErrorWindow {
    $wins = @(Get-AppWindows | Where-Object { $_.Title -ne '' })
    if ($cfg.WindowTitle -ne '') { $wins = @($wins | Where-Object { $_.Title -eq $cfg.WindowTitle }) }
    # Windows that share a title within the same process
    $dupes = @($wins | Group-Object ProcessId, Title | Where-Object { $_.Count -ge 2 } | ForEach-Object { $_.Group })

    if ($cfg.ErrorTextContains -eq '') { return ($dupes.Count -gt 0) }

    $keys = $cfg.ErrorTextContains -split '\|' | Where-Object { $_.Trim() -ne '' }
    $handles = @($dupes | ForEach-Object { $_.Handle })
    $candidates = @($wins | Where-Object { $_.Owned -or $_.ClassName -eq '#32770' -or $handles -contains $_.Handle })
    foreach ($w in $candidates) {
        $text = [Native]::ChildText($w.Handle)
        foreach ($k in $keys) {
            if ($text.IndexOf($k.Trim(), [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        }
    }
    return $false
}

function Start-App {
    $p = @{ FilePath = $cfg.AppPath; WorkingDirectory = (Split-Path -Parent $cfg.AppPath) }
    if ($cfg.AppArguments -ne '') { $p.ArgumentList = $cfg.AppArguments }
    Start-Process @p
    Write-Log 'Application started.'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt [int]$cfg.AppStartTimeoutSeconds) {
        Wait-Ui 300
        if (@(Get-AppWindows | Where-Object { $cfg.WindowTitle -eq '' -or $_.Title -eq $cfg.WindowTitle }).Count -gt 0) { return }
    }
    Write-Log 'No application window appeared within the timeout.'
}

function Stop-App {
    foreach ($p in Get-AppProcesses) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-AppProcesses).Count -gt 0) {
        if ($sw.Elapsed.TotalSeconds -gt 15) { throw 'Could not terminate the application. Is it running as administrator?' }
        Wait-Ui 200
    }
    Write-Log 'Application terminated.'
}

# ---------- Main ----------
$mutex = $null
try {
    if (-not (Test-Path -LiteralPath $cfg.AppPath -PathType Leaf)) { throw "AppPath not found: $($cfg.AppPath)" }
    if ($cfg.DbHost -eq '') { throw 'DbHost is missing in the config file.' }
    if ($cfg.ProcessName -eq '') { $cfg.ProcessName = [IO.Path]::GetFileNameWithoutExtension($cfg.AppPath) }

    # One watchdog per config file
    $md5 = [Security.Cryptography.MD5]::Create()
    $hash = [BitConverter]::ToString($md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($ConfigPath.ToLower())))
    $created = $false
    $mutex = New-Object Threading.Mutex($true, "Local\AppWatchdog_$hash", [ref]$created)
    if (-not $created) { exit }

    [void][Native]::SetProcessDPIAware()
    Write-Log "Watchdog started with $ConfigPath"

    Show-Splash 'Checking database server...'
    Wait-Db
    if ((Get-AppProcesses).Count -eq 0) {
        $script:status.Text = 'Starting application...'
        Start-App
    }
    Close-Splash

    while ($true) {
        Wait-Ui ([int]$cfg.MonitorIntervalMs)
        if ((Get-AppProcesses).Count -eq 0) { Write-Log 'Application closed. Watchdog exiting.'; break }
        if (Test-ErrorWindow) {
            Write-Log 'Error window detected.'
            Show-Splash 'Connection problem. Checking database server...'
            Wait-Db
            $script:status.Text = 'Restarting application...'
            Stop-App
            Start-App
            Close-Splash
        }
    }
}
catch {
    Write-Log "ERROR: $_"
    Close-Splash
    [void][Windows.Forms.MessageBox]::Show("$_", 'App Watchdog', 'OK', 'Error')
}
finally {
    if ($mutex) { $mutex.Dispose() }
}
