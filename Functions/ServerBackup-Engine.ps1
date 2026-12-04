#Requires -Version 5.1
<#
.SYNOPSIS
    Server-Backup (Hyper-V): virtuelle Computer mit der Windows Server-Sicherung (wbadmin) auf wechselnde USB-Platten sichern,
    Host-Konfiguration exportieren (virtuelle Switches, VLANs, Netzwerk, VM-Einstellungen + Wiederherstellungs-Skript),
    optional Host-System (Bare-Metal, -allCritical), Pruefung der Sicherung, Verlauf/Statistik auf Platte und im Tool-Ordner.
.NOTES
    Zielmaschine: Hyper-V-Host (Windows Server mit Feature "Windows Server-Sicherung"), HUMig als Administrator.
    Wird im UI-Thread (Hilfsfunktionen, Invoke-AsyncCommand) und im Hintergrund-Runspace (Start-HMServerBackup) geladen.
#>

# Dauer lesbar: "45 s", "3 min 20 s", "12 min", "6 h 12 min" - Wert: TimeSpan oder Minuten (Zahl)
function Format-HMDuration($Value) {
    if ($null -eq $Value -or "$Value" -eq '') { return '' }
    try { $ts = if ($Value -is [TimeSpan]) { $Value } else { [TimeSpan]::FromMinutes([double]$Value) } } catch { return "$Value" }
    $s = [long][Math]::Round($ts.TotalSeconds)
    if ($s -lt 60) { return "$s s" }
    $h = [long][Math]::Floor($s / 3600); $m = [long][Math]::Floor(($s % 3600) / 60); $sec = $s % 60
    if ($h -gt 0) { return "$h h $m min" }
    if ($m -lt 10 -and $sec) { return "$m min $sec s" }
    return "$m min"
}
$script:SbDirName = 'HUMig-ServerBackup'
$script:SbJob = $null

$script:SbRunLog = $null
function Add-HMSbRunLog([string]$Msg, [string]$Lvl) {
    if ($null -ne $script:SbRunLog) { $script:SbRunLog.Add(('{0} [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Lvl.ToUpper(), $Msg)) }
}
function Write-HMSbLog([string]$Msg, [string]$Lvl = 'Info') {
    Add-HMSbRunLog $Msg $Lvl
    if ($script:SbJob) { $script:SbJob.Log.Enqueue(@{ Msg = $Msg; Lvl = $Lvl }) }
}

function Get-HMSbOemEncoding {
    try { return [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) } catch { return [System.Text.Encoding]::Default }
}

function ConvertTo-HMSbPsString([string]$s) { return "'" + ("$s" -replace "'", "''") + "'" }

# PartitionStyle kommt je nach Umgebung als Text (RAW/MBR/GPT) oder als Zahl (0/1/2)
function ConvertTo-HMSbPartStyle($v) {
    switch ("$v") { '0' { return 'RAW' } '1' { return 'MBR' } '2' { return 'GPT' } default { return "$v" } }
}

function ConvertTo-HMSbSafeName([string]$s) {
    $r = ("$s" -replace '[^A-Za-z0-9_\-]', '_').Trim('_')
    if (-not $r) { $r = 'Profil' }
    return $r
}

# Voraussetzungen: Hyper-V-Modul, wbadmin, Feature Windows Server-Sicherung
function Test-HMSbPrereq {
    $r = [ordered]@{ HyperV = $false; Wbadmin = $false; Feature = $null; IsServer = $false }
    $r.HyperV = [bool](Get-Command Get-VM -ErrorAction SilentlyContinue)
    $r.Wbadmin = Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\wbadmin.exe')
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop; $r.IsServer = ([int]$os.ProductType -ne 1) } catch { }
    if (Get-Command Get-WindowsFeature -ErrorAction SilentlyContinue) {
        try { $f = Get-WindowsFeature -Name Windows-Server-Backup -ErrorAction Stop; if ($f) { $r.Feature = [bool]$f.Installed } } catch { }
    }
    return [pscustomobject]$r
}

# Echter Hyper-V-Host? (Dienst vmms laeuft - nur die Verwaltungstools reichen nicht)
function Test-HMSbHyperVHost {
    $s = Get-Service -Name vmms -ErrorAction SilentlyContinue
    return [bool]($s -and "$($s.Status)" -eq 'Running')
}

# Lokale Laufwerke dieses Servers (fest, NTFS/ReFS, mit Buchstaben, keine USB-Platten)
function Get-HMSbVolumeList {
    $out = @()
    foreach ($v in @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -and "$($_.DriveType)" -match '^(Fixed|3)$' -and "$($_.FileSystem)" -match '^(NTFS|ReFS)$' } | Sort-Object DriveLetter)) {
        $L = "$($v.DriveLetter)".ToUpper()
        $bus = ''
        try { $bus = "$((Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop).BusType)" } catch { }
        if ($bus -match '^(USB|7)$') { continue }
        $out += [pscustomobject]@{ Letter = "${L}:"; Label = "$($v.FileSystemLabel)"; FileSystem = "$($v.FileSystem)"; Size = [long]$v.Size; Used = [long]($v.Size - $v.SizeRemaining); System = ("$env:SystemDrive".ToUpper() -eq "${L}:") }
    }
    return ,$out
}

# Alles fuer die Anzeige im Reiter: Hyper-V ja/nein, VMs, lokale Laufwerke
function Get-HMSbSources {
    $hv = Test-HMSbHyperVHost
    $vms = @()
    $err = ''; $vmErr = ''; $volErr = ''
    if ($hv) { try { $vms = Get-HMSbVmList; $vms = @($vms) } catch { $err = $_.Exception.Message; $vmErr = $err } }
    $vols = @()
    try { $vols = Get-HMSbVolumeList; $vols = @($vols) } catch { $volErr = $_.Exception.Message; if (-not $err) { $err = $volErr } }
    # VmError/VolError getrennt: Speichern/Planen/Starten duerfen eine nicht gelesene Liste nie als "keine" verwenden
    return [pscustomobject]@{ HyperV = $hv; VMs = $vms; Volumes = $vols; Error = $err; VmError = $vmErr; VolError = $volErr }
}

# Virtuelle Computer des Hosts mit Groesse der virtuellen Festplatten
# Hyper-V-Meldungen, warum eine VM nicht online (Hotbackup) gesichert werden kann - Protokoll Hyper-V-Worker-Admin
# Rueckgabe: Hashtable VM-Name -> @{ Messages = @(...); Dynamic = $true/$false; Last = [datetime] }
function Get-HMSbOfflineReasons {
    param([datetime]$Since = (Get-Date).AddDays(-90), [datetime]$Until = (Get-Date).AddMinutes(1))
    $map = @{}
    $ev = @()
    try {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Hyper-V-Worker-Admin'; ProviderName = 'Microsoft-Windows-Hyper-V-Integration'; Level = 2, 3; StartTime = $Since; EndTime = $Until } -MaxEvents 3000 -ErrorAction Stop)
    } catch { return $map }
    foreach ($e in $ev) {
        $m = "$($e.Message)".Trim()
        if ($m -notmatch '(?i)backup|sicherung') { continue }
        if ($m -notmatch '^(.+?):\s') { continue }
        $n = $Matches[1].Trim()
        if (-not $map.ContainsKey($n)) { $map[$n] = @{ Messages = @(); Dynamic = $false; Last = $e.TimeCreated } }
        $txt = ($m.Substring($n.Length + 1).Trim() -replace '\s*\((ID des virtuellen Computers|virtual machine ID)[^)]*\)', '' -replace '\s[0-9A-Fa-f]{8}-[0-9A-Fa-f\-]{27}\s', ' ')
        if ($map[$n].Messages -notcontains $txt) { $map[$n].Messages += $txt }
        if ($m -match '(?i)dynamisch|dynamic') { $map[$n].Dynamic = $true }
        if ($e.TimeCreated -gt $map[$n].Last) { $map[$n].Last = $e.TimeCreated }
    }
    return $map
}
function Get-HMSbOfflineHintText($Info) {
    if (-not $Info) { return '' }
    if ($Info.Dynamic) { return 'dynamische Datentraeger im Gast' }
    return (@($Info.Messages) | Select-Object -First 1)
}

function Get-HMSbVmList {
    $list = @()
    $reasons = Get-HMSbOfflineReasons
    foreach ($vm in @(Get-VM -ErrorAction Stop | Sort-Object Name)) {
        $size = [long]0; $paths = @()
        foreach ($d in @(Get-VMHardDiskDrive -VM $vm -ErrorAction SilentlyContinue)) {
            if ($d.Path) {
                $paths += "$($d.Path)"
                try { $size += [long](Get-Item -LiteralPath $d.Path -ErrorAction Stop).Length } catch { }
            }
        }
        $cp = 0
        try { $cp = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue).Count } catch { }
        $list += [pscustomobject]@{
            Name = "$($vm.Name)"; State = "$($vm.State)"; SizeBytes = $size; Checkpoints = $cp
            Paths = $paths; VmPath = "$($vm.Path)"; ConfigPath = "$($vm.ConfigurationLocation)"; SnapshotPath = "$($vm.SnapshotFileLocation)"; Id = "$($vm.Id)"
            OfflineHint = (Get-HMSbOfflineHintText $reasons["$($vm.Name)"])
            OfflineDetail = $(if ($reasons["$($vm.Name)"]) { (@($reasons["$($vm.Name)"].Messages) -join ' | ') } else { '' })
        }
    }
    return ,$list
}
# Kurztext zur Art der VM-Sicherung fuer Rueckfrage und Protokoll: "online, VMs laufen weiter" nur, wenn keine der
# gewaehlten VMs einen OfflineHint hat (Get-HMSbVmList). $See sagt, wo die Einzelheiten stehen (Rueckfrage: unten, Protokoll: oben).
function Get-HMSbVmModeText($VmInfos, [string]$See = 'siehe unten') {
    $v = @(@($VmInfos) | Where-Object { $_ })
    $off = @($v | Where-Object { $_.PSObject.Properties['OfflineHint'] -and "$($_.OfflineHint)" })
    if (-not $off.Count) { return 'Online-Sicherung ueber VSS, VMs laufen weiter' }
    $on = $v.Count - $off.Count
    if ($on -gt 0) { return "$on online ueber VSS, $($off.Count) nur offline ($See)" }
    if ($off.Count -eq 1) { return "die VM ist nur offline sicherbar und wird kurz angehalten ($See)" }
    return "alle $($off.Count) VMs nur offline sicherbar, sie werden kurz angehalten ($See)"
}

# Moegliche Ziel-Laufwerke (nicht System/Start), offline geschaltete USB-Platten werden online geschaltet
# -KeepHumigOffline: von HUMig nach der Sicherung offline geschaltete Platten bleiben offline (automatisches Einlesen)
function Get-HMSbDriveList([switch]$KeepHumigOffline) {
    $msgs = @()
    $marks = @(Get-HMSbOfflineMarks)
    $marksNew = @($marks)
    # direkt an eine VM durchgereichte Platten (Pass-Through) sind am Host offline und duerfen nie online geschaltet werden.
    # Eine von HUMig selbst offline geschaltete Platte (Markierung) ist nachweislich die eigene: keine Pruefung, wie bisher.
    # Die VM-Liste wird nur fuer offline Platten OHNE Markierung gelesen, mit Zeitgrenze (haengender Hyper-V-Dienst).
    $pt = @(); $ptKnown = $true; $ptRead = $false
    foreach ($d in @(Get-Disk -ErrorAction SilentlyContinue | Where-Object { "$($_.BusType)" -match '^(USB|7)$' })) {
        $k = Get-HMSbDiskKey $d
        $m = $null
        if ($k) { $m = @($marks | Where-Object { "$_".Split('|')[0] -eq $k })[0] }
        if (-not $d.IsOffline) { if ($m) { $marksNew = @($marksNew | Where-Object { $_ -ne $m }) }; continue }
        if (-not $m) {
            if (-not $ptRead) { $ptRead = $true; $pt = Get-HMSbPassThroughDisks -TimeoutSec $script:SbPassThroughTimeoutSec; $ptKnown = ($null -ne $pt); if (-not $ptKnown) { $pt = @() } }
            if (@($pt) -contains [int]$d.Number) { $msgs += "USB-Platte $($d.Number) ($("$($d.FriendlyName)".Trim())) ist direkt an eine VM durchgereicht (Pass-Through) - bleibt offline und ist kein Sicherungsziel"; continue }
            if (-not $ptKnown) { $msgs += "Hinweis: Hyper-V-VM-Liste nicht lesbar oder zu langsam - ob die offline USB-Platte $($d.Number) ($("$($d.FriendlyName)".Trim())) an eine VM durchgereicht ist, war nicht pruefbar; sie wird wie bisher online geschaltet" }
        }
        if ($KeepHumigOffline -and $m) { $msgs += "USB-Platte $("$m".Split('|')[1]) (Datentraeger $($d.Number)) wurde nach der Sicherung von HUMig offline geschaltet und bleibt offline - ""Neu laden"" schaltet sie wieder online."; continue }
        try {
            Set-Disk -Number $d.Number -IsOffline $false -ErrorAction Stop
            $msgs += "USB-Platte $($d.Number) ($($d.FriendlyName)) war offline - online geschaltet"
            if ($m) { $marksNew = @($marksNew | Where-Object { $_ -ne $m }) }
        } catch { $msgs += "USB-Platte $($d.Number) ist offline und konnte nicht online geschaltet werden: $($_.Exception.Message)" }
    }
    if ($marksNew.Count -ne $marks.Count) { Set-HMSbOfflineMarks $marksNew }
    $sysLetter = "$env:SystemDrive".TrimEnd(':').ToUpper()
    $out = @()
    foreach ($v in @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -and "$($_.DriveType)" -match '^(Fixed|Removable|2|3)$' } | Sort-Object DriveLetter)) {
        $L = "$($v.DriveLetter)".ToUpper()
        if ($L -eq $sysLetter) { continue }
        $disk = $null
        try { $disk = Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop } catch { }
        if ($disk -and ($disk.IsBoot -or $disk.IsSystem)) { continue }
        $out += [pscustomobject]@{
            Letter = $L; Label = "$($v.FileSystemLabel)"; FileSystem = "$($v.FileSystem)"; Size = [long]$v.Size; Free = [long]$v.SizeRemaining
            Bus = $(if ($disk) { "$($disk.BusType)" } else { '' }); DiskNumber = $(if ($disk) { [int]$disk.Number } else { -1 })
            Model = $(if ($disk) { "$($disk.FriendlyName)".Trim() } else { '' }); Serial = $(if ($disk) { "$($disk.SerialNumber)".Trim() } else { '' })
        }
    }
    return [pscustomobject]@{ Drives = $out; Messages = $msgs }
}

# Datentraeger-Nummern, auf denen Dateien von Hyper-V-VMs liegen (Konfiguration, Snapshots, Smart Paging, virtuelle Platten).
# Zuordnung ueber die Zugriffspfade der Partitionen (Laufwerksbuchstabe, Bereitstellungspunkt, \\?\Volume{...}\) - laengster passender Pfad.
# Ist Hyper-V installiert, aber die VM-Liste nicht lesbar: Fehler (nie "keine VMs" annehmen). Ohne Hyper-V: leere Liste.
# Datentraeger-Nummern, die als physische Platte direkt an eine VM durchgereicht sind (Pass-Through, DiskNumber gesetzt).
# Ohne Hyper-V: leere Liste. VM-Liste nicht lesbar oder Zeitgrenze ueberschritten: $null (der Aufrufer entscheidet und meldet).
# -TimeoutSec > 0: Abfrage in einem eigenen Runspace; nach der Zeitgrenze wartet niemand auf einen haengenden Hyper-V-Dienst.
# Ergebnis als Text 'OK:<Nummern>' bzw. 'ERR' (laesst sich aus dem Runspace ohne Umwandlungsfragen zurueckgeben)
$script:SbPassThroughTimeoutSec = 30
$script:SbPassThroughScript = {
    if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) { return 'OK:' }
    $n = @()
    try {
        foreach ($vm in @(Get-VM -ErrorAction Stop)) {
            foreach ($hd in @(Get-VMHardDiskDrive -VM $vm -ErrorAction Stop)) {
                if ($null -ne $hd.DiskNumber -and "$($hd.DiskNumber)" -match '^\d+$' -and $n -notcontains [int]$hd.DiskNumber) { $n += [int]$hd.DiskNumber }
            }
        }
    } catch { return 'ERR' }
    return ('OK:' + ($n -join ','))
}
function ConvertFrom-HMSbPassThroughText([string]$Text) {
    if ("$Text" -notmatch '^OK:([\d,]*)$') { return $null }
    $l = @($Matches[1] -split ',' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
    return ,$l
}
function Get-HMSbPassThroughDisks([int]$TimeoutSec = 0) {
    if ($TimeoutSec -le 0) { return (ConvertFrom-HMSbPassThroughText (& $script:SbPassThroughScript)) }
    $r = Invoke-HMSbWithTimeout $script:SbPassThroughScript $TimeoutSec
    if (-not $r.Done) { return $null }
    return (ConvertFrom-HMSbPassThroughText "$($r.Output)")
}
# Skriptblock in einem eigenen Runspace mit Zeitgrenze. Done = rechtzeitig fertig, Output = erste Ausgabe als Text.
# Nach Ueberschreiten wird der Runspace nicht abgewartet (Stop im Hintergrund), der Aufrufer laeuft sofort weiter.
function Invoke-HMSbWithTimeout([scriptblock]$Script, [int]$TimeoutSec) {
    $res = [pscustomobject]@{ Done = $false; Output = '' }
    $ps = [System.Management.Automation.PowerShell]::Create()
    try {
        [void]$ps.AddScript($Script.ToString())
        $h = $ps.BeginInvoke()
        if (-not $h.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($TimeoutSec))) {
            try { [void]$ps.BeginStop($null, $null) } catch { }
            return $res
        }
        $out = @($ps.EndInvoke($h))
        $res.Done = $true
        if ($out.Count) { $res.Output = "$($out[0])" }
        try { $ps.Dispose() } catch { }
        return $res
    } catch { try { $ps.Dispose() } catch { }; return $res }
}
function Get-HMSbVmDiskNumbers {
    if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) { return }
    $paths = @()
    $nums = @()
    try {
        foreach ($vm in @(Get-VM -ErrorAction Stop)) {
            $paths += @("$($vm.Path)", "$($vm.ConfigurationLocation)", "$($vm.SnapshotFileLocation)", "$($vm.SmartPagingFilePath)")
            foreach ($hd in @(Get-VMHardDiskDrive -VM $vm -ErrorAction Stop)) {
                $paths += "$($hd.Path)"
                # Pass-Through: physische Platte direkt an der VM (DiskNumber gesetzt, Path ist dann kein Dateipfad)
                if ($null -ne $hd.DiskNumber -and "$($hd.DiskNumber)" -match '^\d+$' -and $nums -notcontains [int]$hd.DiskNumber) { $nums += [int]$hd.DiskNumber }
            }
        }
    } catch { throw "VM-Liste nicht lesbar ($($_.Exception.Message)) - zur Sicherheit abgebrochen (Platten mit VM-Dateien waeren nicht erkennbar)" }
    $map = @()
    foreach ($p in @(Get-Partition -ErrorAction Stop)) {
        foreach ($ap in @($p.AccessPaths)) { if ("$ap") { $map += [pscustomobject]@{ Path = "$ap".TrimEnd('\') + '\'; Disk = [int]$p.DiskNumber } } }
    }
    foreach ($x in @($paths | Where-Object { "$_".Trim() } | Select-Object -Unique)) {
        $f = "$x".TrimEnd('\') + '\'
        $hit = @($map | Where-Object { $f.StartsWith($_.Path, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object { $_.Path.Length } -Descending)[0]
        if ($hit -and $nums -notcontains $hit.Disk) { $nums += $hit.Disk }
    }
    return $nums
}
# Zusatz fuer den Fehlertext "keine Platte": Meldungen zu durchgereichten Platten ('' = keine)
function Get-HMSbPassThroughNote([string[]]$Messages) {
    $pt = @($Messages | Where-Object { "$_" -match 'Pass-Through' })
    if (-not $pt.Count) { return '' }
    return (' - ' + ($pt -join '; '))
}
# Bezeichnung und Seriennummer, die jetzt unter dem Laufwerksbuchstaben stecken (fuer "trotzdem sichern")
function Get-HMSbDriveNow([string]$Letter) {
    $L = "$Letter".TrimEnd(':', '\').ToUpper()
    $lab = ''; $sn = ''
    try { $lab = "$((Get-Volume -DriveLetter $L -ErrorAction Stop).FileSystemLabel)".Trim() } catch { }
    try { $sn = "$((Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop).SerialNumber)".Trim() } catch { }
    return [pscustomobject]@{ Label = $lab; Serial = $sn }
}
# Entscheidung beim Start in HUMig, wenn der Buchstabe nicht mehr zur gewaehlten Platte passt:
# Start = weiter, Drive = Ziel mit der Bezeichnung/Seriennummer, die jetzt dort steckt, Note = Warnung fuer Bericht/Verlauf
function Resolve-HMSbStartDrive($Drive, [string]$Mismatch, [string]$Answer, $Now) {
    if (-not $Mismatch) { return [pscustomobject]@{ Start = $true; Drive = $Drive; Note = '' } }
    if ($Answer -ne 'Yes') { return [pscustomobject]@{ Start = $false; Drive = $Drive; Note = $Mismatch } }
    $d = [pscustomobject]@{}
    foreach ($p in @($Drive.PSObject.Properties)) { $d | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value }
    if ($Now) { $d.Label = "$($Now.Label)"; $d.Serial = "$($Now.Serial)" }
    return [pscustomobject]@{ Start = $true; Drive = $d; Note = $Mismatch }
}
# Gehoert der Laufwerksbuchstabe noch zur erwarteten Platte (Bezeichnung, Seriennummer beim Lesen der Liste)?
# '' = passt oder nicht pruefbar, sonst Beschreibung der Abweichung. Seriennummer nur, wenn beide bekannt sind
# (viele USB-Gehaeuse melden keine). $Volume/$Disk nur fuer Tests, sonst live gelesen.
function Get-HMSbDriveMismatch([string]$Letter, [string]$Label, [string]$Serial, $Volume = $null, $Disk = $null) {
    $L = "$Letter".TrimEnd(':', '\').ToUpper()
    if (-not $L) { return '' }
    if ($null -eq $Volume) { try { $Volume = Get-Volume -DriveLetter $L -ErrorAction Stop } catch { return "Laufwerk ${L}: ist nicht mehr vorhanden" } }
    $now = "$($Volume.FileSystemLabel)".Trim()
    if ("$Label".Trim() -and $now -ne "$Label".Trim()) { return "Laufwerk ${L}: traegt jetzt die Bezeichnung '$(if ($now) { $now } else { '(ohne)' })' statt '$("$Label".Trim())' - wohl eine andere Platte" }
    if ("$Serial".Trim()) {
        if ($null -eq $Disk) { try { $Disk = Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop } catch { return '' } }
        $sn = "$($Disk.SerialNumber)".Trim()
        if ($sn -and $sn -ne "$Serial".Trim()) { return "Laufwerk ${L}: ist eine andere Platte (Seriennummer $sn statt $("$Serial".Trim()), gleiche Bezeichnung '$now')" }
    }
    return ''
}
# Merkmale einer Platte zum Wiedererkennen (Nummern koennen nach dem Umstecken wechseln)
function Get-HMSbDiskIdentity($d) { return ('{0}|{1}|{2}|{3}' -f "$($d.UniqueId)".Trim(), "$($d.SerialNumber)".Trim(), [long]$d.Size, "$($d.FriendlyName)".Trim()) }

# USB-Datentraeger fuer "Platte einrichten" (nie System/Start, nie Platten mit VM-Dateien)
function Get-HMSbDiskList {
    $vmDisks = @(Get-HMSbVmDiskNumbers)
    $out = @()
    foreach ($d in @(Get-Disk -ErrorAction Stop | Sort-Object Number)) {
        if ($d.IsBoot -or $d.IsSystem) { continue }
        if ("$($d.BusType)" -notmatch '^(USB|7)$') { continue }
        $labels = @(); $letters = @()
        try {
            foreach ($p in @(Get-Partition -DiskNumber $d.Number -ErrorAction Stop)) {
                if ($p.DriveLetter) { $letters += "$($p.DriveLetter)".ToUpper() }
                try { $v = $p | Get-Volume -ErrorAction Stop; if ($v) { $labels += ('{0}{1}' -f $(if ($v.DriveLetter) { "$($v.DriveLetter): " } else { '' }), "$($v.FileSystemLabel)") } } catch { }
            }
        } catch { }
        if ($vmDisks -contains [int]$d.Number) { continue }
        $out += [pscustomobject]@{
            Id = (Get-HMSbDiskIdentity $d); Number = [int]$d.Number; Model = "$($d.FriendlyName)".Trim(); Serial = "$($d.SerialNumber)".Trim(); Bus = "$($d.BusType)"
            SizeBytes = [long]$d.Size; Style = (ConvertTo-HMSbPartStyle $d.PartitionStyle); Offline = [bool]$d.IsOffline; Volumes = ($labels -join ', ')
        }
    }
    return ,$out
}

# ----------------------------------------------------------------------------
# Plattenzustand (SMART): Windows-Gesundheitsstatus + Zuverlaessigkeitszaehler (Get-StorageReliabilityCounter).
# Viele USB-Gehaeuse/-Adapter reichen SMART nicht durch - dann gibt es keine Zaehler (Anzeige "keine Detailwerte"),
# das ist kein Fehler. Braucht Administratorrechte. Zielmaschine: Server/PC mit den angesteckten Platten.
# ----------------------------------------------------------------------------
function ConvertTo-HMSbHealthText($v) {
    switch ("$v") { '0' { 'Healthy' } '1' { 'Warning' } '2' { 'Unhealthy' } '5' { 'Unknown' } '' { 'Unknown' } default { "$v" } }
}
function Get-HMSbDiskHealth([int]$Number) {
    $r = [ordered]@{ Date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Number = $Number; Model = ''; Serial = ''; Health = 'Unknown'; Operational = ''
        Counters = $false; Temperature = $null; TemperatureMax = $null; PowerOnHours = $null; ReadErrorsUncorrected = $null; WriteErrorsUncorrected = $null
        ReadErrorsTotal = $null; WriteErrorsTotal = $null; Wear = $null; StartStopCycleCount = $null; MediaType = ''; Error = '' }
    try {
        $pd = @(Get-PhysicalDisk -ErrorAction Stop | Where-Object { "$($_.DeviceId)" -eq "$Number" })[0]
        if (-not $pd) { $r.Error = "Datentraeger $Number nicht als physische Platte gefunden"; return [pscustomobject]$r }
        $r.Model = "$($pd.FriendlyName)".Trim(); $r.Serial = "$($pd.SerialNumber)".Trim()
        $r.Health = ConvertTo-HMSbHealthText $pd.HealthStatus
        $r.Operational = (@($pd.OperationalStatus) | ForEach-Object { "$_" } | Where-Object { $_ }) -join ', '
        $r.MediaType = "$($pd.MediaType)"
        try {
            $c = $pd | Get-StorageReliabilityCounter -ErrorAction Stop
            if ($c) {
                foreach ($n in @('Temperature', 'TemperatureMax', 'PowerOnHours', 'ReadErrorsUncorrected', 'WriteErrorsUncorrected', 'ReadErrorsTotal', 'WriteErrorsTotal', 'Wear', 'StartStopCycleCount')) {
                    $v = $c.$n
                    if ($null -ne $v -and "$v" -ne '') { $r[$n] = [long]$v }
                }
                # Bridge ohne SMART liefert ein leeres Objekt bzw. nur Nullen - erst echte Werte zaehlen als "Zaehler vorhanden"
                $r.Counters = (([long]$r.Temperature) -gt 0 -or ([long]$r.PowerOnHours) -gt 0 -or ([long]$r.StartStopCycleCount) -gt 0)
            }
        } catch { $r.Error = "Zaehler nicht lesbar: $($_.Exception.Message)" }
    } catch { $r.Error = "$($_.Exception.Message)" }
    return [pscustomobject]$r
}
# Bewertung (ohne Oberflaeche, testbar). $Prev = vorherige Messung derselben Platte (oder $null)
# Rueckgabe: Level OK | Warning | Error | Unknown, Text (kurz), Detail (Werte)
function Get-HMSbHealthVerdict($H, $Prev = $null) {
    if (-not $H) { return [pscustomobject]@{ Level = 'Unknown'; Text = 'Zustand unbekannt'; Detail = '' } }
    $lvl = 'OK'; $why = New-Object System.Collections.Generic.List[string]
    $det = New-Object System.Collections.Generic.List[string]
    switch ("$($H.Health)") {
        'Unhealthy' { $lvl = 'Error'; $why.Add('Windows meldet die Platte als DEFEKT - sofort ersetzen') }
        'Warning'   { $lvl = 'Warning'; $why.Add('Windows meldet eine Warnung zur Platte') }
        'Healthy'   { }
        default     { $lvl = 'Unknown' }
    }
    $ru = [long]$H.ReadErrorsUncorrected; $wu = [long]$H.WriteErrorsUncorrected
    if ($ru -gt 0 -or $wu -gt 0) {
        $up = $false
        if ($Prev -and (([long]$Prev.ReadErrorsUncorrected) -lt $ru -or ([long]$Prev.WriteErrorsUncorrected) -lt $wu)) { $up = $true }
        if ($up) { $lvl = 'Error'; $why.Add("nicht behebbare Lese-/Schreibfehler steigen ($($ru + $wu))") }
        else { if ($lvl -in @('OK', 'Unknown')) { $lvl = 'Warning' }; $why.Add("$($ru + $wu) nicht behebbare Lese-/Schreibfehler") }
    }
    # Grenze fest 60 Grad C (TemperatureMax ist je nach Platte Grenzwert oder hoechster gemessener Wert - nicht vergleichbar)
    $t = [long]$H.Temperature
    if ($t -ge 60) { if ($lvl -in @('OK', 'Unknown')) { $lvl = 'Warning' }; $why.Add("zu warm ($t Grad C)") }
    if ($null -ne $H.Wear -and [long]$H.Wear -ge 90) { if ($lvl -in @('OK', 'Unknown')) { $lvl = 'Warning' }; $why.Add("Abnutzung $([long]$H.Wear) %") }
    if ($t -gt 0) { $det.Add("$t Grad C") }
    if ([long]$H.PowerOnHours -gt 0) { $det.Add(('{0:N0} Betriebsstunden' -f [long]$H.PowerOnHours)) }
    if ($null -ne $H.Wear -and [long]$H.Wear -gt 0) { $det.Add("Abnutzung $([long]$H.Wear) %") }
    $txt = switch ($lvl) {
        'OK' { if ($H.Counters) { 'Zustand gut' } else { 'Zustand laut Windows gut (Gehaeuse liefert keine Detailwerte)' } }
        'Unknown' { if ("$($H.Error)") { 'Zustand nicht lesbar' } else { 'Zustand unbekannt (Gehaeuse/Adapter reicht SMART nicht durch)' } }
        default { $why -join ', ' }
    }
    return [pscustomobject]@{ Level = $lvl; Text = $txt; Detail = ($det -join ', ') }
}
# Messwerte je Platte (Bezeichnung) merken: Config\ServerBackup\disk-health.json - letzte 30 Messungen je Platte
function ConvertTo-HMSbHealthTable($J) {
    $h = @{}
    if ($null -eq $J) { return $h }
    foreach ($p in @($J.PSObject.Properties)) { $v = $p.Value; $h[$p.Name] = @($v) }
    return $h
}
function Read-HMSbHealthStore([string]$Path) {
    $s = Read-HMSbJsonState $Path
    if ($s.State -eq 'Corrupt' -and -not $script:SbCorruptSeen.ContainsKey($Path)) {
        $script:SbCorruptSeen[$Path] = $true
        Add-HMSbStateNote "Zustandsdatei $Path ist beschaedigt ($($s.Error)) - sie wird bei der naechsten Messung beiseitegelegt (Name mit Datum) und neu begonnen"
    }
    if ($s.State -ne 'Ok') { return @{} }
    return (ConvertTo-HMSbHealthTable $s.Data)
}
function Add-HMSbHealthStore([string]$Path, [string]$Label, $H) {
    if (-not $Path -or -not "$Label".Trim() -or -not $H) { return }
    $store = ConvertTo-HMSbHealthTable (Read-HMSbJsonForWrite $Path)
    $list = @(@($store[$Label]) | Where-Object { $_ })
    $list = @($list + @($H) | Select-Object -Last 30)
    $store[$Label] = $list
    $o = [ordered]@{}; foreach ($k in @($store.Keys | Sort-Object)) { $o[$k] = @($store[$k]) }
    Write-HMSbJsonFile $Path ([pscustomobject]$o | ConvertTo-Json -Depth 6)
}
# Letzte Messung + Bewertung je Bezeichnung (fuer Anzeige): @{ Label = @{ Last; Verdict } }
function Get-HMSbHealthSummary([hashtable]$Store) {
    $out = @{}
    foreach ($k in @($Store.Keys)) {
        $l = @(@($Store[$k]) | Where-Object { $_ })
        if (-not $l.Count) { continue }
        $last = $l[$l.Count - 1]
        $prev = if ($l.Count -ge 2) { $l[$l.Count - 2] } else { $null }
        $out[$k] = [pscustomobject]@{ Last = $last; Verdict = (Get-HMSbHealthVerdict $last $prev) }
    }
    return $out
}

# USB-Platte neu einrichten: ALLE Daten loeschen, GPT, NTFS 64K, Bezeichnung
# -ExpectId: Merkmale aus der angezeigten Liste (Get-HMSbDiskList). Direkt vor dem Loeschen wird erneut geprueft, dass unter der
# Nummer noch genau diese Platte steckt und keine VM-Dateien auf ihr liegen - sonst Abbruch.
function Initialize-HMSbDisk([int]$Number, [string]$Label, [string]$Profile = '', [string]$ExpectId = '') {
    if ($Label -notmatch '^[A-Za-z0-9_\-]{1,32}$') { throw "Ungueltige Bezeichnung '$Label' (max. 32 Zeichen: A-Z, 0-9, - und _)" }
    if (-not "$ExpectId".Trim()) { throw 'Platte nicht eindeutig bestimmt (Merkmale fehlen) - abgebrochen' }
    $check = {
        $x = Get-Disk -Number $Number -ErrorAction Stop
        if ($x.IsBoot -or $x.IsSystem) { throw "Datentraeger $Number ist System-/Startdatentraeger - abgebrochen" }
        if ("$($x.BusType)" -notmatch '^(USB|7)$') { throw "Datentraeger $Number ist kein USB-Datentraeger ($($x.BusType)) - abgebrochen" }
        if ((Get-HMSbDiskIdentity $x) -ne $ExpectId) { throw "Unter Nummer $Number steckt inzwischen eine andere Platte ($("$($x.FriendlyName)".Trim()), SN $("$($x.SerialNumber)".Trim())) - abgebrochen, nichts geloescht. Liste neu oeffnen." }
        if (@(Get-HMSbVmDiskNumbers) -contains $Number) { throw "Auf Datentraeger $Number liegen Dateien von Hyper-V-VMs - abgebrochen, nichts geloescht" }
        return $x
    }
    $d = & $check
    if ($d.IsOffline) { Set-Disk -Number $Number -IsOffline $false -ErrorAction Stop }
    if ($d.IsReadOnly) { Set-Disk -Number $Number -IsReadOnly $false -ErrorAction Stop }
    # nach dem Online-Schalten sind Volumes sichtbar: unmittelbar vor dem Loeschen nochmals pruefen (Platte + VM-Dateien)
    $d = & $check
    if ((ConvertTo-HMSbPartStyle $d.PartitionStyle) -ne 'RAW') { Clear-Disk -Number $Number -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop }
    $d = Get-Disk -Number $Number -ErrorAction Stop
    if ((ConvertTo-HMSbPartStyle $d.PartitionStyle) -eq 'RAW') { Initialize-Disk -Number $Number -PartitionStyle GPT -ErrorAction Stop }
    $p = New-Partition -DiskNumber $Number -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
    $v = $p | Format-Volume -FileSystem NTFS -NewFileSystemLabel $Label -AllocationUnitSize 65536 -Confirm:$false -Force -ErrorAction Stop
    $p = Get-Partition -DiskNumber $Number -PartitionNumber $p.PartitionNumber -ErrorAction Stop
    $L = "$($p.DriveLetter)"
    if ($L) {
        try {
            $dir = "${L}:\$($script:SbDirName)"
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            [pscustomobject]@{ Label = $Label; Profile = $Profile; Created = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Host = $env:COMPUTERNAME; Model = "$($d.FriendlyName)".Trim(); Serial = "$($d.SerialNumber)".Trim() } |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'disk.json') -Encoding UTF8
        } catch { }
    }
    return [pscustomobject]@{ Letter = $L; Label = $Label; SizeBytes = [long]$v.Size }
}

# Vorhandene USB-Platte UEBERNEHMEN (nichts loeschen): groesstes NTFS/ReFS-Volume mit Laufwerksbuchstaben, Belegung, Ordner,
# Konflikte: Windows-Sicherung dieses Hosts schon auf der Platte (gleicher Ordnername!), frueher von HUMig anders benannt
function Get-HMSbDiskVolumeInfo([int]$Number) {
    $d = Get-Disk -Number $Number -ErrorAction Stop
    if ($d.IsBoot -or $d.IsSystem) { throw "Datentraeger $Number ist System-/Startdatentraeger" }
    if ("$($d.BusType)" -notmatch '^(USB|7)$') { throw "Datentraeger $Number ist kein USB-Datentraeger ($($d.BusType))" }
    if ($d.IsOffline) { throw "Datentraeger $Number ist offline - zuerst online schalten (Aktualisieren)" }
    $vols = @(foreach ($p in @(Get-Partition -DiskNumber $Number -ErrorAction Stop)) {
            if (-not $p.DriveLetter) { continue }
            try { $v = $p | Get-Volume -ErrorAction Stop; if ($v) { $v } } catch { }
        })
    $ok = @($vols | Where-Object { "$($_.FileSystem)" -match '^(NTFS|ReFS)$' } | Sort-Object Size -Descending)
    if (-not $ok.Count) { throw "Datentraeger $Number hat kein NTFS/ReFS-Volume mit Laufwerksbuchstaben ($(@($vols | ForEach-Object { "$($_.DriveLetter): $($_.FileSystem)" }) -join ', ')) - dann nur 'Einrichten' (loescht alles)" }
    $v = $ok[0]
    $L = "$($v.DriveLetter)".ToUpper()
    $dirs = @(Get-ChildItem -LiteralPath "${L}:\" -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin @('System Volume Information', '$RECYCLE.BIN') } | Sort-Object Name | ForEach-Object { $_.Name })
    $wb = @(Get-ChildItem -LiteralPath "${L}:\WindowsImageBackup" -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    $prev = $null
    try { $prev = Get-Content -LiteralPath "${L}:\$($script:SbDirName)\disk.json" -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json } catch { }
    return [pscustomobject]@{
        Number = $Number; Letter = $L; Label = "$($v.FileSystemLabel)"; FileSystem = "$($v.FileSystem)"; SizeBytes = [long]$v.Size; FreeBytes = [long]$v.SizeRemaining
        Folders = $dirs; OtherVolumes = [math]::Max(0, $vols.Count - 1); Model = "$($d.FriendlyName)".Trim(); Serial = "$($d.SerialNumber)".Trim()
        WbHosts = $wb; WbThisHost = ($wb -contains "$env:COMPUTERNAME"); Host = "$env:COMPUTERNAME"
        PrevLabel = $(if ($prev) { "$($prev.Label)" } else { '' }); PrevProfile = $(if ($prev) { "$($prev.Profile)" } else { '' }); PrevHost = $(if ($prev) { "$($prev.Host)" } else { '' })
    }
}
# Bezeichnung schon an einem anderen angeschlossenen Laufwerk vergeben?
function Test-HMSbLabelInUse([string]$Label, [string]$ExceptLetter) {
    return @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { "$($_.FileSystemLabel)" -ieq $Label -and "$($_.DriveLetter)" -ine $ExceptLetter } | ForEach-Object { "$(if ($_.DriveLetter) { "$($_.DriveLetter):" } else { '(ohne Buchstabe)' })" })
}
# Nur die Bezeichnung des Volumes aendern + Kennzeichnung im Ordner HUMig-ServerBackup (Daten bleiben unveraendert)
function Rename-HMSbDiskVolume([int]$Number, [string]$Letter, [string]$Label, [string]$Profile = '') {
    if ($Label -notmatch '^[A-Za-z0-9_\-]{1,32}$') { throw "Ungueltige Bezeichnung '$Label' (max. 32 Zeichen: A-Z, 0-9, - und _)" }
    $i = Get-HMSbDiskVolumeInfo $Number
    if ($i.Letter -ne "$Letter".ToUpper()) { throw "Laufwerk ${Letter}: gehoert nicht (mehr) zu Datentraeger $Number - Liste neu oeffnen" }
    $dup = @(Test-HMSbLabelInUse $Label $i.Letter)
    if ($dup.Count) { throw "Bezeichnung '$Label' hat schon $($dup -join ', ') - andere Bezeichnung waehlen" }
    $old = $i.Label
    Set-Volume -DriveLetter $i.Letter -NewFileSystemLabel $Label -ErrorAction Stop
    try {
        $dir = "$($i.Letter):\$($script:SbDirName)"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        [pscustomobject]@{ Label = $Label; Profile = $Profile; Created = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Host = $env:COMPUTERNAME; Model = $i.Model; Serial = $i.Serial; Shared = $true; OldLabel = $old; Note = 'uebernommen ohne Formatieren - andere Daten auf der Platte bleiben unveraendert' } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'disk.json') -Encoding UTF8
    } catch { }
    return [pscustomobject]@{ Letter = $i.Letter; Label = $Label; OldLabel = $old; FreeBytes = $i.FreeBytes; SizeBytes = $i.SizeBytes }
}

# Lebenszeichen bei langen wbadmin-Laeufen: Abstand in Minuten, belegter Platz auf der Zielplatte, Text der Logzeile
$script:HMSbAliveMinutes = 30
function Get-HMSbDriveUsedBytes([string]$Drive) {
    try { $d = New-Object System.IO.DriveInfo($Drive); if ($d.IsReady) { return [long]($d.TotalSize - $d.TotalFreeSpace) } } catch { }
    return $null
}
function Format-HMSbAliveLine {
    param([string]$Phase = '', [TimeSpan]$Elapsed, [string]$PctText = '', $UsedStart = $null, $UsedNow = $null)
    $t = "laeuft noch$(if ($Phase) { " ($Phase)" }) - seit $(Format-HMDuration $Elapsed)"
    if ($PctText) { $t += ", zuletzt gemeldet $PctText" }
    if ($null -ne $UsedStart -and $null -ne $UsedNow -and [long]$UsedNow -gt [long]$UsedStart) { $t += (', ca. {0:N1} GB auf die Platte geschrieben' -f (([long]$UsedNow - [long]$UsedStart) / 1GB)) }
    return $t
}

function Get-HMSbTaskStarts($Task, [datetime]$From, [datetime]$To) {
    $out = @()
    foreach ($t in @($Task.Triggers)) {
        if (-not $t) { continue }
        if ($t.PSObject.Properties['Enabled'] -and $t.Enabled -eq $false) { continue }
        $sb = $null; try { if ("$($t.StartBoundary)") { $sb = [datetime]"$($t.StartBoundary)" } } catch { }
        if (-not $sb) { continue }
        $eb = $null; try { if ($t.PSObject.Properties['EndBoundary'] -and "$($t.EndBoundary)") { $eb = [datetime]"$($t.EndBoundary)" } } catch { }
        # Wiederholung (z.B. alle 4 h fuer 1 Tag): Starts innerhalb der Dauer mitzaehlen (Codepruefung B6)
        $rep = $null; $repDur = $null
        try {
            if ($t.PSObject.Properties['Repetition'] -and $t.Repetition -and "$($t.Repetition.Interval)") {
                $rep = [System.Xml.XmlConvert]::ToTimeSpan("$($t.Repetition.Interval)")
                $repDur = if ("$($t.Repetition.Duration)") { [System.Xml.XmlConvert]::ToTimeSpan("$($t.Repetition.Duration)") } else { [TimeSpan]::FromDays(1) }
            }
        } catch { $rep = $null }
        # Lauf, der vor From startet, aber mit Wiederholungen hineinreicht, beruecksichtigen
        $from0 = if ($rep) { $From - $repDur } else { $From }
        $base = @()
        $cls = "$($t.CimClass.CimClassName)"
        if ($cls -like '*DailyTrigger') {
            $iv = 1; try { $iv = [Math]::Max(1, [int]$t.DaysInterval) } catch { }
            $d = $sb; $n = 0
            while ($d -lt $from0 -and $n -lt 100000) { $d = $d.AddDays($iv); $n++ }
            while ($d -le $To) { $base += $d; $d = $d.AddDays($iv) }
        } elseif ($cls -like '*WeeklyTrigger') {
            $mask = 0; try { $mask = [int]$t.DaysOfWeek } catch { }
            $wi = 1; try { if ($t.PSObject.Properties['WeeksInterval']) { $wi = [Math]::Max(1, [int]$t.WeeksInterval) } } catch { }
            $wk0 = $sb.Date.AddDays(-(([int]$sb.DayOfWeek + 6) % 7))   # Montag der Startwoche
            for ($d = $from0.Date; $d -le $To; $d = $d.AddDays(1)) {
                if (-not ($mask -band (1 -shl [int]$d.DayOfWeek))) { continue }
                $wk = $d.AddDays(-(([int]$d.DayOfWeek + 6) % 7))
                if ($wi -gt 1 -and ([int][Math]::Floor(($wk - $wk0).TotalDays / 7) % $wi) -ne 0) { continue }
                $x = $d.Add($sb.TimeOfDay); if ($x -ge $sb) { $base += $x }
            }
        } elseif ($cls -like '*TimeTrigger') { $base += $sb }
        foreach ($b in $base) {
            $times = @($b)
            if ($rep -and $rep.TotalMinutes -ge 1) { $k = $b.Add($rep); while ($k -lt $b.Add($repDur) -and $times.Count -lt 1000) { $times += $k; $k = $k.Add($rep) } }
            foreach ($x in $times) { if ($x -ge $From -and $x -le $To -and (-not $eb -or $x -le $eb)) { $out += $x } }
        }
    }
    return $out
}
function Get-HMSbTriggerText($Task) {
    $days = @('So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa')
    $parts = foreach ($t in @($Task.Triggers)) {
        if (-not $t) { continue }
        $cls = "$($t.CimClass.CimClassName)"
        $tm = ''; try { $tm = ([datetime]"$($t.StartBoundary)").ToString('HH:mm') } catch { }
        if ($cls -like '*DailyTrigger') { "taeglich $tm" }
        elseif ($cls -like '*WeeklyTrigger') { $m = 0; try { $m = [int]$t.DaysOfWeek } catch { }; "$((@(0..6 | Where-Object { $m -band (1 -shl $_) } | ForEach-Object { $days[$_] })) -join ',') $tm" }
        elseif ($cls -like '*TimeTrigger') { "einmalig $(try { ([datetime]"$($t.StartBoundary)").ToString('dd.MM.yyyy HH:mm') } catch { '' })" }
        elseif ($cls -like '*LogonTrigger') { 'bei Anmeldung' }
        elseif ($cls -like '*BootTrigger') { 'beim Start' }
        elseif ($cls -like '*IdleTrigger') { 'im Leerlauf' }
        else { ($cls -replace '^MSFT_Task', '' -replace 'Trigger$', '') }
    }
    return (@($parts) -join ' | ')
}
# Passende Aufgaben (ohne die Zeitplaene des eigenen Profils). $Plan (optional): geplanter Lauf -> Ueberschneidung pruefen
# ----------------------------------------------------------------------------
# Vorab-Pruefungen gegen Stoerungen von aussen (Praxis R770: iPACK-Wochenendsicherung mit eigener Schattenkopie von D:)
#   Sperrzeit im Profil, andere geplante Sicherungen im erwarteten Laufzeitraum, eingebundene fremde Schattenkopien,
#   Schattenkopie-Speicher eines Quelllaufwerks auf einer USB-/Wechselplatte
# ----------------------------------------------------------------------------
if (-not $script:SbTaskPath) { $script:SbTaskPath = '\HUMig\' }
if (-not $script:SbConflictDefault) { $script:SbConflictDefault = @('backup', 'sicherung', 'wbadmin', 'veeam', 'acronis', '-RegIdleBackup') }
$script:SbDayMap = @{ 'MO' = 1; 'DI' = 2; 'MI' = 3; 'DO' = 4; 'FR' = 5; 'SA' = 6; 'SO' = 0 }
$script:SbDayName = @('So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa')
# Sperrzeit-Text -> Fenster. Format je Fenster: "Sa 23:45 - So 18:00 Notiz" oder "taeglich 22:00 - 06:00 Notiz"; mehrere mit ; trennen
# Rueckgabe: Windows (Liste mit FromDay/FromMin/ToDay/ToMin/Note/Text; Day = DayOfWeek 0=So, -1 = taeglich), Error (Text oder '')
function ConvertFrom-HMSbBlockText([string]$Text) {
    $win = New-Object System.Collections.Generic.List[object]
    foreach ($part in @("$Text" -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $m = [regex]::Match($part, '^(?i)(mo|di|mi|do|fr|sa|so|taeglich|t(?:ä)glich|tgl\.?)\s+(\d{1,2}):(\d{2})\s*-\s*(?:(mo|di|mi|do|fr|sa|so)\s+)?(\d{1,2}):(\d{2})\s*(.*)$')
        if (-not $m.Success) { return [pscustomobject]@{ Windows = @(); Error = "'$part' nicht verstanden - Beispiel: Sa 23:45 - So 18:00 iPACK-Sicherung (oder: taeglich 22:00 - 06:00)" } }
        $h1 = [int]$m.Groups[2].Value; $n1 = [int]$m.Groups[3].Value; $h2 = [int]$m.Groups[5].Value; $n2 = [int]$m.Groups[6].Value
        if ($h1 -gt 23 -or $h2 -gt 24 -or $n1 -gt 59 -or $n2 -gt 59 -or ($h2 -eq 24 -and $n2 -ne 0)) { return [pscustomobject]@{ Windows = @(); Error = "'$part': ungueltige Uhrzeit" } }
        $d1 = $m.Groups[1].Value.ToUpper()
        $daily = ($d1 -notin @('MO', 'DI', 'MI', 'DO', 'FR', 'SA', 'SO'))
        if ($daily -and $m.Groups[4].Success) { return [pscustomobject]@{ Windows = @(); Error = "'$part': bei taeglich nur Uhrzeiten angeben (z.B. taeglich 22:00 - 06:00)" } }
        $fd = if ($daily) { -1 } else { $script:SbDayMap[$d1] }
        $td = if ($daily) { -1 } elseif ($m.Groups[4].Success) { $script:SbDayMap[$m.Groups[4].Value.ToUpper()] } elseif (($h2 * 60 + $n2) -le ($h1 * 60 + $n1)) { ($fd + 1) % 7 } else { $fd }   # "Sa 22:00 - 06:00" = bis So 06:00 (Codepruefung B2)
        $win.Add([pscustomobject]@{ FromDay = $fd; FromMin = $h1 * 60 + $n1; ToDay = $td; ToMin = $h2 * 60 + $n2; Note = $m.Groups[7].Value.Trim(); Text = $part })
    }
    return [pscustomobject]@{ Windows = $win.ToArray(); Error = '' }
}
# Zeitpunkt fuer Meldungen, Wochentag deutsch unabhaengig von der Sprache des Kontos (SYSTEM kann en-US sein)
function Format-HMSbWhen([datetime]$T) { return "$($script:SbDayName[[int]$T.DayOfWeek]) $($T.ToString('dd.MM. HH:mm'))" }
# Text eines Fensters fuer Meldungen
function Format-HMSbBlockWindow($W) {
    if (-not $W) { return '' }
    $t = { param($m) '{0:00}:{1:00}' -f [Math]::Floor($m / 60), ($m % 60) }
    $s = if ($W.FromDay -lt 0) { "taeglich $(& $t $W.FromMin) - $(& $t $W.ToMin)" } else { "$($script:SbDayName[$W.FromDay]) $(& $t $W.FromMin) - $($script:SbDayName[$W.ToDay]) $(& $t $W.ToMin)" }
    return "$s$(if ($W.Note) { " ($($W.Note))" })"
}
# Erstes Sperrfenster, das sich mit [Start, End] ueberschneidet: @{ From; To; Window } oder $null
function Get-HMSbBlockOverlap($Windows, [datetime]$Start, [datetime]$End) {
    $best = $null
    foreach ($w in @($Windows | Where-Object { $_ })) {
        for ($d = $Start.Date.AddDays(-7); $d -le $End.Date.AddDays(1); $d = $d.AddDays(1)) {
            if ($w.FromDay -ge 0 -and [int]$d.DayOfWeek -ne [int]$w.FromDay) { continue }
            $f = $d.AddMinutes($w.FromMin)
            if ($w.FromDay -lt 0) { $len = ($w.ToMin - $w.FromMin); if ($len -le 0) { $len += 1440 } }
            else { $len = (([int]$w.ToDay - [int]$w.FromDay + 7) % 7) * 1440 + $w.ToMin - $w.FromMin; if ($len -le 0) { $len += 7 * 1440 } }
            $t = $f.AddMinutes($len)
            if ($f -lt $End -and $t -gt $Start -and (-not $best -or $f -lt $best.From)) { $best = [pscustomobject]@{ From = $f; To = $t; Window = $w } }
        }
    }
    return $best
}
# Erwartete Dauer (Minuten), vorsichtig (Codepruefung B1/B7): groesster Wert aus
#   - Dauer der letzten 5 Laeufe des Profils, AUCH fehlgeschlagener (ein abgebrochener 41-h-Lauf zeigt, wie lange es dauern kann)
#   - Groesse / langsamstes gemessenes Tempo der letzten 5 Laeufe (neue Platte = Vollsicherung)
# ohne Verlauf: Groesse / 30 MB/s, ohne Groesse: 6 h
function Get-HMSbEstimateMinutes($History, [string]$ProfileName, [long]$SizeBytes = 0) {
    # abgebrochene Laeufe (Neustart, Absturz) zaehlen nicht: ihre Dauer ist die Zeit bis zur Erkennung, nicht die Laufzeit
    $runs = @(@($History) | Where-Object { $_ -and "$($_.Profile)" -eq $ProfileName -and [double]"0$($_.Minutes)" -gt 0 -and $_.Aborted -ne $true } | Sort-Object { "$($_.Date)" } | Select-Object -Last 5)
    $cand = @()
    if ($runs.Count) { $cand += [double](@($runs | ForEach-Object { [double]$_.Minutes } | Measure-Object -Maximum).Maximum) }
    $rates = @($runs | ForEach-Object { [double]"0$($_.MBs)" } | Where-Object { $_ -gt 0 })
    if ($SizeBytes -gt 0) {
        $mbs = if ($rates.Count) { [double](@($rates | Measure-Object -Minimum).Minimum) } else { 30.0 }
        $cand += [Math]::Round($SizeBytes / 1MB / $mbs / 60, 0)
    }
    if (-not $cand.Count) { return 360.0 }
    return [Math]::Max(30.0, [double](@($cand | Measure-Object -Maximum).Maximum))
}
# Laufwerksbuchstaben der Quellen: Dateien/Ordner der VMs + gewaehlte Laufwerke (ohne Ziel)
function Get-HMSbSourceLetters($VmInfos, [string[]]$Volumes, [string]$Target = '', [switch]$HostSystem) {
    $l = New-Object System.Collections.Generic.List[string]
    foreach ($v in @($VmInfos | Where-Object { $_ })) { foreach ($p in @(@($v.Paths) + @($v.VmPath) + @($v.ConfigPath))) { if ("$p" -match '^([A-Za-z]):') { $x = $Matches[1].ToUpper(); if (-not $l.Contains($x)) { $l.Add($x) } } } }
    foreach ($p in @($Volumes)) { if ("$p" -match '^([A-Za-z])') { $x = $Matches[1].ToUpper(); if (-not $l.Contains($x)) { $l.Add($x) } } }
    if ($HostSystem -and "$env:SystemDrive" -match '^([A-Za-z])') { $x = $Matches[1].ToUpper(); if (-not $l.Contains($x)) { $l.Add($x) } }
    $tg = "$Target".TrimEnd(':', '\').ToUpper()
    return @($l | Where-Object { $_ -ne $tg })
}
# Schattenkopien der Quelllaufwerke: (a) als Laufwerk/Ordner eingebunden = eine andere Sicherung liest gerade daraus,
# (b) Schattenkopie-Speicher auf einer USB-/Wechselplatte = faellt die Platte weg oder ist sie ueberlastet, verschwindet die Schattenkopie
# Daten fuer Tests uebergebbar (sonst vom System gelesen). Rueckgabe: Liste @{ Kind = 'Exposed'|'UsbDiff'; Letter; Text }
function Get-HMSbShadowRisks([string[]]$Letters, $Volumes = $null, $Copies = $null, $Storages = $null, [scriptblock]$DiskInfo = $null) {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not @($Letters).Count) { return @() }
    try {
        if ($null -eq $Volumes) { $Volumes = @(Get-CimInstance Win32_Volume -ErrorAction Stop | Where-Object { $_.DriveLetter }) }
        if ($null -eq $Copies) { $Copies = @(Get-CimInstance Win32_ShadowCopy -ErrorAction Stop) }
        if ($null -eq $Storages) { $Storages = @(Get-CimInstance Win32_ShadowStorage -ErrorAction Stop) }
    } catch { return @([pscustomobject]@{ Kind = 'NotChecked'; Letter = ''; Text = "Schattenkopien der Quelllaufwerke nicht pruefbar: $($_.Exception.Message)" }) }
    if (-not $DiskInfo) { $DiskInfo = { param($L) try { $dk = Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop; $vo = Get-Volume -DriveLetter $L -ErrorAction SilentlyContinue; [pscustomobject]@{ Bus = "$($dk.BusType)"; Removable = ("$($vo.DriveType)" -eq 'Removable'); Label = "$($vo.FileSystemLabel)"; Name = "$($dk.FriendlyName)" } } catch { $null } } }
    $byId = @{}; foreach ($v in @($Volumes)) { if ($v.DeviceID) { $byId["$($v.DeviceID)"] = "$($v.DriveLetter)".TrimEnd(':').ToUpper() } }
    foreach ($L in @($Letters | ForEach-Object { "$_".TrimEnd(':', '\').ToUpper() } | Select-Object -Unique)) {
        $vol = @($Volumes | Where-Object { "$($_.DriveLetter)".TrimEnd(':').ToUpper() -eq $L })[0]
        if (-not $vol) { continue }
        foreach ($c in @($Copies | Where-Object { "$($_.VolumeName)" -eq "$($vol.DeviceID)" -and ("$($_.ExposedName)".Trim() -or "$($_.ExposedPath)".Trim()) })) {
            $ct = ''; try { if ($c.InstallDate) { $ct = ([datetime]$c.InstallDate).ToString('dd.MM. HH:mm') } } catch { }
            $out.Add([pscustomobject]@{ Kind = 'Exposed'; Letter = $L; Text = "Eine Schattenkopie von ${L}: ist als $(("$($c.ExposedName)".Trim(), "$($c.ExposedPath)".Trim() | Where-Object { $_ } | Select-Object -First 1).TrimEnd('\')) eingebunden$(if ($ct) { " (erstellt $ct)" }) - vermutlich liest gerade eine andere Sicherung daraus. Laufen beide gleichzeitig, kann eine die Schattenkopie der anderen verwerfen (Fehler 'Geraet nicht bereit')." })
        }
        foreach ($s in @($Storages | Where-Object { "$($_.Volume.DeviceID)" -eq "$($vol.DeviceID)" })) {
            $dl = $byId["$($s.DiffVolume.DeviceID)"]
            if (-not $dl -or $dl -eq $L) { continue }
            $di = & $DiskInfo $dl
            if (-not $di) { $out.Add([pscustomobject]@{ Kind = 'NotChecked'; Letter = $L; Text = "Der Schattenkopie-Speicher von ${L}: liegt auf ${dl}: - Art der Platte nicht feststellbar." }); continue }
            if ($di -and ("$($di.Bus)" -eq 'USB' -or $di.Removable)) {
                $out.Add([pscustomobject]@{ Kind = 'UsbDiff'; Letter = $L; Text = "Der Schattenkopie-Speicher von ${L}: liegt auf ${dl}: - einer USB-/Wechselplatte$(if ($di.Label) { " ('$($di.Label)')" }). Waehrend der Sicherung muss jede Aenderung auf ${L}: dorthin geschrieben werden; ist die Platte langsam, ueberlastet (z.B. von einer anderen Sicherung beschrieben) oder kurz weg, verschwindet die Schattenkopie und die Sicherung bricht ab. Diese Zuordnung hat ein anderes Programm angelegt - nur nach Ruecksprache aendern." })
            }
        }
    }
    return $out.ToArray()
}
# Andere geplante Sicherungsaufgaben (Suchwoerter wie Zeitplan-Pruefung), die im Zeitraum [From, To] starten - ohne HUMig-Aufgaben
function Find-HMSbForeignBackups([datetime]$From, [datetime]$To, [string[]]$Words = $null, $Tasks = $null) {
    if (-not $Words -or -not @($Words).Count) { $Words = $script:SbConflictDefault }
    $inc = @($Words | Where-Object { $_ -notlike '-*' }); $exc = @($Words | Where-Object { $_ -like '-*' } | ForEach-Object { $_.Substring(1) } | Where-Object { $_ })
    if ($null -eq $Tasks) { $Tasks = @(Get-ScheduledTask -ErrorAction Stop) }   # Fehler -> Aufrufer meldet "nicht pruefbar" (Codepruefung B5)
    $out = @()
    foreach ($t in @($Tasks | Where-Object { $_ })) {
        if ("$($t.TaskPath)" -eq $script:SbTaskPath) { continue }
        if ("$($t.State)" -eq 'Disabled') { continue }
        $acts = (@($t.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join ' ; '
        $txt = "$($t.TaskPath)$($t.TaskName) $($t.Description) $acts"
        $esc = { param($w) [System.Management.Automation.WildcardPattern]::Escape("$w") }
        if (-not @($inc | Where-Object { $txt -like "*$(& $esc $_)*" }).Count -or @($exc | Where-Object { $txt -like "*$(& $esc $_)*" }).Count) { continue }
        $st = @(Get-HMSbTaskStarts $t $From $To | Sort-Object)
        if ($st.Count) { $out += [pscustomobject]@{ Task = "$($t.TaskPath)$($t.TaskName)"; Start = $st[0]; Trigger = (Get-HMSbTriggerText $t); Action = $acts; Unknown = $false } }
        elseif (@($t.Triggers | Where-Object { $_ -and "$($_.CimClass.CimClassName)" -notmatch 'Daily|Weekly|TimeTrigger' -and -not ($_.PSObject.Properties['Enabled'] -and $_.Enabled -eq $false) }).Count) {
            $out += [pscustomobject]@{ Task = "$($t.TaskPath)$($t.TaskName)"; Start = $null; Trigger = (Get-HMSbTriggerText $t); Action = $acts; Unknown = $true }
        }
    }
    return @(@($out | Where-Object { -not $_.Unknown } | Sort-Object Start) + @($out | Where-Object { $_.Unknown }))
}
# Alle Vorab-Hinweise fuer einen Lauf ab $Start: Liste @{ Lvl; Kind; Text; Fix }
function Get-HMSbPreflight($ProfileData, $VmInfos, [string[]]$Volumes, [string]$Target, [datetime]$Start, [double]$Minutes, [string[]]$Words = $null, [switch]$HostSystem, [hashtable]$Timing = $null) {
    $out = New-Object System.Collections.Generic.List[object]
    $swPf = [System.Diagnostics.Stopwatch]::StartNew()   # nur fuer die Zeitmessung ($Timing: Teilpruefung -> Sekunden), aendert nichts am Ergebnis
    $end =$Start.AddMinutes([Math]::Max(30, $Minutes))
    $endTxt = (Format-HMSbWhen $end)
    if ($ProfileData -and "$($ProfileData.BlockText)".Trim()) {
        $bw = ConvertFrom-HMSbBlockText "$($ProfileData.BlockText)"
        if ($bw.Error) { $out.Add([pscustomobject]@{ Lvl = 'Warning'; Kind = 'Block'; Text = "Sperrzeit im Profil nicht lesbar: $($bw.Error)"; Fix = 'Profil > Bearbeiten ... > Sperrzeit korrigieren' }) }
        else {
            $ov = Get-HMSbBlockOverlap $bw.Windows $Start $end
            if ($ov) {
                $inNow = ($ov.From -le $Start)
                $out.Add([pscustomobject]@{ Lvl = 'Warning'; Kind = 'Block'; Text = $(if ($inNow) { "Der Start liegt IN der Sperrzeit $(Format-HMSbBlockWindow $ov.Window) (bis $((Format-HMSbWhen $ov.To)))." } else { "Der Lauf ragt voraussichtlich in die Sperrzeit $(Format-HMSbBlockWindow $ov.Window): Beginn $((Format-HMSbWhen $ov.From)), erwartetes Ende des Laufs $endTxt (Dauer nach bisherigen Laeufen ca. $(Format-HMDuration $Minutes))." }); Fix = 'Spaeter bzw. frueher starten, so dass der Lauf vor der Sperrzeit fertig ist - oder die Platte schneller anschliessen (USB 3), damit der Lauf kuerzer wird.' })
            }
        }
    }
    try {
        foreach ($f in @(Find-HMSbForeignBackups $Start $end $Words)) {
            if ($f.Unknown) { $out.Add([pscustomobject]@{ Lvl = 'Info'; Kind = 'Task'; Text = "Die Aufgabe '$($f.Task)' ($($f.Trigger)) sieht nach einer Sicherung aus, ihr Zeitpunkt ist aber nicht auswertbar."; Fix = 'Ausloeser in der Aufgabenplanung pruefen.' }); continue }
            $out.Add([pscustomobject]@{ Lvl = 'Warning'; Kind = 'Task'; Text = "Die geplante Aufgabe '$($f.Task)' ($($f.Trigger)) startet $(Format-HMSbWhen $f.Start) - waehrend dieses Laufs (erwartetes Ende $endTxt). Zwei Sicherungen gleichzeitig bremsen sich und koennen sich gegenseitig die Schattenkopie verwerfen."; Fix = "Lauf so legen, dass er vor dem Start der anderen Sicherung fertig ist (Sperrzeit im Profil eintragen), oder die andere Sicherung verschieben. Aufruf: $($f.Action)" })
        }
    } catch { $out.Add([pscustomobject]@{ Lvl = 'Info'; Kind = 'NotChecked'; Text = "Andere geplante Sicherungen nicht pruefbar: $($_.Exception.Message)"; Fix = 'Zeitplan-Pruefung von Hand ansehen.' }) }
    if ($Timing) { $Timing['Aufgabenplanung'] = $swPf.Elapsed.TotalSeconds; $swPf.Restart() }
    try {
        foreach ($r in @(Get-HMSbShadowRisks (Get-HMSbSourceLetters $VmInfos $Volumes $Target -HostSystem:$HostSystem))) {
            $lv = switch ($r.Kind) { 'Exposed' { 'Warning' } default { 'Info' } }
            $fx = switch ($r.Kind) { 'Exposed' { 'Warten, bis die andere Sicherung fertig ist, dann starten.' } 'UsbDiff' { 'Sicherung nicht gleichzeitig mit Laeufen auf diese Platte legen (Sperrzeit im Profil). Zuordnung pruefen: vssadmin list shadowstorage.' } default { 'Von Hand pruefen: vssadmin list shadowstorage / vssadmin list shadows' } }
            $out.Add([pscustomobject]@{ Lvl = $lv; Kind = $r.Kind; Text = $r.Text; Fix = $fx })
        }
    } catch { $out.Add([pscustomobject]@{ Lvl = 'Info'; Kind = 'NotChecked'; Text = "Schattenkopien der Quelllaufwerke nicht pruefbar: $($_.Exception.Message)"; Fix = 'vssadmin list shadowstorage von Hand pruefen.' }) }
    if ($Timing) { $Timing['Schattenkopien'] = $swPf.Elapsed.TotalSeconds; $swPf.Restart() }
    # VMs und Host-System im selben Lauf: Dateien gewaehlter VMs auf dem Laufwerk der Host-Sicherung (nur Warnung, keine Sperre)
    if ($HostSystem -and @($VmInfos | Where-Object { $_ }).Count) {
        try {
            $ho = @(Get-HMSbHostSysOverlap $VmInfos)
            if ($ho.Count) { $out.Add([pscustomobject]@{ Lvl = 'Warning'; Kind = 'HostVolume'; Text = (Format-HMSbHostSysOverlap $ho); Short = (Format-HMSbHostSysOverlap $ho -Short); Fix = 'Speicher der VM (Konfiguration, Pruefpunkte, Festplatten) im Hyper-V-Manager (Verschieben) oder mit Move-VMStorage auf ein anderes Laufwerk verlegen, danach neu sichern - oder VMs und Host-System in getrennten Laeufen auf getrennte Platten sichern.' }) }
        } catch { $out.Add([pscustomobject]@{ Lvl = 'Info'; Kind = 'NotChecked'; Text = "VM-Dateien auf dem Laufwerk der Host-Sicherung nicht pruefbar: $($_.Exception.Message)"; Fix = 'Pfade der VMs im Hyper-V-Manager von Hand ansehen.' }) }
    }
    return $out.ToArray()
}

# Ergebnis je VM aus der wbadmin-Ausgabe (Zusammenfassung am Ende): Ok = gesichert, Failed = Fehler, Unknown = nicht gefunden.
# Zeilen z.B. '"VM-iPData (Online)" wurde erfolgreich gesichert.' / 'Fehler beim Sichern von "VM-iPWeb (Online)".' (englisch analog).
function Get-HMSbVmResults([string[]]$Lines, [string[]]$Vms) {
    # nur eindeutige Ergebniszeilen der Zusammenfassung (Fortschritt "werden kopiert ... %" zaehlt nicht); deutsch und englisch
    $okPat = '(?i)wurde erfolgreich gesichert|erfolgreich gesichert\.|successfully backed up|backup of .+ (completed|succeeded) successfully|was backed up successfully'
    $badPat = '(?i)fehler beim sichern von|konnte nicht gesichert werden|sicherung .+ fehlgeschlagen|failed to back up|backup of .+ failed|could not be backed up|error backing up'
    $state = @{}
    foreach ($l in @($Lines)) {
        $t = "$l"
        if ($t -match '(?i)\d+\s?%') { continue }
        $isBad = ($t -match $badPat); $isOk = (-not $isBad -and $t -match $okPat)
        if (-not $isBad -and -not $isOk) { continue }
        foreach ($m in [regex]::Matches($t, '"([^"]+?)"')) {
            $n = ($m.Groups[1].Value -replace '\s*\((Online|Offline)\)\s*$', '').Trim()
            $hit = @($Vms | Where-Object { "$_" -ieq $n })
            if (-not $hit.Count) { continue }
            $state["$($hit[0])"] = $(if ($isBad) { 'Failed' } else { 'Ok' })
        }
    }
    $ok = @($Vms | Where-Object { $state["$_"] -eq 'Ok' })
    $bad = @($Vms | Where-Object { $state["$_"] -eq 'Failed' })
    $unk = @($Vms | Where-Object { -not $state.ContainsKey("$_") })
    return [pscustomobject]@{ Ok = $ok; Failed = $bad; Unknown = $unk }
}
# Grund aus dem Fehlerprotokoll der Windows Server-Sicherung (Backup_Error-*.log): erste aussagekraeftige Zeilen
function Get-HMSbErrorLogReasons([string[]]$Files, [int]$Max = 6) {
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($f in @($Files | Where-Object { $_ -and (Split-Path $_ -Leaf) -match '(?i)error' })) {
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $ls = @(); try { $ls = @(Get-Content -LiteralPath $f -ErrorAction Stop) } catch { continue }
        foreach ($l in $ls) {
            $t = "$l".Trim() -replace '\s+', ' '
            if (-not $t -or $t.Length -lt 8 -or $out.Contains($t)) { continue }
            # nur aussagekraeftige Zeilen: Fehlerzeilen, Beschreibung (VM) und Fehlermeldung des Writers - keine IDs, Rahmen, (null)
            if ($t -notmatch '(?i)^(fehler|error|failed)\b|^(beschreibung|description|fehlermeldung|error message)\s*:' -or $t -match '\(null\)\s*$' -or $t -match '(?i)^(fehler|error)\s*:\s*(0x)?[0-9a-f]+$') { continue }
            $t = $t -replace '^(?i)(beschreibung|description)\s*:\s*', 'VM ' -replace '^(?i)(fehlermeldung|error message)\s*:\s*', '  -> '
            if ($t.Length -gt 300) { $t = $t.Substring(0, 300) + ' ...' }
            $out.Add($t)
            if ($out.Count -ge $Max) { return $out.ToArray() }
        }
    }
    return $out.ToArray()
}
# Fehlerzeilen aus der wbadmin-Ausgabe eines fehlgeschlagenen Laufs (Grund fuer Karte, Bericht und Verlauf):
# Zeilen mit Fehlercode (0x + 8 Hex-Stellen) zuerst, dann Zeilen mit Fehlerwoertern (deutsch und englisch). Ohne Fortschrittszeilen,
# Leerzeilen und Doppelte; hoechstens $Max Zeilen, je hoechstens $MaxLen Zeichen. Ohne passende Zeile: leer.
function Get-HMSbWbadminErrorText([string[]]$Lines, [int]$Max = 3, [int]$MaxLen = 300) {
    $coded = New-Object System.Collections.Generic.List[string]
    $worded = New-Object System.Collections.Generic.List[string]
    $wordPat = '(?i)\b(fehler(n|haft)?|fehlgeschlagen|nicht erfolgreich|errors?|failed|failure)\b'
    foreach ($l in @($Lines)) {
        $t = ("$l" -replace '\s+', ' ').Trim()
        if (-not $t) { continue }
        $hasCode = ($t -match '0x[0-9A-Fa-f]{8}')
        if (-not $hasCode -and $t -match '\d{1,3}\s?%') { continue }   # Fortschritt
        if (-not $hasCode -and $t -notmatch $wordPat) { continue }
        # Ueberschriften ("Log of files for which backup failed:") und reine Verweise auf Protokolldateien sind kein Grund
        if (-not $hasCode -and ($t -match ':$' -or $t -match '^(?:[^:\\]{0,60}:\s*)?[A-Za-z]:\\\S+\.log\.?$')) { continue }
        if ($t.Length -gt $MaxLen) { $t = $t.Substring(0, [Math]::Max(1, $MaxLen - 3)) + '...' }
        if ($coded.Contains($t) -or $worded.Contains($t)) { continue }
        if ($hasCode) { $coded.Add($t) } else { $worded.Add($t) }
    }
    return @(@($coded.ToArray()) + @($worded.ToArray()) | Select-Object -First $Max)
}
# Wie oben, aber im Ablauf der Sicherung: eine reine Text-/Hinweisstelle darf den Lauf nie beeinflussen (Fehler -> nur Debug-Zeile, leer)
function Get-HMSbWbadminErrorTextSafe($Lines, [string]$Phase = '') {
    try { return @(Get-HMSbWbadminErrorText $Lines) }
    catch { try { Write-HMSbLog "Grund ($Phase) nicht ermittelt: $($_.Exception.Message)" 'Debug' } catch { }; return @() }
}

# Hat waehrend des Laufs die Sperrzeit des Profils begonnen? Einmal warnen
function Invoke-HMSbBlockCheck {
    if (-not $script:SbBlockWindows -or $script:SbBlockWarned) { return }
    try { $nowB = Get-Date; $ovB = Get-HMSbBlockOverlap $script:SbBlockWindows $nowB $nowB.AddMinutes(1); if ($ovB) { $script:SbBlockWarned = $true; Write-HMSbLog "  ACHTUNG: Die Sperrzeit $(Format-HMSbBlockWindow $ovB.Window) hat begonnen - die Sicherung laeuft noch" 'Warning' } } catch { }
}
# wbadmin ausfuehren (stdout+stderr), Fortschritt in $Job, Zeilen ins Log
function Invoke-HMSbWbadmin {
    param([string]$Arguments, [string]$Phase = '', [double]$PBase = 0, [double]$PSpan = 100, [string]$LogFile = '', [switch]$Quiet)
    $wb = Join-Path $env:SystemRoot 'System32\wbadmin.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $psi.Arguments = '/d /s /c ""' + $wb + '" ' + $Arguments + ' 2>&1"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = Get-HMSbOemEncoding
    $lines = New-Object System.Collections.Generic.List[string]
    $p = [System.Diagnostics.Process]::Start($psi)
    if ($script:SbJob -and -not $Quiet) { $script:SbJob.Process = $p }
    $lastPct = -1; $prev = ''
    # lange Laeufe (grosse VMs): alle 30 min eine Logzeile 'laeuft noch', auch wenn wbadmin lange nichts ausgibt
    $tgt = if ($Arguments -match '(?i)-backupTarget:([A-Za-z]:)') { $Matches[1] } else { '' }
    $used0 = if ($tgt -and -not $Quiet) { Get-HMSbDriveUsedBytes $tgt } else { $null }
    # geschriebene Menge = Summe der Zunahmen des belegten Platzes (verwirft Windows waehrenddessen aeltere Versionen,
    # sinkt der belegte Platz - das zaehlt nicht als "weniger geschrieben")
    $usedPrev = $used0; $written = [long]0
    $t0 = Get-Date; $lastLog = $t0; $lastPctTxt = ''; $lastBlockChk = $t0
    while ($true) {
        $rl = $p.StandardOutput.ReadLineAsync()
        while (-not $rl.Wait(5000)) {
            if (-not $Quiet -and ((Get-Date) - $lastLog).TotalMinutes -ge $script:HMSbAliveMinutes) {
                $lastLog = Get-Date
                $uNow = if ($tgt -and $null -ne $usedPrev) { Get-HMSbDriveUsedBytes $tgt } else { $null }
                if ($null -ne $uNow) { if ([long]$uNow -gt [long]$usedPrev) { $written += ([long]$uNow - [long]$usedPrev) }; $usedPrev = $uNow }
                Invoke-HMSbBlockCheck
                Write-HMSbLog ('  ' + (Format-HMSbAliveLine -Phase $Phase -Elapsed ((Get-Date) - $t0) -PctText $lastPctTxt -UsedStart $(if ($null -ne $used0) { [long]0 } else { $null }) -UsedNow $(if ($null -ne $used0) { $written } else { $null })))
            }
        }
        $line = $rl.Result
        if ($null -eq $line) { break }
        # gibt wbadmin laufend Fortschritt aus, kommt die Schleife oben nie dran: Sperrzeit trotzdem jede Minute pruefen
        if (-not $Quiet -and ((Get-Date) - $lastBlockChk).TotalMinutes -ge 1) { $lastBlockChk = Get-Date; Invoke-HMSbBlockCheck }
        $t = $line.Trim()
        if (-not $t) { continue }
        $lines.Add($t)
        if ($Quiet) { continue }
        if ($t -match '(\d{1,3})\s?%') {
            $pct = [Math]::Min(100, [int]$Matches[1])
            if ($script:SbJob) {
                $script:SbJob.Progress = [Math]::Min(100, [int]($PBase + $PSpan * $pct / 100))
                $script:SbJob.Status = "$Phase $pct %"
            }
            $lastPctTxt = "$pct %"
            if ($pct -ge $lastPct + 10 -or ($pct -eq 100 -and $lastPct -ne 100)) { Write-HMSbLog "  $t"; $lastPct = $pct; $lastLog = Get-Date }
            continue
        }
        if ($t -eq $prev) { continue }
        $prev = $t
        $lvl = 'Info'
        if ($t -match '(?i)fehler|error|fehlgeschlagen|failed|nicht erfolgreich|abgebrochen|aborted') { $lvl = 'Error' }
        elseif ($t -match '(?i)warnung|warning|\(Offline\)') { $lvl = 'Warning' }
        elseif ($t -match '(?i)erfolgreich|successfully') { $lvl = 'Success' }
        Write-HMSbLog "  $t" $lvl
        $lastLog = Get-Date
    }
    $p.WaitForExit()
    $code = $p.ExitCode
    if ($script:SbJob -and -not $Quiet) { $script:SbJob.Process = $null }
    if ($LogFile) { try { [System.IO.File]::WriteAllLines($LogFile, $lines.ToArray(), (New-Object System.Text.UTF8Encoding($true))) } catch { } }
    $logs = @()
    foreach ($l in $lines) { foreach ($m in [regex]::Matches($l, '([A-Za-z]:\\[^"]+?\.log)')) { $logs += $m.Groups[1].Value } }
    return [pscustomobject]@{ ExitCode = $code; Lines = $lines.ToArray(); Text = ($lines.ToArray() -join "`r`n"); LogFiles = @($logs | Select-Object -Unique) }
}

# Laeuft am Host schon eine Sicherung/Wiederherstellung? (Get-WBJob + wbadmin-Prozesse mit start ...)
# Rueckgabe: Liste mit Beschreibungen (leer = frei). Die Windows Server-Sicherung kann nur EINEN Vorgang gleichzeitig.
function Get-HMSbBusy {
    $why = @()
    try {
        if (Get-Command Get-WBJob -ErrorAction SilentlyContinue) {
            $j = Get-WBJob -ErrorAction Stop
            if ($j) {
                # JobState-Werte sind nicht dokumentiert - nur eindeutig laufende zaehlen (sonst greift die Wiederholung bei der wbadmin-Meldung)
                $st = "$($j.JobState)"
                if ($st -match '(?i)running|queued|progress') {
                    $why += "Windows Server-Sicherung: $($j.JobType) laeuft$(if ($j.StartTime) { ' seit ' + ([datetime]$j.StartTime).ToString('dd.MM. HH:mm') })$(if ("$($j.CurrentOperation)".Trim()) { ' - ' + "$($j.CurrentOperation)".Trim() })"
                }
            }
        }
    } catch { }
    $procs = @(); try { $procs = @(Get-CimInstance Win32_Process -Filter "Name='wbadmin.exe'" -ErrorAction Stop) } catch { }
    foreach ($p in $procs) {
        $cl = "$($p.CommandLine)"
        if ($cl -notmatch '(?i)\bstart\s+\w+') { continue }
        $own = ''
        try { $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -ErrorAction Stop; if ($o.User) { $own = " von $($o.Domain)\$($o.User)" } } catch { }
        $t = ''; try { $t = ' seit ' + ([datetime]$p.CreationDate).ToString('dd.MM. HH:mm') } catch { }
        $why += "wbadmin (PID $($p.ProcessId))$own$t`: $(($cl -replace '^.*?wbadmin(\.exe)?"?\s*', '').Trim())"
    }
    # ohne Komma: leer = $null -> Aufrufer immer mit @() zaehlen
    return @($why | Select-Object -Unique)
}
# Warten, bis der Host frei ist (max. $MaxMin Minuten, Abbruch ueber $Job.Cancel). $true = frei
function Wait-HMSbIdle($Job, [int]$MaxMin = 480) {
    $b = Get-HMSbBusy
    if (-not @($b).Count) { return $true }
    Write-HMSbLog "Am Host laeuft bereits eine Sicherung/Wiederherstellung - die Windows Server-Sicherung kann nur einen Vorgang gleichzeitig. HUMig wartet (hoechstens $(Format-HMDuration $MaxMin), Abbrechen jederzeit moeglich):" 'Warning'
    foreach ($x in @($b)) { Write-HMSbLog "  $x" 'Warning' }
    $t0 = Get-Date; $next = 30
    while ($true) {
        for ($i = 0; $i -lt 30; $i++) { if ($Job.Cancel) { return $false }; Start-Sleep -Seconds 2 }
        $el = ((Get-Date) - $t0).TotalMinutes
        $b = Get-HMSbBusy
        if (-not @($b).Count) { Write-HMSbLog "Anderer Vorgang beendet (gewartet $(Format-HMDuration $el)) - HUMig startet" 'Info'; Start-Sleep -Seconds 15; return $true }
        $Job.Status = "Warte auf andere Sicherung ($(Format-HMDuration $el))"
        if ($el -ge $next) { Write-HMSbLog "  wartet noch ($(Format-HMDuration $el)) ..."; $next += 30 }
        if ($el -ge $MaxMin) { Write-HMSbLog "Wartezeit abgelaufen ($(Format-HMDuration $MaxMin)) - der andere Vorgang laeuft noch" 'Error'; return $false }
    }
}
# wbadmin start ... mit Vorab-Pruefung, Warten und bis zu 2 Wiederholungen, wenn wbadmin 'weiterer Vorgang laeuft' meldet
# Ergebnis zusaetzlich: Started = eigenes wbadmin wurde gestartet, WbSec = Laufzeit nur von wbadmin (ohne Warten, fuer das Schreibtempo)
function Invoke-HMSbStart {
    param([string]$Arguments, [string]$Phase = '', [double]$PBase = 0, [double]$PSpan = 100, [string]$LogFile = '', $Job)
    $wbSec = 0.0
    for ($try = 1; $try -le 3; $try++) {
        if (-not (Wait-HMSbIdle $Job)) {
            return [pscustomobject]@{ ExitCode = -3; Lines = @(); Text = 'Ein weiterer Sicherungs- oder Wiederherstellungsvorgang wird ausgefuehrt (Wartezeit abgelaufen oder abgebrochen).'; LogFiles = @(); Busy = $true; Started = $false; WbSec = $wbSec }
        }
        # Abbrechen im Fenster zwischen Warten und Start: eigene Sicherung gar nicht erst starten
        if ($Job.Cancel) { return [pscustomobject]@{ ExitCode = -3; Lines = @(); Text = 'Abgebrochen vor dem Start.'; LogFiles = @(); Busy = $false; Started = $false; WbSec = $wbSec } }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-HMSbWbadmin -Arguments $Arguments -Phase $Phase -PBase $PBase -PSpan $PSpan -LogFile $LogFile
        $wbSec += $sw.Elapsed.TotalSeconds
        $busy = ($r.ExitCode -ne 0 -and "$($r.Text)" -match '(?i)weiterer Sicherungs|anderer Sicherungs|another backup or recovery|operation is already in progress|bereits ausgef')
        $r | Add-Member -NotePropertyName Busy -NotePropertyValue $busy -Force
        $r | Add-Member -NotePropertyName Started -NotePropertyValue $true -Force
        $r | Add-Member -NotePropertyName WbSec -NotePropertyValue $wbSec -Force
        if (-not $busy -or $Job.Cancel -or $try -eq 3) { return $r }
        Write-HMSbLog "wbadmin meldet einen anderen laufenden Vorgang - HUMig wartet und versucht es erneut ($($try + 1). Versuch)" 'Warning'
        for ($i = 0; $i -lt 60; $i++) { if ($Job.Cancel) { return $r }; Start-Sleep -Seconds 2 }
    }
}
# Abbrechen: 'wbadmin stop job' nur, wenn der EIGENE Vorgang noch lief (gestartet, nicht wegen eines anderen Vorgangs
# abgewiesen, nicht fertig). Abbrechen waehrend des Wartens auf einen anderen Vorgang beendet nie diese fremde Sicherung.
function Test-HMSbOwnJobRunning($R) {
    if (-not $R) { return $false }
    return ([bool]$R.Started -and -not [bool]$R.Busy -and "$($R.ExitCode)" -ne '0')
}
function Stop-HMSbOwnJob($R) {
    if (Test-HMSbOwnJobRunning $R) {
        Write-HMSbLog 'Abbruch: laufende Sicherung wird beendet (wbadmin stop job) ...' 'Warning'
        [void](Invoke-HMSbWbadmin -Arguments 'stop job -quiet' -Quiet)
        return $true
    }
    Write-HMSbLog "Abbruch: $(Get-HMSbCancelText $R)" 'Warning'
    return $false
}
# Wortlaut beim Abbrechen ohne eigenen laufenden Vorgang (je Fall)
function Get-HMSbCancelText($R) {
    if ($R -and [bool]$R.Started -and -not [bool]$R.Busy) { return 'die eigene Sicherung war schon beendet - nichts zu stoppen' }
    if ($R -and [bool]$R.Busy) { return 'HUMig wartete auf einen anderen Vorgang am Host und hat keine eigene Sicherung gestartet - der andere Vorgang wird nicht beendet' }
    return 'vor dem Start abgebrochen - keine Sicherung gestartet'
}
$script:HMSbBusyFix = 'Es lief bereits eine andere Sicherung/Wiederherstellung am Host (die Windows Server-Sicherung kann nur einen Vorgang gleichzeitig). Laufenden Vorgang in wbadmin.msc bzw. mit "wbadmin get status" pruefen, Zeitplaene verschiedener Profile am selben Host zeitlich trennen und die Sicherung spaeter erneut starten.'

# Sicherungsversionen auf einem Ziel (wbadmin get versions), neueste zuletzt
# wbadmin-Versions-ID (MM/dd/yyyy-HH:mm, UTC) als Ortszeit
function ConvertFrom-HMSbVersionId([string]$Id) {
    return [datetime]::ParseExact($Id, 'MM/dd/yyyy-HH:mm', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal)
}
function Get-HMSbVersions([string]$Target) {
    $r = Invoke-HMSbWbadmin -Arguments "get versions -backupTarget:$Target" -Quiet
    $list = @(); $cur = $null
    foreach ($t in @($r.Lines)) {
        if ($t -match '^(Sicherungszeit|Backup time)\s*:\s*(.+)$') {
            if ($cur -and $cur.Id) { $list += [pscustomobject]$cur }
            $cur = [ordered]@{ Time = $Matches[2].Trim(); Id = ''; Items = ''; Target = ''; When = [datetime]::MinValue }
            continue
        }
        if (-not $cur) { continue }
        if ($t -match '(\d{2}/\d{2}/\d{4}-\d{2}:\d{2})' -and -not $cur.Id) {
            $cur.Id = $Matches[1]
            # Versions-ID ist UTC (Sicherungszeit 08:12 MESZ = ID 06:12) -> in Ortszeit umrechnen
            try { $cur.When = ConvertFrom-HMSbVersionId $cur.Id } catch { }
        } elseif ($t -match '^(Wiederherstellbar|Can recover)\s*:\s*(.+)$') { $cur.Items = $Matches[2].Trim() }
        elseif ($t -match '^(Sicherungsziel|Backup target|Backup location)\s*:\s*(.+)$') { $cur.Target = $Matches[2].Trim() }
    }
    if ($cur -and $cur.Id) { $list += [pscustomobject]$cur }
    $sorted = @($list | Sort-Object When)
    return [pscustomobject]@{ Versions = $sorted; ExitCode = $r.ExitCode; Text = $r.Text }
}

# Entstand eine Version (When = Ortszeit aus der Versions-ID, minutengenau) waehrend des Laufs ab $Start?
# Unbekannte Zeit = $false (lieber keine ID als die eines frueheren Laufs)
function Test-HMSbVersionFromRun($V, [datetime]$Start) {
    if ($null -eq $V) { return $false }
    try { if ($V.When -is [datetime] -and $V.When -gt [datetime]::MinValue) { return ($V.When -ge $Start.AddMinutes(-2)) } } catch { }
    return $false
}
# Anzahl Versionen aus einem Get-HMSbVersions-Ergebnis - -1 = nicht feststellbar (wbadmin-Fehler, busy, Platte kurz weg).
# Eine leere Liste zaehlt nur als 0, wenn wbadmin ohne Fehler endete oder ausdruecklich "keine Sicherungen" meldet (B42).
function Get-HMSbVersionCount($Result) {
    if (-not $Result) { return -1 }
    $n = @($Result.Versions).Count
    if ($n -gt 0) { return $n }
    if ($null -ne $Result.ExitCode -and "$($Result.ExitCode)" -eq '0') { return 0 }
    if ("$($Result.Text)" -match '(?i)keine\s+Sicherung|no\s+backups?\s+(are\s+)?(available|found)|there\s+are\s+no\s+backups') { return 0 }
    return -1
}

# Zeitpunkt einer Sicherungsversion lesbar (dd.MM.yyyy HH:mm, sonst Text von wbadmin)
function Format-HMSbVersionTime($V) {
    if ($null -eq $V) { return '' }
    try { if ($V.When -is [datetime] -and $V.When -gt [datetime]::MinValue) { return $V.When.ToString('dd.MM.yyyy HH:mm') } } catch { }
    return "$($V.Time)"
}

# Speicherplatz knapp: weniger frei als die naechste Sicherung braucht oder unter 10 % der Platte
function Test-HMSbLowSpace([long]$Free, [long]$Total, [long]$Need) {
    if ($Total -le 0) { return $false }
    if ($Need -gt 0 -and $Free -lt $Need) { return $true }
    return ($Free -lt ($Total * 0.1))
}

# Erinnerungen fuer die Teams-Karte (Plattenwechsel laut Rotation, Archiv faellig, auffaelliger Plattenzustand) - wie auf der
# Statusseite, ohne die Meldungen zum Lauf selbst. Braucht Get-HMStatusData (UI-Status.ps1) im selben Runspace, sonst leer.
# $CurrentDisk: Platte des Laufs (leer = Platte des neuesten Verlaufseintrags dieses Profils, der Lauf ist zu diesem Zeitpunkt schon eingetragen).
# Fuer diese Platte sagt die Erinnerung nicht "Platte wechseln", sondern "erfolgreich sichern" (andere Platten wie bisher).
function Get-HMSbReminders($ProfileData, [string]$HistoryPath, [string]$CurrentDisk = '') {
    if (-not $ProfileData -or -not $HistoryPath -or -not (Get-Command Get-HMStatusData -ErrorAction SilentlyContinue)) { return @() }
    try {
        $hh = Read-HMSbHistory $HistoryPath   # erst zuweisen (Liste kommt als EIN Objekt)
        if (-not "$CurrentDisk".Trim()) {
            $newest = @(@($hh) | Where-Object { $_ -and "$($_.Profile)" -eq "$($ProfileData.Name)" } | Sort-Object { "$($_.Date)" } -Descending | Select-Object -First 1)
            if ($newest.Count) { $CurrentDisk = "$($newest[0].Disk)" }
        }
        $sd = Get-HMStatusData -SbProfiles @($ProfileData) -SbHistory @($hh) -SbAttachedDisks @($(if ("$CurrentDisk".Trim()) { "$CurrentDisk".Trim() }))
        return @(@($sd.Warnings) | Where-Object { "$($_.Area)" -eq 'Server-Backup' -and "$($_.Text)" -notmatch 'letzter Lauf fehlgeschlagen|keine erfolgreiche Sicherung|letzte erfolgreiche Sicherung vor' } | ForEach-Object { "$($_.Text)" })
    } catch { return @() }
}

# Speicher fuer aeltere Versionen auf der Backup-Platte (Schattenkopie-Speicher, Win32_ShadowStorage).
# Rueckgabe: MaxBytes (-1 = unbegrenzt), UsedBytes - oder $null, wenn nicht lesbar
function Get-HMSbShadowStorage([string]$Letter) {
    try {
        $vol = Get-CimInstance Win32_Volume -Filter ("DriveLetter='{0}:'" -f $Letter.TrimEnd(':')) -ErrorAction Stop | Select-Object -First 1
        if (-not $vol) { return $null }
        foreach ($s in @(Get-CimInstance Win32_ShadowStorage -ErrorAction Stop)) {
            if ("$($s.Volume.DeviceID)" -ne "$($vol.DeviceID)") { continue }
            # liegt der Speicher auf einem anderen Laufwerk (Zuordnung X->Y), gelten Max/Belegt fuer Y - nicht automatisch aendern (B43)
            $same = ("$($s.DiffVolume.DeviceID)" -eq "$($vol.DeviceID)")
            $max = [uint64]$s.MaxSpace
            return [pscustomobject]@{ MaxBytes = $(if ($max -ge [uint64][long]::MaxValue) { [long]-1 } else { [long]$max }); UsedBytes = [long]$s.UsedSpace; Percent = $(if ($same -and $vol.Capacity -gt 0 -and $max -lt [uint64][long]::MaxValue) { [int][math]::Round(100.0 * $max / $vol.Capacity) } else { -1 }); CapacityBytes = [long]$vol.Capacity; DiffSame = $same }
        }
    } catch { }
    return $null
}
function Format-HMSbShadowStorage($Shadow) {
    if (-not $Shadow) { return '' }
    if ($Shadow.PSObject.Properties['DiffSame'] -and -not $Shadow.DiffSame) { return 'auf einem anderen Laufwerk' }
    if ([long]$Shadow.MaxBytes -lt 0) { return 'unbegrenzt' }
    return ('max. {0:N0} GB{1}' -f ([long]$Shadow.MaxBytes / 1GB), $(if ([int]$Shadow.Percent -ge 0) { " ($($Shadow.Percent) %)" } else { '' }))
}
# Plan zum Vergroessern des Speichers fuer aeltere Versionen: nur ERHOEHEN - ein kleinerer Wert als der belegte Platz
# verwirft Versionen sofort (Microsoft: "Resizing the storage association may cause shadow copies to disappear").
# Rueckgabe: Ok, NewBytes, OldBytes, Percent, Reason
function Get-HMSbShadowResizePlan($Shadow, [long]$CapacityBytes, [int]$Percent = 50) {
    $no = { param($r) [pscustomobject]@{ Ok = $false; NewBytes = [long]0; OldBytes = [long]$(if ($Shadow) { $Shadow.MaxBytes } else { 0 }); Percent = $Percent; Reason = $r } }
    if ($Percent -lt 10 -or $Percent -gt 90) { return (& $no 'Anteil muss zwischen 10 und 90 % liegen') }
    if (-not $Shadow) { return (& $no 'Speicher fuer aeltere Versionen nicht lesbar (noch keine Sicherung auf dieser Platte?)') }
    if ($Shadow.PSObject.Properties['DiffSame'] -and -not $Shadow.DiffSame) { return (& $no 'der Speicher fuer aeltere Versionen liegt auf einem anderen Laufwerk - nicht automatisch (von Hand mit vssadmin list/resize shadowstorage)') }
    if ([long]$Shadow.MaxBytes -lt 0) { return (& $no 'bereits unbegrenzt - nichts zu tun') }
    if ($CapacityBytes -le 0) { return (& $no 'Groesse der Platte nicht lesbar') }
    $new = [long][math]::Floor($CapacityBytes * ($Percent / 100.0))
    if ($new -le [long]$Shadow.MaxBytes) { return (& $no ('schon max. {0:N0} GB - mit {1} % wuerde der Speicher nicht groesser (HUMig verkleinert nie)' -f ([long]$Shadow.MaxBytes / 1GB), $Percent)) }
    if ($new -lt [long]$Shadow.UsedBytes) { return (& $no 'neuer Wert waere kleiner als der belegte Platz') }
    return [pscustomobject]@{ Ok = $true; NewBytes = $new; OldBytes = [long]$Shadow.MaxBytes; Percent = $Percent; Reason = '' }
}
# Speicher fuer aeltere Versionen auf der Backup-Platte vergroessern (vssadmin, /for und /on = dieselbe Platte, absoluter Wert in MB).
# Nie auf dem Systemlaufwerk, nie kleiner. Rueckgabe: Objekt (Ok, ExitCode, Before, After, Output) oder 'FEHLER: ...'
function Set-HMSbShadowStorage([string]$Letter, [int]$Percent = 50) {
    $L = "$Letter".Trim().TrimEnd('\').TrimEnd(':')
    if ($L -notmatch '^[A-Za-z]$') { return "FEHLER: ungueltiger Laufwerksbuchstabe '$Letter'" }
    if ("$env:SystemDrive".TrimEnd(':') -ieq $L) { return 'FEHLER: nicht auf dem Systemlaufwerk' }
    $before = Get-HMSbShadowStorage $L
    $plan = Get-HMSbShadowResizePlan $before $(if ($before) { [long]$before.CapacityBytes } else { 0 }) $Percent
    if (-not $plan.Ok) { return "FEHLER: $($plan.Reason)" }
    $mb = [long][math]::Floor($plan.NewBytes / 1MB)
    $out = & "$env:SystemRoot\System32\vssadmin.exe" resize shadowstorage "/for=$($L):" "/on=$($L):" "/maxsize=$($mb)MB" 2>&1 | Out-String
    $code = $LASTEXITCODE
    $after = Get-HMSbShadowStorage $L
    $ok = ($code -eq 0 -and $after -and ([long]$after.MaxBytes -lt 0 -or [long]$after.MaxBytes -gt [long]$before.MaxBytes))
    return [pscustomobject]@{ Ok = $ok; ExitCode = $code; Before = $before; After = $after; Output = "$out".Trim(); Letter = $L }
}
# Hat Windows bei diesem Lauf aeltere Versionen verworfen? (vorher + neu angelegte > jetzt). '' = nein / nicht feststellbar
function Get-HMSbVersionLossNote([int]$Before, [int]$After, [int]$NewRuns, $Shadow, [string]$Letter) {
    if ($Before -lt 0 -or $After -lt 0 -or $NewRuns -le 0) { return '' }
    $lost = $Before + $NewRuns - $After
    if ($lost -le 0) { return '' }
    return ("Windows hat {0} aeltere Version(en) auf der Platte verworfen (vorher {1}, neu {2}, jetzt {3}) - der Speicher fuer aeltere Versionen (Schattenkopien, {4}) oder der freie Platz reicht nicht. Abhilfe: Knopf 'Speicher fuer Versionen ...' im Reiter Server-Backup bzw. vssadmin resize shadowstorage /for={5}: /on={5}: /maxsize=50%% (als Administrator) oder eine groessere Platte" -f $lost, $Before, $NewRuns, $After, $(if ($Shadow) { Format-HMSbShadowStorage $Shadow } else { 'Groesse unbekannt' }), $Letter.TrimEnd(':')) -replace '%%', '%'
}
# Schreibtempo eines Laufs in MB/s (0 = nicht berechenbar)
function Get-HMSbRateMBs([double]$SizeGB, [double]$Minutes) {
    if ($SizeGB -le 0 -or $Minutes -lt 1) { return 0 }
    return [math]::Round($SizeGB * 1024 / ($Minutes * 60), 1)
}
# Deutlich langsamer als fruehere erfolgreiche Laeufe dieses Profils? (unter der Haelfte des Medians, mind. 3 fruehere Laeufe ab 10 min)
function Get-HMSbSlowDiskNote($History, [string]$ProfileName, [string]$Disk, [double]$Rate) {
    if ($Rate -le 0) { return '' }
    $prev = @(foreach ($h in @($History | Where-Object { $_ -and "$($_.Profile)" -eq $ProfileName -and "$($_.Status)" -ne 'Error' -and [double]"0$($_.Minutes)" -ge 10 })) {
        $x = if ([double]"0$($h.MBs)" -gt 0) { [double]$h.MBs } else { Get-HMSbRateMBs ([double]"0$($h.SizeGB)") ([double]"0$($h.Minutes)") }
        if ($x -gt 0) { $x }
    })
    if ($prev.Count -lt 3) { return '' }
    $s = @($prev | Sort-Object); $med = [double]$s[[int][math]::Floor(($s.Count - 1) / 2)]
    if ($med -lt 20 -or $Rate -ge ($med / 2)) { return '' }
    return ("Platte {0} hat mit ca. {1:N0} MB/s geschrieben, fruehere Laeufe dieses Profils ca. {2:N0} MB/s - laeuft die Platte ueber USB 2.0 (Anschluss, Hub, Kabel)? Blauen USB-3-Anschluss direkt am Server verwenden." -f $Disk, $Rate, $med)
}

# Teams-Meldung nach einem in der Oberflaeche gestarteten Server-Backup - gleiche Ziele und Kategorien wie im Zeitplan.
# Braucht Core-Notify.ps1 im selben Runspace. $ErrText: Abbruch (Ausnahme) - wird als Fehler gemeldet (Kategorie SbError).
function Send-HMSbRunNotify($Ctx, $Job, [string]$ErrText = '') {
    try {
        if (-not (Get-Command Get-HMNotifyConfig -ErrorAction SilentlyContinue)) { return }
        if ($Job.Cancel) { return }
        $Job.Status = 'Teams-Meldung senden ...'
        $nc = Get-HMNotifyConfig
        if (-not $nc.Configured) { if ($nc.Error) { Write-HMSbLog "Teams-Benachrichtigung: Webhook nicht lesbar: $($nc.Error)" 'Warning' }; return }
        $prof = "$($Ctx.Profile)"
        # Erinnerungen wie beim Zeitplan (Verlauf ist zu diesem Zeitpunkt schon um diesen Lauf ergaenzt)
        $rem = @(Get-HMSbReminders $Ctx.ProfileData "$($Ctx.LocalHistory)" -CurrentDisk "$($Ctx.DiskLabel)")
        foreach ($tg in @($nc.Targets | Where-Object { $_ })) {
            if (-not (Test-HMNotifySbProfile $tg $prof)) { continue }
            if ($ErrText -or -not $Job.Result) {
                if (-not (Test-HMNotifyCat $tg 'SbError')) { continue }
                $why = if ($ErrText) { $ErrText } else { 'kein Ergebnis' }
                $r = Send-HMTeamsMessage -Title "Server-Backup '$prof' auf $env:COMPUTERNAME FEHLGESCHLAGEN (manuell gestartet)" -Lines @("Abbruch: $why", "Platte: $($Ctx.DiskLabel)", "HUMig $($Ctx.Version)") -Level 'Error' -Url $tg.Url
            } else {
                $msg = New-HMSbNotifyMessage -Result $Job.Result -ProfileName $prof -Disk "$($Ctx.DiskLabel)" -Reminders $rem -Cats $tg.Cats
                if (-not $msg) { continue }
                $r = Send-HMTeamsMessage -Title "$($msg.Title) (manuell gestartet)" -Lines $msg.Lines -Level $msg.Level -Url $tg.Url
            }
            Write-HMSbLog "Teams-Benachrichtigung '$($tg.Name)': $(if ($r) { $r } else { 'gesendet' })" 'Info'
        }
    } catch { Write-HMSbLog "Teams-Benachrichtigung: $($_.Exception.Message)" 'Warning' }
    # "Abbrechen" waehrend des Sendens: die Sicherung war schon fertig - nicht als abgebrochen werten
    if ($Job.Cancel) { $Job.Cancel = $false; Write-HMSbLog 'Abbrechen kam erst nach dem Ende der Sicherung - nur das Senden der Teams-Meldung wurde ggf. unterbrochen.' 'Info' }
}

# Teams-Meldung eines Server-Backup-Laufs aus den eingeschalteten Kategorien (eine Karte je Lauf).
# Rueckgabe: Title, Lines, Level - oder $null, wenn keine eingeschaltete Kategorie etwas zu melden hat.
function New-HMSbNotifyMessage {
    param($Result, [string]$ProfileName, [string]$Disk, [string[]]$Reminders = @(), $Cats = $null, [string]$Computer = $env:COMPUTERNAME)
    $on = { param($n) if ($Cats -and $Cats.ContainsKey($n)) { [bool]$Cats[$n] } else { $true } }
    $st = "$($Result.Status)"
    $notes = @(@($Result.Notes) | Where-Object { "$_".Trim() } | ForEach-Object { "$_" })
    $diskNotes = @($notes | Where-Object { $_ -match '^Platte: ' })
    $expNotes = @($notes | Where-Object { $_ -match '^Export: ' })
    $other = @($notes | Where-Object { $_ -notmatch '^(Platte|Export|Grund|Moegliche Ursache): ' })   # "Grund: ..." und "Moegliche Ursache: ..." stehen als eigene Zeile (ErrorText, PossibleCause), nicht doppelt
    $warnNotes = @($other | Where-Object { $_ -notmatch '^Hinweis: ' })   # reine Hinweise (z.B. VM offline gesichert) machen keine Warnung
    $expSt = "$($Result.ExportStatus)"
    # Ergebnis der Sicherung selbst (ohne Plattenzustand und VM-Export, die eigene Kategorien haben)
    $core = if ($st -eq 'Error') { 'Error' } elseif ($st -eq 'Warning' -and ($warnNotes.Count -or (-not $diskNotes.Count -and $expSt -notin @('Warning', 'Error')))) { 'Warning' } else { 'OK' }
    $coreCat = switch ($core) { 'Error' { 'SbError' } 'Warning' { 'SbWarning' } default { 'SbOK' } }
    $lines = New-Object System.Collections.Generic.List[string]
    $lv = New-Object System.Collections.Generic.List[string]
    $healthShown = $false
    if (& $on $coreCat) {
        $lines.Add("Platte: $Disk")
        if ("$($Result.ErrorText)".Trim()) { $lines.Add("Grund: $("$($Result.ErrorText)".Trim())") }   # Grund laut wbadmin-Ausgabe, nur bei fehlgeschlagener Phase
        if ("$($Result.PossibleCause)".Trim()) { $lines.Add("Moegliche Ursache: $("$($Result.PossibleCause)".Trim())") }   # nur bei Fehler der VM-Sicherung mit Warnung zu VM-Dateien auf dem Host-Laufwerk
        foreach ($n in $other) { $lines.Add("Hinweis: $($n -replace '^Hinweis: ', '')") }   # Notizen wie "Hinweis: VM offline gesichert" nicht doppelt
        $lv.Add($core)
    }
    $hl = "$($Result.Health)"
    if ($hl -in @('Warning', 'Error') -and (& $on 'Health')) {
        $lines.Add("Plattenzustand: $($Result.HealthText)"); $lv.Add($hl); $healthShown = $true
    }
    if ($expSt -in @('Warning', 'Error') -and (& $on 'SbExport')) {
        $lines.Add("VM-Export $(if ($expSt -eq 'Error') { 'FEHLGESCHLAGEN' } else { 'mit Warnungen' }): $($Result.Export)")
        foreach ($n in $expNotes) { $lines.Add("Hinweis: $($n -replace '^Export: ', '')") }
        $lv.Add($expSt)
    }
    $rem = @(@($Reminders) | Where-Object { "$_".Trim() })
    # Erinnerungen (Plattenwechsel laut Rotation, Archiv faellig) nur als Zeile - die Karte bleibt gruen;
    # ein auffaelliger Plattenzustand einer anderen Platte faerbt weiter orange
    if ($rem.Count -and (& $on 'Reminder')) {
        foreach ($r in $rem) { $lines.Add("Erinnerung: $r") }
        # reine Erinnerungen faerben nicht: Plattenwechsel, Archiv faellig und der Hinweis fuer die aktuelle Platte (Text aus UI-Status.ps1, "aktuelle Platte - nicht wechseln")
        $lv.Add($(if (@($rem | Where-Object { $_ -notmatch 'Platte wechseln \(Rotation\)|Archiv-Sicherung faellig' -and $_ -notmatch 'aktuelle Platte - nicht wechseln' }).Count) { 'Warning' } else { 'OK' }))
    }
    if ($Result.LowSpace -and (& $on 'Space')) {
        $lines.Add(("Speicherplatz knapp: {0:N0} GB frei von {1:N0} GB - die Windows Server-Sicherung loescht bald automatisch die aeltesten Versionen. Groessere Platte oder weniger sichern." -f ([long]$Result.FreeBytes / 1GB), ([long]$Result.TotalBytes / 1GB)))
        $lv.Add('Warning')
    }
    if (-not $lv.Count) { return $null }
    if (& $on 'Details') {
        $what = @()
        if ("$($Result.VMs)") { $what += "VMs: $($Result.VMs)" }
        if ("$($Result.Volumes)") { $what += "Laufwerke: $($Result.Volumes)" }
        if ("$($Result.HostSystem)") { $what += "Host-System: $($Result.HostSystem)" }
        if ("$($Result.Export)" -and $expSt -eq 'OK') { $what += "VM-Export: $($Result.Export)" }
        if ($what.Count) { $lines.Add("Gesichert: $($what -join ' | ')") }
        if ("$($Result.VmsFailed)") { $lines.Add("NICHT gesichert: VMs: $($Result.VmsFailed)") }
        if ("$($Result.VmsUnknown)") { $lines.Add("Ergebnis unklar: VMs: $($Result.VmsUnknown) (wbadmin-VMs.log pruefen)") }
        $dl = @()
        if ([double]"0$($Result.Minutes)" -gt 0) { $dl += "Dauer $(Format-HMDuration $Result.Minutes)" }
        # Fehllauf: SizeBytes ist die vor dem Lauf berechnete Menge (nicht, was gesichert wurde), das Tempo daraus waere falsch
        if ([long]"0$($Result.SizeBytes)" -gt 0) { $dl += ("Datenmenge{0} ca. {1:N1} GB" -f $(if ($st -eq 'Error') { ' (geplant)' } else { '' }), ([long]$Result.SizeBytes / 1GB)) }
        if ([double]"0$($Result.MBs)" -gt 0 -and $st -ne 'Error') { $dl += ("ca. {0:N0} MB/s" -f [double]$Result.MBs) }
        if ($dl.Count) { $lines.Add($dl -join ' | ') }
        if ([long]"0$($Result.TotalBytes)" -gt 0) {
            $lines.Add(("Backup-Platte: {0:N0} GB frei von {1:N0} GB ({2:N0} % frei)" -f ([long]$Result.FreeBytes / 1GB), ([long]$Result.TotalBytes / 1GB), (100.0 * [long]$Result.FreeBytes / [long]$Result.TotalBytes)))
        }
        if ([int]"0$($Result.VersionCount)" -gt 0) { $lines.Add("Versionen auf der Platte: $($Result.VersionCount) (aelteste $($Result.OldestVersion), neueste $($Result.NewestVersion))") }
        if (-not $healthShown -and "$($Result.HealthText)") { $lines.Add("Plattenzustand: $($Result.HealthText)") }
    }
    if ("$($Result.Report)") { $lines.Add("Bericht: $("$($Result.Report)".TrimEnd('\'))\Bericht.html") }   # ohne Join-Path: Laufwerk evtl. schon ausgeworfen
    $level = if ($lv -contains 'Error') { 'Error' } elseif ($lv -contains 'Warning') { 'Warning' } else { 'OK' }
    $stTxt = switch ($st) { 'OK' { 'erfolgreich' } 'Warning' { 'mit Warnungen' } default { 'FEHLGESCHLAGEN' } }
    return [pscustomobject]@{ Title = "Server-Backup '$ProfileName' auf $Computer $stTxt"; Lines = @($lines.ToArray()); Level = $level }
}

# ----------------------------------------------------------------------------
# Zustandsdateien (Verlauf, Profile auf der Platte, Plattenzustand, Laufend-Markierung) sicher lesen und schreiben
#   Lesen: State Missing (keine Datei), Empty (leer), Ok, Corrupt (gelesen, aber kein JSON), Unreadable (gesperrt/nicht lesbar)
#   Schreiben: erst vollstaendig in eine Hilfsdatei mit eindeutigem Namen (Oberflaeche und SYSTEM-Lauf schreiben dieselbe
#   Datei), dann ersetzen. Eine defekte Datei wird vor dem Schreiben beiseitegelegt (<Name>.defekt-<Zeit>.json) und gemeldet;
#   eine nicht lesbare Datei wird nie ueberschrieben (Fehler an den Aufrufer). Reines Lesen benennt nie etwas um.
#   Eigene Namen (HMSb): die Engine laeuft auch allein (geplante Aufgabe, Hintergrund-Runspaces).
# ----------------------------------------------------------------------------
$script:SbStateNotes = New-Object System.Collections.Generic.List[string]
$script:SbCorruptSeen = @{}
function Add-HMSbStateNote([string]$Text) { if ($Text -and -not $script:SbStateNotes.Contains($Text)) { $script:SbStateNotes.Add($Text) } }
# Meldungen zu beschaedigten Zustandsdateien abholen (danach leer)
function Get-HMSbStateNotes {
    $a = @($script:SbStateNotes.ToArray())
    $script:SbStateNotes.Clear()
    return $a
}
function Format-HMSbShortError([string]$Text) { $t = ("$Text" -replace '\s+', ' ').Trim(); if ($t.Length -gt 160) { $t = $t.Substring(0, 160) + ' ...' }; return $t }
function Read-HMSbJsonState([string]$Path) {
    $r = [pscustomobject]@{ State = 'Missing'; Data = $null; Error = '' }
    if (-not $Path -or -not [System.IO.File]::Exists($Path)) { return $r }
    $txt = $null
    for ($i = 1; $i -le 3; $i++) {
        try {
            # Teilen inkl. Loeschen: ein gleichzeitiges Ersetzen durch den anderen Prozess wird nicht blockiert
            $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
            try { $sr = New-Object System.IO.StreamReader($fs, (New-Object System.Text.UTF8Encoding($false)), $true); $txt = $sr.ReadToEnd() } finally { $fs.Dispose() }
            break
        } catch {
            if (-not [System.IO.File]::Exists($Path)) { return $r }
            $r.Error = Format-HMSbShortError $_.Exception.Message
            if ($i -lt 3) { Start-Sleep -Milliseconds 300 }
        }
    }
    if ($null -eq $txt) { $r.State = 'Unreadable'; return $r }
    $r.Error = ''
    $tt = $txt.Trim([char[]]@(' ', "`t", "`r", "`n", [char]0, [char]0xFEFF))
    if (-not $tt) { $r.State = 'Empty'; return $r }
    # abgeschnittene Datei (Absturz beim Schreiben): PowerShell 7 liest unvollstaendiges JSON sonst still als Teilstand
    if (-not (($tt.StartsWith('[') -and $tt.EndsWith(']')) -or ($tt.StartsWith('{') -and $tt.EndsWith('}')))) { $r.State = 'Corrupt'; $r.Error = 'unvollstaendig (Anfang oder Ende fehlt)'; return $r }
    try { $r.Data = ConvertFrom-Json -InputObject $tt -ErrorAction Stop; $r.State = 'Ok' }
    catch { $r.State = 'Corrupt'; $r.Error = Format-HMSbShortError $_.Exception.Message }
    return $r
}
# Elemente eines gelesenen JSON-Arrays (leer bei $null)
function Get-HMSbJsonItems($Data) {
    if ($null -eq $Data) { return ,@() }
    $arr = @($Data | ForEach-Object { $_ } | Where-Object { $_ })
    return ,$arr
}
function Move-HMSbCorruptFile([string]$Path) {
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    $base = [System.IO.Path]::GetFileNameWithoutExtension($Path); $ext = [System.IO.Path]::GetExtension($Path)
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $dst = [System.IO.Path]::Combine($dir, "$base.defekt-$stamp$ext"); $i = 2
    while ([System.IO.File]::Exists($dst)) { $dst = [System.IO.Path]::Combine($dir, "$base.defekt-$stamp-$i$ext"); $i++ }
    [System.IO.File]::Move($Path, $dst)
    return $dst
}
# Lesen vor dem Schreiben: nicht lesbar = Fehler (nichts schreiben), defekt = beiseitelegen, melden, mit leerem Stand weiter
function Read-HMSbJsonForWrite([string]$Path) {
    $s = Read-HMSbJsonState $Path
    if ($s.State -eq 'Unreadable') { throw "$Path ist nicht lesbar ($($s.Error)) - nichts geschrieben, Datei unveraendert" }
    if ($s.State -ne 'Corrupt') { return $s.Data }
    $dst = ''
    try { $dst = Move-HMSbCorruptFile $Path } catch { throw "$Path ist beschaedigt und konnte nicht beiseitegelegt werden ($(Format-HMSbShortError $_.Exception.Message)) - nichts geschrieben, Datei unveraendert" }
    $txt = "Zustandsdatei $Path war beschaedigt ($($s.Error)) - beiseitegelegt als $([System.IO.Path]::GetFileName($dst)), neu begonnen"
    Write-HMSbLog $txt 'Warning'
    Add-HMSbStateNote $txt
    Write-HMSbEvent 'Warning' "HUMig Server-Backup auf ${env:COMPUTERNAME}: $txt"
    return $null
}
function Write-HMSbJsonFile([string]$Path, [string]$Text) {
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not [System.IO.Directory]::Exists($dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $tmp = "$Path.humig-$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [System.IO.File]::WriteAllText($tmp, $Text, (New-Object System.Text.UTF8Encoding($true)))
        for ($i = 1; $true; $i++) {
            try {
                if ([System.IO.File]::Exists($Path)) { [System.IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [System.IO.File]::Move($tmp, $Path) }
                break
            } catch {
                if ($i -lt 5) { Start-Sleep -Milliseconds 200; continue }
                # manche Datentraeger/Freigaben koennen Replace nicht: alte Datei beiseite, neue an ihren Platz, alte loeschen
                # (scheitert der zweite Schritt, kommt die alte Datei zurueck - nie ohne Datei)
                if (-not [System.IO.File]::Exists($Path)) { throw }
                $old = "$Path.humig-$([guid]::NewGuid().ToString('N')).alt"
                [System.IO.File]::Move($Path, $old)
                try { [System.IO.File]::Move($tmp, $Path) } catch { [System.IO.File]::Move($old, $Path); throw }
                try { [System.IO.File]::Delete($old) } catch { }
                break
            }
        }
    } catch {
        try { if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) } } catch { }
        throw
    }
}
function Write-HMSbJsonList([string]$Path, $Items) { Write-HMSbJsonFile $Path (ConvertTo-Json -InputObject @($Items) -Depth 5) }

# Verlauf (JSON-Array) lesen / ergaenzen
# Lesen fuer die Anzeige: beschaedigte Datei = leer + einmalige Meldung (beiseitegelegt wird erst beim naechsten Schreiben)
function Read-HMSbHistory([string]$Path) {
    $s = Read-HMSbJsonState $Path
    if ($s.State -eq 'Corrupt' -and -not $script:SbCorruptSeen.ContainsKey($Path)) {
        $script:SbCorruptSeen[$Path] = $true
        $txt = "Zustandsdatei $Path ist beschaedigt ($($s.Error)) - sie wird beim naechsten Eintrag beiseitegelegt (Name mit Datum) und neu begonnen"
        Write-HMSbLog $txt 'Warning'
        Add-HMSbStateNote $txt
    }
    if ($s.State -ne 'Ok') { return ,@() }
    $arr = Get-HMSbJsonItems $s.Data
    return ,$arr
}
function Add-HMSbHistory([string]$Path, $Entry) {
    $old = Read-HMSbJsonForWrite $Path
    $old = Get-HMSbJsonItems $old
    $arr = @($old) + @($Entry)
    if ($arr.Count -gt 1000) { $arr = @($arr[($arr.Count - 1000)..($arr.Count - 1)]) }
    Write-HMSbJsonList $Path $arr
}

# Eintraege aus einem Verlauf entfernen (Schluessel Datum|Host|Platte), Rueckgabe = Anzahl entfernt
function Remove-HMSbHistory([string]$Path, [string[]]$Keys) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return 0 }
    $k = @{}; foreach ($x in @($Keys)) { if ($x) { $k[$x.ToUpperInvariant()] = $true } }
    $old = Read-HMSbJsonForWrite $Path
    $old = Get-HMSbJsonItems $old
    $keep = @($old | Where-Object { -not $k.ContainsKey(("$($_.Date)|$($_.Host)|$($_.Disk)").ToUpperInvariant()) })
    $n = $old.Count - $keep.Count
    # beschaedigte Datei wurde beiseitegelegt: neu beginnen heisst ein gueltiger, leerer Verlauf
    if ($n -gt 0 -or -not [System.IO.File]::Exists($Path)) { Write-HMSbJsonList $Path $keep }
    return $n
}

# Platte gehoert zum Profil, wenn die Bezeichnung = Praefix oder Praefix-<...> ist
function Test-HMSbLabelMatch([string]$Label, [string]$Prefix) {
    if (-not $Label -or -not $Prefix) { return $false }
    return ($Label -ieq $Prefix -or $Label.StartsWith("$Prefix-", [System.StringComparison]::OrdinalIgnoreCase))
}
# Archiv-Platte: Bezeichnung <Prefix>-A<n> (ohne Prefix: jede Bezeichnung, die auf -A<n> endet)
function Test-HMSbArchiveLabel([string]$Label, [string]$Prefix) {
    if (-not $Label) { return $false }
    if ($Prefix) { return ($Label -imatch ('^' + [regex]::Escape($Prefix) + '-A\d+$')) }
    return ($Label -imatch '-A\d+$')
}

# ----------------------------------------------------------------------------
# Nach der Sicherung: Platte auswerfen oder offline schalten
# Je Platte im Profil: DiskAfter = { "<Bezeichnung>": "Eject" | "Offline" }
# Von HUMig offline geschaltete Platten: HKLM\SOFTWARE\HUMig\ServerBackup OfflineDisks ("<UniqueId>|<Bezeichnung>|<Datum>")
# ----------------------------------------------------------------------------
$script:SbRegKey = 'HKLM:\SOFTWARE\HUMig\ServerBackup'
function Get-HMSbAfterMode($Profile, [string]$Label) {
    if (-not $Profile -or -not $Label) { return '' }
    $m = $null
    try { $m = $Profile.DiskAfter } catch { }
    if ($null -eq $m) { return '' }
    $v = ''
    if ($m -is [System.Collections.IDictionary]) { foreach ($k in @($m.Keys)) { if ("$k" -ieq $Label) { $v = "$($m[$k])" } } }
    else { foreach ($pp in @($m.PSObject.Properties)) { if ($pp.Name -ieq $Label) { $v = "$($pp.Value)" } } }
    if ($v -match '^(Eject|Offline)$') { return $v }
    return ''
}
function Format-HMSbAfterMode([string]$Mode) {
    switch ($Mode) { 'Eject' { return 'auswerfen' } 'Offline' { return 'offline schalten' } default { return 'nichts tun' } }
}
function Get-HMSbDiskKey($Disk) {
    $k = "$($Disk.UniqueId)".Trim()
    if (-not $k) { $k = "$($Disk.SerialNumber)".Trim() }
    return $k
}
function Get-HMSbOfflineMarks {
    try { return @(@((Get-ItemProperty -LiteralPath $script:SbRegKey -Name OfflineDisks -ErrorAction Stop).OfflineDisks) | Where-Object { "$_" }) } catch { return @() }
}
function Set-HMSbOfflineMarks([string[]]$List) {
    try {
        $l = @($List | Where-Object { "$_" })
        if (-not (Test-Path -LiteralPath $script:SbRegKey)) { New-Item -Path $script:SbRegKey -Force | Out-Null }
        if ($l.Count) { New-ItemProperty -LiteralPath $script:SbRegKey -Name OfflineDisks -PropertyType MultiString -Value ([string[]]$l) -Force | Out-Null }
        else { Remove-ItemProperty -LiteralPath $script:SbRegKey -Name OfflineDisks -ErrorAction SilentlyContinue }
    } catch { }
}
# USB-Platte sicher entfernen (wie "Auswerfen" im Explorer) ueber CM_Request_Device_Eject - auch ohne Desktop (SYSTEM)
function Invoke-HMSbDiskEject([int]$Number) {
    if (-not ('HMSbEject' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class HMSbEject {
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, int ulFlags);
    [DllImport("cfgmgr32.dll")] static extern int CM_Get_Parent(out uint pdnDevInst, uint dnDevInst, int ulFlags);
    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)] static extern int CM_Request_Device_EjectW(uint dnDevInst, out int pVetoType, StringBuilder pszVetoName, int ulNameLength, int ulFlags);
    static string Request(uint inst) {
        StringBuilder sb = new StringBuilder(260);
        int veto;
        int cr = CM_Request_Device_EjectW(inst, out veto, sb, sb.Capacity, 0);
        if (cr == 0 && veto == 0) return "";
        return "CR " + cr + ", Veto " + veto + (sb.Length > 0 ? " " + sb.ToString() : "");
    }
    public static string Eject(string deviceId) {
        uint inst;
        int cr = CM_Locate_DevNodeW(out inst, deviceId, 0);
        if (cr != 0) return "Geraet nicht gefunden (CR " + cr + ")";
        string r1 = "kein uebergeordnetes Geraet";
        uint parent;
        if (CM_Get_Parent(out parent, inst, 0) == 0) { r1 = Request(parent); if (r1 == "") return ""; }
        string r2 = Request(inst);
        if (r2 == "") return "";
        return r1 + " / " + r2;
    }
}
'@
    }
    $dd = @(Get-CimInstance -ClassName Win32_DiskDrive -Filter "Index=$Number" -ErrorAction Stop)[0]
    if (-not $dd) { throw "Datentraeger $Number nicht gefunden" }
    return [HMSbEject]::Eject("$($dd.PNPDeviceID)")
}
# Ereignisanzeige (Anwendung, Quelle HUMig): 1000 = OK, 1001 = Warnung, 1002 = Fehler - fuer Ueberwachung/Benachrichtigung
function Write-HMSbEvent([string]$Status, [string]$Message) {
    try {
        $exists = $false
        try { $exists = [System.Diagnostics.EventLog]::SourceExists('HUMig') } catch { }
        if (-not $exists) { New-EventLog -LogName Application -Source 'HUMig' -ErrorAction Stop }
        $type = switch ($Status) { 'OK' { 'Information' } 'Warning' { 'Warning' } default { 'Error' } }
        $id = switch ($Status) { 'OK' { 1000 } 'Warning' { 1001 } default { 1002 } }
        if ($Message.Length -gt 30000) { $Message = $Message.Substring(0, 30000) }
        Write-EventLog -LogName Application -Source 'HUMig' -EntryType $type -EventId $id -Message $Message -ErrorAction Stop
    } catch { }
}
# ----------------------------------------------------------------------------
# Neustart ausstehend / abgebrochene Laeufe
# Ein Neustart durch Windows Update (ausserhalb der Nutzungszeit) beendet eine laufende Sicherung ohne Verlauf und Meldung.
# Vor dem Lauf: ausstehenden Neustart erkennen. Waehrend des Laufs: Markierung laufend_<Profil>.json neben dem Verlauf im
# Tool-Ordner; fehlt am Ende das Aufraeumen (Neustart, Absturz, Abmelden), erkennt der naechste Start den Abbruch.
# ----------------------------------------------------------------------------
# Gruende fuer einen ausstehenden Neustart (leer = keiner). Registry-Pfade wie von Windows Update/CBS gesetzt.
function Get-HMSbPendingReboot {
    $r = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $r.Add('Windows Update') }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $r.Add('Windows-Komponenten (Updates/Features)') }
    try { $v = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Updates' -Name UpdateExeVolatile -ErrorAction Stop).UpdateExeVolatile; if ([int]$v -ne 0) { $r.Add('Installationsprogramm') } } catch { }
    try {
        $a = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName' -ErrorAction Stop).ComputerName
        $n = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName' -ErrorAction Stop).ComputerName
        if ("$a" -and "$n" -and "$a" -ne "$n") { $r.Add('Computername geaendert') }
    } catch { }
    return $r.ToArray()
}
# Nutzungszeit von Windows Update als Text ('6-21 Uhr'), '' wenn unbekannt
function Get-HMSbActiveHours {
    try {
        $k = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -ErrorAction Stop
        if ($null -ne $k.ActiveHoursStart -and $null -ne $k.ActiveHoursEnd) { return ('{0}-{1} Uhr' -f [int]$k.ActiveHoursStart, [int]$k.ActiveHoursEnd) }
    } catch { }
    return ''
}
# Hinweistext (rein, testbar)
function Format-HMSbPendingReboot([string[]]$Reasons, [string]$ActiveHours = '') {
    $r = @($Reasons | Where-Object { "$_".Trim() })
    if (-not $r.Count) { return '' }
    $w = if ($ActiveHours) { "ausserhalb der Nutzungszeit ($ActiveHours)" } else { 'ausserhalb der Nutzungszeit' }
    return "Neustart ausstehend ($($r -join ', ')) - Windows startet den Server $w evtl. selbst neu, auch mitten in der Sicherung. Vorher neu starten oder den automatischen Neustart abschalten."
}

$script:SbRunMarkerPrefix = 'laufend_'
# Name mit Prozess-ID: zwei gleichzeitige Laeufe desselben Profils ueberschreiben/loeschen sich nicht gegenseitig die Markierung
function Get-HMSbRunMarkerPath([string]$Dir, [string]$ProfileName, [int]$ProcessId = $PID) { return [System.IO.Path]::Combine($Dir, ('{0}{1}_{2}.json' -f $script:SbRunMarkerPrefix, (ConvertTo-HMSbSafeName $ProfileName), $ProcessId)) }
function Get-HMSbBootTime { try { return ([datetime](Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime).ToString('o') } catch { return '' } }
function Set-HMSbRunMarker($Ctx, [string]$Report, [datetime]$Started) {
    if (-not $Ctx.LocalHistory) { return }
    $dir = Split-Path "$($Ctx.LocalHistory)" -Parent
    try {
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $ps = ''; try { $ps = (Get-Process -Id $PID -ErrorAction Stop).StartTime.ToString('o') } catch { }
        $m = [ordered]@{
            Profile = "$($Ctx.Profile)"; Host = $env:COMPUTERNAME; Disk = "$($Ctx.DiskLabel)"; DiskSerial = "$($Ctx.DiskSerial)"; Report = $Report
            Started = $Started.ToString('o'); Pid = $PID; ProcStart = $ps; Boot = (Get-HMSbBootTime)
            VMs = (@($Ctx.VMs) -join ', '); Volumes = (@($Ctx.Volumes) -join ', '); Version = "$($Ctx.Version)"; Kind = $(if ($Ctx.Scheduled) { 'Zeitplan' } else { 'Oberflaeche' })
        }
        # ueber eine Hilfsdatei: ein anderer Prozess (Resolve-HMSbAbortedRuns) liest nie eine halb geschriebene Markierung
        Write-HMSbJsonFile (Get-HMSbRunMarkerPath $dir "$($Ctx.Profile)") ($m | ConvertTo-Json)
    } catch { Write-HMSbLog "Laufend-Markierung nicht geschrieben: $($_.Exception.Message)" 'Debug' }
}
function Clear-HMSbRunMarker($Ctx) {
    if (-not $Ctx.LocalHistory) { return }
    try { Remove-Item -LiteralPath (Get-HMSbRunMarkerPath (Split-Path "$($Ctx.LocalHistory)" -Parent) "$($Ctx.Profile)") -Force -ErrorAction SilentlyContinue } catch { }
}
# Laufende Server-Backups (lebende Markierungen, auch aus anderen Prozessen, z.B. ein SYSTEM-Lauf im Hintergrund)
function Get-HMSbAliveRuns([string]$Dir, [string]$ProfileName = '') {
    $out = @()
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $out }
    $boot = Get-HMSbBootTime
    $flt = if ($ProfileName) { "$($script:SbRunMarkerPrefix)$(ConvertTo-HMSbSafeName $ProfileName)_*.json" } else { "$($script:SbRunMarkerPrefix)*.json" }
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter $flt -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '\.json$') { continue }   # Filter *.json trifft unter Windows auch *.json.pruefe nicht, sicherheitshalber
        $m = $null; try { $m = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        if (-not $m) { continue }
        if ($ProfileName -and "$($m.Profile)" -ne $ProfileName) { continue }
        if (Test-HMSbRunAlive $m $boot) { $out += $m }
    }
    return $out
}

# ----------------------------------------------------------------------------
# Server-Backup im Hintergrund: einmalige Aufgabe als SYSTEM ohne Ausloeser (Start nur per Start-ScheduledTask)
# ----------------------------------------------------------------------------
$script:SbOnceWord = 'sofort'
# Profilnamen: beim Anlegen/Umbenennen nur Buchstaben, Ziffern, Leerzeichen und - _ . ( )
function Test-HMSbProfileName([string]$Name) { return ("$Name" -match '^[\w\- .()]{1,40}$') }
# Zeichen, die das Argument der Aufgabe ("...") oder die Pruefung der Aufgabe (Handy-Fernbedienung) brechen
function Test-HMSbTaskSafeName([string]$Name) { return ("$Name".Trim() -and "$Name" -notmatch '["|*?\[\]\x00-\x1F]') }
function ConvertTo-HMSbTaskPart([string]$Name) { return ("$Name" -replace '[\\/:*?"<>|\[\]]', '_') }
function Test-HMSbDiskLabel([string]$Label) { return ("$Label" -match '^[A-Za-z0-9_\-]{1,32}$') }
# Argumente fuer Functions\ServerBackup-Task.ps1 (genau das Format, das UI-Remote prueft)
function Get-HMSbTaskArgument([string]$TaskFile, [string]$ProfileName, [string[]]$VMs, [string[]]$Volumes, [bool]$HostConfig, [bool]$HostSystem, [bool]$Verify, [string]$DiskLabel = '') {
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$TaskFile`" -ProfileName `"$ProfileName`""
    $v = @($VMs | Where-Object { "$_".Trim() }); $l = @($Volumes | Where-Object { "$_".Trim() })
    if ($v.Count) { $arg += " -VMs `"$($v -join '|')`"" }
    if ($l.Count) { $arg += " -Volumes `"$($l -join '|')`"" }
    if ($HostConfig) { $arg += ' -HostConfig' }
    if ($HostSystem) { $arg += ' -HostSystem' }
    if (-not $Verify) { $arg += ' -NoVerify' }
    $arg += ' -Explicit'
    if ($DiskLabel) { $arg += " -DiskLabel `"$DiskLabel`"" }
    return $arg
}
# Zeitpunkt aus dem Aufgabennamen "Server-Backup - <Profil> - sofort dd.MM.yyyy HH-mm[ (n)]"; $null = keine Hintergrund-Aufgabe
function Get-HMSbOnceTaskTime([string]$TaskName) {
    if ("$TaskName" -notmatch "^Server-Backup - .+ - $($script:SbOnceWord) (\d{2}\.\d{2}\.\d{4} \d{2}-\d{2})( \(\d+\))?$") { return $null }
    $t = [datetime]::MinValue
    if ([datetime]::TryParseExact($Matches[1], 'dd.MM.yyyy HH-mm', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$t)) { return $t }
    return $null
}
# Erledigte Hintergrund-Aufgaben entfernen: nicht laufend und aelter als 10 min (Ergebnis steht im Verlauf). $Except = eigener Name
function Remove-HMSbStaleOnceTasks([string]$Except = '', [int]$Minutes = 10) {
    $out = @()
    $tasks = @(); try { $tasks = @(Get-ScheduledTask -TaskPath '\HUMig\' -ErrorAction Stop | Where-Object { $_.TaskName -like 'Server-Backup*' }) } catch { return $out }
    foreach ($t in $tasks) {
        if ($Except -and "$($t.TaskName)" -eq $Except) { continue }
        $at = Get-HMSbOnceTaskTime "$($t.TaskName)"
        if ($null -eq $at) { continue }
        if (@($t.Triggers | Where-Object { $_ }).Count) { continue }   # hat einen Ausloeser: keine Hintergrund-Aufgabe von HUMig
        if ("$($t.State)" -in @('Running', 'Queued')) { continue }
        if (((Get-Date) - $at).TotalMinutes -lt $Minutes) { continue }
        try { Unregister-ScheduledTask -TaskPath $t.TaskPath -TaskName $t.TaskName -Confirm:$false -ErrorAction Stop; $out += "$($t.TaskName)" } catch { }
    }
    return $out
}
# Zeitpunkt aus der Markierung (Text im Format 'o' oder - PowerShell 7 wandelt beim Einlesen um - schon DateTime); $null = unbekannt
function ConvertTo-HMSbTime($Value) {
    if ($null -eq $Value -or "$Value" -eq '') { return $null }
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    try { return ([datetime]::Parse("$Value", [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime() } catch { return $null }
}
function Test-HMSbSameTime($A, $B) {
    $x = ConvertTo-HMSbTime $A; $y = ConvertTo-HMSbTime $B
    if ($null -eq $x -or $null -eq $y) { return $true }   # unbekannt: nicht als Abweichung werten
    return ([Math]::Abs(($x - $y).TotalSeconds) -lt 2)
}
# Systemstart seit der Markierung geaendert? Grosse Toleranz (10 min): LastBootUpTime wird aus Uhrzeit minus Laufzeit
# berechnet und verschiebt sich bei jeder Zeitkorrektur (NTP, Domaene, Hyper-V-Zeitsynchronisierung)
function Test-HMSbBootChanged($MarkerBoot, $BootNow) {
    $x = ConvertTo-HMSbTime $MarkerBoot; $y = ConvertTo-HMSbTime $BootNow
    if ($null -eq $x -or $null -eq $y) { return $false }
    return ([Math]::Abs(($x - $y).TotalMinutes) -ge 10)
}
# Laeuft der Vorgang der Markierung noch? Massgeblich: Prozess mit dieser ID und derselben Prozess-Startzeit (Kernel-Zeit, stabil).
# Nur wenn die Prozess-Startzeit unbekannt ist, entscheidet zusaetzlich der Systemstart (mit grosser Toleranz).
function Test-HMSbRunAlive($Marker, $BootNow = '') {
    if (-not $Marker) { return $false }
    $p = $null; try { $p = Get-Process -Id ([int]$Marker.Pid) -ErrorAction Stop } catch { return $false }
    $ps = $null; try { $ps = $p.StartTime } catch { }
    if ($null -ne $ps -and "$($Marker.ProcStart)") { return (Test-HMSbSameTime $Marker.ProcStart $ps) }
    return (-not (Test-HMSbBootChanged $Marker.Boot $BootNow))
}
# Ursache eines Abbruchs aus dem Systemprotokoll (rein auswertbar: $Events = Ereignisse mit Id, TimeCreated, Properties)
function Get-HMSbAbortReason([datetime]$Since, $Events = $null, $Until = $null) {
    if ($null -eq $Events) {
        $fh = @{ LogName = 'System'; Id = 1074, 6008, 41; StartTime = $Since }
        if ($null -ne $Until) { $fh.EndTime = ([datetime]$Until).AddMinutes(5) }
        try { $Events = @(Get-WinEvent -FilterHashtable $fh -ErrorAction Stop | Sort-Object TimeCreated) } catch { $Events = @() }
    }
    foreach ($e in @($Events | Where-Object { $_ -and $_.TimeCreated -ge $Since -and ($null -eq $Until -or $_.TimeCreated -le ([datetime]$Until).AddMinutes(5)) } | Sort-Object TimeCreated)) {
        $t = ([datetime]$e.TimeCreated).ToString('dd.MM.yyyy HH:mm')
        $pv = @($e.Properties | ForEach-Object { "$($_.Value)" })
        switch ([int]$e.Id) {
            1074 {
                $proc = if ($pv.Count -gt 0) { Split-Path ($pv[0] -replace '\s*\(.*$', '') -Leaf } else { '' }
                $why = if ($pv.Count -gt 2) { $pv[2] } else { '' }
                $kind = if ($pv.Count -gt 4 -and $pv[4]) { $pv[4] } else { 'Neustart/Herunterfahren' }
                # Windows Update: ausloesender Prozess oder (sprachunabhaengig) Grund-Code Service Pack/Hotfix/Upgrade/Aktualisierung
                $code = if ($pv.Count -gt 3) { "$($pv[3])".Trim() } else { '' }
                $wu = if ($proc -match '^(MoUsoCoreWorker|TrustedInstaller|usoclient|wuauclt)\.exe$' -or $code -match '^0x8002(0010|0011|0002|0003)$') { ' (Windows Update)' } else { '' }
                return "$kind am $t$wu - ausgeloest von $(if ($proc) { $proc } else { 'unbekannt' })$(if ($why) { ": $why" })"
            }
            6008 { return "unerwartetes Herunterfahren vor $t (Stromausfall, Absturz oder Ausschalten)" }
            41 { return "Neustart ohne sauberes Herunterfahren am $t (Stromausfall, Absturz oder Ausschalten)" }
        }
    }
    return 'HUMig wurde waehrend der Sicherung beendet (z. B. Abmelden, Task-Manager) - kein Neustart im Systemprotokoll'
}
# Abgebrochene Laeufe finden und festhalten: Verlauf (Tool-Ordner + Platte, falls angesteckt), Abbruch.txt, Ereignisanzeige,
# Teams (falls Core-Notify geladen). Rueckgabe: Liste der Meldungen. Markierung wird danach geloescht.
function Resolve-HMSbAbortedRuns([string]$LocalHistory, [string]$Version = '', [switch]$NoNotify) {
    $out = New-Object System.Collections.Generic.List[object]
    if (-not $LocalHistory) { return $out.ToArray() }
    $dir = Split-Path $LocalHistory -Parent
    if (-not (Test-Path -LiteralPath $dir)) { return $out.ToArray() }
    $boot = Get-HMSbBootTime
    # liegengebliebene Uebernahmen (Pruefung wurde nach dem Umbenennen unterbrochen) nach 10 min wieder freigeben
    foreach ($o in @(Get-ChildItem -LiteralPath $dir -Filter "$($script:SbRunMarkerPrefix)*.json.pruefe" -File -ErrorAction SilentlyContinue)) {
        if ($o.Name -notmatch '\.json\.pruefe$' -or $o.LastWriteTime -gt (Get-Date).AddMinutes(-10)) { continue }
        $back = $o.FullName -replace '\.pruefe$', ''
        try { if (-not [System.IO.File]::Exists($back)) { [System.IO.File]::Move($o.FullName, $back) } } catch { }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter "$($script:SbRunMarkerPrefix)*.json" -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -notmatch '\.json$') { continue }
        $m = $null; try { $m = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        if (-not $m) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue; continue }
        if (Test-HMSbRunAlive $m $boot) { continue }
        # Markierung atomar uebernehmen: prueft gleichzeitig ein zweiter Vorgang (Zeitplan + Oberflaeche), meldet nur einer
        $claim = "$($f.FullName).pruefe"
        try { [System.IO.File]::Move($f.FullName, $claim) } catch { continue }
        try { [System.IO.File]::SetLastWriteTime($claim, [datetime]::Now) } catch { }   # Zeitpunkt der Uebernahme (Move behaelt die alte Zeit)
        $st = [datetime]::Now; $t0 = ConvertTo-HMSbTime $m.Started; if ($null -ne $t0) { $st = $t0.ToLocalTime() }
        # Ursache aus dem Systemprotokoll nur, wenn seither neu gestartet wurde - sonst war es kein Neustart
        $why = if (Test-HMSbBootChanged $m.Boot $boot) {
            $bn = ConvertTo-HMSbTime $boot
            Get-HMSbAbortReason $st -Until $(if ($null -ne $bn) { $bn.ToLocalTime() } else { $null })
        } else { 'HUMig wurde waehrend der Sicherung beendet (z. B. Abmelden, Task-Manager) - kein Neustart seither' }
        $note = "ABGEBROCHEN: $why"
        $entry = [pscustomobject][ordered]@{
            Date = $st.ToString('yyyy-MM-dd HH:mm'); Profile = "$($m.Profile)"; Host = "$($m.Host)"; Disk = "$($m.Disk)"; DiskSerial = "$($m.DiskSerial)"
            VMs = ''; VmsFailed = "$($m.VMs)"; Volumes = "$($m.Volumes)"; VolVersionId = ''; Status = 'Error'; Minutes = [math]::Round(((Get-Date) - $st).TotalMinutes, 1); SizeGB = 0; VersionId = ''
            HostConfig = $false; HostSystem = $false; HostVersionId = ''; Note = $note; Tool = "HUMig $(if ($m.Version) { $m.Version } else { $Version })"
            Report = $(if ("$($m.Report)") { Split-Path "$($m.Report)" -Leaf } else { '' }); Health = ''; HealthText = ''; Export = ''; ExportStatus = ''; Aborted = $true
        }
        try { Add-HMSbHistory $LocalHistory $entry } catch { }
        $rep = "$($m.Report)"
        if ($rep -and (Test-Path -LiteralPath $rep)) {
            try { Add-HMSbHistory (Join-Path (Split-Path $rep -Parent) 'history.json') $entry } catch { }
            try { Set-Content -LiteralPath (Join-Path $rep 'Abbruch.txt') -Value @("Server-Backup '$($m.Profile)' auf $($m.Host) - gestartet $($st.ToString('dd.MM.yyyy HH:mm')) ($($m.Kind))", "ABGEBROCHEN: $why", '', 'Was bis dahin gesichert war, zeigt "Versionen auf der Platte". Sicherung erneut starten.') -Encoding UTF8 } catch { }
        }
        $txt = "Server-Backup '$($m.Profile)' auf $($m.Host) ABGEBROCHEN (gestartet $($st.ToString('dd.MM.yyyy HH:mm')), $($m.Kind)): $why"
        Write-HMSbEvent 'Error' "$txt`nPlatte: $($m.Disk)`nHUMig $Version"
        if (-not $NoNotify -and (Get-Command Send-HMNotify -ErrorAction SilentlyContinue)) {
            try { [void](Send-HMNotify -Title "Server-Backup '$($m.Profile)' auf $($m.Host) ABGEBROCHEN" -Lines @("Gestartet: $($st.ToString('dd.MM.yyyy HH:mm')) ($($m.Kind))", "Ursache: $why", "Platte: $($m.Disk)", 'Sicherung erneut starten.') -Level 'Error' -Category 'SbError' -SbProfile "$($m.Profile)") } catch { }
        }
        Remove-Item -LiteralPath $claim -Force -ErrorAction SilentlyContinue
        $out.Add([pscustomobject]@{ Profile = "$($m.Profile)"; Started = $st; Reason = $why; Text = $txt })
    }
    return $out.ToArray()
}

# VMs mit Dateien auf dem Systemlaufwerk (werden beim Host-System / -allCritical beruehrt)
# $Vms: Objekte mit Name, Paths (virtuelle Festplatten), VmPath, ConfigPath
function Get-HMSbSysDriveVms($Vms, [string]$SysDrive = $env:SystemDrive) {
    $sd = "$SysDrive".TrimEnd('\').ToUpper() + '\'
    $out = @()
    foreach ($v in @($Vms)) {
        if (-not $v -or -not "$($v.Name)") { continue }
        $disks = @(@($v.Paths) | Where-Object { "$_".ToUpper().StartsWith($sd) } | ForEach-Object { "$_" })
        $cfg = @(@("$($v.VmPath)", "$($v.ConfigPath)") | Where-Object { "$_".ToUpper().StartsWith($sd) } | Select-Object -Unique)
        if ($disks.Count -or $cfg.Count) { $out += [pscustomobject]@{ Name = "$($v.Name)"; Disks = $disks; Config = $cfg; ConfigOnly = (-not $disks.Count) } }
    }
    return $out
}
function Format-HMSbSysDriveVms($List, [string]$SysDrive = $env:SystemDrive) {
    $l = @($List | Where-Object { $_ })
    if (-not $l.Count) { return '' }
    $sd = "$SysDrive".TrimEnd('\').ToUpper()
    $t = @()
    $a = @($l | Where-Object { -not $_.ConfigOnly })
    $b = @($l | Where-Object { $_.ConfigOnly })
    if ($a.Count) {
        $t += "ACHTUNG - virtuelle Festplatten auf ${sd} - diese VMs werden beim Host-System mitgesichert (deutlich mehr Zeit und Platz, die VM wird dabei evtl. kurz angehalten):"
        foreach ($x in $a) { $t += "  $($x.Name): $(@($x.Disks) -join ', ')" }
    }
    if ($b.Count) {
        $t += "Hinweis - nur VM-Konfiguration auf ${sd} (klein): $(@($b | ForEach-Object { $_.Name }) -join ', ')"
        $t += "  Ob die Windows Server-Sicherung diese VMs beim Host-System ganz mitnimmt, ist nicht sicher - nach dem ersten Lauf wbadmin-HostSystem.log im Berichtsordner pruefen."
    }
    return ($t -join "`n")
}
# Gewaehlte VMs mit Dateien auf dem Systemlaufwerk, das auch die Host-Sicherung (-allCritical) sichert. Belegt aus zwei Fehllaeufen:
# lag die Konfiguration einer VM auf C: und liefen VMs und Host-System in einem Profil auf dieselbe Platte, nahm wbadmin C: in die
# VM-Sicherung auf; beim naechsten Lauf scheiterte die VM-Sicherung beim Ausraeumen der alten Host-Sicherung (0x80070091).
# $VmInfos: Objekte aus Get-HMSbVmList (Name, Paths, VmPath, ConfigPath, Checkpoints, SnapshotPath). Pruefpunkt-Pfad nur bei vorhandenen Pruefpunkten.
# Rueckgabe: Liste @{ Name; Kinds (Festplatte, Konfiguration, VM-Ordner, Pruefpunkte); Drive }
function Get-HMSbHostSysOverlap($VmInfos, [string]$SysDrive = $env:SystemDrive) {
    $sd = "$SysDrive".Trim().TrimEnd('\').ToUpper() + '\'
    if ($sd -eq '\') { return @() }
    # <Systemlaufwerk>:\ClusterStorage\ sind Cluster Shared Volumes (eigene Volumes), nicht das Systemlaufwerk. Andere Bereitstellungspunkte
    # (Volume als Ordner eingebunden) werden ohne zusaetzliche Abfrage nicht erkannt: Grenze.
    $on = { param($p) $q = "$p".Trim().ToUpper(); $q.StartsWith($sd) -and -not $q.StartsWith($sd + 'CLUSTERSTORAGE\') }
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($v in @($VmInfos | Where-Object { $_ })) {
        if (-not "$($v.Name)") { continue }
        $kinds = @()
        if (@(@($v.Paths) | Where-Object { & $on $_ }).Count) { $kinds += 'Festplatte' }
        if (& $on $v.ConfigPath) { $kinds += 'Konfiguration' } elseif (& $on $v.VmPath) { $kinds += 'VM-Ordner' }
        if ([int]"0$($v.Checkpoints)" -gt 0 -and $v.PSObject.Properties['SnapshotPath'] -and (& $on $v.SnapshotPath)) { $kinds += 'Pruefpunkte' }
        if ($kinds.Count) { $out.Add([pscustomobject]@{ Name = "$($v.Name)"; Kinds = $kinds; Drive = $sd.TrimEnd('\') }) }
    }
    return $out.ToArray()
}
# Text dazu: VM-Name, Art der Datei, Laufwerk, Abhilfe. -Short: nur der erste Teil (fuer die Karte)
function Format-HMSbHostSysOverlap($List, [switch]$Short) {
    $l = @($List | Where-Object { $_ })
    if (-not $l.Count) { return '' }
    $sd = "$($l[0].Drive)"
    $head = "VM-Dateien auf ${sd}, das auch die Host-Sicherung sichert: $(@($l | ForEach-Object { "$($_.Name) ($(@($_.Kinds) -join ', '))" }) -join '; ')."
    if ($Short) { return $head }
    return "$head Werden VMs und Host-System im selben Lauf auf dieselbe Platte gesichert, kann wbadmin ${sd} schon in die VM-Sicherung aufnehmen; beim naechsten Lauf scheitert die VM-Sicherung dann beim Ausraeumen der alten Host-Sicherung (Fehler 0x80070091, keine VM gesichert). Abhilfe: VM-Dateien auf ein anderes Laufwerk verschieben oder VMs und Host-System auf getrennte Platten sichern."
}
# Veto-Grund von CM_Request_Device_Eject lesbar machen (PNP_VETO_TYPE)
function Format-HMSbVeto([string]$Result) {
    if ($Result -notmatch 'Veto (\d+)') { return $Result }
    $t = switch ([int]$Matches[1]) {
        1 { 'Legacy-Geraet' } 2 { 'wird gerade geschlossen' } 3 { 'ein Programm verwendet die Platte' } 4 { 'ein Dienst verwendet die Platte' }
        5 { 'Dateien/Volume auf der Platte sind noch geoeffnet' } 6 { 'ein anderes Geraet verhindert es' } 7 { 'Treiber verhindert es' }
        9 { 'zu wenig Strom' } 10 { 'Geraet nicht abschaltbar' } 12 { 'fehlende Rechte' } 13 { 'bereits entfernt' } default { 'Grund unbekannt' }
    }
    return "$t - $Result"
}
# Platte offline schalten + als "von HUMig offline" merken
function Set-HMSbDiskOffline([int]$Number, [string]$Label) {
    $disk = Get-Disk -Number $Number -ErrorAction Stop
    if ($disk.IsBoot -or $disk.IsSystem) { throw "Datentraeger $Number ist System-/Startplatte" }
    Set-Disk -Number $Number -IsOffline $true -ErrorAction Stop
    $k = Get-HMSbDiskKey $disk
    if ($k) { Set-HMSbOfflineMarks (@(Get-HMSbOfflineMarks | Where-Object { "$_".Split('|')[0] -ne $k }) + @("$k|$Label|$((Get-Date).ToString('yyyy-MM-dd HH:mm'))")) }
}
# Auswerfen mit Wiederholung (die Windows Server-Sicherung gibt die Platte nach dem Lauf teils erst nach einigen Sekunden frei)
function Invoke-HMSbDiskEjectRetry([int]$Number, [int]$Tries = 3, [int]$WaitSec = 10) {
    $r = ''
    for ($i = 1; $i -le $Tries; $i++) {
        $r = Invoke-HMSbDiskEject -Number $Number
        if (-not $r) { return '' }
        if ($i -lt $Tries) { Start-Sleep -Seconds $WaitSec }
    }
    return (Format-HMSbVeto $r)
}
function Invoke-HMSbAfterBackup([string]$Letter, [string]$Mode, [string]$Label) {
    if ($Mode -notmatch '^(Eject|Offline)$') { return }
    $L = "$Letter".TrimEnd(':')
    $disk = $null
    try { $disk = Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop } catch { Write-HMSbLog "Nach der Sicherung: Datentraeger von ${L}: nicht ermittelt - $($_.Exception.Message)" 'Warning'; return }
    if ($disk.IsBoot -or $disk.IsSystem -or "$($disk.BusType)" -notmatch '^(USB|7)$') { Write-HMSbLog "Nach der Sicherung: ${L}: ist keine USB-Platte - wird nicht $(if ($Mode -eq 'Eject') { 'ausgeworfen' } else { 'offline geschaltet' })" 'Warning'; return }
    try { Write-VolumeCache -DriveLetter $L -ErrorAction Stop } catch { }
    if ($Mode -eq 'Offline') {
        try {
            Set-HMSbDiskOffline -Number $disk.Number -Label $Label
            Write-HMSbLog "Platte $Label offline geschaltet (Datentraeger $($disk.Number), kein Laufwerksbuchstabe mehr). Wieder online: HUMig ""Neu laden"", naechster geplanter Lauf oder Datentraegerverwaltung." 'Success'
        } catch { Write-HMSbLog "Platte $Label konnte nicht offline geschaltet werden: $($_.Exception.Message)" 'Warning' }
    } else {
        try {
            $r = Invoke-HMSbDiskEjectRetry -Number $disk.Number
            if ($r) {
                Write-HMSbLog "Platte $Label liess sich nicht auswerfen ($r) - wird stattdessen offline geschaltet." 'Warning'
                try { Set-HMSbDiskOffline -Number $disk.Number -Label $Label; Write-HMSbLog "Platte $Label offline geschaltet (kein Laufwerksbuchstabe mehr) - kann abgezogen werden." 'Success' }
                catch { Write-HMSbLog "Platte $Label konnte auch nicht offline geschaltet werden: $($_.Exception.Message)" 'Warning' }
            }
            else { Write-HMSbLog "Platte $Label ausgeworfen - kann abgezogen werden (bis zum erneuten Anstecken nicht mehr verfuegbar)." 'Success' }
        } catch { Write-HMSbLog "Platte $Label auswerfen: $($_.Exception.Message)" 'Warning' }
    }
}

# Bezeichnung einer Platte wurde geaendert: Verlauf auf der Platte (alle Eintraege gehoeren zu ihr) und
# die passenden Eintraege im Tool-Ordner (gleicher Lauf = Datum/Host/Profil auch auf der Platte) nachziehen
function Sync-HMSbDiskLabel([string]$Letter, [string]$Label, [string]$LocalHistory) {
    if (-not $Label) { return 0 }
    $f = "$($Letter):\$($script:SbDirName)\history.json"
    if (-not (Test-Path -LiteralPath $f)) { return 0 }
    $disk = Read-HMSbHistory $f
    $disk = @($disk)
    if (-not $disk.Count) { return 0 }
    $n = 0
    $keys = @{}
    foreach ($e in $disk) {
        $keys["$($e.Date)|$($e.Host)|$($e.Profile)"] = $true
        if ("$($e.Disk)" -ne $Label) { $e.Disk = $Label; $n++ }
    }
    if ($n) { Write-HMSbJsonList $f $disk }
    if ($LocalHistory -and (Test-Path -LiteralPath $LocalHistory)) {
        $loc = Read-HMSbHistory $LocalHistory
        $loc = @($loc)
        $m = 0
        foreach ($e in $loc) {
            if ($keys.ContainsKey("$($e.Date)|$($e.Host)|$($e.Profile)") -and "$($e.Disk)" -ne $Label) { $e.Disk = $Label; $m++ }
        }
        if ($m) { Write-HMSbJsonList $LocalHistory $loc }
        $n += $m
    }
    return $n
}

# Profile auf der Platte (profiles.json) - Wiederherstellung der Profile nach Verlust des Hosts
function Read-HMSbDiskProfiles([string]$Dir) {
    $f = Join-Path $Dir 'profiles.json'
    return (Read-HMSbHistory $f)
}
function Save-HMSbDiskProfile([string]$Dir, $Profile) {
    $f = Join-Path $Dir 'profiles.json'
    $old = Read-HMSbJsonForWrite $f
    $old = Get-HMSbJsonItems $old
    $name = "$($Profile.Name)"
    $arr = @(@($old) | Where-Object { "$($_.Name)" -ne $name }) + @($Profile)
    Write-HMSbJsonList $f $arr
}
# Profil umbenennen in Verlauf/Profil-Dateien (Tool-Ordner oder Platte); Rueckgabe: Anzahl geaenderter Eintraege
function Rename-HMSbProfileInFile([string]$Path, [string]$Old, [string]$New) {
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $arr = Read-HMSbJsonForWrite $Path
    $arr = Get-HMSbJsonItems $arr
    $n = 0
    foreach ($e in $arr) {
        if ($e.PSObject.Properties['Profile'] -and "$($e.Profile)" -eq $Old) { $e.Profile = $New; $n++ }
        if ($e.PSObject.Properties['DiskPrefix'] -and $e.PSObject.Properties['Name'] -and "$($e.Name)" -eq $Old) { $e.Name = $New; $n++ }
    }
    if ($n -or -not [System.IO.File]::Exists($Path)) { Write-HMSbJsonList $Path $arr }
    return $n
}

# ----------------------------------------------------------------------------
# Host-Konfiguration: JSON + HTML + Wiederherstellungs-Skript fuer virtuelle Switches
# ----------------------------------------------------------------------------
function Get-HMSbVlanInfo($Adapter) {
    $r = [ordered]@{ VlanMode = ''; AccessVlanId = ''; NativeVlanId = ''; AllowedVlans = '' }
    try {
        $vl = Get-VMNetworkAdapterVlan -VMNetworkAdapter $Adapter -ErrorAction Stop
        if ($vl) {
            $r.VlanMode = "$($vl.OperationMode)"
            $r.AccessVlanId = "$($vl.AccessVlanId)"
            $r.NativeVlanId = "$($vl.NativeVlanId)"
            $r.AllowedVlans = "$($vl.AllowedVlanIdListString)"
            if (-not $r.AllowedVlans -and $vl.AllowedVlanIdList) { $r.AllowedVlans = (@($vl.AllowedVlanIdList) -join ',') }
        }
    } catch { }
    return $r
}

function Export-HMSbHostConfig {
    param([Parameter(Mandatory)][string]$Dest)
    if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
    $warn = @()
    $cfg = [ordered]@{ Created = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); Host = $env:COMPUTERNAME; Domain = "$env:USERDNSDOMAIN"; OS = '' }
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop; $cfg.OS = "$($os.Caption) ($($os.Version))" } catch { }

    $hv = Test-HMSbHyperVHost
    $cfg.HyperV = $hv
    # Hyper-V-Host
    $cfg.VMHost = $null
    if ($hv) { try {
        $h = Get-VMHost -ErrorAction Stop
        $cfg.VMHost = [ordered]@{
            VirtualHardDiskPath = "$($h.VirtualHardDiskPath)"; VirtualMachinePath = "$($h.VirtualMachinePath)"
            LogicalProcessorCount = $h.LogicalProcessorCount; MemoryCapacityGB = [math]::Round([double]$h.MemoryCapacity / 1GB, 1)
            NumaSpanningEnabled = [bool]$h.NumaSpanningEnabled; EnableEnhancedSessionMode = [bool]$h.EnableEnhancedSessionMode
            VirtualMachineMigrationEnabled = [bool]$h.VirtualMachineMigrationEnabled; MaximumVirtualMachineMigrations = $h.MaximumVirtualMachineMigrations
            MaximumStorageMigrations = $h.MaximumStorageMigrations; MacAddressMinimum = "$($h.MacAddressMinimum)"; MacAddressMaximum = "$($h.MacAddressMaximum)"
        }
    } catch { $warn += "Get-VMHost: $($_.Exception.Message)" } }

    # Netzwerkkarten
    $allNics = @()
    try { $allNics = @(Get-NetAdapter -ErrorAction Stop) } catch { $warn += "Get-NetAdapter: $($_.Exception.Message)" }
    $cfg.NetAdapters = @($allNics | Sort-Object Name | ForEach-Object {
        [ordered]@{ Name = "$($_.Name)"; InterfaceDescription = "$($_.InterfaceDescription)"; MacAddress = "$($_.MacAddress)"; Status = "$($_.Status)"
                    LinkSpeed = "$($_.LinkSpeed)"; Virtual = [bool]$_.Virtual; VlanID = "$($_.VlanID)" }
    })

    # IP-Konfiguration (IPv4)
    $ips = @()
    try {
        foreach ($ip in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.IPAddress -ne '127.0.0.1' -and "$($_.PrefixOrigin)" -ne 'WellKnown' })) {
            $gw = ''
            try { $gw = "$((@(Get-NetRoute -InterfaceIndex $ip.InterfaceIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop) | Select-Object -First 1).NextHop)" } catch { }
            $dns = ''
            try { $dns = (@((Get-DnsClientServerAddress -InterfaceIndex $ip.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) -join ', ') } catch { }
            $ips += [ordered]@{ Interface = "$($ip.InterfaceAlias)"; IPAddress = "$($ip.IPAddress)"; PrefixLength = $ip.PrefixLength; Dhcp = ("$($ip.PrefixOrigin)" -eq 'Dhcp'); Gateway = $gw; DNS = $dns }
        }
    } catch { $warn += "IP-Konfiguration: $($_.Exception.Message)" }
    $cfg.IPv4 = $ips

    # NIC-Teams (LBFO, alt)
    $cfg.LbfoTeams = @()
    if (Get-Command Get-NetLbfoTeam -ErrorAction SilentlyContinue) {
        try { $cfg.LbfoTeams = @(Get-NetLbfoTeam -ErrorAction Stop | ForEach-Object { [ordered]@{ Name = "$($_.Name)"; Members = (@($_.Members) -join ', '); TeamingMode = "$($_.TeamingMode)"; LoadBalancing = "$($_.LoadBalancingAlgorithm)" } }) } catch { }
    }

    # Virtuelle Switches
    $sw = @()
    if ($hv) { try {
        foreach ($s in @(Get-VMSwitch -ErrorAction Stop | Sort-Object Name)) {
            $descs = @($s.NetAdapterInterfaceDescriptions | Where-Object { $_ })
            if (-not $descs.Count -and $s.NetAdapterInterfaceDescription) { $descs = @("$($s.NetAdapterInterfaceDescription)") }
            $tm = ''; $lb = ''
            if ($s.EmbeddedTeamingEnabled) {
                try { $t = Get-VMSwitchTeam -Name $s.Name -ErrorAction Stop; $tm = "$($t.TeamingMode)"; $lb = "$($t.LoadBalancingAlgorithm)"; if (-not $descs.Count) { $descs = @($t.NetAdapterInterfaceDescription | Where-Object { $_ }) } } catch { }
            }
            $mem = @()
            foreach ($d in $descs) {
                $na = @($allNics | Where-Object { "$($_.InterfaceDescription)" -eq "$d" })[0]
                $mem += [ordered]@{ Description = "$d"; Name = "$($na.Name)"; MacAddress = "$($na.MacAddress)" }
            }
            $sw += [ordered]@{
                Name = "$($s.Name)"; SwitchType = "$($s.SwitchType)"; AllowManagementOS = [bool]$s.AllowManagementOS
                EmbeddedTeaming = [bool]$s.EmbeddedTeamingEnabled; TeamingMode = $tm; LoadBalancing = $lb
                BandwidthMode = "$($s.BandwidthReservationMode)"; IovEnabled = [bool]$s.IovEnabled; Members = $mem; Notes = "$($s.Notes)"
            }
        }
    } catch { $warn += "Get-VMSwitch: $($_.Exception.Message)" } }
    $cfg.Switches = $sw

    # Host-Netzwerkadapter (vEthernet) inkl. VLAN
    $mg = @()
    if ($hv) { try {
        foreach ($a in @(Get-VMNetworkAdapter -ManagementOS -ErrorAction Stop)) {
            $v = Get-HMSbVlanInfo $a
            $mg += [ordered]@{ Name = "$($a.Name)"; SwitchName = "$($a.SwitchName)"; MacAddress = "$($a.MacAddress)"; VlanMode = $v.VlanMode; AccessVlanId = $v.AccessVlanId; NativeVlanId = $v.NativeVlanId; AllowedVlans = $v.AllowedVlans }
        }
    } catch { $warn += "Host-vNICs: $($_.Exception.Message)" } }
    $cfg.ManagementAdapters = $mg

    # Virtuelle Computer
    $vms = @()
    if ($hv) { try {
        foreach ($vm in @(Get-VM -ErrorAction Stop | Sort-Object Name)) {
            $nics = @()
            foreach ($a in @(Get-VMNetworkAdapter -VM $vm -ErrorAction SilentlyContinue)) {
                $v = Get-HMSbVlanInfo $a
                $nics += [ordered]@{ Name = "$($a.Name)"; SwitchName = "$($a.SwitchName)"; MacAddress = "$($a.MacAddress)"; DynamicMac = [bool]$a.DynamicMacAddressEnabled; VlanMode = $v.VlanMode; AccessVlanId = $v.AccessVlanId; NativeVlanId = $v.NativeVlanId; AllowedVlans = $v.AllowedVlans }
            }
            $disks = @(Get-VMHardDiskDrive -VM $vm -ErrorAction SilentlyContinue | ForEach-Object { [ordered]@{ Controller = "$($_.ControllerType) $($_.ControllerNumber):$($_.ControllerLocation)"; Path = "$($_.Path)" } })
            $sb = ''
            if ([int]$vm.Generation -eq 2) { try { $fw = Get-VMFirmware -VM $vm -ErrorAction Stop; $sb = "$($fw.SecureBoot) $($fw.SecureBootTemplate)".Trim() } catch { } }
            $cp = 0; try { $cp = @(Get-VMSnapshot -VM $vm -ErrorAction SilentlyContinue).Count } catch { }
            $vms += [ordered]@{
                Name = "$($vm.Name)"; Id = "$($vm.Id)"; State = "$($vm.State)"; Generation = $vm.Generation; Version = "$($vm.Version)"
                CPU = $vm.ProcessorCount; StartupGB = [math]::Round([double]$vm.MemoryStartup / 1GB, 2); DynamicMemory = [bool]$vm.DynamicMemoryEnabled
                MinGB = [math]::Round([double]$vm.MemoryMinimum / 1GB, 2); MaxGB = [math]::Round([double]$vm.MemoryMaximum / 1GB, 2)
                AutoStart = "$($vm.AutomaticStartAction)"; AutoStartDelay = $vm.AutomaticStartDelay; AutoStop = "$($vm.AutomaticStopAction)"
                SecureBoot = $sb; Checkpoints = $cp; Path = "$($vm.Path)"; Notes = "$($vm.Notes)"; NetworkAdapters = $nics; Disks = $disks
            }
        }
    } catch { $warn += "Get-VM: $($_.Exception.Message)" } }
    $cfg.VMs = $vms
    $cfg.Warnings = $warn

    [pscustomobject]$cfg | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $Dest 'HostConfig.json') -Encoding UTF8
    Write-HMSbSwitchScript -Cfg $cfg -Path (Join-Path $Dest 'Restore-VMSwitches.ps1')
    Write-HMSbHostHtml -Cfg $cfg -Path (Join-Path $Dest 'HostConfig.html')
    return [pscustomobject]@{ Switches = $sw.Count; VMs = $vms.Count; ManagementAdapters = $mg.Count; Warnings = $warn; Folder = $Dest }
}

function Write-HMSbSwitchScript($Cfg, [string]$Path) {
    $q = { param($s) ConvertTo-HMSbPsString $s }
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('#Requires -Version 5.1')
    $L.Add('#Requires -RunAsAdministrator')
    $L.Add('<#')
    $L.Add("    Virtuelle Switches + Host-vNICs/VLANs wiederherstellen - erzeugt von HUMig am $($Cfg.Created) auf $($Cfg.Host).")
    $L.Add('    Zielmaschine: der NEU installierte Hyper-V-Host (PowerShell als Administrator), BEVOR die VMs wiederhergestellt werden.')
    $L.Add('    VOR dem Ausfuehren pruefen! Netzwerkkarten werden ueber die MAC-Adresse gesucht, sonst ueber die Beschreibung.')
    $L.Add('    Die Switch-Namen bleiben gleich - wiederhergestellte VMs finden ihr Netzwerk dadurch automatisch.')
    $L.Add('    VLANs der VMs sind in der VM-Sicherung enthalten. IP-Adressen des Hosts setzt das Skript NICHT (siehe HostConfig.html).')
    $L.Add('#>')
    $L.Add('$ErrorActionPreference = ''Stop''')
    $L.Add('function Find-Nic([string]$Mac, [string]$Desc) {')
    $L.Add('    $n = $null')
    $L.Add('    if ($Mac) { $n = @(Get-NetAdapter -Physical | Where-Object { $_.MacAddress -eq $Mac })[0] }')
    $L.Add('    if (-not $n -and $Desc) { $n = @(Get-NetAdapter -Physical | Where-Object { $_.InterfaceDescription -eq $Desc })[0] }')
    $L.Add('    if (-not $n) { throw "Netzwerkkarte nicht gefunden (MAC $Mac / $Desc)" }')
    $L.Add('    return $n')
    $L.Add('}')
    $L.Add('')
    foreach ($s in @($Cfg.Switches)) {
        $n = & $q $s.Name
        $dn = ("$($s.Name)" -replace '[^\w \-\.]', '')
        $L.Add("# ---- Switch $($s.Name) ($($s.SwitchType)$(if ($s.EmbeddedTeaming) { ', SET-Team' }))")
        $L.Add('try {')
        $L.Add("    if (Get-VMSwitch -Name $n -ErrorAction SilentlyContinue) { Write-Host ""Switch $dn existiert bereits"" -ForegroundColor Yellow }")
        $L.Add('    else {')
        if ("$($s.SwitchType)" -eq 'External') {
            $names = @()
            $i = 0
            foreach ($m in @($s.Members)) {
                $i++
                $L.Add("        `$nic$i = Find-Nic $(& $q $m.MacAddress) $(& $q $m.Description)")
                $names += "`$nic$i.Name"
            }
            if (-not $names.Count) { $L.Add("        throw 'Keine Netzwerkkarte fuer diesen Switch gespeichert'") }
            $extra = ''
            if ($s.BandwidthMode -match '^(Weight|Absolute)$') { $extra += " -MinimumBandwidthMode $($s.BandwidthMode)" }
            if ($s.EmbeddedTeaming -or $names.Count -gt 1) {
                $L.Add("        New-VMSwitch -Name $n -NetAdapterName @($($names -join ', ')) -EnableEmbeddedTeaming `$true -AllowManagementOS `$$($s.AllowManagementOS.ToString().ToLower())$extra | Out-Null")
                if ($s.LoadBalancing) { $L.Add("        try { Set-VMSwitchTeam -Name $n -LoadBalancingAlgorithm $($s.LoadBalancing) } catch { Write-Host `$_.Exception.Message -ForegroundColor Yellow }") }
            } else {
                $L.Add("        New-VMSwitch -Name $n -NetAdapterName $($names -join ', ') -AllowManagementOS `$$($s.AllowManagementOS.ToString().ToLower())$extra | Out-Null")
            }
        } else {
            $L.Add("        New-VMSwitch -Name $n -SwitchType $($s.SwitchType) | Out-Null")
        }
        $L.Add("        Write-Host ""Switch $dn erstellt"" -ForegroundColor Green")
        $L.Add('    }')
        $L.Add("} catch { Write-Host ""FEHLER Switch ${dn}: `$(`$_.Exception.Message)"" -ForegroundColor Red }")
        $L.Add('')
    }
    foreach ($a in @($Cfg.ManagementAdapters)) {
        if (-not $a.SwitchName) { continue }
        $an = & $q $a.Name
        $da = ("$($a.Name)" -replace '[^\w \-\.]', '')
        $L.Add("# ---- Host-vNIC $($a.Name) an Switch $($a.SwitchName)")
        $L.Add('try {')
        $L.Add("    if (-not (Get-VMNetworkAdapter -ManagementOS -Name $an -ErrorAction SilentlyContinue)) { Add-VMNetworkAdapter -ManagementOS -Name $an -SwitchName $(& $q $a.SwitchName) }")
        if ($a.VlanMode -eq 'Access' -and $a.AccessVlanId -and [int]$a.AccessVlanId -gt 0) {
            $L.Add("    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $an -Access -VlanId $([int]$a.AccessVlanId)")
        } elseif ($a.VlanMode -eq 'Trunk' -and $a.AllowedVlans) {
            $L.Add("    Set-VMNetworkAdapterVlan -ManagementOS -VMNetworkAdapterName $an -Trunk -AllowedVlanIdList $(& $q $a.AllowedVlans) -NativeVlanId $([int]$a.NativeVlanId)")
        }
        $L.Add("    Write-Host ""Host-vNIC $da OK"" -ForegroundColor Green")
        $L.Add("} catch { Write-Host ""FEHLER Host-vNIC ${da}: `$(`$_.Exception.Message)"" -ForegroundColor Red }")
        $L.Add('')
    }
    $L.Add('Get-VMSwitch | Format-Table Name, SwitchType, NetAdapterInterfaceDescription, AllowManagementOS -AutoSize')
    [System.IO.File]::WriteAllLines($Path, $L.ToArray(), (New-Object System.Text.UTF8Encoding($true)))
}

function ConvertTo-HMSbHtmlTable($Rows, [string[]]$Props) {
    $rows = @($Rows | Where-Object { $_ })
    if (-not $rows.Count) { return '<p class="muted">- keine -</p>' }
    $objs = foreach ($r in $rows) { $o = [ordered]@{}; foreach ($p in $Props) { $o[$p] = $r[$p] }; [pscustomobject]$o }
    return (@($objs) | ConvertTo-Html -Fragment | Out-String)
}

function Write-HMSbHostHtml($Cfg, [string]$Path) {
    $enc = { param($s) [System.Net.WebUtility]::HtmlEncode("$s") }
    $sw = @($Cfg.Switches | ForEach-Object { $x = [ordered]@{}; foreach ($k in $_.Keys) { $x[$k] = $_[$k] }; $x.Members = (@($_.Members | ForEach-Object { "$($_.Name) [$($_.MacAddress)] $($_.Description)" }) -join ' | '); $x })
    $vms = @($Cfg.VMs | ForEach-Object {
        $x = [ordered]@{}; foreach ($k in $_.Keys) { $x[$k] = $_[$k] }
        $x.NetworkAdapters = (@($_.NetworkAdapters | ForEach-Object { "$($_.Name) -> $($_.SwitchName) [$($_.MacAddress)] VLAN $($_.VlanMode) $($_.AccessVlanId)$(if ($_.AllowedVlans) { " Trunk $($_.AllowedVlans)" })" }) -join ' | ')
        $x.Disks = (@($_.Disks | ForEach-Object { "$($_.Controller) $($_.Path)" }) -join ' | ')
        $x
    })
    $hostRows = @()
    if ($Cfg.VMHost) { foreach ($k in $Cfg.VMHost.Keys) { $hostRows += [ordered]@{ Eigenschaft = $k; Wert = "$($Cfg.VMHost[$k])" } } }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>Hyper-V-Host $(& $enc $Cfg.Host)</title><style>body{font-family:Segoe UI,Arial;font-size:13px;margin:20px;color:#222}h1{font-size:20px}h2{font-size:15px;margin-top:22px;border-bottom:1px solid #ccc}table{border-collapse:collapse;margin:6px 0}th,td{border:1px solid #bbb;padding:3px 6px;text-align:left;vertical-align:top}th{background:#eee}.muted{color:#888}.warn{color:#b00}html{-webkit-text-size-adjust:100%;text-size-adjust:100%}td{overflow-wrap:anywhere}@media screen and (max-width:700px){body{margin:12px}}</style></head><body>")
    [void]$sb.Append("<h1>Hyper-V-Host $(& $enc $Cfg.Host)</h1><p>$(& $enc $Cfg.OS) - Domaene $(& $enc $Cfg.Domain) - erstellt $(& $enc $Cfg.Created) mit HUMig</p>")
    if (@($Cfg.Warnings).Count) { [void]$sb.Append("<p class='warn'>Hinweise: $(& $enc (@($Cfg.Warnings) -join ' | '))</p>") }
    [void]$sb.Append('<h2>Hyper-V-Einstellungen</h2>' + (ConvertTo-HMSbHtmlTable $hostRows @('Eigenschaft', 'Wert')))
    [void]$sb.Append('<h2>Virtuelle Switches</h2>' + (ConvertTo-HMSbHtmlTable $sw @('Name', 'SwitchType', 'AllowManagementOS', 'EmbeddedTeaming', 'TeamingMode', 'LoadBalancing', 'BandwidthMode', 'Members', 'Notes')))
    [void]$sb.Append('<h2>Host-Netzwerkadapter (vEthernet)</h2>' + (ConvertTo-HMSbHtmlTable @($Cfg.ManagementAdapters) @('Name', 'SwitchName', 'MacAddress', 'VlanMode', 'AccessVlanId', 'NativeVlanId', 'AllowedVlans')))
    [void]$sb.Append('<h2>IPv4-Konfiguration</h2>' + (ConvertTo-HMSbHtmlTable @($Cfg.IPv4) @('Interface', 'IPAddress', 'PrefixLength', 'Dhcp', 'Gateway', 'DNS')))
    [void]$sb.Append('<h2>Netzwerkkarten</h2>' + (ConvertTo-HMSbHtmlTable @($Cfg.NetAdapters) @('Name', 'InterfaceDescription', 'MacAddress', 'Status', 'LinkSpeed', 'Virtual', 'VlanID')))
    if (@($Cfg.LbfoTeams).Count) { [void]$sb.Append('<h2>NIC-Teams (LBFO)</h2>' + (ConvertTo-HMSbHtmlTable @($Cfg.LbfoTeams) @('Name', 'Members', 'TeamingMode', 'LoadBalancing'))) }
    [void]$sb.Append('<h2>Virtuelle Computer</h2>' + (ConvertTo-HMSbHtmlTable $vms @('Name', 'State', 'Generation', 'Version', 'CPU', 'StartupGB', 'DynamicMemory', 'MinGB', 'MaxGB', 'AutoStart', 'AutoStartDelay', 'AutoStop', 'SecureBoot', 'Checkpoints', 'NetworkAdapters', 'Disks', 'Path')))
    [void]$sb.Append("<h2>Wiederherstellung</h2><p>1. Windows Server + Hyper-V installieren, IP-Adressen wie oben setzen.<br>2. <b>Restore-VMSwitches.ps1</b> pruefen und als Administrator ausfuehren (gleiche Switch-Namen).<br>3. VMs mit der Windows Server-Sicherung von der USB-Platte wiederherstellen (wbadmin.msc &gt; Wiederherstellen &gt; Anwendungen &gt; Hyper-V).</p>")
    [void]$sb.Append('</body></html>')
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
}

# Bericht eines Laufs (deutsch, Status mit Erklaerung, Hinweise mit Abhilfe, Links zu den Dateien, Protokoll)
function Write-HMSbReport {
    param([string]$Path, $Entry, $Hints = @(), [string]$Folder, $Ctx)
    $e = { param($x) [System.Net.WebUtility]::HtmlEncode("$x") }
    $st = "$($Entry.Status)"
    $hasInfo = [bool](@($Hints | Where-Object { $_.Lvl -eq 'Info' }).Count)
    $title = switch ($st) { 'OK' { if ($hasInfo) { 'OK (Hinweis)' } else { 'OK' } } 'Warning' { 'Warnung' } default { 'Fehler' } }
    $col = switch ($st) { 'OK' { if ($hasInfo) { '#1565c0' } else { '#2e7d32' } } 'Warning' { '#e69500' } default { '#c62828' } }
    $expl = switch ($st) {
        'OK' { if ($hasInfo) { 'Alles wurde vollstaendig gesichert und geprueft. Es gibt einen Hinweis, den man kennen sollte (siehe unten) - kein Handlungsbedarf fuer diese Sicherung.' } else { 'Alles wurde vollstaendig gesichert und geprueft.' } }
        'Warning' { 'Die Sicherung ist gelaufen, aber nicht alles ist einwandfrei - bitte die Hinweise unten ansehen.' }
        default { 'Die Sicherung ist fehlgeschlagen oder unvollstaendig - bitte die Hinweise unten ansehen und die Sicherung wiederholen.' }
    }
    $ja = { param($b) if ($b -eq $true) { 'ja' } else { 'nein' } }
    $rows = @(
        @('Datum', $Entry.Date), @('Profil', $Entry.Profile), @('Hyper-V-Host', $Entry.Host),
        @('Platte', "$($Entry.Disk)$(if ($Entry.DiskSerial) { "  (Seriennummer $($Entry.DiskSerial))" })"),
        @('Virtuelle Computer (gesichert)', $(if ($Entry.VMs) { $Entry.VMs } else { '-' })),
        @('Virtuelle Computer NICHT gesichert', $(if ("$($Entry.VmsFailed)") { "$($Entry.VmsFailed)" } else { '-' })),
        @('Virtuelle Computer Ergebnis unklar', $(if ("$($Entry.VmsUnknown)") { "$($Entry.VmsUnknown) (in der wbadmin-Ausgabe nicht gefunden)" } else { '-' })),
        @('Laufwerke dieses Servers', $(if ($Entry.Volumes) { "$($Entry.Volumes)$(if ($Entry.VolVersionId) { " - Version $($Entry.VolVersionId) (UTC)" })" } else { '-' })),
        @('Dauer', (Format-HMDuration $Entry.Minutes)),
        $(if ($st -eq 'Error') { , @('Datenmenge (geplant)',"ca. $($Entry.SizeGB) GB geplant (virtuelle Festplatten der VMs + belegter Platz der Laufwerke) - der Lauf ist fehlgeschlagen, gesichert wurde evtl. weniger") } else { , @('Gesicherte Datenmenge', "ca. $($Entry.SizeGB) GB (virtuelle Festplatten der VMs + belegter Platz der Laufwerke)") }),
        @('Schreibtempo', $(if ([double]"0$($Entry.MBs)" -gt 0 -and $st -ne 'Error') { "ca. $([math]::Round([double]$Entry.MBs)) MB/s (Datenmenge / Dauer des ganzen Laufs)" } else { '-' })),
        @('Versionen auf der Platte', $(if ([int]"$($Entry.Versions)" -ge 0 -and "$($Entry.Versions)" -ne '') { "$($Entry.Versions)$(if ("$($Entry.ShadowStorage)") { " - Speicher fuer aeltere Versionen (Schattenkopien): $($Entry.ShadowStorage)" })" } else { '-' })),
        @('Sicherungsversion', $(if ($Entry.VersionId) { "$($Entry.VersionId) (UTC) - fuer die Wiederherstellung" } else { '-' })),
        @('Host-Konfiguration', (& $ja $Entry.HostConfig)),
        @('Host-System (Bare-Metal)', "$(& $ja $Entry.HostSystem)$(if ($Entry.HostVersionId) { " - Version $($Entry.HostVersionId) (UTC)" })"),
        @('VM-Export', $(if ("$($Entry.Export)") { "$($Entry.Export)" } else { '-' })),
        @('Erstellt mit', $Entry.Tool)
    )
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html><html lang='de'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>Server-Backup $(& $e $Entry.Profile) $(& $e $Entry.Date)</title><style>body{font-family:Segoe UI,Arial;font-size:13px;margin:24px;color:#222;max-width:1100px}h1{font-size:22px;margin:0 0 4px}h2{font-size:15px;margin-top:22px;border-bottom:1px solid #ccc;padding-bottom:3px}table{border-collapse:collapse}th,td{border:1px solid #bbb;padding:4px 9px;text-align:left;vertical-align:top}th{background:#f1f1f1;width:190px}.box{border-left:5px solid #999;background:#f7f7f7;padding:8px 12px;margin:8px 0}.Info{border-color:#1565c0}.Warning{border-color:#e69500}.Error{border-color:#c62828}.fix{color:#444;margin-top:4px}pre{background:#1e1e2e;color:#cdd6f4;padding:10px;font-size:12px;overflow:auto;max-height:520px}a{color:#1565c0}.muted{color:#777}html{-webkit-text-size-adjust:100%;text-size-adjust:100%}td{overflow-wrap:anywhere}@media screen and (max-width:700px){body{margin:12px}th{width:38%}pre{max-height:none}}</style></head><body>")
    [void]$sb.Append("<h1 style='color:$col'>Server-Backup $(& $e $Entry.Profile): $title</h1><p>$(& $e $expl)</p>")
    [void]$sb.Append('<h2>Zusammenfassung</h2><table>')
    foreach ($r in $rows) { [void]$sb.Append("<tr><th>$(& $e $r[0])</th><td>$(& $e $r[1])</td></tr>") }
    [void]$sb.Append('</table>')
    [void]$sb.Append('<h2>Hinweise</h2>')
    if (@($Hints).Count) {
        foreach ($h in @($Hints)) {
            $lab = switch ($h.Lvl) { 'Info' { 'Hinweis' } 'Warning' { 'Warnung' } default { 'Fehler' } }
            [void]$sb.Append("<div class='box $($h.Lvl)'><b>$lab</b>: $(& $e $h.Text)$(if ($h.Fix) { "<div class='fix'><b>Was tun:</b> $(& $e $h.Fix)</div>" })</div>")
        }
    } else { [void]$sb.Append("<p class='muted'>Keine - alles in Ordnung.</p>") }
    if ($Entry.VMs -or $Entry.Volumes -or $Entry.HostSystem) {
        [void]$sb.Append("<h2>Warum die Platte fast leer aussieht</h2><p>Die Windows Server-Sicherung legt im Ordner <code>WindowsImageBackup</code> nur den <b>neuesten</b> Stand als Datei ab. Aeltere Versionen stecken in <b>Schattenkopien</b> der Platte - Explorer und Laufwerkseigenschaften zeigen diesen Platz als frei an. Welche Versionen es gibt: Knopf <i>Versionen auf der Platte</i> bzw. <code>wbadmin get versions</code>.$(if ("$($Entry.ShadowStorage)") { " Speicher fuer aeltere Versionen auf dieser Platte: $(& $e $Entry.ShadowStorage). Reicht er nicht, verwirft Windows die aeltesten Versionen - HUMig warnt dann; erhoehen mit dem Knopf <i>Speicher fuer Versionen ...</i> im Reiter Server-Backup." })</p>")
    }
    # Dateien im Ordner mit Erklaerung
    $desc = [ordered]@{
        'wbadmin-VMs.log' = 'Ausgabe der Windows Server-Sicherung (wbadmin) waehrend der VM-Sicherung'
        'wbadmin-Laufwerke.log' = 'Ausgabe von wbadmin waehrend der Sicherung der Laufwerke dieses Servers'
        'Inhalt-Laufwerke.txt' = 'Inhalt der Laufwerks-Sicherung - Grundlage der Pruefung'
        'wbadmin-HostSystem.log' = 'Ausgabe von wbadmin waehrend der Host-System-Sicherung (zeigt auch, welche Volumes gesichert wurden)'
        'Versionen.txt' = 'alle Sicherungsstaende (Versionen) auf dieser Platte'
        'Inhalt.txt' = 'Inhalt der neuen Version - Grundlage der Pruefung'
        'Host-Konfiguration\HostConfig.html' = 'Host-Konfiguration: Switches, VLANs, Netzwerk, Hyper-V- und VM-Einstellungen'
        'Host-Konfiguration\Restore-VMSwitches.ps1' = 'Skript: virtuelle Switches auf einem neu installierten Host wieder anlegen'
        'Host-Konfiguration\HostConfig.json' = 'Host-Konfiguration maschinenlesbar'
    }
    [void]$sb.Append('<h2>Dateien in diesem Ordner</h2><table>')
    foreach ($k in $desc.Keys) {
        if (Test-Path -LiteralPath (Join-Path $Folder $k)) { [void]$sb.Append("<tr><th><a href='$(& $e ($k -replace '\\', '/'))'>$(& $e $k)</a></th><td>$(& $e $desc[$k])</td></tr>") }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $Folder -File -Filter '*.log' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike 'wbadmin-*' })) {
        $d = if ($f.Name -like '*Error*') { 'Fehlerprotokoll der Windows Server-Sicherung' } elseif ($f.Name -like 'Backup*') { 'Protokoll der Windows Server-Sicherung (gesicherte Dateien)' } else { 'Protokoll der Windows Server-Sicherung' }
        [void]$sb.Append("<tr><th><a href='$(& $e $f.Name)'>$(& $e $f.Name)</a></th><td>$(& $e $d)</td></tr>")
    }
    [void]$sb.Append('</table>')
    [void]$sb.Append("<h2>Wiederherstellen</h2><p>Die Sicherung ist eine normale Windows-Server-Sicherung (Ordner <code>WindowsImageBackup</code> auf der Platte) und auch ohne HUMig wiederherstellbar: <code>wbadmin.msc</code> &gt; Wiederherstellen &gt; an einem anderen Speicherort gespeicherte Sicherung &gt; Lokale Laufwerke &gt; Datum &gt; Hyper-V. Neu installierter Host: vorher <code>Restore-VMSwitches.ps1</code> ausfuehren.</p>")
    if ("$($Entry.Export)") { [void]$sb.Append("<p><b>VM-Export:</b> Die exportierten VMs liegen je VM in einem eigenen Ordner (<code>&lt;Ziel&gt;\&lt;VM&gt;\&lt;Datum&gt;</code>) und lassen sich an jedem Hyper-V-Host mit <i>Virtuellen Computer importieren</i> wiederherstellen - Anleitung in <code>Export-Info.txt</code> im Export-Ordner.</p>") }
    if ($null -ne $script:SbRunLog -and $script:SbRunLog.Count) {
        [void]$sb.Append("<h2>Protokoll des Laufs</h2><details><summary>anzeigen ($($script:SbRunLog.Count) Zeilen)</summary><pre>$(& $e (($script:SbRunLog.ToArray()) -join "`n"))</pre></details>")
    }
    [void]$sb.Append('</body></html>')
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
}

# ----------------------------------------------------------------------------
# VM-Export (Hyper-V Export-VM): vollstaendige Kopie je VM (Konfiguration, virtuelle Festplatten, Pruefpunkte), an jedem
# Hyper-V-Host mit "Virtuellen Computer importieren" wiederherstellbar - unabhaengig von der Windows Server-Sicherung.
# Ordner: <Ziel>\<VM>\<yyyy-MM-dd_HHmm>\<VM-Name>\{Virtual Machines, Virtual Hard Disks, Snapshots} + Export-Info.txt
# Ziel: leer = <Platte>:\HUMig-Export, sonst frei waehlbarer Ordner (Freigabe: Schreibrecht fuer das Computerkonto des Hosts)
# ----------------------------------------------------------------------------
$script:SbExportDirName = 'HUMig-Export'
$script:SbExportStampRx = '^\d{4}-\d{2}-\d{2}_\d{4}(\d{2})?$'
$script:SbExportTmpSuffix = '.unvollstaendig'
$script:SbExportMarker = '.humig-export'   # Kennung in jedem Export-Ordner: nur Ordner mit Kennung DIESER VM werden je geloescht

function Get-HMSbExportBase([string]$Folder, [string]$Drive) {
    $f = "$Folder".Trim()
    if ($f) { return $f.TrimEnd('\') }
    $L = "$Drive".Trim().TrimEnd(':', '\').ToUpper()
    if (-not $L) { return '' }
    return "${L}:\$($script:SbExportDirName)"
}
# Export-Einstellungen eines Profils fuer den Lauf nach der Sicherung (ExportAfter + ExportVMs), sonst $null
function Get-HMSbExportOptions($Prof) {
    if (-not $Prof -or $Prof.ExportAfter -ne $true) { return $null }
    $v = @(@($Prof.ExportVMs) | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    if (-not $v.Count) { return $null }
    $k = 1; try { $k = [int]$Prof.ExportKeep } catch { }
    if ($k -lt 1 -or $k -gt 10) { $k = 1 }
    return @{ VMs = $v; Folder = "$($Prof.ExportFolder)".Trim(); Keep = $k }
}
# ohne Join-Path: PS 5.1 bricht bei einem in dieser Sitzung unbekannten Laufwerk (z.B. Netzlaufwerk eines anderen Kontos) ab
function Get-HMSbExportVmDir([string]$Base, [string]$VmName) { return [System.IO.Path]::Combine("$Base", (ConvertTo-HMSbSafeName $VmName)) }
# VM-Kennung im Export-Ordner (von HUMig angelegt): Id der VM, '' = keine Kennung (fremder Ordner - wird nie geloescht)
function Get-HMSbExportMarkerId([string]$Dir) {
    try { return "$((Get-Content -LiteralPath ([System.IO.Path]::Combine($Dir, $script:SbExportMarker)) -TotalCount 1 -ErrorAction Stop))".Trim() } catch { return '' }
}
# Exporte einer VM, aeltester zuerst (Aufrufer: @(Get-HMSbExports ...)). Nur Ordner mit HUMig-Kennung dieser VM (VmId);
# ohne VmId alle Ordner mit Kennung. -Temp: Reste abgebrochener Laeufe (*.unvollstaendig) statt fertiger Exporte
function Get-HMSbExports([string]$Base, [string]$VmName, [string]$VmId = '', [switch]$Temp) {
    $dir = Get-HMSbExportVmDir $Base $VmName
    if (-not (Test-Path -LiteralPath $dir)) { return }
    $rx = if ($Temp) { '^\d{4}-\d{2}-\d{2}_\d{4}(\d{2})?' + [regex]::Escape($script:SbExportTmpSuffix) + '$' } else { $script:SbExportStampRx }
    return @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -match $rx -and -not ($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and
            $(if ($VmId) { (Get-HMSbExportMarkerId $_.FullName) -eq $VmId } else { [bool](Get-HMSbExportMarkerId $_.FullName) })
        } | Sort-Object Name)
}
# freier Platz am Ziel in Bytes, -1 = unbekannt (z.B. Freigabe)
function Get-HMSbFreeBytes([string]$Path) {
    if ("$Path" -notmatch '^([A-Za-z]):') { return [long]-1 }
    try { return [long](Get-Volume -DriveLetter $Matches[1] -ErrorAction Stop).SizeRemaining } catch { return [long]-1 }
}
# Groesse aller Dateien, die Export-VM kopiert: virtuelle Festplatten samt Elternkette (Pruefpunkte, differenzierende Datentraeger)
function Get-HMSbExportSize($Vm) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $todo = New-Object System.Collections.Generic.List[string]
    foreach ($d in @(Get-VMHardDiskDrive -VM $Vm -ErrorAction SilentlyContinue)) { if ($d.Path) { $todo.Add("$($d.Path)") } }
    foreach ($s in @(Get-VMSnapshot -VM $Vm -ErrorAction SilentlyContinue)) { foreach ($d in @(Get-VMHardDiskDrive -VMSnapshot $s -ErrorAction SilentlyContinue)) { if ($d.Path) { $todo.Add("$($d.Path)") } } }
    $sum = [long]0
    while ($todo.Count) {
        $p = $todo[0]; $todo.RemoveAt(0)
        if (-not $seen.Add($p)) { continue }
        try { $sum += [long](Get-Item -LiteralPath $p -ErrorAction Stop).Length } catch { }
        try { $pp = "$((Get-VHD -Path $p -ErrorAction Stop).ParentPath)"; if ($pp) { $todo.Add($pp) } } catch { }
    }
    return $sum
}
function Get-HMSbFolderBytes([string]$Path) {
    try { return [long](@(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue) | Measure-Object -Property Length -Sum).Sum } catch { return [long]0 }
}
# Export-Ordner loeschen. Directory.Delete folgt keinen Verknuepfungen (Junction/Symlink im Ordner: nur der Link wird entfernt)
function Remove-HMSbExportDir([string]$Path) {
    try {
        $di = New-Object System.IO.DirectoryInfo($Path)
        if (-not $di.Exists) { return '' }
        if ($di.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return 'ist eine Verknuepfung - nicht geloescht' }
        # schreibgeschuetzte Dateien (nur Dateien, ohne Verknuepfungen zu folgen) vorher freigeben - sonst bricht Directory.Delete ab
        $stack = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]; $stack.Push($di)
        while ($stack.Count) {
            $cur = $stack.Pop()
            foreach ($fi in $cur.GetFiles()) { if ($fi.Attributes -band [System.IO.FileAttributes]::ReadOnly) { $fi.Attributes = [System.IO.FileAttributes]::Normal } }
            foreach ($sd in $cur.GetDirectories()) { if (-not ($sd.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $stack.Push($sd) } }
        }
        [System.IO.Directory]::Delete($Path, $true)
        return ''
    } catch { return "$($_.Exception.Message)" }
}
function Format-HMSbExportMode([string]$Mode) {
    switch ($Mode) {
        'CaptureDataConsistentState' { 'anwendungskonsistent (Produktionspruefpunkt, VSS im Gast)' }
        'CaptureCrashConsistentState' { 'absturzkonsistent (wie nach Stromausfall - VSS im Gast war nicht moeglich)' }
        'Off' { 'VM war ausgeschaltet (vollstaendig konsistent)' }
        default { 'Standard von Hyper-V' }
    }
}

# Eine VM exportieren (in einen neuen Ordner .unvollstaendig, bei Erfolg umbenennen). Rueckgabe: Ok, Mode, Error, Folder, Bytes
function Invoke-HMSbExportOne {
    param($Vm, [string]$VmDir, [string]$Mode, [hashtable]$Job, [long]$Need, [int]$PBase, [int]$PSpan)
    $r = [ordered]@{ Ok = $false; Mode = $Mode; Error = ''; Folder = ''; Bytes = [long]0; Cancelled = $false }
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $tmp = [System.IO.Path]::Combine($VmDir, $stamp + $script:SbExportTmpSuffix)
    for ($t = 0; ((Test-Path -LiteralPath ([System.IO.Path]::Combine($VmDir, $stamp))) -or (Test-Path -LiteralPath $tmp)) -and $t -lt 5; $t++) {
        Start-Sleep -Seconds 1
        $stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
        $tmp = [System.IO.Path]::Combine($VmDir, $stamp + $script:SbExportTmpSuffix)
    }
    try {
        New-Item -ItemType Directory -Path $tmp -ErrorAction Stop | Out-Null
        Set-Content -LiteralPath ([System.IO.Path]::Combine($tmp, $script:SbExportMarker)) -Value @("$($Vm.Id)", "$($Vm.Name)", 'HUMig VM-Export - nicht loeschen (Kennung fuer die Aufbewahrung)') -Encoding UTF8 -ErrorAction Stop
    } catch { $r.Error = "Export-Ordner nicht anlegbar ($tmp): $($_.Exception.Message)"; [void](Remove-HMSbExportDir $tmp); return [pscustomobject]$r }
    $ej = $null
    try {
        if ($Mode -and $Mode -ne 'Off') { $ej = Export-VM -VM $Vm -Path $tmp -CaptureLiveState $Mode -AsJob -ErrorAction Stop }
        else { $ej = Export-VM -VM $Vm -Path $tmp -AsJob -ErrorAction Stop }
        $last = [datetime]::MinValue
        while ($ej.State -in @('NotStarted', 'Running')) {
            if ($Job.Cancel) {
                Write-HMSbLog "Abbruch: Export von '$($Vm.Name)' wird beendet ..." 'Warning'
                try { Stop-Job -Job $ej -ErrorAction Stop } catch { }
                $w = (Get-Date).AddSeconds(120)
                while ($ej.State -in @('NotStarted', 'Running', 'Stopping') -and (Get-Date) -lt $w) { Start-Sleep -Seconds 2 }
                $r.Cancelled = $true
                break
            }
            if (((Get-Date) - $last).TotalSeconds -ge 5) {
                $last = Get-Date
                $done = Get-HMSbFolderBytes $tmp
                $pc = if ($Need -gt 0) { [Math]::Min(99, [int](100 * $done / $Need)) } else { 0 }
                $Job.Progress = $PBase + [int]($PSpan * $pc / 100)
                $Job.Status = ('Export {0}: {1:N1} von ca. {2:N1} GB ({3} %)' -f $Vm.Name, ($done / 1GB), ($Need / 1GB), $pc)
            }
            Start-Sleep -Milliseconds 700
        }
        $ev = $null
        try { Receive-Job -Job $ej -ErrorAction SilentlyContinue -ErrorVariable ev | Out-Null } catch { $ev = @($_) }
        $why = @(@($ev) | Where-Object { $_ } | ForEach-Object { "$($_.Exception.Message)" } | Select-Object -Unique) -join ' | '
        if ($r.Cancelled) { $r.Error = 'abgebrochen' }
        elseif ("$($ej.State)" -ne 'Completed') {
            if (-not $why) { $why = "$(@($ej.ChildJobs)[0].JobStateInfo.Reason.Message)" }
            $r.Error = $(if ($why) { $why } else { "Auftrag $($ej.State)" })
        } elseif ($why) { Write-HMSbLog "VM-Export $($Vm.Name): Hyper-V meldet (Auftrag abgeschlossen, Pruefung folgt): $why" 'Warning' }
    } catch { $r.Error = "$($_.Exception.Message)" }
    finally { if ($ej) { try { Remove-Job -Job $ej -Force -ErrorAction SilentlyContinue } catch { } } }
    if ($r.Error) {
        $e2 = Remove-HMSbExportDir $tmp
        if ($e2) { Write-HMSbLog "Unvollstaendiger Export konnte nicht geloescht werden ($tmp): $e2 - spaeter von Hand loeschen" 'Warning' }
        return [pscustomobject]$r
    }
    # Pruefung: Konfiguration und alle virtuellen Festplatten im Export
    $vmRoot = @(Get-ChildItem -LiteralPath $tmp -Directory -ErrorAction SilentlyContinue)[0]
    $cfg = @(); $vhd = @()
    if ($vmRoot) {
        $cfg = @(Get-ChildItem -LiteralPath (Join-Path $vmRoot.FullName 'Virtual Machines') -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.vmcx', '.xml') })
        $vhd = @(Get-ChildItem -LiteralPath (Join-Path $vmRoot.FullName 'Virtual Hard Disks') -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.vhd', '.vhdx', '.avhd', '.avhdx') })
    }
    $want = @(Get-VMHardDiskDrive -VM $Vm -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -match '\.(a?vhdx?)$' }).Count   # ohne Pass-Through-Datentraeger
    if (-not $cfg.Count -or $vhd.Count -lt $want) {
        $r.Error = "Export unvollstaendig (Konfiguration: $($cfg.Count), virtuelle Festplatten: $($vhd.Count) von $want)"
        $e2 = Remove-HMSbExportDir $tmp
        if ($e2) { Write-HMSbLog "Unvollstaendiger Export konnte nicht geloescht werden ($tmp): $e2" 'Warning' }
        return [pscustomobject]$r
    }
    $final = [System.IO.Path]::Combine($VmDir, $stamp)
    # Hyper-V gibt die Dateien nach dem Auftrag evtl. erst kurz danach frei - bis zu 5 Versuche
    $rnErr = ''
    for ($t = 0; $t -lt 5; $t++) {
        try { Rename-Item -LiteralPath $tmp -NewName $stamp -ErrorAction Stop; $rnErr = ''; break } catch { $rnErr = "$($_.Exception.Message)"; Start-Sleep -Seconds 3 }
    }
    if ($rnErr) { $r.Error = "Umbenennen von $tmp fehlgeschlagen: $rnErr (der Export selbst ist vollstaendig - Ordner von Hand umbenennen, sonst entfernt ihn der naechste Export als unvollstaendig)"; return [pscustomobject]$r }
    $r.Ok = $true; $r.Folder = $final; $r.Bytes = Get-HMSbFolderBytes $final
    $cfgPath = [System.IO.Path]::Combine($final, $vmRoot.Name, 'Virtual Machines', $cfg[0].Name)
    $info = @(
        "VM-Export: $($Vm.Name)"
        "Hyper-V-Host: $env:COMPUTERNAME"
        "Zeitpunkt: $(Get-Date -Format 'dd.MM.yyyy HH:mm')"
        "Art: $(Format-HMSbExportMode $r.Mode)"
        ("Groesse: {0:N1} GB" -f ($r.Bytes / 1GB))
        "Erstellt mit: HUMig $($script:SbExportVersion)"
        ''
        'Wiederherstellen (an jedem Hyper-V-Host, auch ohne HUMig):'
        "  Hyper-V-Manager > Virtuellen Computer importieren > Ordner $([System.IO.Path]::Combine($final, $vmRoot.Name))"
        '  > "Virtuellen Computer kopieren (neue eindeutige ID erstellen)" > Zielordner auf dem Host waehlen.'
        '  "Direkt registrieren" startet die VM aus diesem Ordner - dann muss die Platte angesteckt bleiben.'
        ''
        'PowerShell (als Administrator am Host):'
        "  Import-VM -Path '$cfgPath' -Copy -GenerateNewId -VirtualMachinePath 'D:\Hyper-V' -VhdDestinationPath 'D:\Hyper-V\$(ConvertTo-HMSbSafeName $Vm.Name)'"
        '  (Pfade anpassen. Laeuft die urspruengliche VM noch am selben Host, vorher ausschalten oder umbenennen.)'
        ''
        'Virtuelle Switches: Die VM erwartet Switches mit demselben Namen wie am Quell-Host (Host-Konfiguration > Restore-VMSwitches.ps1).'
    )
    try { Set-Content -LiteralPath ([System.IO.Path]::Combine($final, 'Export-Info.txt')) -Value $info -Encoding UTF8 } catch { }
    return [pscustomobject]$r
}

# VMs exportieren. $Opt: VMs (Namen), Folder ('' = Platte), Drive (Buchstabe der Platte), Keep (1-10), PreDelete (aeltere Exporte
# vorher loeschen, wenn der Platz sonst nicht reicht), Version. Rueckgabe: Status (OK|Warning|Error|''), Notes, Hints, Lines, Bytes, Base
function Invoke-HMSbExport {
    param([hashtable]$Opt, [hashtable]$Job, [int]$PBase = 0, [int]$PSpan = 100)
    $base = Get-HMSbExportBase "$($Opt.Folder)" "$($Opt.Drive)"
    $script:SbExportVersion = "$($Opt.Version)"
    $res = [ordered]@{ Status = ''; Notes = @(); Hints = @(); Lines = @(); Bytes = [long]0; Base = $base; Ok = @(); Failed = @() }
    $seenVm = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $vms = @(@($Opt.VMs) | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() } | Where-Object { $seenVm.Add($_) })
    if (-not $vms.Count) { return [pscustomobject]$res }
    $keep = 1; try { $keep = [int]$Opt.Keep } catch { }
    if ($keep -lt 1) { $keep = 1 }; if ($keep -gt 10) { $keep = 10 }
    $res.Status = 'OK'
    $warn = { if ($res.Status -eq 'OK') { $res.Status = 'Warning' } }
    Write-HMSbLog "VM-Export: $($vms -join ', ') -> $base (je VM $keep Export(e) behalten)" 'Header'
    if (-not $base) { $res.Status = 'Error'; $res.Notes += 'Export: kein Ziel'; $res.Hints += [pscustomobject]@{ Lvl = 'Error'; Text = 'VM-Export: kein Ziel (weder Platte noch Ordner).'; Fix = 'Platte anstecken oder Export-Ordner eintragen.' }; return [pscustomobject]$res }
    try { New-Item -ItemType Directory -Path $base -Force -ErrorAction Stop | Out-Null }
    catch {
        $m = "$($_.Exception.Message)"
        $res.Status = 'Error'; $res.Notes += "Export: Ziel nicht erreichbar ($m)"
        $res.Hints += [pscustomobject]@{ Lvl = 'Error'; Text = "VM-Export: Ziel $base nicht erreichbar: $m"; Fix = 'Pfad pruefen. Netzwerkfreigabe: Hyper-V schreibt den Export mit dem Computerkonto des Hosts - Freigabe und Ordner brauchen Schreibrecht fuer HOSTNAME$.' }
        Write-HMSbLog "VM-Export: Ziel $base nicht erreichbar: $m" 'Error'
        return [pscustomobject]$res
    }
    $hasLive = $false
    try { $hasLive = (Get-Command Export-VM -ErrorAction Stop).Parameters.ContainsKey('CaptureLiveState') } catch { }
    $all = @(); try { $all = @(Get-VM -ErrorAction Stop) } catch { }
    $span = [int]($PSpan / [Math]::Max(1, $vms.Count))
    $i = 0
    foreach ($n in $vms) {
        $pb = $PBase + $i * $span; $i++
        if ($Job.Cancel) { $res.Status = 'Error'; $res.Notes += 'Export: abgebrochen'; Write-HMSbLog 'VM-Export abgebrochen' 'Warning'; break }
        $vm = @($all | Where-Object { "$($_.Name)" -eq $n })[0]
        if (-not $vm) {
            $res.Status = 'Error'; $res.Failed += $n; $res.Notes += "Export: VM '$n' nicht gefunden"
            $res.Hints += [pscustomobject]@{ Lvl = 'Error'; Text = "VM-Export: VM '$n' gibt es auf diesem Host nicht."; Fix = 'Auswahl der zu exportierenden VMs im Profil anpassen (Button VMs exportieren).' }
            Write-HMSbLog "VM-Export: VM '$n' nicht gefunden" 'Error'; continue
        }
        $vmDir = Get-HMSbExportVmDir $base $n
        try { New-Item -ItemType Directory -Path $vmDir -Force -ErrorAction Stop | Out-Null } catch { }
        # Reste abgebrochener Laeufe entfernen (nur eigene Ordner *.unvollstaendig mit Kennung dieser VM)
        foreach ($old in @(Get-HMSbExports $base $n "$($vm.Id)" -Temp)) {
            $e2 = Remove-HMSbExportDir $old.FullName
            Write-HMSbLog "VM-Export ${n}: Rest eines abgebrochenen Exports $(if ($e2) { "nicht geloescht ($e2)" } else { 'geloescht' }): $($old.Name)" $(if ($e2) { 'Warning' } else { 'Info' })
        }
        $need = (Get-HMSbExportSize $vm) + 256MB
        $free = Get-HMSbFreeBytes $base
        $prev = @(Get-HMSbExports $base $n "$($vm.Id)")
        if ($free -ge 0 -and $free -lt $need) {
            # aeltere Exporte nur loeschen, wenn danach sicher genug Platz ist - sonst nichts loeschen und VM auslassen
            $reclaim = [long]0; foreach ($o in $prev) { $reclaim += Get-HMSbFolderBytes $o.FullName }
            if ($Opt.PreDelete -and $prev.Count -and ($free + $reclaim) -ge $need) {
                foreach ($o in $prev) {
                    if ($free -ge $need) { break }
                    $e2 = Remove-HMSbExportDir $o.FullName
                    if ($e2) { Write-HMSbLog "VM-Export ${n}: aelterer Export $($o.Name) nicht geloescht: $e2" 'Warning'; break }
                    Write-HMSbLog "VM-Export ${n}: aelterer Export $($o.Name) vorher geloescht (sonst zu wenig Platz)" 'Warning'
                    $free = Get-HMSbFreeBytes $base
                }
            }
            if ($free -lt $need) {
                $res.Status = 'Error'; $res.Failed += $n; $res.Notes += "Export: $n zu wenig Platz"
                $res.Hints += [pscustomobject]@{ Lvl = 'Error'; Text = ("VM-Export {0}: zu wenig Platz am Ziel ({1:N1} GB frei, noetig ca. {2:N1} GB)." -f $n, ($free / 1GB), ($need / 1GB)); Fix = 'Groessere Platte bzw. anderen Export-Ordner verwenden oder weniger Exporte behalten. Auf der Sicherungsplatte kostet jeder Export auch Platz fuer aeltere Sicherungsstaende.' }
                Write-HMSbLog ("VM-Export {0}: zu wenig Platz ({1:N1} GB frei, noetig ca. {2:N1} GB) - uebersprungen" -f $n, ($free / 1GB), ($need / 1GB)) 'Error'
                continue
            }
        }
        # -CaptureLiveState nur fuer laufende VMs; ausgeschaltet/gespeichert/angehalten: normaler Export
        $mode = if ("$($vm.State)" -eq 'Off') { 'Off' } elseif ("$($vm.State)" -eq 'Running' -and $hasLive) { 'CaptureDataConsistentState' } else { '' }
        Write-HMSbLog ("VM-Export {0}: {1:N1} GB, {2} -> {3}" -f $n, ($need / 1GB), (Format-HMSbExportMode $mode), $vmDir) 'Info'
        $t1 = Get-Date
        $one = Invoke-HMSbExportOne -Vm $vm -VmDir $vmDir -Mode $mode -Job $Job -Need $need -PBase $pb -PSpan $span
        if (-not $one.Ok -and -not $one.Cancelled -and $mode -eq 'CaptureDataConsistentState') {
            Write-HMSbLog "VM-Export ${n}: anwendungskonsistent nicht moeglich ($($one.Error)) - neuer Versuch absturzkonsistent" 'Warning'
            $one = Invoke-HMSbExportOne -Vm $vm -VmDir $vmDir -Mode 'CaptureCrashConsistentState' -Job $Job -Need $need -PBase $pb -PSpan $span
            if ($one.Ok) {
                & $warn
                $res.Notes += "Export: $n nur absturzkonsistent"
                $res.Hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "VM-Export ${n}: nur absturzkonsistent exportiert (wie nach einem Stromausfall) - ein Produktionspruefpunkt mit VSS im Gast war nicht moeglich."; Fix = 'Integrationsdienst Sicherung (VSS) der VM und den Dienst vmicvss im Gast pruefen. Die Sicherung ueber die Windows Server-Sicherung ist davon nicht betroffen.' }
            }
        }
        if ($one.Cancelled) { $res.Status = 'Error'; $res.Failed += $n; $res.Notes += 'Export: abgebrochen'; Write-HMSbLog "VM-Export ${n}: abgebrochen" 'Warning'; break }
        if (-not $one.Ok) {
            $res.Status = 'Error'; $res.Failed += $n; $res.Notes += "Export: $n fehlgeschlagen"
            $res.Hints += [pscustomobject]@{ Lvl = 'Error'; Text = "VM-Export ${n} fehlgeschlagen: $($one.Error)"; Fix = 'Platz und Zugriff am Ziel pruefen (Freigabe: Schreibrecht fuer das Computerkonto des Hosts). Laeuft gerade eine andere Sicherung oder ein Pruefpunkt dieser VM? Hyper-V-VMMS-Protokoll in der Ereignisanzeige ansehen.' }
            Write-HMSbLog "VM-Export ${n} FEHLGESCHLAGEN: $($one.Error)" 'Error'
            continue
        }
        $res.Ok += $n; $res.Bytes += [long]$one.Bytes
        $res.Lines += ("{0}: {1:N1} GB in {2}" -f $n, ($one.Bytes / 1GB), (Format-HMDuration ((Get-Date) - $t1)))
        Write-HMSbLog ("VM-Export {0} erfolgreich: {1:N1} GB in {2} -> {3}" -f $n, ($one.Bytes / 1GB), (Format-HMDuration ((Get-Date) - $t1)), $one.Folder) 'Success'
        # Aufbewahrung: nur die neuesten $keep Exporte dieser VM behalten (erst nach erfolgreichem neuem Export)
        $ex = @(Get-HMSbExports $base $n "$($vm.Id)")
        if ($ex.Count -gt $keep) {
            foreach ($o in @($ex | Select-Object -First ($ex.Count - $keep))) {
                $e2 = Remove-HMSbExportDir $o.FullName
                if ($e2) { & $warn; $res.Notes += "Export: alter Export $n $($o.Name) nicht geloescht"; Write-HMSbLog "VM-Export ${n}: alter Export $($o.Name) nicht geloescht: $e2" 'Warning' }
                else { Write-HMSbLog "VM-Export ${n}: alter Export $($o.Name) geloescht (behalten: $keep)" 'Info' }
            }
        }
    }
    $Job.Progress = $PBase + $PSpan
    Write-HMSbLog ("VM-Export: {0}{1}" -f $(switch ($res.Status) { 'OK' { 'erfolgreich' } 'Warning' { 'mit Warnungen' } default { 'FEHLER' } }), $(if ($res.Ok.Count) { (" - {0} VM(s), {1:N1} GB" -f $res.Ok.Count, ($res.Bytes / 1GB)) } else { '' })) $(switch ($res.Status) { 'OK' { 'Success' } 'Warning' { 'Warning' } default { 'Error' } })
    return [pscustomobject]$res
}

# Ereignis eines VM-Exports per Knopf (Anwendung, Quelle HUMig): 1010 = OK, 1011 = Warnung, 1012 = Fehler
function Write-HMSbExportEvent([string]$Status, [string]$Message) {
    try {
        $exists = $false
        try { $exists = [System.Diagnostics.EventLog]::SourceExists('HUMig') } catch { }
        if (-not $exists) { New-EventLog -LogName Application -Source 'HUMig' -ErrorAction Stop }
        $type = switch ($Status) { 'OK' { 'Information' } 'Warning' { 'Warning' } default { 'Error' } }
        $id = switch ($Status) { 'OK' { 1010 } 'Warning' { 1011 } default { 1012 } }
        Write-EventLog -LogName Application -Source 'HUMig' -EntryType $type -EventId $id -Message $Message -ErrorAction Stop
    } catch { }
}

# VM-Export per Knopf (Hintergrund-Runspace). Ctx: Profile, VMs, Folder, Drive, Keep, PreDelete, Version, LocalReportDir
function Start-HMSbExport {
    param([hashtable]$Ctx, [hashtable]$Job)
    $script:SbJob = $Job
    $t0 = Get-Date
    $script:SbRunLog = New-Object System.Collections.Generic.List[string]
    $r = Invoke-HMSbExport -Opt $Ctx -Job $Job -PBase 0 -PSpan 100
    $st = if ($r.Status) { "$($r.Status)" } else { 'Error' }
    $dur = Format-HMDuration ((Get-Date) - $t0)
    # Protokoll im Tool-Ordner (Logs\ServerBackup\Export_*.log)
    if ($Ctx.LocalReportDir) {
        try {
            New-Item -ItemType Directory -Path "$($Ctx.LocalReportDir)" -Force | Out-Null
            $lf = Join-Path "$($Ctx.LocalReportDir)" ('Export_{0}_{1}.log' -f $t0.ToString('yyyy-MM-dd_HHmm'), (ConvertTo-HMSbSafeName "$($Ctx.Profile)"))
            $txt = @($script:SbRunLog.ToArray()) + @('') + @(@($r.Hints) | ForEach-Object { "$($_.Lvl): $($_.Text) - Was tun: $($_.Fix)" })
            Set-Content -LiteralPath $lf -Value $txt -Encoding UTF8
            Write-HMSbLog "Protokoll: $lf" 'Info'
        } catch { }
    }
    Write-HMSbExportEvent $st ("VM-Export '{0}' auf {1}: {2}`nVMs: {3}`nZiel: {4}`nDauer: {5}{6}`nHUMig {7}" -f "$($Ctx.Profile)", $env:COMPUTERNAME, $(switch ($st) { 'OK' { 'erfolgreich' } 'Warning' { 'mit Warnungen' } default { 'FEHLGESCHLAGEN' } }), (@($Ctx.VMs) -join ', '), $r.Base, $dur, $(if (@($r.Notes).Count) { "`nHinweis: $(@($r.Notes) -join '; ')" } else { '' }), "$($Ctx.Version)")
    $Job.Result = [pscustomobject]@{ Status = $st; SizeBytes = [long]$r.Bytes; Base = $r.Base; Notes = @($r.Notes); Hints = @($r.Hints) }
    $Job.Progress = 100
    $script:SbRunLog = $null
    if ($st -eq 'Error') { $Job.Error = (@($r.Notes) -join '; ') }
}

# Fehler vor dem Anlegen des Berichtsordners (Ziel fehlt, VM unbekannt, wbadmin fehlt ...): Start-HMServerBackup wirft,
# ohne Verlauf. Damit der Lauf trotzdem im Verlauf (Tool-Ordner) steht. Nur wenn $Job.SbStarted nicht gesetzt ist.
function Add-HMSbEarlyError($Ctx, [string]$Msg) {
    if (-not $Ctx -or -not "$($Ctx.LocalHistory)") { return }
    try {
        Add-HMSbHistory "$($Ctx.LocalHistory)" ([pscustomobject][ordered]@{
            Date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Profile = "$($Ctx.Profile)"; Host = $env:COMPUTERNAME; Disk = "$($Ctx.DiskLabel)"; DiskSerial = "$($Ctx.DiskSerial)"
            VMs = ''; VmsFailed = (@($Ctx.VMs) -join ', '); Volumes = (@($Ctx.Volumes) -join ', '); VolVersionId = ''; Status = 'Error'; Minutes = 0; SizeGB = 0; VersionId = ''
            HostConfig = $false; HostSystem = $false; HostVersionId = ''; Note = "Nicht gestartet: $Msg"; Tool = "HUMig $($Ctx.Version)"
        })
    } catch { Write-HMSbLog "Verlauf nicht gespeichert: $($_.Exception.Message)" 'Warning' }
}
# ----------------------------------------------------------------------------
# Hauptablauf (Hintergrund-Runspace)
#   Ctx: Profile, DiskPrefix, Drive (Buchstabe), DiskLabel, DiskSerial, VMs (Namen), HostConfig, HostSystem, Verify, LocalHistory, LocalReportDir, Version
# ----------------------------------------------------------------------------
function Start-HMServerBackup {
    param([hashtable]$Ctx, [hashtable]$Job)
    $script:SbJob = $Job
    $t0 = Get-Date
    $wbSec = 0.0
    $status = 'OK'; $notes = @(); $hints = @()
    $script:SbRunLog = New-Object System.Collections.Generic.List[string]
    $L = "$($Ctx.Drive)".TrimEnd(':', '\').ToUpper()
    $target = "${L}:"
    $vms = @($Ctx.VMs | Where-Object { "$_".Trim() })
    $vols = @($Ctx.Volumes | Where-Object { "$_".Trim() } | ForEach-Object { ("$_".Trim().TrimEnd('\', ':')).ToUpper() + ':' } | Select-Object -Unique)
    $res = [ordered]@{ Status = 'Error'; SizeBytes = [long]0; Report = ''; VersionId = ''; HostVersionId = ''; VolVersionId = ''; Notes = @(); Health = ''; HealthText = ''
        Minutes = 0; FreeBytes = [long]0; TotalBytes = [long]0; LowSpace = $false; VersionCount = 0; OldestVersion = ''; NewestVersion = ''; VMs = ''; VmsFailed = ''; VmsUnknown = ''; Volumes = ''; HostSystem = ''
        Export = ''; ExportStatus = ''; MBs = 0; ShadowStorage = ''; ErrorText = ''; PossibleCause = '' }
    $errParts = @()   # Grund aus der wbadmin-Ausgabe je fehlgeschlagener Phase (Karte: "Grund: ...")
    $Job.Result = [pscustomobject]$res

    Write-HMSbLog "SERVER-BACKUP $($Ctx.Profile) - Host $env:COMPUTERNAME - Ziel $target $($Ctx.DiskLabel)" 'Header'
    # --- Pruefungen
    if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\wbadmin.exe'))) { throw 'wbadmin.exe fehlt - Feature "Windows Server-Sicherung" installieren' }
    if (-not (Test-Path -LiteralPath "$target\")) { throw "Ziel-Laufwerk $target nicht vorhanden" }
    if ("$env:SystemDrive".TrimEnd(':').ToUpper() -eq $L) { throw 'Ziel darf nicht das System-Laufwerk sein' }
    # Buchstabe noch bei der erwarteten Platte? (Platte zwischen Lesen der Liste und Start getauscht) - Warnung im Ergebnis, kein Abbruch
    $mm = ''; try { $mm = Get-HMSbDriveMismatch $L "$($Ctx.DiskLabel)" "$($Ctx.DiskSerial)" } catch { }
    # in HUMig bestaetigt ("trotzdem sichern"): Ctx traegt schon die neue Platte, die Abweichung kommt als DiskNote
    if (-not $mm -and "$($Ctx.DiskNote)") { $mm = "$($Ctx.DiskNote)" }
    if ($mm) {
        Write-HMSbLog "ACHTUNG Ziel-Platte: $mm" 'Warning'
        $status = 'Warning'; $notes += "Ziel-Platte: $mm"
        $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Ziel-Platte passt nicht mehr zur gewaehlten: $mm."; Fix = 'Im Bericht und unter "Versionen auf der Platte" pruefen, auf welche Platte gesichert wurde; vor dem naechsten Lauf "Neu laden".' }
    }
    $info = @()
    if ($vms.Count) {
        $all = Get-HMSbVmList
        $all = @($all)
        foreach ($n in $vms) {
            if ($n -match ',') { throw "VM-Name '$n' enthaelt ein Komma - wbadmin kann diese VM nicht einzeln sichern" }
            $v = @($all | Where-Object { $_.Name -eq $n })[0]
            if (-not $v) { throw "VM '$n' gibt es auf diesem Host nicht (umbenannt/geloescht?) - Profil anpassen" }
            foreach ($p in @($v.Paths) + @($v.VmPath)) { if ("$p" -match "^$L`:") { throw "VM '$n' liegt (teilweise) auf dem Ziel-Laufwerk $target ($p)" } }
            if ($v.OfflineHint) { Write-HMSbLog "Vorab-Hinweis: VM '$n' wird voraussichtlich OFFLINE gesichert ($($v.OfflineHint)) - sie wird zu Beginn kurz angehalten (gespeicherter Zustand), danach laeuft sie weiter. Laut Hyper-V: $($v.OfflineDetail)" 'Warning' }
            if ([int]$v.Checkpoints -ge 2) { Write-HMSbLog "Hinweis: VM '$n' hat $($v.Checkpoints) Pruefpunkte. Die Sicherung funktioniert; ein aelterer MS-Artikel (KB 958662, Server 2008) nennt Einschraenkungen beim Wiederherstellen von VMs mit 2+ Pruefpunkten - fuer aktuelle Server nicht belegt. Nicht mehr benoetigte Pruefpunkte zusammenfuehren, Wiederherstellung einmal testen." 'Warning' }
            $info += $v
        }
        $res.SizeBytes = [long](@($info | Measure-Object -Property SizeBytes -Sum).Sum)
        Write-HMSbLog ("{0} VM(s): {1} - virtuelle Festplatten ca. {2:N1} GB" -f $vms.Count, ($vms -join ', '), ($res.SizeBytes / 1GB)) 'Info'
    }
    if ($vols.Count) {
        if ($vols -contains $target) { throw "Das Ziel-Laufwerk $target kann nicht sich selbst sichern - Laufwerk abwaehlen" }
        $volUsed = [long]0
        foreach ($vl in $vols) {
            try { $vo = Get-Volume -DriveLetter $vl.TrimEnd(':') -ErrorAction Stop; $volUsed += [long]($vo.Size - $vo.SizeRemaining) } catch { throw "Laufwerk $vl nicht gefunden" }
        }
        $res.SizeBytes += $volUsed
        Write-HMSbLog ("Laufwerke dieses Servers: {0} - belegt ca. {1:N1} GB" -f ($vols -join ', '), ($volUsed / 1GB)) 'Info'
    }
    # Versionen vor dem Lauf (danach: hat Windows aeltere verworfen?); -1 = nicht feststellbar
    $verBefore = -1
    try { $verBefore = Get-HMSbVersionCount (Get-HMSbVersions $target) } catch { }
    try {
        $vol = Get-Volume -DriveLetter $L -ErrorAction Stop
        Write-HMSbLog ("Ziel {0} {1}: {2:N0} GB frei von {3:N0} GB" -f $target, "$($vol.FileSystemLabel)", ($vol.SizeRemaining / 1GB), ($vol.Size / 1GB)) 'Info'
        if ($res.SizeBytes -gt 0 -and [long]$vol.SizeRemaining -lt $res.SizeBytes) { Write-HMSbLog 'Wenig freier Platz: reicht evtl. nur fuer eine Aenderungs-Sicherung - die Windows Server-Sicherung loescht bei Platzmangel automatisch die aeltesten Versionen.' 'Warning' }
    } catch { }

    # --- Berichtsordner auf der Platte
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
    $rep = Join-Path "$target\$($script:SbDirName)" ("{0}_{1}" -f $stamp, (ConvertTo-HMSbSafeName $Ctx.Profile))
    New-Item -ItemType Directory -Path $rep -Force | Out-Null
    $res.Report = $rep
    if ($Ctx.ProfileData) {
        try { Save-HMSbDiskProfile "$target\$($script:SbDirName)" $Ctx.ProfileData; Write-HMSbLog "Profil '$($Ctx.Profile)' auf der Platte gespeichert (profiles.json)" 'Info' }
        catch { Write-HMSbLog "Profil nicht auf der Platte gespeichert: $($_.Exception.Message)" 'Warning' }
    }

    # Ab hier existiert der Berichtsordner: Abbruch/Fehler wird trotzdem in Verlauf und Bericht festgehalten
    # (davor: Aufrufer schreibt mit Add-HMSbEarlyError einen Verlaufseintrag)
    $Job.SbStarted = $true
    # Laufend-Markierung: endet der Vorgang ohne Aufraeumen (Neustart, Absturz), meldet der naechste Start den Abbruch
    Set-HMSbRunMarker $Ctx $rep $t0
    # Neustart ausstehend? Windows Update startet sonst evtl. mitten in der Sicherung neu (z. B. nachts ausserhalb der Nutzungszeit)
    try {
        $pr = Format-HMSbPendingReboot @(Get-HMSbPendingReboot) (Get-HMSbActiveHours)
        if ($pr) {
            Write-HMSbLog $pr 'Warning'
            $notes += "Hinweis: $pr"
            $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = $pr; Fix = 'Server nach der Sicherung (oder vor der naechsten) neu starten. Dauerhaft: automatischen Neustart von Windows Update abschalten (Anleitung > Server-Backup > Neustart durch Windows Update).' }
        }
    } catch { }
    # Vorab-Pruefung gegen Stoerungen von aussen: Sperrzeit, andere geplante Sicherungen, fremde Schattenkopien
    $script:SbBlockWindows = $null; $script:SbBlockWarned = $false
    $hostVolWarn = $null   # Warnung "VM-Dateien auf dem Laufwerk der Host-Sicherung": nur Protokoll und Bericht, bei Fehler der VM-Sicherung auch Karte
    try {
        $hist0 = @(); if ($Ctx.LocalHistory) { try { $hist0 = Read-HMSbHistory "$($Ctx.LocalHistory)" } catch { } }
        $estMin = Get-HMSbEstimateMinutes $hist0 "$($Ctx.Profile)" ([long]$res.SizeBytes)
        if ($Ctx.ProfileData -and "$($Ctx.ProfileData.BlockText)".Trim()) { $bwx = ConvertFrom-HMSbBlockText "$($Ctx.ProfileData.BlockText)"; if (-not $bwx.Error) { $script:SbBlockWindows = @($bwx.Windows) } }
        if ($script:SbBlockWindows -and (Get-HMSbBlockOverlap $script:SbBlockWindows $t0 $t0.AddMinutes(1))) { $script:SbBlockWarned = $true }   # Start schon in der Sperrzeit: Warnung kommt vorab, nicht nochmal im Lauf (B9a)
        foreach ($pf in @(Get-HMSbPreflight $Ctx.ProfileData $info $vols $target $t0 $estMin @($Ctx.ConflictWords) -HostSystem:([bool]$Ctx.HostSystem))) {
            Write-HMSbLog "Vorab-Pruefung: $($pf.Text)" $(if ($pf.Lvl -eq 'Info') { 'Info' } else { 'Warning' })
            $hints += [pscustomobject]@{ Lvl = $pf.Lvl; Text = $pf.Text; Fix = $pf.Fix }
            if ($pf.Kind -eq 'HostVolume') { $hostVolWarn = $pf; continue }   # keine Notiz: sonst "OK (Hinweis)" und Hinweiszeile bei jedem Lauf auf Hosts mit Standardpfaden
            if ($pf.Lvl -ne 'Info') { $notes += "Hinweis: $(switch ($pf.Kind) { 'Block' { 'Sperrzeit' } 'Task' { 'andere Sicherung im Laufzeitraum' } 'Exposed' { 'fremde Schattenkopie eingebunden' } default { 'Vorab-Pruefung' } })" }
        }
    } catch { Write-HMSbLog "Vorab-Pruefung (Sperrzeit, andere Sicherungen): $($_.Exception.Message)" 'Warning' }
    $hostCfgOk = $false; $verId = ''; $volOk = $false; $hostSysOk = $false
    try {
        # --- Host-Konfiguration
        $hostCfgOk = $false
        if ($Ctx.HostConfig) {
            $Job.Status = 'Host-Konfiguration'
            try {
                $hc = Export-HMSbHostConfig -Dest (Join-Path $rep 'Host-Konfiguration')
                $hostCfgOk = $true
                Write-HMSbLog "Host-Konfiguration gesichert: $($hc.Switches) Switch(es), $($hc.ManagementAdapters) Host-vNIC(s), $($hc.VMs) VM(s) -> Host-Konfiguration\ (HTML, JSON, Restore-VMSwitches.ps1)" 'Success'
                foreach ($w in @($hc.Warnings)) { Write-HMSbLog "  Host-Konfiguration: $w" 'Warning' }
            } catch {
                Write-HMSbLog "Host-Konfiguration nicht gesichert: $($_.Exception.Message)" 'Warning'; $notes += 'Host-Konfiguration fehlgeschlagen'; $status = 'Warning'
                $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Host-Konfiguration konnte nicht gesichert werden: $($_.Exception.Message)"; Fix = 'Die VM-Sicherung ist davon nicht betroffen. Mit "Nur Host-Konfiguration" erneut versuchen.' }
            }
        }
        if ($Job.Cancel) { throw 'Abgebrochen' }

        $expVms = @(if ($Ctx.Export) { @($Ctx.Export.VMs) | Where-Object { "$_".Trim() } })
        $nPh = [Math]::Max(1, [int][bool]$vms.Count + [int][bool]$vols.Count + [int][bool]$Ctx.HostSystem + [int][bool]$expVms.Count)
        $span = [int](95 / $nPh)
        $pb = 2
        # --- VMs sichern
        $verId = ''
        $vmsSaved = @(); $vmsFailed = @(); $vmsUnknown = @()
        if ($vms.Count) {
            $Job.Status = 'VMs: Schattenkopie wird erstellt ...'
            $modeTxt = 'Art der Sicherung nicht ermittelt'
            try { $modeTxt = Get-HMSbVmModeText $info 'siehe Vorab-Hinweise oben' } catch { try { Write-HMSbLog "Art der VM-Sicherung nicht ermittelt: $($_.Exception.Message)" 'Debug' } catch { } }
            Write-HMSbLog "wbadmin: VMs sichern -> $target ($modeTxt)" 'Header'
            $argList = "start backup -backupTarget:$target -hyperv:""$($vms -join ',')"" -quiet"
            $r = Invoke-HMSbStart -Arguments $argList -Phase 'VMs' -PBase $pb -PSpan $span -LogFile (Join-Path $rep 'wbadmin-VMs.log') -Job $Job
            $wbSec += [double]$r.WbSec   # nur wbadmin, ohne Warten auf andere Vorgaenge (Schreibtempo)
            if ($Job.Cancel) {
                [void](Stop-HMSbOwnJob $r)
                throw 'Abgebrochen'
            }
            foreach ($lf in @($r.LogFiles)) { try { Copy-Item -LiteralPath $lf -Destination $rep -Force -ErrorAction Stop } catch { } }
            if ($r.ExitCode -ne 0 -and $r.Busy) { $status = 'Error'; $vmsSaved = @(); $vmsFailed = @($vms); $notes += 'VM-Sicherung: anderer Sicherungsvorgang lief'; $hints += [pscustomobject]@{ Lvl = 'Error'; Text = 'Die VM-Sicherung wurde nicht ausgefuehrt: am Host lief bereits eine andere Sicherung/Wiederherstellung.'; Fix = $script:HMSbBusyFix }; Write-HMSbLog 'VM-Sicherung NICHT ausgefuehrt - am Host lief bereits eine andere Sicherung/Wiederherstellung (spaeter erneut starten)' 'Error' }
            elseif ($r.ExitCode -ne 0) {
                $status = 'Error'
                # welche VMs sind trotzdem gesichert? (wbadmin meldet je VM) - nur die zaehlen als "gesichert"
                $vr = Get-HMSbVmResults $r.Lines $vms
                $vmsFailed = @($vr.Failed); $vmsUnknown = @($vr.Unknown)
                $vmsSaved = @($vr.Ok)
                $why = @(Get-HMSbErrorLogReasons @($r.LogFiles | ForEach-Object { Join-Path $rep (Split-Path $_ -Leaf) }))
                $et = @(Get-HMSbWbadminErrorTextSafe $r.Lines 'VMs')
                if ($et.Count) { $errParts += "VMs: $($et -join ' / ')"; $notes += "Grund: $($et[0])" }
                # Fehlschlag mit Warnung "VM-Dateien auf dem Laufwerk der Host-Sicherung": als moegliche Ursache neben dem Grund nennen
                $causeTxt = ''
                try { if ($hostVolWarn) { $causeTxt = "$($hostVolWarn.Text)"; $res.PossibleCause = "$($hostVolWarn.Short)"; $notes += "Moegliche Ursache: $($hostVolWarn.Short)" } } catch { try { Write-HMSbLog "Moegliche Ursache nicht ermittelt: $($_.Exception.Message)" 'Debug' } catch { } }
                $fp = @(); if ($vmsFailed.Count) { $fp += "nicht gesichert: $($vmsFailed -join ', ')" }; if ($vmsUnknown.Count) { $fp += "Ergebnis unklar (nicht in der wbadmin-Ausgabe): $($vmsUnknown -join ', ')" }; if ($vmsSaved.Count) { $fp += "gesichert: $($vmsSaved -join ', ')" }
                $failTxt = if ($fp.Count) { $fp -join '; ' } else { 'keine VM gesichert' }
                $notes += "VM-Sicherung fehlgeschlagen - $failTxt, wbadmin Exitcode $($r.ExitCode)"
                # Quelle waehrend des Laufs nicht mehr lesbar (Schattenkopie des Quelllaufwerks verworfen): typische Codes deuten
                $srcLost = [bool](@($why | Where-Object { $_ -match '(?i)0x80070015|0x800701b1|0x80042306|0x8004231f|0x80042317' }).Count)
                if ($srcLost) { $why += 'Deutung: Das Quelllaufwerk bzw. seine Schattenkopie war mitten im Lauf nicht mehr lesbar ("Geraet nicht bereit"/"nicht vorhandenes Geraet"). Typisch, wenn Windows die Schattenkopie des Quelllaufwerks bei einem sehr langen Lauf verwirft - Lauf beschleunigen (Platte direkt an USB 3) und Speicher fuer Schattenkopien am Quelllaufwerk pruefen (vssadmin list shadowstorage).'; Write-HMSbLog '  Quelllaufwerk/Schattenkopie waehrend des Laufs verloren - langer Lauf (langsame Platte?) und Schattenkopie-Speicher des Quelllaufwerks pruefen' 'Warning' }
                $hints += [pscustomobject]@{ Lvl = 'Error'; Text = "Die VM-Sicherung ist fehlgeschlagen (wbadmin Exitcode $($r.ExitCode)) - $failTxt.$(if ($why.Count) { ' Grund laut Windows Server-Sicherung: ' + ($why -join ' / ') } elseif ($et.Count) { ' Grund laut wbadmin-Ausgabe: ' + ($et -join ' / ') })$(if ($causeTxt) { ' Moegliche Ursache: ' + $causeTxt })"; Fix = 'Ursache steht in wbadmin-VMs.log und im Fehlerprotokoll der Windows Server-Sicherung (Links unten). Haeufig: Schattenkopie waehrend eines sehr langen Laufs verworfen (Platte zu langsam, z.B. USB 2.0; Speicher fuer Versionen zu klein), Platte voll, VM gesperrt, VSS-Fehler im Gast.' }
                Write-HMSbLog "VM-Sicherung FEHLGESCHLAGEN (wbadmin Exitcode $($r.ExitCode)) - $failTxt - Details: wbadmin-VMs.log im Berichtsordner" 'Error'
                foreach ($w in $why) { Write-HMSbLog "  Fehlerprotokoll: $w" 'Error' }
            }
            else {
                $vmsSaved = @($vms)
                $offVms = @($r.Lines | Where-Object { $_ -match '"(.+?) \(Offline\)"' } | ForEach-Object { if ($_ -match '"(.+?) \(Offline\)"') { $Matches[1] } } | Select-Object -Unique)
                if ($offVms.Count) {
                    # vollstaendig gesichert -> kein Warnstatus, nur Hinweis
                    $why = Get-HMSbOfflineReasons -Since $t0.AddMinutes(-1)
                    foreach ($ov in $offVms) {
                        $h = Get-HMSbOfflineHintText $why[$ov]
                        if ($h) {
                            Write-HMSbLog "VM '$ov' wurde OFFLINE gesichert (kurz angehalten) - Grund laut Hyper-V: $h$(if ($why[$ov].Dynamic) { '. Abhilfe: Laufwerke im Gast auf Basisdatentraeger umstellen (neue Basis-VHDX, Daten kopieren) - siehe Anleitung.' })" 'Warning'
                            $notes += "Hinweis: $ov offline gesichert ($h)"
                            $hints += [pscustomobject]@{ Lvl = 'Info'; Text = "VM $ov wurde vollstaendig gesichert, aber OFFLINE: Hyper-V hat sie zu Beginn kurz angehalten (gespeicherter Zustand, meist 1-2 Minuten), danach lief sie weiter. Grund laut Hyper-V: $h."; Fix = $(if ($why[$ov].Dynamic) { 'Im Gast sind dynamische Datentraeger eingerichtet (diskpart > list disk, Spalte Dyn). Abhilfe: auf Basisdatentraeger umstellen (neue Basis-VHDX anhaengen, Daten kopieren). Bis dahin ausserhalb der Unterrichtszeit sichern (Zeitplan).' } else { 'Integrationsdienst Sicherung (VSS) der VM und den Dienst vmicvss im Gast pruefen.' }) }
                        } else {
                            Write-HMSbLog "VM '$ov' wurde OFFLINE gesichert (kurz angehalten) - Grund nicht im Hyper-V-Protokoll gefunden: Integrationsdienst Sicherung (VSS), Dienst vmicvss im Gast und Volumes (NTFS/ReFS, Basisdatentraeger) pruefen." 'Warning'
                            $notes += "Hinweis: $ov offline gesichert"
                            $hints += [pscustomobject]@{ Lvl = 'Info'; Text = "VM $ov wurde vollstaendig gesichert, aber OFFLINE (zu Beginn kurz angehalten). Ein Grund stand nicht im Hyper-V-Protokoll."; Fix = 'Integrationsdienst Sicherung (VSS) der VM, Dienst vmicvss im Gast und Volumes im Gast (NTFS/ReFS, Basisdatentraeger) pruefen.' }
                        }
                    }
                }
                Write-HMSbLog 'VM-Sicherung erfolgreich' 'Success'
            }
            # Version ermitteln + pruefen
            $Job.Status = 'Pruefen'
            try {
                $vv = Get-HMSbVersions $target
                $last = @($vv.Versions) | Select-Object -Last 1
                # fehlgeschlagener Lauf: die neueste Version ist nur dann von diesem Lauf, wenn sie nach dem Start entstand
                # (sonst stuende die Version eines frueheren Laufs im Verlauf)
                if ($last -and $r.ExitCode -ne 0 -and -not (Test-HMSbVersionFromRun $last $t0)) {
                    Write-HMSbLog "Neueste Version auf der Platte ($($last.Time)) stammt von einem frueheren Lauf - nicht als Version dieses Laufs eingetragen" 'Info'
                    $last = $null
                }
                if ($last) {
                    $verId = "$($last.Id)"; $res.VersionId = $verId
                    Write-HMSbLog "Versionen auf der Platte: $(@($vv.Versions).Count) - neueste: $($last.Time) (ID $verId)" 'Info'
                    Set-Content -LiteralPath (Join-Path $rep 'Versionen.txt') -Value $vv.Text -Encoding UTF8
                }
                if ($Ctx.Verify -and $verId -and $r.ExitCode -eq 0) {
                    $gi = Invoke-HMSbWbadmin -Arguments "get items -version:$verId -backupTarget:$target" -Quiet
                    Set-Content -LiteralPath (Join-Path $rep 'Inhalt.txt') -Value $gi.Text -Encoding UTF8
                    $miss = @($vms | Where-Object { $gi.Text -notmatch [regex]::Escape($_) })
                    if ($gi.ExitCode -ne 0) { Write-HMSbLog "Pruefung: wbadmin get items Exitcode $($gi.ExitCode) - siehe Inhalt.txt" 'Warning'; if ($status -eq 'OK') { $status = 'Warning' }; $notes += 'Pruefung nicht moeglich'
                        $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Pruefung konnte den Inhalt der Sicherung nicht lesen (Exitcode $($gi.ExitCode))."; Fix = 'Inhalt.txt ansehen; "Versionen auf der Platte" zeigt, ob die Version vorhanden ist.' } }
                    elseif ($miss.Count) { Write-HMSbLog "Pruefung: in Version $verId NICHT gefunden: $($miss -join ', ') - siehe Inhalt.txt" 'Warning'; $notes += "Pruefung: fehlt $($miss -join ', ')"; if ($status -eq 'OK') { $status = 'Warning' }
                        $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Pruefung hat folgende VMs in der neuen Version nicht gefunden: $($miss -join ', ')."; Fix = 'Inhalt.txt ansehen. Fehlen die VMs wirklich, Sicherung wiederholen.' } }
                    else { Write-HMSbLog "Pruefung OK: alle $($vms.Count) VM(s) in Version $verId enthalten" 'Success' }
                }
            } catch { Write-HMSbLog "Versionen/Pruefung nicht moeglich: $($_.Exception.Message)" 'Warning' }
        }
        if ($vms.Count) { $pb += $span }
        if ($Job.Cancel) { throw 'Abgebrochen' }

        # --- Laufwerke dieses Servers (Volume-Sicherung, blockbasiert)
        $volOk = $false
        if ($vols.Count) {
            $Job.Status = 'Laufwerke: Schattenkopie wird erstellt ...'
            Write-HMSbLog "wbadmin: Laufwerke sichern ($($vols -join ', ')) -> $target" 'Header'
            $r3 = Invoke-HMSbStart -Arguments "start backup -backupTarget:$target -include:$($vols -join ',') -quiet" -Phase 'Laufwerke' -PBase $pb -PSpan $span -LogFile (Join-Path $rep 'wbadmin-Laufwerke.log') -Job $Job
            $wbSec += [double]$r3.WbSec
            $pb += $span
            if ($Job.Cancel) {
                [void](Stop-HMSbOwnJob $r3)
                throw 'Abgebrochen'
            }
            foreach ($lf in @($r3.LogFiles)) { try { Copy-Item -LiteralPath $lf -Destination $rep -Force -ErrorAction Stop } catch { } }
            if ($r3.ExitCode -ne 0) {
                $status = 'Error'; $notes += $(if ($r3.Busy) { 'Laufwerke: anderer Sicherungsvorgang lief' } else { "Laufwerke Exitcode $($r3.ExitCode)" })
                if ($r3.Busy) { $hints += [pscustomobject]@{ Lvl = 'Error'; Text = 'Die Sicherung der Laufwerke wurde nicht ausgefuehrt: am Host lief bereits eine andere Sicherung/Wiederherstellung.'; Fix = $script:HMSbBusyFix } }
                else {
                    $et3 = @(Get-HMSbWbadminErrorTextSafe $r3.Lines 'Laufwerke')
                    if ($et3.Count) { $errParts += "Laufwerke: $($et3 -join ' / ')"; $notes += "Grund: $($et3[0])" }
                    $hints += [pscustomobject]@{ Lvl = 'Error'; Text = "Die Sicherung der Laufwerke $($vols -join ', ') ist fehlgeschlagen (wbadmin Exitcode $($r3.ExitCode)).$(if ($et3.Count) { ' Grund laut wbadmin-Ausgabe: ' + ($et3 -join ' / ') })"; Fix = 'Ursache in wbadmin-Laufwerke.log und im Protokoll der Windows Server-Sicherung. Haeufig: Platte voll, VSS-Fehler (vssadmin list writers).' } }
                Write-HMSbLog "Laufwerks-Sicherung FEHLGESCHLAGEN (Exitcode $($r3.ExitCode)) - wbadmin-Laufwerke.log" 'Error'
            } else {
                $volOk = $true
                Write-HMSbLog 'Laufwerks-Sicherung erfolgreich' 'Success'
                try {
                    $vv3 = Get-HMSbVersions $target
                    $l3 = @($vv3.Versions) | Select-Object -Last 1
                    if ($l3) { $res.VolVersionId = "$($l3.Id)"; Set-Content -LiteralPath (Join-Path $rep 'Versionen.txt') -Value $vv3.Text -Encoding UTF8 }
                    if ($Ctx.Verify -and $res.VolVersionId) {
                        $gi3 = Invoke-HMSbWbadmin -Arguments "get items -version:$($res.VolVersionId) -backupTarget:$target" -Quiet
                        Set-Content -LiteralPath (Join-Path $rep 'Inhalt-Laufwerke.txt') -Value $gi3.Text -Encoding UTF8
                        $missV = @($vols | Where-Object { $gi3.Text -notmatch [regex]::Escape($_) })
                        if ($gi3.ExitCode -ne 0 -or $missV.Count) {
                            if ($status -eq 'OK') { $status = 'Warning' }
                            $notes += "Pruefung Laufwerke: $(if ($missV.Count) { 'fehlt ' + ($missV -join ', ') } else { 'nicht moeglich' })"
                            $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Pruefung der Laufwerks-Sicherung war nicht erfolgreich$(if ($missV.Count) { " (nicht gefunden: $($missV -join ', '))" })."; Fix = 'Inhalt-Laufwerke.txt ansehen, ggf. Sicherung wiederholen.' }
                            Write-HMSbLog 'Pruefung Laufwerke: nicht alle Laufwerke in der Version gefunden - siehe Inhalt-Laufwerke.txt' 'Warning'
                        } else { Write-HMSbLog "Pruefung OK: alle $($vols.Count) Laufwerk(e) in Version $($res.VolVersionId) enthalten" 'Success' }
                    }
                } catch { Write-HMSbLog "Versionen/Pruefung Laufwerke nicht moeglich: $($_.Exception.Message)" 'Warning' }
            }
        }
        if ($Job.Cancel) { throw 'Abgebrochen' }

        # --- Host-System (Bare-Metal)
        $hostSysOk = $false
        if ($Ctx.HostSystem) {
            $Job.Status = 'Host-System: wird vorbereitet ...'
            Write-HMSbLog "wbadmin: Host-System (alle kritischen Volumes, Bare-Metal) -> $target" 'Header'
            try {
                $sv = @(Get-VM -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Paths = @(Get-VMHardDiskDrive -VM $_ -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Path)" }); VmPath = "$($_.Path)"; ConfigPath = "$($_.ConfigurationLocation)" } })
                $svt = Format-HMSbSysDriveVms (Get-HMSbSysDriveVms $sv)
                if ($svt) { foreach ($ln in ($svt -split "`n")) { Write-HMSbLog $ln 'Warning' } }
            } catch { }
            $r2 = Invoke-HMSbStart -Arguments "start backup -backupTarget:$target -allCritical -quiet" -Phase 'Host-System' -PBase $pb -PSpan $span -LogFile (Join-Path $rep 'wbadmin-HostSystem.log') -Job $Job
            if ($Job.Cancel) {
                [void](Stop-HMSbOwnJob $r2)
                throw 'Abgebrochen'
            }
            foreach ($lf in @($r2.LogFiles)) { try { Copy-Item -LiteralPath $lf -Destination $rep -Force -ErrorAction Stop } catch { } }
            if ($r2.ExitCode -ne 0) { if ($status -eq 'OK') { $status = 'Warning' }; $notes += "Host-System Exitcode $($r2.ExitCode)"; $et2 = @(Get-HMSbWbadminErrorTextSafe $r2.Lines 'Host-System'); if ($et2.Count) { $errParts += "Host-System: $($et2 -join ' / ')"; $notes += "Grund: $($et2[0])" }; $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = "Die Host-System-Sicherung ist fehlgeschlagen (Exitcode $($r2.ExitCode)). Die VM-Sicherung ist davon nicht betroffen.$(if ($et2.Count) { ' Grund laut wbadmin-Ausgabe: ' + ($et2 -join ' / ') })"; Fix = $(if ($r2.Busy) { $script:HMSbBusyFix } else { 'Ursache in wbadmin-HostSystem.log.' }) }; Write-HMSbLog "Host-System-Sicherung FEHLGESCHLAGEN (Exitcode $($r2.ExitCode)) - wbadmin-HostSystem.log" 'Error' }
            else {
                $hostSysOk = $true
                Write-HMSbLog 'Host-System-Sicherung erfolgreich' 'Success'
                try { $vv2 = Get-HMSbVersions $target; $l2 = @($vv2.Versions) | Select-Object -Last 1; if ($l2) { $res.HostVersionId = "$($l2.Id)"; Set-Content -LiteralPath (Join-Path $rep 'Versionen.txt') -Value $vv2.Text -Encoding UTF8 } } catch { }
            }
            $pb += $span
        }
        if ($Job.Cancel) { throw 'Abgebrochen' }

        # --- VM-Export (Option im Profil: nach der Sicherung ausgewaehlte VMs zusaetzlich exportieren)
        if ($expVms.Count) {
            $Job.Status = 'VM-Export'
            $xo = @{ VMs = $expVms; Folder = "$($Ctx.Export.Folder)"; Drive = $L; Keep = $Ctx.Export.Keep; PreDelete = $false; Version = "$($Ctx.Version)" }
            $xr = Invoke-HMSbExport -Opt $xo -Job $Job -PBase $pb -PSpan $span
            $res.ExportStatus = "$($xr.Status)"
            $res.Export = ("{0} -> {1}{2}" -f ($expVms -join ', '), $xr.Base, $(switch ("$($xr.Status)") { 'OK' { '' } 'Warning' { ' (mit Warnungen)' } default { ' (FEHLER)' } }))
            $notes += @($xr.Notes); $hints += @($xr.Hints)
            if ("$($xr.Status)" -in @('Warning', 'Error') -and $status -eq 'OK') { $status = 'Warning' }
            if ($Job.Cancel) { throw 'Abgebrochen' }
        }
    } catch {
        $msg = "$($_.Exception.Message)"
        $status = 'Error'
        # Abbruch/Fehler vor dem Ende der VM-Sicherung: keine VM als gesichert zaehlen (Codepruefung B3)
        if ($vms.Count -and -not @($vmsSaved).Count -and -not @($vmsFailed).Count -and -not @($vmsUnknown).Count) { $vmsFailed = @($vms) }
        if ($msg -eq 'Abgebrochen' -or $Job.Cancel) { $notes += 'abgebrochen'; Write-HMSbLog 'Server-Backup ABGEBROCHEN - Lauf wird im Verlauf festgehalten' 'Error'; $hints += [pscustomobject]@{ Lvl = 'Error'; Text = 'Die Sicherung wurde abgebrochen.'; Fix = 'Sicherung erneut starten. Was bis zum Abbruch gesichert war, zeigt der Button Versionen auf der Platte.' } }
        else { $notes += "Fehler: $msg"; Write-HMSbLog "Server-Backup FEHLER: $msg" 'Error'; $hints += [pscustomobject]@{ Lvl = 'Error'; Text = "Die Sicherung ist mit einem Fehler abgebrochen: $msg"; Fix = 'Protokoll im Berichtsordner pruefen und erneut starten.' } }
    }

    # --- Plattenzustand (SMART) der Ziel-Platte merken und bewerten
    $healthTxt = ''; $healthLvl = ''
    try {
        $Job.Status = 'Plattenzustand'
        $dn = [int](Get-Partition -DriveLetter $L -ErrorAction Stop | Get-Disk -ErrorAction Stop).Number
        $hh = Get-HMSbDiskHealth $dn
        $prevH = $null
        if ($Ctx.LocalHealth) { $st0 = Read-HMSbHealthStore "$($Ctx.LocalHealth)"; $pl = @(@($st0["$($Ctx.DiskLabel)"]) | Where-Object { $_ }); if ($pl.Count) { $prevH = $pl[$pl.Count - 1] } }
        $hv = Get-HMSbHealthVerdict $hh $prevH
        $healthLvl = $hv.Level; $healthTxt = "$($hv.Text)$(if ($hv.Detail) { " ($($hv.Detail))" })"
        if ($Ctx.LocalHealth) { try { Add-HMSbHealthStore "$($Ctx.LocalHealth)" "$($Ctx.DiskLabel)" $hh } catch { } }
        Write-HMSbLog "Plattenzustand $($Ctx.DiskLabel): $healthTxt" $(switch ($hv.Level) { 'OK' { 'Success' } 'Error' { 'Error' } 'Warning' { 'Warning' } default { 'Info' } })
        if ($hv.Level -in @('Warning', 'Error')) {
            if ($status -eq 'OK') { $status = 'Warning' }
            $notes += "Platte: $($hv.Text)"
            $hints += [pscustomobject]@{ Lvl = $(if ($hv.Level -eq 'Error') { 'Error' } else { 'Warning' }); Text = "Plattenzustand $($Ctx.DiskLabel): $($hv.Text)."; Fix = 'Daten dieser Platte nicht mehr allein vertrauen: Platte ersetzen (neue Platte einrichten, gleiche Bezeichnung) und die naechste Sicherung auf eine andere Platte der Rotation machen.' }
        }
    } catch { Write-HMSbLog "Plattenzustand nicht lesbar: $($_.Exception.Message)" 'Info' }

    # --- Versionen auf der Platte, Speicher fuer aeltere Versionen (Schattenkopien), Schreibtempo
    $vaNow = $null
    # nur eine gueltig gelesene Liste verwenden - ein gestoertes "get versions" ergaebe sonst einen falschen Verlust-Alarm (B42)
    try { $vv = Get-HMSbVersions $target; if ((Get-HMSbVersionCount $vv) -ge 0) { $vaNow = @($vv.Versions) } else { Write-HMSbLog "Versionen auf der Platte nach dem Lauf nicht lesbar (wbadmin Code $($vv.ExitCode)) - kein Vergleich mit vorher" 'Warning' } } catch { }
    $shadow = Get-HMSbShadowStorage $L
    if ($null -ne $vaNow) {
        $expNew = [int][bool]($vms.Count -and $r -and $r.ExitCode -eq 0) + [int][bool]$volOk + [int][bool]$hostSysOk
        $ln = Get-HMSbVersionLossNote -Before $verBefore -After @($vaNow).Count -NewRuns $expNew -Shadow $shadow -Letter $L
        if ($ln) {
            if ($status -eq 'OK') { $status = 'Warning' }
            $notes += $ln
            $hints += [pscustomobject]@{ Lvl = 'Warning'; Text = $ln; Fix = 'Die aelteren Staende fehlen fuer eine Wiederherstellung. Speicher fuer aeltere Versionen vergroessern (Knopf ''Speicher fuer Versionen ...'' im Reiter Server-Backup bzw. vssadmin resize shadowstorage, siehe oben) oder weniger je Platte sichern; der aktuelle Lauf selbst ist davon nicht betroffen.' }
            Write-HMSbLog $ln 'Warning'
        }
    }
    if ($shadow) { Write-HMSbLog "Speicher fuer aeltere Versionen (Schattenkopien) auf ${target}: $(Format-HMSbShadowStorage $shadow), belegt $([math]::Round([long]$shadow.UsedBytes / 1GB, 1)) GB" 'Info' }
    # Tempo nur ueber die Sicherung der VMs/Laufwerke (deren Groesse steckt in SizeBytes) - ohne Pruefen, Host-System, Export, Warten (B45)
    $rate = Get-HMSbRateMBs ([double]$res.SizeBytes / 1GB) ($wbSec / 60)
    if ($rate -gt 0 -and $status -ne 'Error') {   # bei Fehllauf ist "Datenmenge / Dauer" nur die geplante Menge: kein Hinweis "Platte langsam"
        $slow = ''
        if ($Ctx.LocalHistory) { try { $hp = Read-HMSbHistory "$($Ctx.LocalHistory)"; $slow = Get-HMSbSlowDiskNote @($hp) "$($Ctx.Profile)" "$($Ctx.DiskLabel)" $rate } catch { } }
        if ($slow) { $notes += "Hinweis: $slow"; $hints += [pscustomobject]@{ Lvl = 'Info'; Text = $slow; Fix = 'Platte an einen USB-3-Anschluss (blau, SS) direkt am Server stecken, ohne Hub/Verlaengerung; anderes Kabel probieren. Dauert es weiter so lange, die Platte pruefen (Plattenzustand).' }; Write-HMSbLog "Hinweis: $slow" 'Warning' }
    }
    $res.MBs = $rate; $res.ShadowStorage = $(if ($shadow) { Format-HMSbShadowStorage $shadow } else { '' })

    # --- Verlauf, Bericht
    $Job.Status = 'Bericht'
    $dur = [math]::Round(((Get-Date) - $t0).TotalMinutes, 1)
    if (-not $vms.Count -and -not $vols.Count -and -not $Ctx.HostSystem -and -not $hostCfgOk -and -not ("$($res.ExportStatus)" -in @('OK', 'Warning'))) { $status = 'Error' }
    # Fehler: fiel der Lauf in die Sperrzeit oder startete waehrenddessen eine andere Sicherung? (Praxis R770: iPACK-Wochenendsicherung)
    if ($status -eq 'Error') {
        try {
            $tEnd = Get-Date
            if ($script:SbBlockWindows) {
                $ovx = Get-HMSbBlockOverlap $script:SbBlockWindows $t0 $tEnd
                if ($ovx) { $hints += [pscustomobject]@{ Lvl = 'Error'; Text = "Der Lauf ueberschnitt die Sperrzeit $(Format-HMSbBlockWindow $ovx.Window) (ab $((Format-HMSbWhen $ovx.From))) - der Fehler kann damit zusammenhaengen."; Fix = 'Lauf so starten, dass er vor der Sperrzeit fertig ist; Platte schneller anschliessen (USB 3).' }; $notes += 'Lauf ueberschnitt die Sperrzeit'; Write-HMSbLog "Der Lauf ueberschnitt die Sperrzeit $(Format-HMSbBlockWindow $ovx.Window)" 'Error' }
            }
            foreach ($f in @(Find-HMSbForeignBackups $t0 $tEnd @($Ctx.ConflictWords) | Where-Object { -not $_.Unknown })) {
                $hints += [pscustomobject]@{ Lvl = 'Error'; Text = "Waehrend des Laufs startete die geplante Aufgabe '$($f.Task)' ($($f.Trigger), $((Format-HMSbWhen $f.Start))) - eine zweite Sicherung zur selben Zeit kann die Schattenkopie dieses Laufs verwerfen."; Fix = "Sperrzeit im Profil eintragen und Laeufe davor beenden. Aufruf: $($f.Action)" }
                $notes += "waehrend des Laufs startete '$(Split-Path $f.Task -Leaf)'"
                Write-HMSbLog "Waehrend des Laufs startete die geplante Aufgabe '$($f.Task)' ($((Format-HMSbWhen $f.Start)))" 'Error'
            }
        } catch { Write-HMSbLog "Nachpruefung (Sperrzeit, andere Sicherungen): $($_.Exception.Message)" 'Warning' }
    }
    $entry = [pscustomobject][ordered]@{
        Date = $t0.ToString('yyyy-MM-dd HH:mm'); Profile = "$($Ctx.Profile)"; Host = $env:COMPUTERNAME; Disk = "$($Ctx.DiskLabel)"; DiskSerial = "$($Ctx.DiskSerial)"
        VMs = ($vmsSaved -join ', '); VmsFailed = ($vmsFailed -join ', '); VmsUnknown = (@($vmsUnknown) -join ', '); Volumes = ($vols -join ', '); VolVersionId = "$($res.VolVersionId)"; Status = $status; Minutes = $dur; SizeGB = [math]::Round($res.SizeBytes / 1GB, 1); VersionId = $verId
        HostConfig = $hostCfgOk; HostSystem = $hostSysOk; HostVersionId = "$($res.HostVersionId)"; Note = ($notes -join '; '); Tool = "HUMig $($Ctx.Version)"; Report = (Split-Path $rep -Leaf)
        Health = $healthLvl; HealthText = $healthTxt; Export = "$($res.Export)"; ExportStatus = "$($res.ExportStatus)"
        MBs = $rate; ShadowStorage = "$($res.ShadowStorage)"; TaskLog = "$($Ctx.TaskLog)"; Versions = $(if ($null -ne $vaNow) { @($vaNow).Count } else { -1 })
    }
    try { Add-HMSbHistory (Join-Path "$target\$($script:SbDirName)" 'history.json') $entry } catch { Write-HMSbLog "Verlauf auf der Platte nicht gespeichert: $($_.Exception.Message)" 'Warning' }
    if ($Ctx.LocalHistory) { try { Add-HMSbHistory "$($Ctx.LocalHistory)" $entry } catch { Write-HMSbLog "Verlauf im Tool-Ordner nicht gespeichert: $($_.Exception.Message)" 'Warning' } }
    Clear-HMSbRunMarker $Ctx
    try {
        Write-HMSbReport -Path (Join-Path $rep 'Bericht.html') -Entry $entry -Hints $hints -Folder $rep -Ctx $Ctx
        if ($Ctx.LocalReportDir) {
            $ld = Join-Path "$($Ctx.LocalReportDir)" (Split-Path $rep -Leaf)
            New-Item -ItemType Directory -Path $ld -Force | Out-Null
            Get-ChildItem -LiteralPath $rep -File -ErrorAction SilentlyContinue | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $ld -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath (Join-Path $rep 'Host-Konfiguration')) { Copy-Item -LiteralPath (Join-Path $rep 'Host-Konfiguration') -Destination $ld -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } catch { Write-HMSbLog "Bericht: $($_.Exception.Message)" 'Warning' }
    # Stand der Platte fuer Meldungen: freier Platz, Versionen (vor dem Auswerfen/Offline-Schalten)
    $res.Minutes = $dur; $res.VMs = ($vmsSaved -join ', '); $res.VmsFailed = ($vmsFailed -join ', '); $res.VmsUnknown = (@($vmsUnknown) -join ', '); $res.Volumes = ($vols -join ', ')
    $res.HostSystem = if ($Ctx.HostSystem) { if ($hostSysOk) { 'ja' } else { 'FEHLER' } } else { '' }
    try {
        $vol2 = Get-Volume -DriveLetter $L -ErrorAction Stop
        $res.FreeBytes = [long]$vol2.SizeRemaining; $res.TotalBytes = [long]$vol2.Size
        $res.LowSpace = Test-HMSbLowSpace -Free $res.FreeBytes -Total $res.TotalBytes -Need $res.SizeBytes
        if ($res.LowSpace) { Write-HMSbLog ("Speicherplatz knapp: {0:N0} GB frei von {1:N0} GB - die Windows Server-Sicherung loescht bei Platzmangel automatisch die aeltesten Versionen." -f ($res.FreeBytes / 1GB), ($res.TotalBytes / 1GB)) 'Warning' }
    } catch { }
    if ($status -ne 'Error' -or $verId) {
        try {
            $va = $(if ($null -ne $vaNow) { @($vaNow) } else { @((Get-HMSbVersions $target).Versions) })
            $res.VersionCount = $va.Count
            if ($va.Count) { $res.OldestVersion = Format-HMSbVersionTime $va[0]; $res.NewestVersion = Format-HMSbVersionTime $va[$va.Count - 1] }
        } catch { }
    }
    # Schreibcache der Platte leeren (sicheres Abziehen)
    try { Write-VolumeCache -DriveLetter $L -ErrorAction Stop } catch { }

    $res.Status = $status
    $res.Notes = @($notes); $res.Health = $healthLvl; $res.HealthText = $healthTxt; $res.ErrorText = (@($errParts) -join ' | ')
    $Job.Result = [pscustomobject]$res
    $Job.Progress = 100
    $lvl = switch ($status) { 'OK' { 'Success' } 'Warning' { 'Warning' } default { 'Error' } }
    Write-HMSbLog ("SERVER-BACKUP {0}: {1} in {2} - Bericht: {3}" -f $Ctx.Profile, $(switch ($status) { 'OK' { if ($notes.Count) { 'erfolgreich (mit Hinweis - siehe Bericht)' } else { 'erfolgreich' } } 'Warning' { 'mit Warnungen' } default { 'FEHLGESCHLAGEN' } }), (Format-HMDuration $dur), (Join-Path $rep 'Bericht.html')) $lvl
    Write-HMSbEvent $status ("Server-Backup '{0}' auf {1}: {2}`nPlatte: {3}`nVMs: {4}{5}`nHost-System: {6}`nDauer: {7}{8}`nBericht: {9}`nHUMig {10}" -f $Ctx.Profile, $env:COMPUTERNAME, $(switch ($status) { 'OK' { 'erfolgreich' } 'Warning' { 'mit Warnungen' } default { 'FEHLGESCHLAGEN' } }), "$($Ctx.DiskLabel)", $(if ($vms.Count) { $vms -join ', ' } else { '-' }), $(if ($vols.Count) { "`nLaufwerke: $($vols -join ', ')" } else { '' }), ($(if ($Ctx.HostSystem) { $(if ($hostSysOk) { 'ja' } else { 'FEHLER' }) } else { 'nein' }) + $(if ("$($res.Export)") { "`nVM-Export: $($res.Export)" } else { '' })), (Format-HMDuration $dur), $(if ($notes.Count) { "`nHinweis: $($notes -join '; ')" } else { '' }), (Join-Path $rep 'Bericht.html'), "$($Ctx.Version)")
    # Nach der Sicherung: Platte auswerfen / offline schalten (Einstellung je Platte)
    if ("$($Ctx.After)") { $Job.Status = 'Platte'; Invoke-HMSbAfterBackup -Letter $L -Mode "$($Ctx.After)" -Label "$($Ctx.DiskLabel)" }
    $script:SbRunLog = $null
    if ($status -eq 'Error') { $Job.Error = ($notes -join '; ') }
}
