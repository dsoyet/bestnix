#requires -Version 7.4
param([guid]$BuildId = [guid]::NewGuid())

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$ProgressPreference = 'SilentlyContinue'
$scripts = $PSScriptRoot
$root = Split-Path -Parent $scripts
$work = Join-Path ([IO.Path]::GetTempPath()) "bestnix-$BuildId"
$base = "$root\dist\windows-11-iot-26h2.qcow2"
$windows = 'E:\HD\ISO\en-us_windows_11_iot_enterprise_version_26h2_x64_dvd_7788c4bc.iso'
$virtio = 'E:\HD\ISO\virtio-win.iso'
$img = 'C:\ProgramData\Scoop\global\apps\qemu\current\qemu-img.exe'

if (Test-Path -LiteralPath $base) { throw "Output already exists: $base" }
$user = [Security.Principal.WindowsIdentity]::GetCurrent()
if (!([Security.Principal.WindowsPrincipal]$user).IsInRole(544)) {
    Write-Host "Building $base. Log at $work\build.log"
    $child = Start-Process -FilePath (Get-Command pwsh.exe).Source -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList (
        '-NoProfile -File "{0}" -BuildId {1}' -f $PSCommandPath,$BuildId)
    if ($child.ExitCode) { throw "Build failed. See $work\build.log" }
    Get-Content -LiteralPath "$work\build.log" -Tail 14
    return
}

function Mount-SourceIso($path) {
    if (!(Get-DiskImage -ImagePath $path).Attached) {
        Mount-DiskImage -ImagePath $path -Access ReadOnly | Out-Null
        $mounted.Push($path)
    }
    $letter = (Get-DiskImage -ImagePath $path | Get-Volume).DriveLetter
    if (!$letter) { throw "Missing ISO volume for $path" }
    $letter + ':'
}

# Resolve by image file before each write. A disk number alone can be reused.
function Get-GuestDisk {
    foreach ($path in $work,$vhd) {
        if ((Get-Item -LiteralPath $path -Force).Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected link at $path"
        }
    }
    $image = Get-DiskImage -ImagePath $vhd
    if (!$image.Attached -or $image.ImagePath -ne $vhd -or $image.Size -ne 64GB -or
        $image.DevicePath -notmatch '^\\\\\.\\PhysicalDrive(\d+)$') { throw 'Unexpected VHDX association' }
    $disk = Get-Disk -Number ([int]$Matches[1])
    if ($disk.BusType -ne 'File Backed Virtual' -or $disk.IsBoot -or $disk.IsSystem -or
        $disk.Size -ne 64GB -or !$disk.Path -or ($identity -and $disk.Path -ne $identity) -or
        ($guid -and $disk.Guid -ne $guid)) { throw 'Disk identity mismatch' }
    $disk
}

function Confirm-GuestPartition($partition) {
    $disk = Get-GuestDisk
    $p = Get-Partition -DriveLetter $partition.DriveLetter
    if ($p.DiskNumber -ne $disk.Number -or !$partition.Guid -or $p.Guid -ne $partition.Guid -or
        $p.IsBoot -or $p.IsSystem -or $p.DriveLetter -eq $env:SystemDrive[0]) { throw 'Partition mismatch' }
}

New-Item -ItemType Directory -Path $work | Out-Null
icacls.exe $work /inheritance:r /grant:r "*$($user.User.Value):(OI)(CI)F" '*S-1-5-18:(OI)(CI)F'
$mounted = [Collections.Generic.Stack[string]]::new()
$vhd = "$work\disk.vhdx"
$created = $false
$identity = $guid = $null
Start-Transcript -LiteralPath "$work\build.log"
try {
    $null = Get-Item -LiteralPath $img,$windows,$virtio
    $dist = New-Item -ItemType Directory -Force -Path "$root\dist"
    if ($dist.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) { throw 'Refusing linked output directory' }
    $key = (Get-Content -Raw -LiteralPath "$root\hosts\operator.pub").Trim()
    if ($key -notmatch '^(ssh-rsa|ssh-ed25519) [A-Za-z0-9+/=]+( [^\r\n]*)?$') { throw 'Expected one operator key' }
    ssh-keygen.exe -lf "$root\hosts\operator.pub"

    $source = Mount-SourceIso $windows
    $drivers = Mount-SourceIso $virtio
    $wim = Get-Item -LiteralPath "$source\sources\install.wim"
    $images = Get-WindowsImage -ImagePath $wim.FullName
    $images | Format-Table ImageIndex,ImageName
    $iot = @($images | Where-Object ImageName -eq 'Windows 11 IoT Enterprise')
    if ($iot.Count -ne 1) { throw 'Expected exactly one IoT Enterprise image' }
    $info = Get-WindowsImage -ImagePath $wim.FullName -Index $iot[0].ImageIndex
    if ($info.EditionId -ne 'IoTEnterprise' -or $info.Build -ne 26300 -or
        $info.Architecture -notin '9','amd64','x64' -or $info.Languages -notcontains 'en-US') {
        throw 'Unexpected image edition, build, architecture or language'
    }
    $info | Format-List ImageIndex,ImageName,Version,Languages
    $infs = Get-Item -LiteralPath "$drivers\viostor\w11\amd64\viostor.inf","$drivers\NetKVM\w11\amd64\netkvm.inf"

    if (Test-Path -LiteralPath $vhd) { throw 'Refusing to open an existing VHDX' }
    'create vdisk file="' + $vhd + '" maximum=65536 type=expandable' | Set-Content "$work\create.txt" -Encoding ascii
    diskpart.exe /s "$work\create.txt"
    $created = $true
    Mount-DiskImage -ImagePath $vhd -NoDriveLetter | Out-Null
    $mounted.Push($vhd)
    $identity = (Get-GuestDisk).Path
    if ((Get-GuestDisk).PartitionStyle -ne 'RAW') { throw 'Expected a blank virtual disk' }
    Get-GuestDisk | Initialize-Disk -PartitionStyle GPT
    $guid = (Get-GuestDisk).Guid
    if (!$guid) { throw 'Missing disk GUID' }

    # Initialize-Disk may have inserted an MSR before the ESP on this new VHDX.
    $initial = @(Get-GuestDisk | Get-Partition)
    if ($initial.Count) {
        if ($initial.Count -ne 1 -or $initial[0].Type -ne 'Reserved' -or $initial[0].IsBoot -or
            $initial[0].IsSystem -or $initial[0].DiskNumber -ne (Get-GuestDisk).Number) {
            throw 'Unexpected initial partitions'
        }
        Remove-Partition -InputObject $initial[0] -Confirm:$false
    }
    $efi = Get-GuestDisk | New-Partition -Size 260MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
    $reserved = @(Get-GuestDisk | Get-Partition | Where-Object Type -eq Reserved)
    if (!$reserved.Count) {
        $reserved = @(Get-GuestDisk | New-Partition -Size 16MB -GptType '{e3c9e316-0b5c-4db8-817d-f92df00215ae}')
    }
    if ($reserved.Count -ne 1 -or $reserved[0].Size -ne 16MB) { throw 'Unexpected MSR' }
    $os = Get-GuestDisk | New-Partition -UseMaximumSize
    $letters = @(90..68 | ForEach-Object { [char]$_ } | Where-Object { "$($_):\" -notin [IO.DriveInfo]::GetDrives().Name })
    if ($letters.Count -lt 2) { throw 'Two unused drive letters are required' }
    foreach ($p in $efi,$os) {
        $null = Get-GuestDisk
        $letter = if ($p.Guid -eq $efi.Guid) { $letters[0] } else { $letters[1] }
        Add-PartitionAccessPath -InputObject $p -AccessPath ($letter + ':\')
    }
    $efi = Get-Partition -DiskNumber (Get-GuestDisk).Number -PartitionNumber $efi.PartitionNumber
    $os = Get-Partition -DiskNumber (Get-GuestDisk).Number -PartitionNumber $os.PartitionNumber
    foreach ($p in $efi,$os) {
        Confirm-GuestPartition $p
        $fs = if ($p.Guid -eq $efi.Guid) { 'FAT32' } else { 'NTFS' }
        Format-Volume -Partition $p -FileSystem $fs -Confirm:$false | Out-Null
    }
    $win = "$($os.DriveLetter):"
    $esp = "$($efi.DriveLetter):"
    Confirm-GuestPartition $os
    dism.exe /English /Apply-Image /ImageFile:$($wim.FullName) /Index:$($info.ImageIndex) /ApplyDir:$win\ /LogPath:$work\dism.log
    foreach ($inf in $infs) {
        Confirm-GuestPartition $os
        dism.exe /English /Image:$win\ /Add-Driver /Driver:$($inf.FullName) /LogPath:$work\dism.log
    }

    # The client ISO lacks the server capability. Use only Microsoft's matching
    # binaries from CS64, leaving the host's configuration and keys behind.
    Confirm-GuestPartition $os
    $src = "$env:SystemRoot\System32\OpenSSH"
    $bin = "$win\Program Files\OpenSSH"
    if ((Get-FileHash "$src\ssh.exe").Hash -ne (Get-FileHash "$win\Windows\System32\OpenSSH\ssh.exe").Hash) {
        throw 'Host and guest OpenSSH builds do not match'
    }
    New-Item -ItemType Directory -Path $bin -Force | Out-Null
    foreach ($name in 'sshd.exe','ssh-keygen.exe','ssh-shellhost.exe','sftp-server.exe') {
        $signature = Get-AuthenticodeSignature -FilePath "$src\$name"
        if ($signature.Status -ne 'Valid' -or !$signature.IsOSBinary) { throw "Untrusted $name" }
        Copy-Item -LiteralPath "$src\$name" -Destination $bin
    }
    Copy-Item -LiteralPath "$src\moduli","$src\sshd_config_default" -Destination $bin
    $ssh = "$win\ProgramData\ssh"
    $setup = "$win\Windows\Setup\Scripts"
    $panther = "$win\Windows\Panther"
    New-Item -ItemType Directory -Force -Path $ssh,$setup,$panther | Out-Null
    if (Get-ChildItem -LiteralPath $ssh -Filter 'ssh_host_*') { throw 'Unexpected host keys in base image' }
    Copy-Item -LiteralPath "$scripts\sshd_config" -Destination $ssh
    Copy-Item -LiteralPath "$scripts\specialize.ps1" -Destination $setup
    Copy-Item -LiteralPath "$scripts\unattend.xml" -Destination $panther
    Set-Content -LiteralPath "$ssh\administrators_authorized_keys" -Value $key -Encoding ascii

    Confirm-GuestPartition $os
    Confirm-GuestPartition $efi
    bcdboot.exe "$win\Windows" /s $esp /f UEFI
    foreach ($path in "$esp\EFI\BOOT\BOOTX64.EFI","$esp\EFI\Microsoft\Boot\BCD",
                       "$bin\sshd.exe") {
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing $path" }
    }
    foreach ($driver in 'viostor','netkvm') {
        $repository = "$win\Windows\System32\DriverStore\FileRepository"
        if (!(Test-Path -Path "$repository\$driver.inf_amd64_*\$driver.sys" -PathType Leaf)) {
            throw "Missing driver payload $driver"
        }
    }
    Dismount-DiskImage -ImagePath $vhd | Out-Null
    $null = $mounted.Pop()
    $candidate = "$work\base.qcow2"
    & $img convert -f vhdx -O qcow2 $vhd $candidate
    & $img check -f qcow2 $candidate
    $info = & $img info --output=json $candidate | ConvertFrom-Json
    if ($info.'virtual-size' -ne 64GB -or $info.'backing-filename') { throw 'Unexpected disk geometry or backing file' }
    (Get-Item -LiteralPath $candidate).IsReadOnly = $true
    Move-Item -LiteralPath $candidate -Destination $base
    Get-FileHash -LiteralPath $base | Format-List
} finally {
    $failed = @()
    while ($mounted.Count) {
        $path = $mounted.Pop()
        try { Dismount-DiskImage -ImagePath $path | Out-Null }
        catch { $failed += $path }
    }
    if ($created -and !(Get-DiskImage -ImagePath $vhd).Attached) {
        Remove-Item -LiteralPath $vhd
    }
    Stop-Transcript
    if ($failed.Count) { throw "Could not unmount $failed" }
}
