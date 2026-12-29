#Requires -Version 7.2
# Run from the repository root on CS64. Each invocation replaces this test VM's password.
param(
    [Parameter(Mandatory)][ValidateRange(0,6)][int]$Index,
    [ValidateRange(10,120)][int]$Seconds = 15,
    [switch]$RotatePassword,
    [switch]$CheckClient
)
$ErrorActionPreference = 'Stop'
if (!$IsWindows -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    throw 'Run pwsh.exe -STA on Windows'
}
if (!$RotatePassword -and !$CheckClient) { throw 'This resets the VM Administrator password. Pass -RotatePassword explicitly.' }

$port = 31389 + $Index
$jump = @('-T','-oBatchMode=yes','-oConnectTimeout=8','-oStrictHostKeyChecking=yes','-oUserKnownHostsFile=dist/me4p_hosts')
$proxy = "ssh $jump -W %h:%p root@192.168.1.2"

function Start-SshProcess([string[]]$Arguments) {
    $psi = [Diagnostics.ProcessStartInfo]::new('ssh.exe')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardInputEncoding = [Text.Encoding]::ASCII
    foreach ($item in $Arguments) { $psi.ArgumentList.Add($item) }
    [Diagnostics.Process]::Start($psi)
}

# Send the script and optional password on separate lines over the authenticated SSH channel.
function Invoke-WindowsGuest([string]$Script, [int]$Timeout, [string]$Secret) {
    $reader = @'
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
& ([scriptblock]::Create([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String([Console]::ReadLine()))))
'@
    $cmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($reader))
    $proc = Start-SshProcess @('-T','-oBatchMode=yes','-oConnectTimeout=8','-oStrictHostKeyChecking=yes',
        '-oUserKnownHostsFile=dist/vf_known',"-oProxyCommand=$proxy",'-p',(31022+$Index),'Administrator@127.0.0.1',
        "powershell.exe -NoProfile -NonInteractive -EncodedCommand $cmd")
    try {
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        $proc.StandardInput.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Script)))
        if ($Secret) { $proc.StandardInput.WriteLine($Secret) }
        $proc.StandardInput.Close()
        $deadline = [datetime]::UtcNow.AddSeconds($Timeout)
        while (!$proc.WaitForExit(25)) {
            [Windows.Forms.Application]::DoEvents()
            if ([datetime]::UtcNow -gt $deadline) { throw 'RDP guest command timed out' }
        }
        if ($proc.ExitCode) {
            if ($Secret) { throw "Guest validation or password rotation failed (SSH exit $($proc.ExitCode))" }
            throw "Guest SSH exit $($proc.ExitCode). $($err.Result)"
        }
        $out.Result | ConvertFrom-Json
    } finally {
        if (!$proc.HasExited) { $proc.Kill($true) }
        $proc.Dispose()
    }
}

$prepare = @'
if ($env:COMPUTERNAME -ne 'ME4P-VF_INDEX_') { throw 'Wrong guest identity' }
if (!(Test-Path "$env:USERPROFILE\probe.exe")) { throw 'Missing probe.exe' }
$secret = ConvertTo-SecureString ([Console]::ReadLine()) -AsPlainText -Force
try { Set-LocalUser -Name Administrator -Password $secret } finally { $secret.Dispose() }
[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() | ConvertTo-Json
'@

$measure = @'
$start = [DateTimeOffset]::FromUnixTimeMilliseconds(_START_).LocalDateTime
$deadline = (Get-Date).AddSeconds(65)
do {
    $sessions = (qwinsta.exe) -join [Environment]::NewLine
    if ($sessions -match 'rdp-tcp#\d+\s+Administrator\s+(\d+)\s+Active') {
        $sid = [int]$Matches[1]
        if (Get-Process explorer -ErrorAction Ignore | Where-Object SessionId -eq $sid) { break }
    }
    if ((Get-Date) -gt $deadline) { throw "No active RDP desktop. $sessions" }
    Start-Sleep -Milliseconds 400
} while ($true)

$task = 'bestnix-' + [guid]::NewGuid().ToString('N')
$work = New-Item -ItemType Directory -Path "$env:TEMP\$task"
# Read the top-level window from the interactive desktop, not from sshd's session.
$launch = {
    $ErrorActionPreference = 'Stop'
    $p = Start-Process "$env:USERPROFILE\probe.exe" -PassThru -NoNewWindow -RedirectStandardOutput .\out -RedirectStandardError .\err -ArgumentList '8086:a7a0 60 --window --seconds _SECONDS_ --seed _SEED_ --json'
    while (!$p.WaitForExit(100)) {
        $p.Refresh()
        if ($p.MainWindowTitle -eq 'Hardware readback - D3D11') {
            $p.Id | Set-Content .\window
            break
        }
    }
    $p.WaitForExit()
    exit $p.ExitCode
}
$cmd = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launch.ToString()))
$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $cmd" -WorkingDirectory $work.FullName
$user = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\Administrator" -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Seconds (_SECONDS_+30))
try {
    Register-ScheduledTask -TaskName $task -Action $action -Principal $user -Settings $settings | Out-Null
    Start-ScheduledTask -TaskName $task
    $dwm = (Get-Process dwm | Where-Object SessionId -eq $sid).Id
    $service = (Get-CimInstance Win32_Service -Filter "Name='TermService'").ProcessId
    $deadline = (Get-Date).AddSeconds(_SECONDS_+35)
    $samples = @()
    do {
        if ((Get-Date) -gt $deadline) { throw 'RDP task timeout' }
        $probe = Get-Process probe -ErrorAction Ignore | Where-Object SessionId -eq $sid
        if ($probe) {
            $probePid = $probe.Id
            $counters = Get-Counter '\GPU Engine(*)\Utilization Percentage' -ErrorAction SilentlyContinue
            foreach ($c in $counters.CounterSamples) {
                if ($c.CookedValue -le 0 -or $c.Status -notin 0,1) { continue }
                if ($c.InstanceName -notmatch '^pid_(\d+)_luid_0x(\w{8})_0x(\w{8})_phys_\d+_eng_\d+_engtype_(.+)$') { continue }
                $owner = [int]$Matches[1]
                if ($owner -in @($dwm,$probePid,$service) -or $Matches[4] -like '*encode*') {
                    $samples += [ordered]@{pid=$owner; luid=$Matches[2]+$Matches[3]; engine=$Matches[4]
                        percent=$c.CookedValue; utc=$c.Timestamp.ToUniversalTime().ToString('o')}
                }
            }
        }
        Start-Sleep -Milliseconds 250
        $state = (Get-ScheduledTask -TaskName $task).State
    } while ($state -in 'Running','Queued' -or !(Test-Path "$work\out"))
    $rc = (Get-ScheduledTaskInfo -TaskName $task).LastTaskResult
    $window = $probePid -and (Get-Content "$work\window" -ErrorAction Ignore) -eq "$probePid"
    $frames = @(Get-Content "$work\out" | ForEach-Object { $_ | ConvertFrom-Json })
    $events = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-RemoteDesktopServices-RdpCoreTS/Operational';StartTime=$start} -ErrorAction SilentlyContinue |
        Where-Object Message -Match 'AVC|H.264|encod|hardware|codec' | Select-Object Id,Message
    $policy = Get-ItemProperty 'HKLM:\Software\Policies\Microsoft\Windows NT\Terminal Services' -ErrorAction Ignore
    [ordered]@{
        guest=$env:COMPUTERNAME; session=$sid; logon=$sessions; dwm=$dwm; termService=$service; probe=$probePid
        window=$window; exitCode=$rc; frames=$frames; stderr=(Get-Content "$work\err" -Raw)
        engines=$samples; events=@($events); hw=$policy.bEnumerateHWBeforeSW
        wddm=$policy.fEnableWddmDriver; avc=$policy.AVCHardwareEncodePreferred; avc444=$policy.AVC444ModePreferred
    } | ConvertTo-Json -Depth 6 -Compress
} finally {
    Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath "$work\out","$work\err","$work\window",$work.FullName -ErrorAction SilentlyContinue
}
'@

Add-Type -AssemblyName System.Windows.Forms
Add-Type -ReferencedAssemblies 'System.Windows.Forms','System.Windows.Forms.Primitives','System.ComponentModel.Primitives','System.Drawing.Primitives' -TypeDefinition @'
using System.Windows.Forms;
public sealed class RdpHost : AxHost {
    public RdpHost() : base("A0C63C30-F08D-4AB4-907C-34905D770C7D") {}
    public object Client => GetOcx();
}
'@
$form = [Windows.Forms.Form]::new()
$form.ShowInTaskbar = $false
$form.StartPosition = 'Manual'
$form.Location = [Drawing.Point]::new(-30000,-30000)
$form.ClientSize = [Drawing.Size]::new(1280,720)
$ax = [RdpHost]::new()
$ax.Dock = 'Fill'
$form.Controls.Add($ax)
try {
    $form.Show()
    [Windows.Forms.Application]::DoEvents()
    $rdp = $ax.Client
    $rdp.Server = '127.0.0.1'
    $rdp.UserName = 'Administrator'
    $rdp.Domain = "ME4P-VF$Index"
    $rdp.DesktopWidth = 1280
    $rdp.DesktopHeight = 720
    $rdp.ColorDepth = 32
    $advanced = $rdp.AdvancedSettings9
    $advanced.RDPPort = $port
    $advanced.PublicMode = $true
    $advanced.EnableAutoReconnect = $false
    $advanced.RedirectClipboard = $false
    $advanced.RedirectPrinters = $false
    $advanced.RedirectDrives = $false
    $advanced.RedirectSmartCards = $false
    $advanced.EnableCredSspSupport = $true
    # Self-signed guest certificate. Authenticate both SSH peers and verify tunnel ownership.
    $advanced.AuthenticationLevel = 0
    $advanced.NetworkConnectionType = 6
    $advanced.GrabFocusOnConnect = $false
    if ($CheckClient) {
        [pscustomobject]@{version=$rdp.Version; port=$advanced.RDPPort; NLA=$advanced.EnableCredSspSupport}
        return
    }

    $tunnel = Start-SshProcess ($jump + @('-oExitOnForwardFailure=yes','-N','-L',"127.0.0.1:$($port):127.0.0.1:$port",'root@192.168.1.2'))
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($tunnel.HasExited) { throw $tunnel.StandardError.ReadToEnd() }
        if ($timer.Elapsed.TotalSeconds -gt 15) { throw "Loopback tunnel $port did not start" }
        Start-Sleep -Milliseconds 250
    } until (Get-NetTCPConnection -State Listen -LocalAddress 127.0.0.1 -LocalPort $port -OwningProcess $tunnel.Id -ErrorAction Ignore)
    $password = 'Aa1!' + [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    $timestamp = Invoke-WindowsGuest $prepare.Replace('_INDEX_', $Index) 30 $password
    $advanced.ClearTextPassword = $password
    $password = $null
    $rdp.Connect()
    $timer.Restart()
    do {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 50
        if ($timer.Elapsed.TotalSeconds -gt 30 -or ($rdp.Connected -eq 0 -and $timer.Elapsed.TotalSeconds -gt 5)) {
            throw "RDP connection failed, reason $($rdp.ExtendedDisconnectReason)"
        }
    } until ($rdp.Connected -eq 1)
    $script = $measure.Replace('_START_', "$timestamp").Replace('_SECONDS_', "$Seconds").Replace('_SEED_', "$(100+$Index)")
    $result = Invoke-WindowsGuest $script ($Seconds + 120)
    $result | ConvertTo-Json -Depth 8 -Compress
    if ($rdp.Connected -ne 1 -or $result.exitCode -ne 0 -or !$result.window) { throw 'RDP presentation failed' }
    foreach ($api in 'D3D11','D3D12','VulkanBuffer','VulkanRaster') {
        $frame = @($result.frames | Where-Object api -eq $api)
        if ($frame.Count -ne 1 -or !$frame[0].ok -or $frame[0].luid -notmatch '^[a-f0-9]{16}$' -or
            $frame[0].luid -ne $result.frames[0].luid -or $frame[0].seed -ne (100 + $Index) -or $frame[0].rounds -lt 60) {
            throw "Invalid $api result"
        }
    }
} finally {
    $password = $null
    if ($rdp.Connected) { try { $rdp.Disconnect() } catch {} }
    $form.Dispose()
    if ($tunnel) {
        if (!$tunnel.HasExited) { $tunnel.Kill() }
        $tunnel.Dispose()
    }
}
