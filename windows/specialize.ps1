# Runs as SYSTEM during each guest's specialize pass.
$ErrorActionPreference = 'Stop'
if ($PSCommandPath -ne "$env:SystemRoot\Setup\Scripts\specialize.ps1" -or
    ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { throw 'Guest setup only' }

# Generate a unique password in memory. The operator can set a new one over SSH for RDP.
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
$password = ConvertTo-SecureString ('Aa1!' + [Convert]::ToBase64String($bytes)) -AsPlainText -Force
Set-LocalUser -Name Administrator -Password $password
$password.Dispose()
Enable-LocalUser -Name Administrator

$data = "$env:ProgramData\ssh"
icacls.exe $data /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
if ($LASTEXITCODE) { throw 'SSH directory ACL failed' }
icacls.exe "$data\administrators_authorized_keys" /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F'
if ($LASTEXITCODE) { throw 'Operator key ACL failed' }

$bin = "$env:ProgramFiles\OpenSSH"
& "$bin\ssh-keygen.exe" -A
if ($LASTEXITCODE) { throw 'SSH host key generation failed' }
& "$bin\sshd.exe" -t
if ($LASTEXITCODE) { throw 'Invalid SSH configuration' }
New-Service -Name sshd -BinaryPathName ('"{0}\sshd.exe"' -f $bin) -StartupType Automatic | Out-Null
sc.exe privs sshd SeAssignPrimaryTokenPrivilege/SeTcbPrivilege/SeBackupPrivilege/SeRestorePrivilege/SeImpersonatePrivilege
if ($LASTEXITCODE) { throw 'Failed to restrict SSH service privileges' }
Start-Service sshd

# Only the QEMU user-network host forwards should reach these services.
New-NetFirewallRule -Name Bestnix-SSH -DisplayName 'OpenSSH Server' -Direction Inbound -Protocol TCP -LocalPort 22 -Action Allow -RemoteAddress 10.0.2.2 | Out-Null
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
Set-ItemProperty -Path "$ts\WinStations\RDP-Tcp" -Name UserAuthentication -Value 1
Set-ItemProperty -Path $ts -Name fDenyTSConnections -Value 0
Set-NetFirewallRule -Name RemoteDesktop-UserMode-In-TCP -Enabled True -Profile Any -RemoteAddress 10.0.2.2
