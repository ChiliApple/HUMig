#Requires -Version 5.1
<#
.SYNOPSIS
    HUMig - Benutzerprofil-Migration (Backup / Restore) fuer Windows 10/11, lokal oder ueber das Netzwerk.
.DESCRIPTION
    WPF-Oberflaeche (Catppuccin Mocha), Hintergrund-Engine ohne UI-Freeze, Modul-Katalog in Config\modules*.json.
    Laeuft portabel (z.B. vom USB-Laufwerk, Backups im Unterordner BACKUPS) oder auf jedem PC/Server im Netz.
    Start: Start.cmd (fordert Administratorrechte an) oder in einer Admin-PowerShell: .\HUMig.ps1
.NOTES
    Zielmaschine: der PC, auf dem das Tool gestartet wird (Windows PowerShell 5.1, als Administrator).
#>
param([switch]$HideConsole, [switch]$UserMode)   # UserMode: ohne Administratorrechte, nur eigenes Profil

# Eigene App-ID (Taskleiste zeigt das HUMig-Icon statt PowerShell) - muss VOR jeder Oberflaeche gesetzt werden
try {
    if (-not ('HMWin.Native' -as [type])) {
        Add-Type -Namespace HMWin -Name Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string AppID);
'@
    }
    [void][HMWin.Native]::SetCurrentProcessExplicitAppUserModelID('HUMig.Profilmigration')
    if ($HideConsole) { [void][HMWin.Native]::ShowWindow([HMWin.Native]::GetConsoleWindow(), 0) }
} catch { }

# ============================================================================
# GLOBALE VARIABLEN
# ============================================================================
# Version: einzige Quelle ist Config\version.json (daraus legen die automatischen Tests das Release an)
$script:Version   = '0.0.0'
try { $v = "$((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Config\version.json') -Raw -Encoding UTF8 | ConvertFrom-Json).version)".Trim(); if ($v -match '^\d+\.\d+\.\d+$') { $script:Version = $v } } catch { }
$script:AppName   = 'HUMig'
$script:AppRoot   = $PSScriptRoot
$script:ConfigDir = Join-Path $script:AppRoot 'Config'
$script:LogDir    = Join-Path $script:AppRoot 'Logs'
$script:Engine    = Join-Path $script:AppRoot 'Functions\Migration-Engine.ps1'
$script:EngineQuality = Join-Path $script:AppRoot 'Functions\Migration-Quality.ps1'
$script:JobRunning = $false
$script:CurrentJob = $null
$script:RemoteCred = $null
$script:Profiles   = @()
# Ziel = der zuletzt verbundene (bzw. gerade verbindende) PC, nicht der Text im Feld Computer.
# Computer, Benutzerliste ($script:Profiles), SID und Profilpfad gehoeren immer zu diesem Ziel (Connect-Target).
$script:Target     = $null   # @{ Computer; Connected; Connecting; Seq }
$script:ConnectSeq = 0       # Zaehler je Verbinden: aeltere Antworten werden verworfen
$script:JobCtx     = $null   # Kontext des laufenden Vorgangs (benutzte Backup-Pfade)
$script:HMDeleting = New-Object System.Collections.Generic.List[string]   # Backup-Pfade, die gerade geloescht werden
$script:BackupChecks  = @{}
$script:RestoreChecks = @{}
$script:SelectedBackup = $null
# App-eigene Pfade (Core: Migration-Engine.ps1, Bereich HMPaths): Befunde "kopierte Installation", Rueckfrage-Stand, Sitzungs-Merker
$script:PathFindings = @()
$script:HMBackupRootPending = $false   # Rueckfrage zum Backup-Ordner offen: bis zur Antwort kein Backup, kein Loeschen
$script:PathOverrides = @{}            # Antwort "Ja" nur fuer diese Sitzung (Laufwerk fehlt oder settings.json nicht beschreibbar): gilt bis zum Beenden
$script:PathRescan = $true             # Befunde suchen (Dateizugriffe): beim Start und beim Standortwechsel, sonst gemerktes Ergebnis verwenden
$script:PathKeptSession = ''           # Antwort "Nein", aber settings.json nicht beschreibbar: gilt bis zum Beenden
$script:ProfilePathKeys = @()
# Update-Quelle und Kanal (Config\update.json, Einstellungen > Update): Releases Stabil/Test, Pruefsumme, optional Signatur
$script:UpdateOwner  = 'ChiliApple'
$script:UpdateRepo   = 'HUMig'
$script:UpdateBranch = 'main'
$script:UpdateCfg    = $null

# ============================================================================
# ADMIN-RECHTE
# ============================================================================
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic
$script:UserMode = [bool]$UserMode
if (-not $isAdmin -and -not $script:UserMode) {
    $a = [System.Windows.MessageBox]::Show("HUMig laeuft ohne Administratorrechte.`n`nJa = als Administrator neu starten (alle Funktionen)`nNein = Benutzer-Modus: eigenes Profil sichern und wiederherstellen, einzelne Dateien aus einem Backup holen", 'HUMig', 'YesNoCancel', 'Question')
    if ($a -eq 'No') { $script:UserMode = $true }
    if ($a -eq 'Yes') {
        Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-HideConsole') -WorkingDirectory $script:AppRoot
        exit
    }
    if ($a -ne 'No') { exit }
}

# ============================================================================
# NUR EINE INSTANZ JE PROGRAMMORDNER, KEIN START WAEHREND EINES UPDATES
# ============================================================================
# Zwei Instanzen aus demselben Ordner wuerden sich Einstellungen und Vorlagen gegenseitig ueberschreiben.
# Gilt fuer Admin- und Benutzer-Modus gemeinsam (gleiche Windows-Sitzung). 8 s warten: nach einem Update startet
# Pull.ps1 HUMig neu, waehrend sich die alte Instanz eventuell noch beendet.
$script:InstanceMutex = $null
try {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hid = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$($script:AppRoot)".TrimEnd('\').ToLowerInvariant()))) -replace '-', '').Substring(0, 16)
    $sha.Dispose()
    $got = $false
    try {
        $script:InstanceMutex = New-Object System.Threading.Mutex($false, "Local\HUMig_$hid")
        try { $got = $script:InstanceMutex.WaitOne(8000) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    } catch [System.UnauthorizedAccessException] { $script:InstanceMutex = $null; $got = $false }   # gehoert einer Instanz mit Adminrechten
    if (-not $got) {
        [void][System.Windows.MessageBox]::Show("HUMig laeuft bereits (aus diesem Ordner).`n`nBitte das offene Fenster verwenden - zwei gleichzeitig wuerden sich Einstellungen und Vorlagen gegenseitig ueberschreiben.", 'HUMig', 'OK', 'Information')
        exit 0
    }
} catch { $script:InstanceMutex = $null }
# Update laeuft gerade oder wurde abgebrochen (Pull.ps1 schreibt das Journal waehrend des Ersetzens)
if (Test-Path -LiteralPath (Join-Path $script:AppRoot 'Config\pull-journal.json')) {
    $a = [System.Windows.MessageBox]::Show("Ein Update laeuft gerade oder wurde abgebrochen - HUMig startet so nicht (die Dateien koennten halb ersetzt sein).`n`nJa = Update jetzt neu ausfuehren (Pull.ps1 stellt zuerst die bisherigen Dateien wieder her, laedt dann neu und startet HUMig)`nNein = beenden (z. B. wenn das Update gerade noch laeuft)", 'HUMig', 'YesNo', 'Warning')
    if ($a -eq 'Yes') {
        $pa = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $script:AppRoot 'Pull.ps1')`"", '-Target', "`"$($script:AppRoot)`"")
        try {
            if ($isAdmin) { Start-Process powershell.exe -ArgumentList $pa -WorkingDirectory $script:AppRoot }
            else { Start-Process powershell.exe -Verb RunAs -ArgumentList $pa -WorkingDirectory $script:AppRoot }
        } catch { [void][System.Windows.MessageBox]::Show("Pull.ps1 nicht gestartet: $($_.Exception.Message)`n`nIn einer Administrator-PowerShell im HUMig-Ordner ausfuehren: .\Pull.ps1", 'HUMig', 'OK', 'Error') }
    }
    if ($script:InstanceMutex) { try { $script:InstanceMutex.ReleaseMutex() } catch { } }
    exit 0
}

# ============================================================================
# STARTBILDSCHIRM (Logo)
# ============================================================================
function New-LogoImage([string]$File) {
    $p = Join-Path $script:AppRoot "Assets\$File"
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        # ueber Bytes laden -> Datei bleibt nicht gesperrt (Update)
        $bytes = [System.IO.File]::ReadAllBytes($p)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = New-Object System.IO.MemoryStream (, $bytes); $bmp.EndInit(); $bmp.Freeze()
        return $bmp
    } catch { return $null }
}
$script:LogoImage = New-LogoImage 'logo.png'
$script:AppIcon = $null
try {
    $ip = Join-Path $script:AppRoot 'Assets\icon.ico'
    if (Test-Path -LiteralPath $ip) {
        $ms = New-Object System.IO.MemoryStream (, [System.IO.File]::ReadAllBytes($ip))
        $script:AppIcon = [System.Windows.Media.Imaging.BitmapFrame]::Create($ms, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    }
} catch { }

# Startbildschirm im eigenen Thread (Functions\UI-Splash.ps1): startet erst NACH der Pruefung der Ordnerrechte,
# weil er Code aus Functions\ laedt. Status, Losfahren und Schliessen gehen ueber $script:SplashSync.
$script:Splash = $null
$script:SplashSync = $null
function Set-HUSplashStatus([string]$Text) { if ($script:SplashSync) { $script:SplashSync.Status = $Text } }
# -Animate: der Saugroboter raeumt den Startbildschirm weg, sonst sofort schliessen
function Close-HUSplash([switch]$Animate) {
    if (-not $script:SplashSync) { return }
    if ($Animate) { $script:SplashSync.Go = $true; $script:SplashSync.MainReady = $true } else { $script:SplashSync.Close = $true }
    $script:SplashSync = $null
}

# ============================================================================
# ORDNERRECHTE DES PROGRAMMORDNERS - VOR dem Laden der Funktionen
# ============================================================================
# HUMig laeuft als Administrator. Wer im Programmordner Dateien anlegen/aendern kann (z.B. Functions\*.ps1 oder
# Config\settings.json mit Nach-Skript), koennte Code mit Administratorrechten ausfuehren lassen. Darum wird geprueft,
# BEVOR Code aus dem Ordner geladen wird - nur mit eingebauten Befehlen (Bereich HMAppAcl, identisch in Pull.ps1).
#region HMAppAcl
# Ordnerrechte des Programmordners - identisch in HUMig.ps1 und Pull.ps1 (die automatischen Tests pruefen das)
# Darf jemand ausser Administratoren/SYSTEM/TrustedInstaller/Ersteller-Besitzer hier schreiben oder anlegen?
# Rueckgabe: '' = sicher, sonst Text (Konto: Recht). Gleiche Regeln wie Get-HMWritableByNonAdmins (Migration-Engine).
# Mitglieder der lokalen Gruppe Administratoren (SIDs) - einmal je Lauf abgefragt (auch ein Fehler wird gemerkt:
# dann zaehlt ein einzelnes Konto wie bisher als Nicht-Administrator und wird gemeldet)
function Get-HMAppAdminSids {
    if ($null -eq $script:HMAppAdmSids) {
        $c = @{ Ok = $false; M = @() }
        try { $c = @{ Ok = $true; M = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { "$($_.SID)" }) } } catch { }
        # Rueckfall (Domaenencontroller, verwaiste/Entra-SIDs in der Gruppe - dort scheitert Get-LocalGroupMember): ADSI
        if (-not $c.Ok) {
            try {
                $gn = (New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([System.Security.Principal.NTAccount]).Value.Split('\')[-1]
                $m = @(([ADSI]"WinNT://./$gn,group").Invoke('Members') | ForEach-Object {
                        try { (New-Object System.Security.Principal.SecurityIdentifier ([byte[]]$_.GetType().InvokeMember('objectSid', 'GetProperty', $null, $_, $null)), 0).Value } catch { }
                    } | Where-Object { $_ })
                $c = @{ Ok = $true; M = $m }
            } catch { }
        }
        # das eigene Konto, wenn es gerade mit Administratorrechten laeuft
        try {
            $wi = [System.Security.Principal.WindowsIdentity]::GetCurrent()
            if ((New-Object System.Security.Principal.WindowsPrincipal $wi).IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator) -and @($c.M) -notcontains $wi.User.Value) { $c.M = @(@($c.M) + $wi.User.Value) }
        } catch { }
        $script:HMAppAdmSids = $c
    }
    return @($script:HMAppAdmSids.M)
}
function Get-HMAppWritable([string]$Path) {
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $safe = @('S-1-5-18', 'S-1-5-32-544', 'S-1-3-0', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $w = [System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, Delete, ChangePermissions, TakeOwnership'
    $out = @()
    foreach ($r in @($acl.Access)) {
        if ("$($r.AccessControlType)" -ne 'Allow') { continue }
        if (([int]$r.FileSystemRights -band [int]$w) -eq 0) { continue }
        $sid = ''
        try { $sid = $r.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value } catch { $sid = "$($r.IdentityReference)" }
        if ($safe -contains $sid) { continue }
        # einzelnes Konto, das selbst Administrator ist (z.B. der Installierende), ist unkritisch
        try { $nt = $r.IdentityReference.Translate([System.Security.Principal.NTAccount]).Value } catch { $nt = "$($r.IdentityReference)" }
        if ($sid -like 'S-1-5-21-*' -and $sid -notmatch '-(513|515|545)$') {
            if (@(Get-HMAppAdminSids) -contains $sid) { continue }
        }
        $out += "$nt`: $($r.FileSystemRights)"
    }
    return (@($out | Select-Object -Unique) -join '; ')
}
# Wurzel und die Ordner, deren Inhalt HUMig als Administrator laedt/liest/startet (Config, Functions, XAML, BIN, Tools).
# Logs und Backup-Ordner sind absichtlich fuer den Benutzer-Modus beschreibbar und werden nicht geprueft.
# Rueckgabe: '' = sicher, sonst je Ordner eine Zeile "<Ordner>: <Konto: Recht>". Wurzel nicht lesbar (z.B. FAT/exFAT): Fehler.
function Get-HMAppAclFindings([string]$Root) {
    $rt = $Root.TrimEnd('\')
    $out = @()
    $w = Get-HMAppWritable $rt
    if ($w) { $out += "${rt}: $w" }
    foreach ($nm in @('Config', 'Functions', 'XAML', 'BIN', 'Tools')) {
        $p = Join-Path $rt $nm
        if (-not (Test-Path -LiteralPath $p -PathType Container)) { continue }
        $w = ''
        try { $w = Get-HMAppWritable $p } catch { $w = "Rechte nicht lesbar ($($_.Exception.Message))" }
        if ($w) { $out += "${p}: $w" }
    }
    return ($out -join "`n")
}
# "AclCheckOff" in Config\settings.json (nie mehr fragen) gilt nur, wenn die Datei Administratoren, SYSTEM oder dem
# angemeldeten Konto gehoert UND Nicht-Administratoren sie nicht aendern duerfen - sonst koennte jemand, der dort schreiben
# kann, die Pruefung selbst abschalten
function Test-HMAclCheckOff([string]$ConfigDir) {
    $f = Join-Path $ConfigDir 'settings.json'
    try {
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $false }
        $own = "$((Get-Acl -LiteralPath $f -ErrorAction Stop).GetOwner([System.Security.Principal.SecurityIdentifier]).Value)"
        $me = ''
        try { $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { }
        if (-not $own -or @(@('S-1-5-32-544', 'S-1-5-18', $me) | Where-Object { $_ }) -notcontains $own) { return $false }
        if (Get-HMAppWritable $f) { return $false }
        $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
        return [bool]($j -and $j.PSObject.Properties['AclCheckOff'] -and [bool]$j.AclCheckOff)
    } catch { return $false }
}
# Backup-Ordner laut Einstellungen (wie Get-BackupRoot: settings.json ueber settings.default.json, aktives Standort-Profil)
function Get-HMAppBackupRoot([string]$Root) {
    $br = ''; $ap = ''; $pr = @()
    foreach ($nm in @('settings.default.json', 'settings.json')) {
        $f = Join-Path $Root "Config\$nm"
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }
        try {
            $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
            if (-not $j) { continue }
            if ($j.PSObject.Properties['BackupRoot'] -and $null -ne $j.BackupRoot) { $br = "$($j.BackupRoot)".Trim() }
            if ($j.PSObject.Properties['ActiveProfile'] -and $null -ne $j.ActiveProfile) { $ap = "$($j.ActiveProfile)".Trim() }
            if ($j.PSObject.Properties['Profiles'] -and $null -ne $j.Profiles) { $pr = @($j.Profiles) }
        } catch { }
    }
    if ($ap) {
        $p = @($pr | Where-Object { $_ -and "$($_.Name)" -eq $ap })[0]
        if ($p -and "$($p.BackupRoot)".Trim()) { $br = "$($p.BackupRoot)".Trim() }
    }
    if (-not $br) { $br = Join-Path $Root 'BACKUPS' }
    return $br
}
# Backup-Ordner schon "privat"? (Vererbung aus, Benutzer-Gruppen ohne vererbbare Rechte = sehen fremde Backups nicht)
function Test-HMAppBackupPrivate([string]$Dir) {
    try {
        $a = Get-Acl -LiteralPath $Dir -ErrorAction Stop
        if (-not $a.AreAccessRulesProtected) { return $false }
        foreach ($r in @($a.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]))) {
            if ("$($r.AccessControlType)" -ne 'Allow') { continue }
            if (@('S-1-5-32-545', 'S-1-1-0', 'S-1-5-11', 'S-1-5-4') -contains $r.IdentityReference.Value -and "$($r.InheritanceFlags)" -ne 'None') { return $false }
        }
        return $true
    } catch { return $false }
}
# Absichern: Wurzel Vererbung aus, Administratoren + SYSTEM Vollzugriff, Benutzer Lesen. Code/Einstellungen: nur geerbte Rechte,
# Besitzer Administratoren (ein anderer Besitzer koennte die Rechte selbst wieder aendern).
# Daten-Ordner: Logs (Benutzer legen eigene Dateien an) und Backup-Ordner im Programmordner (Benutzer legen eigene
# Backup-Ordner an und lesen nur diese, Administratoren alle). $BackupDirs: eingestellte Backup-Ordner (werden angelegt).
# -BackupsOnly: nur Schritt 4 (Backup-Ordner privat), Wurzel/Code/Logs bleiben unveraendert (Pull.ps1 nach dem Update).
# Rueckgabe: Meldungen (Text, Level). Wurzel nicht aenderbar: Fehler.
function Protect-HMAppFolder([string]$Root, [string[]]$BackupDirs = @(), [switch]$BackupsOnly) {
    $sep = [System.IO.Path]::DirectorySeparatorChar
    $rt = [System.IO.Path]::GetFullPath($Root).TrimEnd($sep)
    $pre = $rt + $sep
    $msgs = New-Object System.Collections.Generic.List[object]
    $code = @('Config', 'Functions', 'XAML', 'Tools', 'Assets', 'BIN', 'Docs')
    $logs = Join-Path $rt 'Logs'
    # Backup-Ordner: nur innerhalb des Programmordners und nie ein Code-Ordner (Schutz vor manipulierten Einstellungen)
    $bk = New-Object System.Collections.Generic.List[object]
    foreach ($d in @(@($BackupDirs | ForEach-Object { @{ P = "$_"; New = $true } }) + @(@{ P = (Join-Path $rt 'BACKUPS'); New = $false }))) {
        $x = "$($d.P)".Trim()
        if (-not $x) { continue }
        try { $x = [System.IO.Path]::GetFullPath($x).TrimEnd($sep) } catch { continue }
        if (-not $x.StartsWith($pre, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $top = $x.Substring($pre.Length).Split($sep)[0]
        if ($code -contains $top -or $top -ieq 'Logs') { continue }
        if (@($bk | Where-Object { $_.P -ieq $x }).Count) { continue }
        $bk.Add(@{ P = $x; New = $d.New; Top = $top })
    }
    if (-not $BackupsOnly) {
        # 1. Wurzel: Vererbung aus, Administratoren + SYSTEM Vollzugriff, Benutzer Lesen/Ausfuehren, Besitzer Administratoren
        $o1 = & icacls.exe "$rt" /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' 2>&1
        if ($LASTEXITCODE -ne 0) { throw "icacls: $($o1 -join ' ')" }
        $o1 = & icacls.exe "$rt" /setowner '*S-1-5-32-544' /C /Q 2>&1
        if ($LASTEXITCODE -ne 0) { $msgs.Add([pscustomobject]@{ Text = "Besitzer ${rt}: $(@($o1) -join ' ')"; Level = 'Warning' }) }
        # 2. Code und Einstellungen: nur noch die geerbten Rechte (entfernt auch Rechte auf Dateien, die Benutzer angelegt haben),
        #    Besitzer Administratoren. Daten-Ordner werden ausgelassen (grosse Backup-Ordner wuerden sonst lange dauern, kein Code).
        $skip = @(@($bk | ForEach-Object { $_.P.ToLower() }) + $logs.ToLower())
        $nested = @($bk | Where-Object { $_.P -ine (Join-Path $rt $_.Top) } | ForEach-Object { $_.Top.ToLower() })
        foreach ($c in @(Get-ChildItem -LiteralPath $rt -Force -ErrorAction SilentlyContinue)) {
            if ($skip -contains $c.FullName.TrimEnd($sep).ToLower()) { continue }
            $o2 = if ($c.PSIsContainer) { & icacls.exe "$($c.FullName)" /reset /T /C /Q 2>&1 } else { & icacls.exe "$($c.FullName)" /reset /C /Q 2>&1 }
            if ($LASTEXITCODE -ne 0) { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte $($c.Name): $(@($o2) -join ' ')"; Level = 'Warning' }) }
            # Ordner mit einem Backup-Ordner darin: Besitzer nicht aendern (Benutzer-Backups behalten ihren Besitzer)
            if ($nested -contains $c.Name.ToLower()) { continue }
            $o3 = if ($c.PSIsContainer) { & icacls.exe "$($c.FullName)" /setowner '*S-1-5-32-544' /T /C /Q 2>&1 } else { & icacls.exe "$($c.FullName)" /setowner '*S-1-5-32-544' /C /Q 2>&1 }
            if ($LASTEXITCODE -ne 0) { $msgs.Add([pscustomobject]@{ Text = "Besitzer $($c.Name): $(@($o3) -join ' ')"; Level = 'Warning' }) }
        }
        # 3. Protokolle: Benutzer-Modus legt dort eigene Dateien an (Ersteller-Besitzer), lesen duerfen alle (wie bisher)
        try {
            if (-not (Test-Path -LiteralPath $logs)) { New-Item -ItemType Directory -Path $logs -Force | Out-Null }
            $null = & icacls.exe "$logs" /setowner '*S-1-5-32-544' /C /Q 2>&1
            $o4 = & icacls.exe "$logs" /grant '*S-1-5-32-545:(CI)(AD)' '*S-1-5-32-545:(CI)(WD)' '*S-1-3-0:(OI)(CI)(IO)F' 2>&1
            if ($LASTEXITCODE -ne 0) { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte ${logs}: $(@($o4) -join ' ')"; Level = 'Warning' }) }
            else { $msgs.Add([pscustomobject]@{ Text = "   Daten-Ordner fuer Benutzer-Modus beschreibbar (nur eigene Dateien): $logs"; Level = 'Info' }) }
        } catch { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte ${logs}: $($_.Exception.Message)"; Level = 'Warning' }) }
    }
    # 4. Backup-Ordner: Vererbung aus; Benutzer duerfen nur den Ordner selbst auflisten und darin Unterordner anlegen
    #    (ohne Vererbung) - ihre eigenen Backups erreichen sie ueber Ersteller-Besitzer, fremde nicht. Administratoren/SYSTEM alles.
    foreach ($d in $bk) {
        try {
            if (-not (Test-Path -LiteralPath $d.P)) {
                if (-not $d.New) { continue }
                New-Item -ItemType Directory -Path $d.P -Force | Out-Null
            }
            $null = & icacls.exe "$($d.P)" /setowner '*S-1-5-32-544' /C /Q 2>&1
            if (Test-HMAppBackupPrivate $d.P) { $msgs.Add([pscustomobject]@{ Text = "   Backup-Ordner: jeder Benutzer sieht nur seine eigenen Backups (Administratoren alle): $($d.P)"; Level = 'Info' }); continue }
            $o5 = & icacls.exe "$($d.P)" /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-545:(RD,AD,X,RA,REA,RC,S)' '*S-1-3-0:(OI)(CI)(IO)F' 2>&1
            if ($LASTEXITCODE -ne 0) { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte $($d.P): $(@($o5) -join ' ')"; Level = 'Warning' }); continue }
            foreach ($g in @('*S-1-1-0', '*S-1-5-11', '*S-1-5-4')) { $null = & icacls.exe "$($d.P)" /remove:g $g 2>&1 }
            $msgs.Add([pscustomobject]@{ Text = "   Backup-Ordner: jeder Benutzer sieht nur seine eigenen Backups (Administratoren alle): $($d.P)"; Level = 'Info' })
        } catch { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte $($d.P): $($_.Exception.Message)"; Level = 'Warning' }) }
    }
    if ($BackupsOnly) { return $msgs }
    $rest = ''
    try { $rest = Get-HMAppAclFindings $rt } catch { $rest = "$($_.Exception.Message)" }
    if ($rest) { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte: noch beschreibbar fuer $($rest -replace "`n", ' | ')"; Level = 'Warning' }) }
    else { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte abgesichert: $rt (Administratoren + SYSTEM Vollzugriff, Benutzer nur Lesen)"; Level = 'Success' }) }
    return $msgs
}
# Uebergeordnete Ordner bis zum Laufwerk: Darf ein Nicht-Administrator einen davon umbenennen oder ersetzen (Loeschen,
# Unterordner loeschen, Rechte oder Besitzer aendern, Vollzugriff - auf den Ordner selbst, nicht nur vererbbar) oder gehoert
# er einem Nicht-Administrator? Dann koennte jemand den abgesicherten HUMig-Ordner wegbenennen und einen eigenen an dieselbe
# Stelle legen (Zeitplaene als SYSTEM und der naechste Start als Administrator fuehren dann fremden Code aus).
# Typisch: C:\Tools mit den Standardrechten von C:\ (Authentifizierte Benutzer: Aendern).
# Laufwerkswurzel: laesst sich nicht umbenennen - dort zaehlt Loeschen nicht (D:\ hat standardmaessig "Aendern" fuer alle).
function Test-HMAppInProfile([string]$Path) {
    $u = if ($env:PUBLIC) { Split-Path $env:PUBLIC -Parent } else { "$env:SystemDrive\Users" }
    $p = $Path.TrimEnd('\')
    return ($p -ieq $u -or $p.StartsWith($u + '\', [StringComparison]::OrdinalIgnoreCase))
}
# Allgemeine Rechte (GENERIC_*) in Datei-Rechte umrechnen (sonst lehnt FileSystemRights den Wert ab)
function ConvertTo-HMAppFileRights([int]$Rights) {
    $r = $Rights
    if ($r -band 0x80000000) { $r = ($r -band 0x7FFFFFFF) -bor 0x120089 }
    if ($r -band 0x40000000) { $r = ($r -band (-bnot 0x40000000)) -bor 0x120116 }
    if ($r -band 0x20000000) { $r = ($r -band (-bnot 0x20000000)) -bor 0x1200A0 }
    if ($r -band 0x10000000) { $r = ($r -band (-bnot 0x10000000)) -bor 0x1F01FF }
    return ($r -band 0x1F01FF)
}
function Get-HMAppParentMask([switch]$DriveRoot) {
    $m = 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000
    if ($DriveRoot) { $m = $m -band (-bnot 0x10000) }
    return $m
}
# riskante Eintraege (gelten fuer den Ordner selbst). -Explicit: nur eigene (nicht geerbte)
function Get-HMAppParentRisk([System.Security.AccessControl.FileSystemSecurity]$Acl, [int]$Mask, [switch]$Explicit) {
    $safe = @('S-1-5-18', 'S-1-5-32-544', 'S-1-3-0', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($r in @($Acl.GetAccessRules($true, (-not $Explicit), [System.Security.Principal.SecurityIdentifier]))) {
        if ("$($r.AccessControlType)" -ne 'Allow') { continue }
        if (([int]$r.PropagationFlags) -band 2) { continue }   # nur vererbbar: gilt nicht fuer den Ordner selbst
        if (-not ([int]$r.FileSystemRights -band $Mask)) { continue }
        $sid = "$($r.IdentityReference.Value)"
        if ($safe -contains $sid) { continue }
        if ($sid -like 'S-1-5-21-*' -and $sid -notmatch '-(513|515|545)$' -and @(Get-HMAppAdminSids) -contains $sid) { continue }
        $out.Add($r)
    }
    return $out
}
# Rueckgabe: Liste mit Path, Text, Profile (Profile = Ordner liegt unter C:\Users - wird nicht abgesichert). Leer = sicher.
function Get-HMAppParentFindings([string]$Root) {
    $safe = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $res = New-Object System.Collections.Generic.List[object]
    $d = New-Object System.IO.DirectoryInfo ([System.IO.Path]::GetFullPath($Root).TrimEnd('\'))
    while ($d) {
        # Verknuepfung (Junction/Link) im Pfad: dahinter liegt ein anderer Ordner mit eigener Kette - nicht verlaesslich pruefbar
        $rp = $false; try { $rp = [bool]($d.Attributes -band [System.IO.FileAttributes]::ReparsePoint) } catch { }
        if ($rp) { $res.Add([pscustomobject]@{ Path = $d.FullName; Text = 'Verknuepfung (Junction/Link) im Pfad - HUMig bitte in einen echten Ordner legen'; Profile = $false; Link = $true }) }
        if ("$($d.FullName)".TrimEnd('\') -ieq [System.IO.Path]::GetFullPath($Root).TrimEnd('\')) { $d = $d.Parent; continue }   # HUMig-Ordner selbst: eigene Pruefung
        $acl = $null; try { $acl = Get-Acl -LiteralPath $d.FullName -ErrorAction Stop } catch { }
        if (-not $acl) { $d = $d.Parent; continue }   # nicht lesbar: kein Befund (Absichern koennte dort ohnehin nichts)
        $f = @()
        $own = ''; try { $own = $acl.GetOwner([System.Security.Principal.SecurityIdentifier]).Value } catch { }
        if ($own -and $safe -notcontains $own -and @(Get-HMAppAdminSids) -notcontains $own) { $f += "Besitzer $($acl.Owner)" }
        foreach ($r in @(Get-HMAppParentRisk $acl (Get-HMAppParentMask -DriveRoot:($null -eq $d.Parent)))) {
            $nt = ''; try { $nt = $r.IdentityReference.Translate([System.Security.Principal.NTAccount]).Value } catch { $nt = "$($r.IdentityReference)" }
            $f += "$nt`: $($r.FileSystemRights)"
        }
        if ($f.Count -and -not $rp) { $res.Add([pscustomobject]@{ Path = $d.FullName; Text = (@($f | Select-Object -Unique) -join '; '); Profile = (Test-HMAppInProfile $d.FullName); Link = $false }) }
        $d = $d.Parent
    }
    return $res
}
# Einen uebergeordneten Ordner absichern - nur den Ordner selbst: Besitzer Administratoren; Nicht-Administratoren verlieren
# auf diesem Ordner Loeschen, Unterordner loeschen, Rechte/Besitzer aendern und Vollzugriff (Lesen/Anlegen bleibt). Was der
# Ordner an Unterordner/Dateien vererbt (andere Programme darin), bleibt gleich. Geschrieben wird nur die Rechteliste dieses
# Ordners (SetFileSecurity) - keine Verteilung durch den ganzen Unterbaum (schnell auch bei grossen Ordnern).
# Der Ordner erbt danach nichts mehr von oben (spaetere Aenderungen an z.B. C:\ wirken nicht mehr auf ihn).
# Nie unter C:\Users, nie eine Verknuepfung. Rueckgabe: '' = abgesichert, sonst Fehlertext.
function Protect-HMAppParent([string]$Dir) {
    if (Test-HMAppInProfile $Dir) { return 'liegt in einem Benutzerprofil - nicht geaendert' }
    try {
        $di = New-Object System.IO.DirectoryInfo ($Dir)
        if ($di.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return 'Verknuepfung (Junction/Link) - nicht geaendert' }
        $mask = Get-HMAppParentMask -DriveRoot:($null -eq $di.Parent)
        $safe = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
        $old = Get-Acl -LiteralPath $Dir -ErrorAction Stop
        $risk = @(Get-HMAppParentRisk $old $mask)
        if ($risk.Count) {
            # geerbte Verweigerungen: nach dem Umbau (alles eigen) kaemen sie vor eigene Erlaubnisse - Wirkung wuerde sich aendern
            if (@($old.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) | Where-Object { $_.IsInherited -and "$($_.AccessControlType)" -eq 'Deny' }).Count) {
                return 'geerbte Verweigerung (Deny) in den Rechten - bitte von Hand pruefen, HUMig aendert hier nichts'
            }
            # neue Rechteliste: alle bisherigen Eintraege (eigene und geerbte) als eigene, riskante aufgeteilt in
            # "nur vererben" (unveraendert fuer Unterordner) + "dieser Ordner" ohne die riskanten Rechte
            $new = New-Object System.Security.AccessControl.DirectorySecurity
            $new.SetAccessRuleProtection($true, $false)
            foreach ($r in @($old.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))) {
                $rights = ConvertTo-HMAppFileRights ([int]$r.FileSystemRights)
                if (-not $rights) { continue }
                $isRisk = @($risk | Where-Object { [object]::ReferenceEquals($_, $r) -or ("$($_.IdentityReference)" -eq "$($r.IdentityReference)" -and [int]$_.FileSystemRights -eq [int]$r.FileSystemRights -and "$($_.InheritanceFlags)" -eq "$($r.InheritanceFlags)" -and "$($_.PropagationFlags)" -eq "$($r.PropagationFlags)" -and "$($_.AccessControlType)" -eq "$($r.AccessControlType)") }).Count -gt 0
                if (-not $isRisk) {
                    $new.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($r.IdentityReference, [System.Security.AccessControl.FileSystemRights]$rights, $r.InheritanceFlags, $r.PropagationFlags, $r.AccessControlType)))
                    continue
                }
                if ("$($r.InheritanceFlags)" -ne 'None') {
                    $new.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($r.IdentityReference, [System.Security.AccessControl.FileSystemRights]$rights, $r.InheritanceFlags, [System.Security.AccessControl.PropagationFlags](([int]$r.PropagationFlags) -bor 2), 'Allow')))   # NoPropagateInherit bleibt erhalten
                }
                $rest = $rights -band (-bnot $mask)
                if ($rest -band 0xFFFF) {
                    $new.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($r.IdentityReference, [System.Security.AccessControl.FileSystemRights]$rest, [System.Security.AccessControl.InheritanceFlags]::None, [System.Security.AccessControl.PropagationFlags]::None, 'Allow')))
                }
            }
            if (-not ('HMAppSecNative' -as [type])) {
                Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class HMAppSecNative { [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool SetFileSecurity(string name, uint info, byte[] sd); }'
            }
            # DACL_SECURITY_INFORMATION (4) + PROTECTED_DACL_SECURITY_INFORMATION (0x80000000)
            if (-not [HMAppSecNative]::SetFileSecurity($di.FullName, [uint32]2147483652, $new.GetSecurityDescriptorBinaryForm())) {
                return "Rechte nicht gesetzt (Fehler $([System.Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
            }
        }
        # Besitzer erst nach den Rechten (scheitert das Schreiben der Rechte, bleibt alles wie es war)
        $own = ''; try { $own = (Get-Acl -LiteralPath $Dir -ErrorAction Stop).GetOwner([System.Security.Principal.SecurityIdentifier]).Value } catch { }
        if ($safe -notcontains $own -and @(Get-HMAppAdminSids) -notcontains $own) {
            $o = & icacls.exe "$Dir" /setowner '*S-1-5-32-544' /C /Q 2>&1
            if ($LASTEXITCODE -ne 0) { return "Besitzer: $(@($o) -join ' ')" }
        }
        $left = @(Get-HMAppParentRisk (Get-Acl -LiteralPath $Dir -ErrorAction Stop) $mask)
        if ($left.Count) { return "noch: $(@($left | ForEach-Object { "$($_.IdentityReference): $($_.FileSystemRights)" }) -join '; ')" }
        return ''
    } catch { return "$($_.Exception.Message)" }
}
#endregion HMAppAcl

# Pruefen und bei Bedarf fragen (Ja = absichern, Nein = diesmal nicht, Abbrechen = nie mehr fragen).
# Rueckgabe: Meldungen fuer die Konsole und CheckOff (= AclCheckOff in settings.json merken). $Owner: Fenster fuer die Frage.
# Meldung: im HUMig-Design, sobald die Oberflaechen-Bausteine geladen sind (Show-HMDialogBox), davor Windows-Box
function Show-HMMsgEarly([object]$Owner, [string]$Text, [string]$Title, [string]$Mode, [string]$Icon, [string]$Default = '') {
    if (Get-Command Show-HMDialogBox -ErrorAction SilentlyContinue) { return "$(Show-HMDialogBox -Owner $Owner -Text $Text -Title $Title -Mode $Mode -Icon $Icon -Default $Default)" }
    $o = $(if ($Owner -is [System.Windows.Window] -and $Owner.IsLoaded) { $Owner } else { $null })
    $r = if ($o -and $Default) { [System.Windows.MessageBox]::Show($o, $Text, $Title, $Mode, $Icon, $Default) }
    elseif ($o) { [System.Windows.MessageBox]::Show($o, $Text, $Title, $Mode, $Icon) }
    elseif ($Default) { [System.Windows.MessageBox]::Show($Text, $Title, $Mode, $Icon, $Default) }
    else { [System.Windows.MessageBox]::Show($Text, $Title, $Mode, $Icon) }
    return "$r"
}
function Invoke-HMAppFolderCheck($Owner = $null) {
    $r = [pscustomobject]@{ Msgs = [System.Collections.Generic.List[object]]::new(); CheckOff = $false }
    if (-not $isAdmin -or $script:UserMode) { return $r }
    $root = $script:AppRoot
    if ($root -like '\\*') { return $r }   # Netzwerkfreigabe: Rechte verwaltet der Server
    if (Test-HMAclCheckOff (Join-Path $root 'Config')) { return $r }
    $w = ''
    try { $w = Get-HMAppAclFindings $root } catch { return $r }   # z.B. FAT/exFAT-USB-Stick: keine Rechte
    # uebergeordnete Ordner (z.B. C:\Tools): duerfen Nicht-Administratoren den HUMig-Ordner wegbenennen und ersetzen?
    $pf = @(); try { $pf = @(Get-HMAppParentFindings $root) } catch { $pf = @() }
    $pfFix = @($pf | Where-Object { -not $_.Profile })
    $pfProf = @($pf | Where-Object { $_.Profile })
    if ($pfProf.Count) { $r.Msgs.Add([pscustomobject]@{ Text = "Ordnerrechte: HUMig liegt in einem Benutzerprofil ($($pfProf[-1].Path)) - fuer Zeitplaene mit Administrator-/SYSTEM-Rechten und Server gehoert HUMig nach C:\Program Files\HUMig."; Level = 'Warning' }) }
    if (-not $w -and -not $pfFix.Count) { return $r }
    $m = ''
    if ($w) {
        $m += "Im HUMig-Ordner duerfen auch Nicht-Administratoren schreiben bzw. Dateien anlegen:`n$w`n`n" +
            "HUMig laeuft als Administrator. Wer hier Dateien anlegen kann (z.B. Einstellungen mit einem Nach-Skript), koennte Code mit Administratorrechten ausfuehren lassen.`n`n"
    }
    if ($pfFix.Count) {
        $m += "Nicht-Administratoren duerfen einen Ordner ueber dem HUMig-Ordner umbenennen oder ersetzen:`n$(@($pfFix | ForEach-Object { "$($_.Path): $($_.Text)" }) -join "`n")`n`n" +
            "Dann koennte jemand den HUMig-Ordner wegbenennen und einen eigenen an dieselbe Stelle legen - geplante Aufgaben (z.B. Server-Backup als SYSTEM) und der naechste Start als Administrator wuerden fremden Code ausfuehren.`n`n"
    }
    $m += "Ja = absichern:`n"
    if ($w) { $m += "- HUMig-Ordner: Vererbung aus, Administratoren + SYSTEM Vollzugriff, Benutzer nur Lesen (gilt fuer alle Dateien darin; Protokolle und Backup-Ordner bleiben fuer den Benutzer-Modus beschreibbar - nur eigene Dateien)`n" }
    if ($pfFix.Count) { $m += "- Ordner darueber: nur der Ordner selbst - Nicht-Administratoren duerfen ihn nicht mehr umbenennen, loeschen oder seine Rechte aendern; Lesen und Anlegen bleiben, die Rechte der Unterordner (z.B. anderer Programme) bleiben unveraendert`n" }
    $m += "Nein = diesmal nicht`nAbbrechen = nie mehr fragen"
    $a = Show-HMMsgEarly $Owner $m 'HUMig - Ordnerrechte' 'YesNoCancel' 'Warning' 'Yes'
    if ($a -eq 'Cancel') { $r.CheckOff = $true; $r.Msgs.Add([pscustomobject]@{ Text = 'Ordnerrechte: Pruefung abgeschaltet (Einstellung AclCheckOff in settings.json).'; Level = 'Warning' }); return $r }
    if ($a -ne 'Yes') {
        if ($w) { $r.Msgs.Add([pscustomobject]@{ Text = "Ordnerrechte: Nicht-Administratoren duerfen in $root schreiben/anlegen ($($w -replace "`n", ' | '))."; Level = 'Warning' }) }
        foreach ($x in $pfFix) { $r.Msgs.Add([pscustomobject]@{ Text = "Ordnerrechte: Nicht-Administratoren duerfen $($x.Path) umbenennen/ersetzen ($($x.Text))."; Level = 'Warning' }) }
        return $r
    }
    foreach ($x in @(Protect-HMAppAll $root -Parents $pfFix -Folder:([bool]$w))) { $r.Msgs.Add($x) }
    return $r
}
# Absichern: HUMig-Ordner (wenn noetig) und die gemeldeten uebergeordneten Ordner. Rueckgabe: Meldungen (Text, Level).
# Backup-Ordner, in den wirklich gesichert wird: dieselbe Aufloesung wie Get-BackupRoot (relativ -> Programmordner, absolut bleibt).
# Liegt NICHT im Bereich HMAppAcl (der ist in Pull.ps1 identisch). Laeuft auch vor dem Laden der Funktionen (Ordnerrechte-Pruefung
# beim Start), dann nur mit eingebauten Befehlen.
function Get-HMAppEffectiveBackupRoot([string]$Root) {
    $br = "$(Get-HMAppBackupRoot $Root)".Trim()
    if (Get-Command Resolve-HMAppPath -ErrorAction SilentlyContinue) { return (Resolve-HMAppPath $br $Root) }
    if ($br -match '^[A-Za-z]:' -or $br -match '^\\\\') { return $br }
    return [System.IO.Path]::Combine($Root, $br.TrimStart('\', '/'))
}
function Protect-HMAppAll([string]$Root, $Parents = @(), [switch]$Folder) {
    $msgs = New-Object System.Collections.Generic.List[object]
    if ($Folder) {
        $eff = ''
        try { $eff = Get-HMAppEffectiveBackupRoot $Root } catch { $eff = '' }
        try { foreach ($x in @(Protect-HMAppFolder $Root @($eff))) { $msgs.Add($x) } }
        catch { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte konnten nicht gesetzt werden: $($_.Exception.Message)"; Level = 'Error' }) }
        # Protect-HMAppFolder schuetzt nur Ordner im Programmordner (Schutz vor manipulierten Einstellungen). Liegt das wirksame Ziel
        # ausserhalb, ehrlich sagen, wohin gesichert wird und dass dort keine Rechte geaendert werden.
        try {
            $rt = [System.IO.Path]::GetFullPath($Root).TrimEnd('\'); $ef = [System.IO.Path]::GetFullPath($eff).TrimEnd('\')
            if ($eff -and $ef -ine $rt -and -not $ef.StartsWith($rt + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $msgs.Add([pscustomobject]@{ Text = "   Backup-Ordner (dorthin wird gesichert): $eff - ausserhalb des Programmordners, dort aendert HUMig keine Rechte (Meldungen zu $(Join-Path $rt 'BACKUPS') betreffen den Standardordner im Programmordner)"; Level = 'Warning' })
            }
        } catch { }
    }
    foreach ($p in @($Parents)) {
        $e = Protect-HMAppParent "$($p.Path)"
        if ($e) { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte $($p.Path): $e"; Level = 'Warning' }) }
        else { $msgs.Add([pscustomobject]@{ Text = "Ordnerrechte abgesichert: $($p.Path) (Nicht-Administratoren koennen ihn nicht mehr umbenennen oder ersetzen; Unterordner unveraendert)"; Level = 'Success' }) }
    }
    return $msgs
}
# Vor dem Planen einer Aufgabe mit hoeheren Rechten (Server-Backup als SYSTEM, Profil-Backup mit Adminrechten):
# Programmordner und Ordner darueber pruefen. Rueckgabe: $true = weiter planen.
function Confirm-HMAppFolderSafe([string]$What) {
    if (-not $isAdmin -or $script:UserMode) { return $true }
    $root = $script:AppRoot
    # HUMig auf einer Netzwerkfreigabe: deren Rechte prueft HUMig nicht - mit hoeheren Rechten (SYSTEM/Administrator) nicht von dort starten
    if ($root -like '\\*') {
        [void](Show-HMMsgEarly $script:Window "$What wuerde mit hoeheren Rechten direkt von der Netzwerkfreigabe $root laufen.`n`nDie Rechte auf der Freigabe prueft HUMig nicht - wer dort schreiben darf, koennte eigenen Code mit diesen Rechten ausfuehren lassen.`n`nBitte HUMig lokal installieren (z.B. C:\Program Files\HUMig) und von dort planen." 'HUMig - Netzwerkfreigabe' 'OK' 'Warning')
        return $false
    }
    $w = ''; try { $w = Get-HMAppAclFindings $root } catch { return $true }
    $pf = @(); try { $pf = @(Get-HMAppParentFindings $root) } catch { $pf = @() }
    $fix = @($pf | Where-Object { -not $_.Profile })
    if (-not $w -and -not $pf.Count) { return $true }
    $m = "$What laeuft spaeter mit hoeheren Rechten aus dem HUMig-Ordner $root.`n`n"
    if ($w) { $m += "Nicht-Administratoren duerfen im HUMig-Ordner schreiben:`n$w`n`n" }
    if ($pf.Count) { $m += "Nicht-Administratoren duerfen einen Ordner darueber umbenennen oder ersetzen:`n$(@($pf | ForEach-Object { "$($_.Path): $($_.Text)" }) -join "`n")`n`n" }
    $m += "Dann koennte jemand eigenen Code an die Stelle von HUMig legen, der mit diesen Rechten laeuft.`n`n"
    if (-not $w -and -not $fix.Count) {
        $m += "HUMig liegt in einem Benutzerprofil - das sichert HUMig nicht ab. Empfehlung: HUMig nach C:\Program Files\HUMig verschieben und dort planen.`n`nOK = trotzdem planen`nAbbrechen = nicht planen"
        return ((Show-HMMsgEarly $script:Window $m 'HUMig - Ordnerrechte' 'OKCancel' 'Warning' 'Cancel') -eq 'OK')
    }
    $m += "Ja = jetzt absichern und planen`nNein = trotzdem planen`nAbbrechen = nicht planen"
    $a = Show-HMMsgEarly $script:Window $m 'HUMig - Ordnerrechte' 'YesNoCancel' 'Warning' 'Yes'
    if ($a -eq 'Cancel') { return $false }
    if ($a -eq 'Yes') { foreach ($x in @(Protect-HMAppAll $root -Parents $fix -Folder:([bool]$w))) { Out-Console $x.Text $x.Level } }
    return $true
}
# Frueh pruefen (Frage ueber dem Startbildschirm). Meldungen und "nie mehr fragen" werden nach dem Laden nachgeholt.
$script:AclChecked = $false
$script:AclEarly = $null
try { $script:AclEarly = Invoke-HMAppFolderCheck; $script:AclChecked = $true } catch { $script:AclEarly = $null }

# Startbildschirm (ohne Thread oder bei Fehler: kein Startbildschirm, HUMig laeuft trotzdem)
try {
    $spf = Join-Path $script:AppRoot 'Functions\UI-Splash.ps1'
    if (Test-Path -LiteralPath $spf) { . $spf; $script:SplashSync = Start-HUSplashThread $script:AppRoot $script:Version }
} catch { $script:SplashSync = $null }
Set-HUSplashStatus 'Module werden geladen ...'

# ============================================================================
# FUNKTIONEN LADEN
# ============================================================================
foreach ($mod in @('Core-Console.ps1', 'Core-Async.ps1', 'Core-Update.ps1', 'Core-Notify.ps1', 'Migration-Engine.ps1', 'Migration-Quality.ps1', 'UI-Common.ps1', 'UI-Shell.ps1', 'UI-Settings.ps1', 'UI-Extras.ps1', 'UI-Quality.ps1', 'UI-Apps.ps1', 'UI-AppEditor.ps1', 'UI-AppWizard.ps1', 'UI-BackupSchedule.ps1', 'Tools-Software.ps1', 'Tools-Sandbox.ps1', 'Tools-Drivers.ps1', 'Tools-System.ps1', 'Tools-School.ps1', 'Tools-Multi.ps1', 'ServerBackup-Engine.ps1', 'UI-ServerBackup.ps1', 'AppUpdates-Engine.ps1', 'UI-AppUpdates.ps1', 'UI-Status.ps1', 'UI-Monitor.ps1', 'UI-Wizard.ps1', 'Remote-Core.ps1', 'Remote-Web.ps1', 'UI-Remote.ps1')) {
    $mp = Join-Path $script:AppRoot "Functions\$mod"
    try { . $mp } catch { Close-HUSplash; [System.Windows.MessageBox]::Show("$mod konnte nicht geladen werden:`n$_", 'HUMig', 'OK', 'Error') | Out-Null; exit 1 }
}

# ============================================================================
# KONFIGURATION
# ============================================================================
Set-HUSplashStatus 'Einstellungen ...'
function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { Write-Host "[WARN] $Path fehlerhaft: $_" -ForegroundColor Yellow; $script:ConfigErrors += "$(Split-Path $Path -Leaf): $($_.Exception.Message)"; return $null }
}
function Write-JsonFile([string]$Path, $Data, [int]$Depth = 6) {
    # erst vollstaendig in eine Hilfsdatei schreiben, dann ersetzen: ein Abbruch (Absturz, voller Datentraeger) hinterlaesst
    # nie eine halb geschriebene Datei
    $tmp = "$Path.tmp"
    try {
        $dir = Split-Path $Path -Parent
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $Data | ConvertTo-Json -Depth $Depth | Set-Content -LiteralPath $tmp -Encoding UTF8 -Force -ErrorAction Stop
        Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
    } catch {
        Write-Host "[WARN] $Path nicht gespeichert: $_" -ForegroundColor Yellow
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}
# JSON-Datei vorhanden, aber nicht lesbar/beschaedigt? Rueckgabe: '' = in Ordnung (oder fehlt/leer), sonst Fehlertext
# -AnyValue: auch Liste/Wert zulassen (z.B. computer_history.json), sonst muss es ein JSON-Objekt sein
function Test-HMJsonBroken([string]$Path, [switch]$AnyValue) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
    try {
        $t = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
        if (-not "$t".Trim()) { return '' }
        $j = $t | ConvertFrom-Json -ErrorAction Stop
        if (-not $AnyValue -and $null -ne $j -and -not ($j -is [System.Management.Automation.PSCustomObject])) { return 'kein JSON-Objekt' }
        return ''
    } catch { return "$($_.Exception.Message)" }
}
# Warnung zu einer Einstellungsdatei: Konsole (sobald das Fenster da ist), sonst Liste der Konfigurationsfehler
function Write-HMConfigWarning([string]$Text) {
    Write-Host "[WARN] $Text" -ForegroundColor Yellow
    if ($script:Window -and (Get-Command Out-Console -ErrorAction SilentlyContinue)) { try { Out-Console $Text 'Warning' } catch { } }
    else { $script:ConfigErrors += $Text }
}
# Lokale Werte ueber Standardwerte legen (rekursiv fuer Objekte, Arrays/Werte ersetzen)
function Merge-Config($Default, $Local) {
    if ($null -eq $Local) { return $Default }
    if ($null -eq $Default) { return $Local }
    if ($Default -is [System.Management.Automation.PSCustomObject] -and $Local -is [System.Management.Automation.PSCustomObject]) {
        $r = [ordered]@{}
        foreach ($p in $Default.PSObject.Properties) { $r[$p.Name] = $p.Value }
        foreach ($p in $Local.PSObject.Properties) {
            if ($r.Contains($p.Name)) { $r[$p.Name] = Merge-Config $r[$p.Name] $p.Value } else { $r[$p.Name] = $p.Value }
        }
        return [pscustomobject]$r
    }
    return $Local
}
$script:ConfigErrors = @()
function Import-AppConfig {
    $script:ConfigErrors = @()
    $script:Settings = Merge-Config (Read-JsonFile (Join-Path $script:ConfigDir 'settings.default.json')) (Read-JsonFile (Join-Path $script:ConfigDir 'settings.json'))
    # Standort-Profil: nicht-leere Werte des aktiven Profils ueberlagern die Grundwerte (Grundwerte bleiben fuer das Einstellungsfenster)
    $script:SettingsBase = $script:Settings
    $script:ActiveSchool = $null
    $script:ProfilePathKeys = @()
    $an = "$($script:Settings.ActiveProfile)".Trim()
    if ($an) { $script:ActiveSchool = @($script:Settings.Profiles | Where-Object { $_ -and "$($_.Name)" -eq $an })[0] }
    if ($script:ActiveSchool) {
        $pr = $script:ActiveSchool
        $ov = [ordered]@{}
        foreach ($k in @('BackupRoot', 'SoftwareFolder', 'DriverFolder', 'UsmtPath', 'ADServer')) { if ("$($pr.$k)".Trim()) { $ov[$k] = "$($pr.$k)".Trim() } }
        $net = [ordered]@{}
        if ("$($pr.SubnetMask)".Trim()) { $net.SubnetMask = "$($pr.SubnetMask)".Trim() }
        if (@($pr.DnsServers | Where-Object { $_ }).Count) { $net.DnsServers = @($pr.DnsServers | Where-Object { $_ }) }
        if ($net.Count) { $ov.Network = [pscustomobject]$net }
        $script:Settings = Merge-Config $script:Settings ([pscustomobject]$ov)
        $script:ProfilePathKeys = @($ov.Keys)
    }
    # App-eigene Pfade (BackupRoot, UsmtPath, SoftwareFolder, DriverFolder, Restore.PostScript): relativ -> Programmordner aufloesen.
    # Alle Lesestellen sehen danach nur aufgeloeste Werte; SettingsBase bleibt in der gespeicherten Form (fuer Speichern/Einstellungsfenster).
    # Kopierte Installation (Wert zeigt in einen anderen HUMig-Ordner): Befunde in PathFindings, Rueckfrage beim Start (Invoke-HMPathCopyCheck)
    # Suchen (Test-Path, evtl. auf nicht erreichbaren Freigaben) nur beim Start und beim Standortwechsel ($script:PathRescan); bei jedem
    # weiteren Laden nur aufloesen (ohne Dateizugriff) und das gemerkte Ergebnis ($script:PathFindings, Zuordnung ueber Key und alten Wert) verwenden.
    # Ein vom Anwender neu gewaehlter Wert hat einen anderen alten Wert: er bekommt keinen Befund (aktive Wahl = Entscheidung).
    $doScan = ($script:PathRescan -ne $false); $script:PathRescan = $false
    if ($doScan) { $rp = Resolve-HMSettingPaths $script:Settings $script:AppRoot @($script:ProfilePathKeys) -AutoRebase }
    else { $rp = Resolve-HMSettingPaths $script:Settings $script:AppRoot @($script:ProfilePathKeys) -AutoRebase -NoScan -Known @($script:PathFindings) }
    $script:Settings = $rp.Settings
    $script:PathFindings = @($rp.Findings)
    $script:HMBackupRootPending = $false
    $askF = @($script:PathFindings | Where-Object { $_.Ask })[0]
    if ($askF) {
        $ovr = $null; if ($script:PathOverrides -and $script:PathOverrides.ContainsKey('BackupRoot')) { $ovr = $script:PathOverrides['BackupRoot'] }
        if ($ovr -and "$($ovr.Old)" -eq "$($askF.Old)") {
            # Antwort "Ja" nur fuer diese Sitzung (Laufwerk fehlt oder settings.json nicht beschreibbar)
            $script:Settings.BackupRoot = Resolve-HMAppPath "$($ovr.Suggest)" $script:AppRoot
        } else {
            $kept = "$($script:Settings.BackupRootKeptFor)"; if ($script:PathKeptSession) { $kept = "$($script:PathKeptSession)" }
            $script:HMBackupRootPending = -not ($kept -and (Get-HMNormPath $kept) -ieq (Get-HMNormPath $script:AppRoot))
        }
    }
    $exLocal = Read-JsonFile (Join-Path $script:ConfigDir 'exceptions.json')
    $script:Exceptions = Merge-Config (Read-JsonFile (Join-Path $script:ConfigDir 'exceptions.default.json')) $exLocal
    $modDef = Read-JsonFile (Join-Path $script:ConfigDir 'modules.default.json')
    $modLoc = Read-JsonFile (Join-Path $script:ConfigDir 'modules.json')
    $mods = [System.Collections.Generic.List[object]]::new()
    foreach ($m in @($modDef.Modules)) { $mods.Add($m) }
    if ($modLoc -and $modLoc.Modules) {
        foreach ($m in @($modLoc.Modules)) {
            $idx = -1
            for ($i = 0; $i -lt $mods.Count; $i++) { if ($mods[$i].Id -eq $m.Id) { $idx = $i; break } }
            if ($idx -ge 0) { $mods[$idx] = $m } else { $mods.Add($m) }
        }
    }
    # Programm-Katalog (Config\apps*.json): Module fuer Programme, ausgeblendet bis zur Erkennung
    try { Import-HMAppCatalog $mods } catch { $script:ConfigErrors += "apps.json: $($_.Exception.Message)" }
    $script:Modules = @($mods)
    $script:DefaultModuleIds = @($modDef.Modules | ForEach-Object { $_.Id })
    # Originalwerte merken (fuer das Einstellungsfenster), dann Anzeige/Standard aus settings.json ueberlagern
    $script:ModuleCatalog = @($script:Modules | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Show = $_.Show; Default = $_.Default } })
    $ov = $script:Settings.ModuleOverrides
    if ($ov) {
        foreach ($m in $script:Modules) {
            $o = $ov.($m.Id)
            if ($o) {
                if ($null -ne $o.Show) { $m | Add-Member -NotePropertyName Show -NotePropertyValue ([bool]$o.Show) -Force }
                if ($null -ne $o.Default) { $m | Add-Member -NotePropertyName Default -NotePropertyValue ([bool]$o.Default) -Force }
            }
        }
    }
    $script:Groups  = @($modDef.Groups)
    if ($modLoc -and $modLoc.Groups) { foreach ($g in @($modLoc.Groups)) { if ($script:Groups -notcontains $g) { $script:Groups += $g } } }
    foreach ($m in $script:Modules) { if ($script:Groups -notcontains $m.Group) { $script:Groups += $m.Group } }
    # Vorlagen: eingebaute (modules.default.json) + eigene (modules.json, "Als Vorlage speichern")
    $script:BuiltinPresets = @($modDef.Presets | Where-Object { $_ -and "$($_.Name)".Trim() })
    $script:OwnPresets = @($modLoc.Presets | Where-Object { $_ -and "$($_.Name)".Trim() })
    $script:Presets = @($script:OwnPresets) + @($script:BuiltinPresets)
    $script:UpdateCfg = Get-HMUpdateConfig $script:ConfigDir
    $script:UpdateOwner = $script:UpdateCfg.Owner; $script:UpdateRepo = $script:UpdateCfg.Repo; $script:UpdateBranch = $script:UpdateCfg.Branch
}
function Save-LocalSetting([string]$Name, $Value) {
    $p = Join-Path $script:ConfigDir 'settings.json'
    # beschaedigte settings.json nicht ueberschreiben (alle anderen Einstellungen gingen verloren) - Einstellungsfenster bietet Reparatur an
    $bad = Test-HMJsonBroken $p
    if ($bad) { Write-HMConfigWarning "settings.json ist fehlerhaft - '$Name' nicht gespeichert (Datei bleibt unveraendert; Einstellungen > Speichern bietet Reparatur an): $bad"; return }
    $cur = Read-JsonFile $p
    $h = [ordered]@{}
    if ($cur) { foreach ($x in $cur.PSObject.Properties) { $h[$x.Name] = $x.Value } }
    $h[$Name] = $Value
    Write-JsonFile $p ([pscustomobject]$h)
    Import-AppConfig
}
Import-AppConfig
# Ordnerrechte-Frage beim Start: "nie mehr fragen" jetzt in settings.json merken
if ($script:AclEarly -and $script:AclEarly.CheckOff) { Save-LocalSetting 'AclCheckOff' $true }

# ============================================================================
# XAML
# ============================================================================
Set-HUSplashStatus "Oberfl$([char]0xE4)che wird aufgebaut ..."
# Startanimation: jetzt losfahren - der Roboter saugt, waehrend die Oberflaeche entsteht
if ($script:SplashSync) { $script:SplashSync.Go = $true }
try {
    [xml]$xamlDoc = Get-Content (Join-Path $script:AppRoot 'XAML\MainWindow.xaml') -Raw -Encoding UTF8
    $script:Window = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xamlDoc))
} catch {
    Close-HUSplash
    [void](Show-HMMsgEarly $null "Oberflaeche (XAML) konnte nicht geladen werden:`n$_" 'HUMig' 'OK' 'Error')   # ohne Fenster: faellt auf die Windows-Meldung zurueck (Test pinnt keine MessageBox ab Zeile 720)
    exit 1
}
$script:Window.Title = "HUMig v2  ($($script:Version))" + $(if ($script:UserMode) { '  -  Benutzer-Modus' } elseif (-not $isAdmin) { '  (ohne Administratorrechte - eingeschraenkt)' } else { '' })
if ($script:AppIcon) { $script:Window.Icon = $script:AppIcon }

function Get-UI([string]$n) { $e = $script:Window.FindName($n); if (-not $e) { Write-Host "[WARN] UI '$n' fehlt" -ForegroundColor Yellow }; return $e }
$ui = @{}
foreach ($n in @('btnWizard', 'btnRemote', 'brdMonBackup', 'brdMonRestore', 'brdMonServer', 'tabStatus', 'pnlStatus', 'btnStatusRefresh', 'lblStatusTime', 'imgLogo', 'lblTitle', 'lblSubTitle', 'btnUpdate', 'btnSettings', 'btnHelp', 'btnAbout', 'cmbComputer', 'lblConnected', 'btnConnect', 'btnLocal', 'cmbUser', 'lblSid',
    'txtBackupRoot', 'btnBrowseRoot', 'btnOpenRoot', 'lblFree', 'tabMain', 'cmbPreset', 'btnAllOn', 'btnAllOff', 'btnPresetSave', 'pnlBackupModules', 'lstExtra', 'btnExtraAdd',
    'btnExtraDel', 'chkMinProfileExc', 'chkNoProfileFileExc', 'chkMinSystemExc', 'chkNoSystemFileExc', 'btnEditExceptions', 'cmbThreads', 'btnPrecheck',
    'btnProfileSize', 'btnBackup', 'btnUserLogoff', 'btnCancel', 'btnRefreshBackups', 'btnOpenBackup', 'btnDeleteBackup', 'btnCleanupBackups', 'btnEmptyDeleted', 'btnArchiveBackup', 'dgBackups', 'lblRestoreInfo',
    'pnlRestoreModules', 'lblRestoreTarget', 'chkGpUpdate', 'chkWUDrivers', 'chkNumLock', 'chkFavorites', 'chkFastBoot', 'txtPostScript', 'btnPostScript',
    'btnRestore', 'btnCancelRestore', 'btnExtraTargets', 'lblExtraTargets', 'btnToolCredWiz', 'btnToolCredList', 'btnToolUserAppData', 'btnToolUserStartup', 'btnToolProfileFolder', 'pnlSysTools',
    'pnlLinks', 'rtbConsole', 'pbMain', 'lblStatus', 'lblElapsed', 'rowConsole', 'btnToolSoftDeploy', 'btnToolDrvDeploy', 'btnToolSoftList', 'lblSizeTotal', 'lstExclude',
    'btnExclAdd', 'btnExclDel', 'btnBigFiles', 'lblBigFilesHint', 'chkIncremental', 'lblIncremental', 'chkSpaceCheck', 'chkVerify', 'chkOneDriveLocal', 'btnBitLocker', 'btnReport',
    'chkRestoreOneDrive', 'pnlToolsComputer', 'pnlToolsProfile', 'pnlToolsDiag', 'pnlToolsMulti', 'pnlToolsNoTarget', 'pnlToolsSoft', 'lblScopeStatus', 'lblScopeBackup', 'lblScopeAu', 'lblToolsPc', 'lblToolsMulti', 'lblToolsUser', 'lblToolsDiag', 'lblToolsSoft', 'lblToolsNoTarget',
    'chkCatalog', 'btnVerifyBackup', 'btnCompare', 'btnBackupSearch', 'btnFileSearch', 'btnOverview', 'chkKeepNewer', 'btnRestorePreview', 'btnChecklist', 'pnlSchool', 'cmbSchool', 'btnApps', 'btnFeedback', 'btnFeedbackR', 'btnReinstall', 'btnADDevices',
    'tabServerBackup', 'btnSbHealth', 'cmbSbProfile', 'btnSbProfileNew', 'btnSbProfileSave', 'btnSbProfileEdit', 'btnSbProfileDel', 'lblSbHost', 'cmbSbDrive', 'btnSbDrives',
    'btnSbDiskSetup', 'btnSbOpenDrive', 'btnSbEject', 'cmbSbAfter', 'lblSbDiskInfo', 'lblSbSize', 'chkSbHostConfig', 'chkSbVerify', 'chkSbHostSystem', 'lblSbHostSystem', 'pnlSbVms',
    'pnlSbDisks', 'dgSbHistory', 'btnSbBackup', 'btnSbCancel', 'btnSbOverview', 'btnSbVersions', 'btnSbShadow', 'btnSbLogs', 'btnSbHostOnly', 'btnSbExport', 'btnSbRestore', 'btnSbFeature', 'btnSbSchedule', 'btnSbConflicts', 'dotSbBusy', 'lblSbBusy', 'dotBusy', 'lblSbSchedule', 'btnBackupSchedule', 'lblBackupSchedule',
    'tabAppUpdates', 'btnAuSearch', 'btnAuUpdateSel', 'btnAuUpdateAll', 'btnAuCancel', 'chkAuUnknown', 'btnAuSetup', 'dotAuBusy', 'lblAuBusy', 'lblAuInfo', 'lblAuTarget', 'btnAuPcs', 'btnAuPcTop', 'btnAuSchedule', 'btnAuScheduleView', 'lblAuListTitle', 'dgAu',
    'lblAuLocation', 'pnlAuSources', 'btnAuSourceAdd', 'btnAuExclAdd', 'btnAuExclDel', 'lstAuExcl', 'dgAuHistory')) { $ui[$n] = Get-UI $n }
Initialize-HMTaskbar
$script:RowConsole = $ui.rowConsole
# Trenner und Restore-Knoepfe (Namen hier statt in der langen Liste oben); Trenner merkt Register-HMSplitter (UI-Shell.ps1)
foreach ($n in @('splConsole', 'splRestore', 'rowRestoreList', 'rowRestoreModules', 'btnRestoreAllOn', 'btnRestoreAllOff',
    'splAuHistory', 'rowAuList', 'rowAuHistory', 'splAuSide', 'colAuList', 'colAuSide', 'splSbSide', 'colSbVms', 'colSbHistory',
    'splBackupSide', 'colBackupSide', 'splRestoreSide', 'colRestoreSide')) { $ui[$n] = Get-UI $n }
Register-HMSplitter -Name 'splConsole' -Splitter $ui.splConsole -First $ui.rowConsole -Min 90 -LegacyKey 'ConsoleHeight'
Register-HMSplitter -Name 'splRestore' -Splitter $ui.splRestore -First $ui.rowRestoreList -Second $ui.rowRestoreModules
Register-HMSplitter -Name 'splAuHistory' -Splitter $ui.splAuHistory -First $ui.rowAuList -Second $ui.rowAuHistory
Register-HMSplitter -Name 'splAuSide' -Splitter $ui.splAuSide -First $ui.colAuList -Second $ui.colAuSide
Register-HMSplitter -Name 'splSbSide' -Splitter $ui.splSbSide -First $ui.colSbVms -Second $ui.colSbHistory
# rechte Spalte von Backup und Restore: feste Breite in Pixeln (Start 310)
Register-HMSplitter -Name 'splBackupSide' -Splitter $ui.splBackupSide -First $ui.colBackupSide -Min 220
Register-HMSplitter -Name 'splRestoreSide' -Splitter $ui.splRestoreSide -First $ui.colRestoreSide -Min 220
if ($script:LogoImage) { $ui.imgLogo.Source = $script:LogoImage }
$ui.lblSubTitle.Text = "Benutzerprofil-Migration  v$($script:Version)"

# ============================================================================
# KONSOLE / LOG
# ============================================================================
if (-not (Test-Path -LiteralPath $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }
Set-ConsoleLogFile (Join-Path $script:LogDir ("HUMig_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss')))
function Out-Console([string]$Msg, [string]$Lvl = 'Info') {
    Write-ConsoleOutput -Message $Msg -Level $Lvl -Window $script:Window
    if ($script:HMRemote) { Add-HMRemoteLine $Msg $Lvl }   # Handy-Fernbedienung: Konsole live
}
function Out-Separator { Out-Console '' 'Separator' }
function Set-Status([string]$Text, [string]$Color = '#FFA6E3A1') {
    $ui.lblStatus.Text = $Text
    $ui.lblStatus.Foreground = Get-ConsoleBrush $Color
}
# Statuszeile beim Verbinden: verbindet ein Vorgang danach neu (z.B. nach dem Restore), bleibt sein Ergebnis vorn
# in seiner Farbe sichtbar ($script:ConnectKeepStatus, gesetzt in Connect-Target waehrend OnFinished)
function Set-ConnectStatus([string]$Text, [string]$Color = '#FFA6E3A1') {
    $k = $script:ConnectKeepStatus
    # laeuft inzwischen ein neuer Vorgang, kein altes Ergebnis voranstellen; ein Verbindungsfehler bleibt rot
    if ($k -and -not $script:JobRunning) { Set-Status "$($k.Text) - $Text" $(if ($Color -eq '#FFF38BA8') { $Color } else { $k.Color }) } else { Set-Status $Text $Color }
}
function Confirm-Action([string]$Message, [string]$Title = 'HUMig', [hashtable]$Labels = $null, [string]$YesColor = '') {
    # -YesColor nur weiterreichen, wenn gesetzt (Standard: Ja-Knopf rot bei Warnung, wie bisher)
    $yc = @{}; if ($YesColor) { $yc.YesColor = $YesColor }
    return ((Show-HMDialogBox -Owner $script:Window -Text $Message -Title $Title -Mode 'YesNo' -Icon 'Warning' -Labels $Labels @yc) -eq 'Yes')
}
$ui.rtbConsole.Add_MouseRightButtonUp({ Clear-ConsoleOutput -Window $script:Window; $_.Handled = $true })

# Alte Sitzungs-Logs aufraeumen (> 60 Tage)
Get-ChildItem -LiteralPath $script:LogDir -Filter 'HUMig_*.log' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-60) } | Remove-Item -Force -ErrorAction SilentlyContinue

Initialize-AsyncPool -PoolSize 6

# ============================================================================
# BACKUP-ORDNER
# ============================================================================
function Get-BackupRoot {
    $r = "$($script:Settings.BackupRoot)".Trim()
    if (-not $r) { $r = Join-Path $script:AppRoot 'BACKUPS' }
    return $r
}
# Darf in den Backup-Ordner geschrieben bzw. dort geloescht werden? '' = ja, sonst Text (welcher Ordner, warum, was tun).
# Blockiert, solange die Rueckfrage nach dem Kopieren von HUMig offen ist (Wert zeigt noch in einen anderen HUMig-Ordner),
# und bei nicht erreichbarem Ziel (Laufwerk fehlt, Freigabe weg, Ordner nicht anlegbar). -Create legt den Ordner an.
function Get-HMBackupRootBlock([switch]$Create) {
    $root = Get-BackupRoot
    if ($script:HMBackupRootPending) {
        return "Backup-Ordner noch nicht entschieden: HUMig wurde kopiert, der Backup-Ordner zeigt noch auf $root. Bis zur Antwort wird nichts gesichert oder geloescht - HUMig neu starten und die Frage beantworten, oder in den Einstellungen einen Backup-Ordner waehlen."
    }
    $t = Test-HMBackupTarget $root -Create:$Create
    if (-not $t.Ok) { return (Get-HMBackupTargetText $root $t.Reason) }
    return ''
}
function Update-BackupRootInfo {
    $root = Get-BackupRoot
    $ui.txtBackupRoot.Text = $root
    $ui.lblFree.Text = ''
    if ($script:HMBackupRootPending) {
        # nichts anlegen und nichts lesen, bevor die Rueckfrage beantwortet ist
        $ui.lblFree.Text = 'wartet auf Entscheidung (HUMig wurde kopiert)'; $ui.lblFree.Foreground = Get-ConsoleBrush '#FFF9E2AF'
        if ($ui.lblSizeTotal) { Update-SizeTotal }
        return
    }
    try {
        $tg = Test-HMBackupTarget $root -Create
        if (-not $tg.Ok) { throw $tg.Reason }
        if ($root -match '^([A-Za-z]):') {
            $d = New-Object System.IO.DriveInfo ($Matches[1])
            $ui.lblFree.Text = "frei: $(Format-HMSize $d.AvailableFreeSpace) von $(Format-HMSize $d.TotalSize)  ($($d.DriveFormat))"
            $ui.lblFree.Foreground = Get-ConsoleBrush $(if ($d.AvailableFreeSpace -lt 20GB) { '#FFF38BA8' } else { '#FFA6ADC8' })
        } else {
            $f = Get-HMFreeSpace $root
            $ui.lblFree.Text = "Netzwerkfreigabe$(if ($f -ge 0) { ", frei: $(Format-HMSize $f)" })"
            $ui.lblFree.Foreground = Get-ConsoleBrush '#FFA6ADC8'
        }
        $ui.lblFree.ToolTip = $null
        Update-BackupDriveSecurity
    } catch { $ui.lblFree.Text = "nicht erreichbar: $($_.Exception.Message)"; $ui.lblFree.Foreground = Get-ConsoleBrush '#FFF38BA8' }
    if ($ui.lblSizeTotal) { Update-SizeTotal }
}
$ui.btnBitLocker.Add_Click({ Show-BitLockerDialog "$($ui.btnBitLocker.Tag)" })
# Standort-Wert speichern (Backup-Ordner, AD-Server): bei aktivem Standort im Profil, sonst als Grundwert
function Set-SiteSetting([string]$Key, [string]$Value) {
    if ($script:ActiveSchool) {
        $name = "$($script:ActiveSchool.Name)"
        $list = @(foreach ($pr in @($script:SettingsBase.Profiles | Where-Object { $_ })) {
            $h = [ordered]@{}; foreach ($x in $pr.PSObject.Properties) { $h[$x.Name] = $x.Value }
            if ("$($pr.Name)" -eq $name) { $h[$Key] = $Value }
            [pscustomobject]$h
        })
        Save-LocalSetting 'Profiles' $list
    } else { Save-LocalSetting $Key $Value }
}
# liegt der Ordner im Programmordner, wird er relativ gespeichert (HUMig laesst sich dann kopieren); sonst absolut.
# Der Standardordner <Programmordner>\BACKUPS wird leer gespeichert (Pull.ps1). Der Anwender waehlt den Ordner selbst: das ist die Entscheidung,
# es gibt danach keine Rueckfrage "HUMig wurde kopiert" und keine Sperre (Merker BackupRootKeptFor).
function Set-BackupRootSetting([string]$Path) {
    $stored = ConvertTo-HMStoredBackupRoot $Path $script:AppRoot -Profile:([bool]$script:ActiveSchool)
    [void]$script:PathOverrides.Remove('BackupRoot'); $script:PathKeptSession = ''
    Set-SiteSetting 'BackupRoot' $stored
    Save-LocalSetting 'BackupRootKeptFor' (Get-HMNormPath $script:AppRoot)
}
# ----------------------------------------------------------------------------
# KOPIERTE INSTALLATION: Pfade, die noch in einen anderen HUMig-Ordner zeigen (Befunde aus Import-AppConfig)
# ----------------------------------------------------------------------------
# kann settings.json geschrieben werden? (Benutzer-Modus: oft nicht)
function Test-HMSettingsWritable {
    $p = Join-Path $script:ConfigDir 'settings.json'
    $t = "$p.schreibtest"
    try {
        if (Test-Path -LiteralPath $p) { $fs = [System.IO.File]::Open($p, 'Open', 'ReadWrite', 'Read'); $fs.Dispose() }
        [System.IO.File]::WriteAllText($t, '')
        Remove-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue
        return $true
    } catch { try { Remove-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue } catch { }; return $false }
}
# einen app-eigenen Pfad in der gespeicherten Form (relativ) ablegen: Grundwert oder Wert im aktiven Standort-Profil
function Set-HMStoredPathValue([string]$Key, [string]$Scope, [string]$Value) {
    if ($Key -eq 'Restore.PostScript') {
        $h = [ordered]@{}
        if ($script:SettingsBase.Restore) { foreach ($x in $script:SettingsBase.Restore.PSObject.Properties) { $h[$x.Name] = $x.Value } }
        $h['PostScript'] = $Value
        Save-LocalSetting 'Restore' ([pscustomobject]$h)
        return
    }
    if ($Scope -eq 'Profile' -and $script:ActiveSchool) {
        $name = "$($script:ActiveSchool.Name)"
        $list = @(foreach ($pr in @($script:SettingsBase.Profiles | Where-Object { $_ })) {
            $h = [ordered]@{}; foreach ($x in $pr.PSObject.Properties) { $h[$x.Name] = $x.Value }
            if ("$($pr.Name)" -eq $name) { $h[$Key] = $Value }
            [pscustomobject]$h
        })
        Save-LocalSetting 'Profiles' $list
    } else { Save-LocalSetting $Key $Value }
}
# Beim Start (im Fenster): Zeigen Pfade noch in einen anderen HUMig-Ordner (HUMig wurde samt settings.json kopiert)?
#  - UsmtPath, Software-, Treiber-Ordner, Nach-Skript: ohne Frage auf den Programmordner umstellen, wenn dort das Gesuchte liegt
#  - Backup-Ordner: GENAU EINMAL fragen. Bis zur Antwort (HMBackupRootPending) kein Backup, kein Loeschen, nichts anlegen.
#    Nein merkt sich den Programmordner (BackupRootKeptFor): erst nach erneutem Kopieren an einen anderen Ort wird wieder gefragt.
function Invoke-HMPathCopyCheck {
    $fs = @($script:PathFindings)
    if (-not $fs.Count) { return }
    $canSave = Test-HMSettingsWritable
    # Befund "Laufwerk fehlt" oder "Ordner fehlt" (Kind Drive bzw. Missing, ausser Backup-Ordner): die Umstellung gilt nur fuer diese Sitzung (settings.json bleibt unveraendert).
    # Dauerhaft wird sie nur gespeichert, wenn der Backup-Ordner denselben alten Anfang (OldRoot) hatte UND die Rueckfrage zum Backup-Ordner
    # mit "Im Programmordner speichern" beantwortet wird (siehe unten). Befund "anderer HUMig-Ordner" (Kind Folder) wird wie bisher gespeichert.
    $sessNote = 'gilt bis zum Beenden; dauerhaft: Ordner in den Einstellungen waehlen'
    $pendNote = 'gilt bis zum Beenden; wird dauerhaft gespeichert, wenn beim Backup-Ordner "Im Programmordner speichern" gewaehlt wird'
    $askF = @($fs | Where-Object { $_.Ask })[0]
    $sameRoot = { param($a, $b) $a -and $b -and ("$($a.OldRoot)".TrimEnd('\') -ne '') -and ("$($a.OldRoot)".TrimEnd('\') -ieq "$($b.OldRoot)".TrimEnd('\')) }
    foreach ($f in @($fs | Where-Object { -not $_.Ask })) {
        $why = $(if ($f.Kind -eq 'Folder') { 'anderer HUMig-Ordner' } elseif ($f.Kind -eq 'Missing') { "Ordner $($f.OldRoot) gibt es an diesem PC nicht" } else { "Laufwerk $($f.Other) nicht vorhanden" })
        if ($f.Applied) {
            $pend = [bool](-not $f.Persist -and $script:HMBackupRootPending -and (& $sameRoot $f $askF))
            $note = $(if (-not $f.Persist) { " ($(if ($pend) { $pendNote } else { $sessNote }))" } elseif (-not $canSave) { ' (nicht gespeichert: settings.json ist nicht beschreibbar, gilt bis zum Beenden)' } else { '' })
            Out-Console "HUMig wurde kopiert: $($f.Key) zeigte auf $($f.Old) ($why) - jetzt $($f.Resolved) im Programmordner$note." 'Info'
            if ($f.Persist -and $canSave) { Set-HMStoredPathValue $f.Key $f.Scope $f.Suggest }
        } else {
            Out-Console "HUMig wurde kopiert: $($f.Key) zeigt noch auf $($f.Old) ($why), im Programmordner gibt es $($f.Resolved) aber nicht - unveraendert." 'Warning'
        }
    }
    $bf = @($script:PathFindings | Where-Object { $_.Ask })[0]
    if (-not $bf -or -not $script:HMBackupRootPending) { return }
    $old = "$($bf.Old)"; $new = "$($bf.Resolved)"
    $ot = Test-HMBackupTarget $old
    $dauer = [bool]($bf.Persist -and $canSave)
    $jaText = $(if ($dauer) { 'Ja = ab jetzt im Programmordner speichern (bisherige Backups bleiben, wo sie sind)' } else { 'Ja = in dieser Sitzung im Programmordner speichern (gilt bis zum Beenden; dauerhaft: Backup-Ordner in den Einstellungen waehlen)' })
    $q = "HUMig wurde kopiert. Der Backup-Ordner zeigt noch auf`n  $old`n$(if (-not $ot.Ok) { "(dieser Ordner ist hier nicht erreichbar: $($ot.Reason))`n" } elseif ($bf.Kind -eq 'Missing') { "(diesen Ordner gibt es an diesem PC nicht)`n" })`nBackups ab jetzt in`n  $new`nspeichern?`n`n$jaText`nAlten Ordner behalten = beim alten Ordner bleiben (die Frage kommt erst wieder, wenn HUMig an einen anderen Ort kopiert wird)`nSpaeter entscheiden (oder Fenster schliessen) = nichts speichern, bis dahin kein Backup und kein Loeschen, die Frage kommt beim naechsten Start wieder"
    $ans = "$(Show-HMDialogBox -Owner $script:Window -Text $q -Title 'HUMig - Backup-Ordner' -Mode 'YesNoCancel' -Icon 'Question' -Default 'Yes' -Labels @{ Yes = 'Im Programmordner speichern'; No = 'Alten Ordner behalten'; Cancel = 'Spaeter entscheiden' })"
    if ($ans -eq 'Yes') {
        if ($dauer) {
            Set-HMStoredPathValue 'BackupRoot' $bf.Scope (ConvertTo-HMStoredBackupRoot "$($bf.Resolved)" $script:AppRoot -Profile:($bf.Scope -eq 'Profile'))
            # Werte mit "Laufwerk fehlt" und demselben alten Anfang wie der Backup-Ordner: jetzt dauerhaft relativ speichern
            foreach ($pf in @($fs | Where-Object { -not $_.Ask -and $_.Applied -and $_.Kind -ne 'Folder' -and -not $_.Persist -and (& $sameRoot $_ $bf) })) {
                Set-HMStoredPathValue $pf.Key $pf.Scope $pf.Suggest
                Out-Console "$($pf.Key): jetzt dauerhaft im Programmordner gespeichert ($($pf.Suggest))." 'Info'
            }
        }
        else {
            $script:PathOverrides['BackupRoot'] = [pscustomobject]@{ Old = "$($bf.Old)"; Suggest = "$($bf.Suggest)" }; Import-AppConfig
            Out-Console $(if ($bf.Persist) { 'Hinweis: settings.json ist nicht beschreibbar - die Umstellung gilt nur bis zum Beenden, die Frage kommt beim naechsten Start wieder.' } else { 'Hinweis: Die Umstellung gilt bis zum Beenden; dauerhaft: Backup-Ordner in den Einstellungen waehlen (die Frage kommt beim naechsten Start wieder).' }) 'Warning'
        }
        Out-Console "Backup-Ordner: $(Get-BackupRoot)$(if ($dauer) { ' (im Programmordner, relativ gespeichert)' } else { ' (nur diese Sitzung)' })" 'Success'
    } elseif ($ans -eq 'No') {
        if ($canSave) { Save-LocalSetting 'BackupRootKeptFor' (Get-HMNormPath $script:AppRoot) }
        else { $script:PathKeptSession = (Get-HMNormPath $script:AppRoot); Import-AppConfig; Out-Console 'Hinweis: settings.json ist nicht beschreibbar - die Entscheidung gilt nur bis zum Beenden.' 'Warning' }
        Out-Console "Backup-Ordner bleibt $old$(if (-not $ot.Ok) { " - dort nicht erreichbar ($($ot.Reason)): kein Backup, bis ein Backup-Ordner gewaehlt ist" })" $(if ($ot.Ok) { 'Info' } else { 'Warning' })
    } else {
        # Schliessen, Esc oder "Spaeter entscheiden": nichts merken, die Sperre bleibt bis zum Beenden
        Out-Console "Backup-Ordner noch nicht entschieden (zeigt auf $old): bis zur Antwort wird nichts gesichert oder geloescht. Die Frage kommt beim naechsten Start wieder; oder in den Einstellungen einen Backup-Ordner waehlen." 'Warning'
    }
    Update-BackupRootInfo; Update-BackupList
}
$ui.btnBrowseRoot.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Ordner fuer Backups waehlen (z.B. USB-NVMe oder Netzwerkfreigabe)'
    $d.SelectedPath = Get-BackupRoot
    if ($d.ShowDialog() -eq 'OK') {
        Set-BackupRootSetting $d.SelectedPath
        Update-BackupRootInfo; Update-BackupList
        Out-Console "Backup-Ordner: $($d.SelectedPath)$(if ($script:ActiveSchool) { " (Standort $($script:ActiveSchool.Name))" })" 'Success'
    }
})
$ui.btnBrowseRoot.Add_MouseRightButtonUp({
    Set-BackupRootSetting ''
    Update-BackupRootInfo; Update-BackupList
    Out-Console "Backup-Ordner: Standard ($(Get-BackupRoot))" 'Success'
})
# Backup-Ordner auch eintippen (UNC-Pfade gehen im Ordner-Dialog nicht): Enter = uebernehmen, Esc = zuruecksetzen
$ui.txtBackupRoot.IsReadOnly = $false
$ui.txtBackupRoot.ToolTip = 'Pfad eintippen (auch \\server\freigabe\ordner) und Enter druecken - oder Knopf "..." (Rechtsklick dort = Standard)'
function Set-HMBackupRootTyped([string]$Path) {
    $p = "$Path".Trim().Trim('"').TrimEnd('\')
    if ($p -match '^[A-Za-z]:$') { $p += '\' }
    $back = { $ui.txtBackupRoot.Text = Get-BackupRoot }
    if (-not $p -or $p -ieq "$(Get-BackupRoot)".TrimEnd('\')) { & $back; return }
    if (Test-HMPathBadChars $p) { Out-Console "Backup-Ordner: '$p' ist kein gueltiger Pfad (Anfuehrungszeichen oder eines der Zeichen < > | enthalten)." 'Warning'; & $back; return }
    if ($p -notmatch '^([A-Za-z]:\\|\\\\[^\\/]+\\[^\\/]+)') { Out-Console "Backup-Ordner: '$p' ist kein vollstaendiger Pfad (z. B. E:\Backups oder \\server\freigabe\Backups)." 'Warning'; & $back; return }
    if (-not (Test-Path -LiteralPath $p)) {
        $shr = if ($p -match '^(\\\\[^\\/]+\\[^\\/]+)') { $Matches[1] } else { '' }
        if ($shr -and -not (Test-Path -LiteralPath $shr)) { Out-Console "Backup-Ordner: Freigabe '$shr' ist nicht erreichbar - es gibt sie nicht (z. B. keine Admin-Freigabe C`$/D`$) oder es fehlt der Zugriff." 'Warning'; & $back; return }
        if (-not (Confirm-Action "Backup-Ordner '$p' existiert nicht. Anlegen?")) { & $back; return }
        try { New-Item -ItemType Directory -Path $p -Force -ErrorAction Stop | Out-Null } catch { Out-Console "Backup-Ordner nicht angelegt: $($_.Exception.Message)" 'Error'; & $back; return }
    }
    Set-BackupRootSetting $p
    Update-BackupRootInfo; Update-BackupList
    Out-Console "Backup-Ordner: $p$(if ($script:ActiveSchool) { " (Standort $($script:ActiveSchool.Name))" })" 'Success'
}
$ui.txtBackupRoot.Add_KeyDown({
    param($s, $e)
    if ("$($e.Key)" -eq 'Escape') { $ui.txtBackupRoot.Text = Get-BackupRoot; $e.Handled = $true; return }
    if ("$($e.Key)" -eq 'Return') { $e.Handled = $true; Set-HMBackupRootTyped "$($ui.txtBackupRoot.Text)" }
})
# nicht mit Enter bestaetigt: Anzeige wieder auf den gueltigen Ordner
$ui.txtBackupRoot.Add_LostKeyboardFocus({ if ("$($ui.txtBackupRoot.Text)".Trim() -ne "$(Get-BackupRoot)") { $ui.txtBackupRoot.Text = Get-BackupRoot } })
$ui.btnOpenRoot.Add_Click({ $r = Get-BackupRoot; if (Test-Path -LiteralPath $r) { Start-Process explorer.exe -ArgumentList "`"$r`"" } })

# ============================================================================
# MODUL-CHECKBOXEN
# ============================================================================
function New-Brush([string]$Hex) { return (Get-ConsoleBrush $Hex) }
$script:ModuleSizeLbl = @{}
function Build-ModulePanel {
    param($Panel, [hashtable]$Store, [switch]$Restore, [string[]]$Extra = @(), [string[]]$Hide = @())
    $Panel.Children.Clear(); $Store.Clear()
    if (-not $Restore) { $script:ModuleSizeLbl = @{} }
    foreach ($g in $script:Groups) {
        $mods = @($script:Modules | Where-Object { $_.Group -eq $g -and ($_.Show -ne $false -or $Extra -contains $_.Id) -and ($Hide -notcontains "$($_.Id)") -and (-not $script:UserMode -or (Test-HMModuleUserOk $_)) })
        if (-not $mods.Count) { continue }
        $b = New-Object System.Windows.Controls.Border
        $b.Background = New-Brush '#FF181825'; $b.CornerRadius = [System.Windows.CornerRadius]::new(6)
        $b.Padding = [System.Windows.Thickness]::new(8, 4, 8, 4); $b.Margin = [System.Windows.Thickness]::new(0, 0, 0, 4)
        $sp = New-Object System.Windows.Controls.StackPanel
        $h = New-Object System.Windows.Controls.TextBlock
        $h.Text = $g.ToUpper(); $h.FontSize = 10; $h.FontWeight = [System.Windows.FontWeights]::Bold
        $h.Foreground = New-Brush '#FFA6ADC8'; $h.Margin = [System.Windows.Thickness]::new(0, 0, 0, 2)
        [void]$sp.Children.Add($h)
        $wp = New-Object System.Windows.Controls.WrapPanel
        foreach ($m in $mods) {
            # Zeile: Checkbox (Name umbrechend) | Groesse rechtsbuendig, Abstand zur naechsten Spalte
            $cb = New-Object System.Windows.Controls.CheckBox
            $nt = New-Object System.Windows.Controls.TextBlock
            $nt.Text = $m.Name; $nt.TextWrapping = 'Wrap'   # lange Modulnamen brechen um statt abgeschnitten zu werden
            $cb.Content = $nt; $cb.Tag = $m.Id; $cb.VerticalAlignment = 'Center'
            $cb.ToolTip = $(if ($m.Hint) { "$($m.Name)`n$($m.Hint)" } else { $m.Name })
            $nt.Tag = [pscustomobject]@{ Name = "$($m.Name)"; Tip = $cb.ToolTip }   # Grundtext fuer die Markierung "mit Fehlern gesichert" (Set-HMRestoreCheckMark)
            $row = New-Object System.Windows.Controls.Grid
            $row.Width = 300; $row.Margin = [System.Windows.Thickness]::new(0, 1, 14, 1)
            $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::new(1, 'Star')
            $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::Auto
            [void]$row.ColumnDefinitions.Add($c0); [void]$row.ColumnDefinitions.Add($c1)
            [System.Windows.Controls.Grid]::SetColumn($cb, 0)
            [void]$row.Children.Add($cb)
            if (-not $Restore) {
                $cb.IsChecked = [bool]$m.Default
                $cb.Add_Checked({ Update-SizeTotal }); $cb.Add_Unchecked({ Update-SizeTotal })
                $sl = New-Object System.Windows.Controls.TextBlock
                $sl.MinWidth = 62; $sl.FontSize = 10; $sl.TextAlignment = 'Right'; $sl.VerticalAlignment = 'Center'
                $sl.Foreground = New-Brush '#FF89B4FA'; $sl.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
                [System.Windows.Controls.Grid]::SetColumn($sl, 1)
                [void]$row.Children.Add($sl)
                $script:ModuleSizeLbl[$m.Id] = $sl
            }
            [void]$wp.Children.Add($row)
            $Store[$m.Id] = $cb
        }
        [void]$sp.Children.Add($wp)
        $b.Child = $sp
        [void]$Panel.Children.Add($b)
    }
}
# Restore: Module, die das markierte Backup nicht enthaelt, sind gesperrt (fuer die Auswahl) und ausgeblendet, leere Gruppen ebenso.
# Aufbau wie Build-ModulePanel: Gruppe = Border > StackPanel (Ueberschrift, WrapPanel mit Zeilen), Zeile = Grid mit dem Haken.
# Module, die mit Fehlern gesichert sind (Backup.ErrorModules), sind waehlbar und markiert: Zusatz im Text, Warnfarbe, Grund im Tooltip.
# Ohne Hinweis: Grundtext, Grundfarbe und Grund-Tooltip (beim Wechsel auf ein anderes Backup).
function Set-HMRestoreCheckMark($Check, [string]$Hint) {
    $nt = $Check.Content
    if (-not ($nt -is [System.Windows.Controls.TextBlock]) -or -not $nt.Tag) { return }
    if ($Hint) {
        $nt.Text = "$($nt.Tag.Name) (mit Fehlern gesichert)"
        $nt.Foreground = New-Brush $(if ($script:StatusColors -and $script:StatusColors.Warning) { $script:StatusColors.Warning } else { '#FFFAB387' })
        $Check.ToolTip = "$($nt.Tag.Tip)`n`n$Hint"
    } else {
        $nt.Text = "$($nt.Tag.Name)"
        $nt.ClearValue([System.Windows.Controls.TextBlock]::ForegroundProperty)
        $Check.ToolTip = $nt.Tag.Tip
    }
}
# Rueckgabe: Zahl der ausgeblendeten Module
function Set-HMRestoreModulesForBackup($Backup) {
    $absent = 0
    $errIds = @(@($Backup.ErrorModules) | Where-Object { $_ } | ForEach-Object { "$_" })
    foreach ($k in @($script:RestoreChecks.Keys)) {
        $has = @($Backup.Modules) -contains $k
        $script:RestoreChecks[$k].IsEnabled = $has
        $script:RestoreChecks[$k].IsChecked = ($has -and $k -notin @('Info', 'Drivers', 'Tasks', 'PrintersFull'))
        $hint = ''
        if ($has -and $errIds -contains "$k") { $hint = Get-HMModuleErrorHint (@(@($Backup.Manifest.Modules) | Where-Object { $_ -and "$($_.Id)" -eq "$k" })[0]) }
        Set-HMRestoreCheckMark $script:RestoreChecks[$k] $hint
        $rowEl = $script:RestoreChecks[$k].Parent
        if ($rowEl -is [System.Windows.UIElement]) { $rowEl.Visibility = $(if ($has) { 'Visible' } else { 'Collapsed' }) }
        if (-not $has) { $absent++ }
    }
    foreach ($grp in @($ui.pnlRestoreModules.Children)) {
        if (-not ($grp -is [System.Windows.Controls.Border]) -or -not ($grp.Child -is [System.Windows.Controls.Panel])) { continue }
        $wp = @($grp.Child.Children | Where-Object { $_ -is [System.Windows.Controls.WrapPanel] })[0]
        if (-not $wp) { continue }
        $grp.Visibility = $(if (@($wp.Children | Where-Object { $_.Visibility -eq 'Visible' }).Count) { 'Visible' } else { 'Collapsed' })
    }
    return $absent
}
function Get-CheckedModules([hashtable]$Store) {
    # IsEnabled nur im Reiter Restore relevant (Module, die das Backup nicht enthaelt, sind dort gesperrt)
    $isRestore = [object]::ReferenceEquals($Store, $script:RestoreChecks)
    $ids = @($Store.Keys | Where-Object { $Store[$_].IsChecked -eq $true -and (-not $isRestore -or $Store[$_].IsEnabled) } | ForEach-Object { "$_" })
    return @($script:Modules | Where-Object { $ids -contains "$($_.Id)" })
}
function Write-ModuleDiag([hashtable]$Store) {
    $all = @($Store.Keys); $chk = @($all | Where-Object { $Store[$_].IsChecked -eq $true })
    $en = @($chk | Where-Object { $Store[$_].IsEnabled })
    $miss = @($chk | Where-Object { $k = "$_"; -not @($script:Modules | Where-Object { "$($_.Id)" -eq $k }).Count })
    Out-Console ("Diagnose Module: {0} Kaestchen, angehakt: {1} ({2}), davon aktiv: {3}, Module geladen: {4}, ohne Modul: {5}" -f $all.Count, $chk.Count, ($chk -join ','), $en.Count, @($script:Modules).Count, ($miss -join ',')) 'Debug'
}
# ---- Groessen je Modul (aus "Groesse ermitteln", gilt fuer Computer + Benutzer) ----
$script:SizeCache = $null
function Get-SizeKey {
    $p = Get-SelectedProfile
    if (-not $p -or -not $p.SID) { return '' }
    $c = Get-TargetComputer
    if (Test-HMIsLocal $c) { $c = $env:COMPUTERNAME }
    # Ausschluesse, Zusaetzliche Ordner und Ausnahme-Optionen gehoeren zum Schluessel: aendern sie sich, ist die gemessene
    # Groesse veraltet (sonst zeigte z. B. die Vorab-Pruefung nach "Markierte ausschliessen" noch die alte Summe)
    $o = @(
        @($ui.lstExtra.Items | ForEach-Object { "$_" }) -join ';'
        @($ui.lstExclude.Items | ForEach-Object { "$_" }) -join ';'
        "$([bool]$ui.chkMinProfileExc.IsChecked)$([bool]$ui.chkNoProfileFileExc.IsChecked)$([bool]$ui.chkMinSystemExc.IsChecked)$([bool]$ui.chkNoSystemFileExc.IsChecked)$([bool]$ui.chkOneDriveLocal.IsChecked)"
    ) -join '|'
    return ("{0}|{1}|{2}" -f $c, $p.SID, $o).ToUpperInvariant()
}
# Aendern sich Ausschluesse/Optionen, verschwinden die gemessenen Groessen (Anzeige "veraltet" statt falscher Summe)
function Update-SizeDisplayIfStale {
    if ($script:SizeCache -and -not (Test-SizeCacheValid)) { Show-ModuleSizes; if ($ui.lblSizeTotal) { $ui.lblSizeTotal.Text = 'Groesse veraltet (Ausschluesse/Optionen geaendert) - Groesse ermitteln' } }
}
function Test-SizeCacheValid { return [bool]($script:SizeCache -and $script:SizeCache.Key -and $script:SizeCache.Key -eq (Get-SizeKey)) }
function Get-BackupFree { try { return (Get-HMFreeSpace (Get-BackupRoot)) } catch { return [long]-1 } }
function Update-SizeTotal {
    if (-not $ui.lblSizeTotal) { return }
    if (-not (Test-SizeCacheValid)) { $ui.lblSizeTotal.Text = ''; return }
    $sum = [long]0; $unk = 0
    foreach ($m in (Get-CheckedModules $script:BackupChecks)) {
        if ($script:SizeCache.Modules.ContainsKey($m.Id)) { $v = [long]$script:SizeCache.Modules[$m.Id]; if ($v -gt 0) { $sum += $v } } else { $unk++ }
    }
    $txt = "Auswahl: $(Format-HMSize $sum)"
    if ($unk) { $txt += " (+$unk nicht gemessen)" }
    $free = Get-BackupFree
    $col = '#FFA6ADC8'
    if ($free -ge 0) { $txt += "  |  frei: $(Format-HMSize $free)"; if ($sum -gt $free) { $col = '#FFF38BA8'; $txt += '  - ZU WENIG PLATZ' } }
    $ui.lblSizeTotal.Text = $txt
    $ui.lblSizeTotal.Foreground = Get-ConsoleBrush $col
}
function Show-ModuleSizes {
    $valid = Test-SizeCacheValid
    foreach ($k in @($script:ModuleSizeLbl.Keys)) {
        $l = $script:ModuleSizeLbl[$k]; $l.Text = ''
        if ($valid -and $script:SizeCache.Modules.ContainsKey($k)) { $v = [long]$script:SizeCache.Modules[$k]; $l.Text = $(if ($v -lt 0) { '-' } else { Format-HMSize $v }) }
    }
    # ohne Groessenermittlung kann der Knopf nichts zeigen: ausgeblendet, an seiner Stelle ein kurzer Hinweis
    $big = [bool]($valid -and @($script:SizeCache.Top).Count)
    $ui.btnBigFiles.Visibility = $(if ($big) { 'Visible' } else { 'Collapsed' })
    if ($ui.lblBigFilesHint) { $ui.lblBigFilesHint.Visibility = $(if ($big) { 'Collapsed' } else { 'Visible' }) }
    Update-SizeTotal
}

$script:RestoreExtraIds = @()
Build-ModulePanel $ui.pnlBackupModules $script:BackupChecks
Build-ModulePanel $ui.pnlRestoreModules $script:RestoreChecks -Restore

# Vorlagen (zuletzt gewaehlte wird gemerkt, sonst Standard)
# Reihenfolge: eingebaute (Standard, Komplett), dann eigene alphabetisch
function Update-PresetList {
    $script:SuppressPresetSave = $true
    $ui.cmbPreset.Items.Clear()
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($p in @($script:BuiltinPresets) + @($script:OwnPresets | Sort-Object { "$($_.Name)" })) {
        $n = "$($p.Name)".Trim()
        if ($n -and -not ($names -contains $n)) { $names.Add($n); [void]$ui.cmbPreset.Items.Add($n) }
    }
    $last = "$($script:Settings.LastPreset)"
    if (-not ($last -and $names -contains $last)) { $last = 'Standard' }
    if ($names -contains $last) { $ui.cmbPreset.SelectedItem = $last }
    $script:SuppressPresetSave = $false
}
function Get-HMPreset([string]$Name) { return (@($script:Presets | Where-Object { "$($_.Name)".Trim() -eq $Name }) | Select-Object -First 1) }
function Test-HMOwnPreset([string]$Name) { return [bool](@($script:OwnPresets | Where-Object { "$($_.Name)".Trim() -eq $Name }).Count) }
function Test-HMBuiltinPreset([string]$Name) { return [bool](@($script:BuiltinPresets | Where-Object { "$($_.Name)".Trim() -ieq $Name }).Count) }
# Eigene Vorlagen in Config\modules.json schreiben (andere Inhalte der Datei bleiben erhalten)
function Save-HMOwnPresets([object[]]$Presets) {
    $mp = Join-Path $script:ConfigDir 'modules.json'
    # beschaedigte modules.json nicht ueberschreiben (eigene Module gingen verloren). Rueckgabe: $true = gespeichert
    $bad = Test-HMJsonBroken $mp
    if ($bad) { Write-HMConfigWarning "modules.json ist fehlerhaft - Vorlagen nicht gespeichert (Datei bleibt unveraendert): $bad"; return $false }
    $cur = Read-JsonFile $mp
    $h = [ordered]@{}
    if ($cur) { foreach ($x in $cur.PSObject.Properties) { $h[$x.Name] = $x.Value } }
    if (-not $h.Contains('_Info')) { $h['_Info'] = 'Eigene Module/Vorlagen. Gleiche Id wie in modules.default.json ueberschreibt das Standardmodul. Beispiele siehe modules.default.json.' }
    if (-not $h.Contains('Modules')) { $h['Modules'] = @() }
    $h['Presets'] = @($Presets | Where-Object { $_ })
    Write-JsonFile $mp ([pscustomobject]$h) 8
    return $true
}
# Ausgeblendete feste Programm-Module (heute ohne Daten am Quell-PC), die die gewaehlte Vorlage enthaelt (auch 'Komplett' = '*'):
# sie sind nur nicht sichtbar, nicht abgewaehlt. Vorlage und Zeitplan behalten sie, damit spaeter entstehende Daten gesichert werden.
function Get-HMHiddenPresetIds {
    return @(@($script:AbsentModuleIds | Where-Object { $_ }) | Where-Object { Test-HMPresetIncludes "$_" } | ForEach-Object { "$_" })
}
# Angehakte Module fuer das Speichern einer Vorlage, dazu die ausgeblendeten Module der Vorlage (Get-HMHiddenPresetIds)
function Get-HMCheckedBackupIds {
    $ids = @($script:BackupChecks.Keys | Where-Object { $script:BackupChecks[$_].IsChecked -eq $true } | ForEach-Object { "$_" })
    $ids += @(Get-HMHiddenPresetIds)
    return @($ids | Select-Object -Unique | Sort-Object)
}
# Vorlage speichern/umbenennen/loeschen, danach neu laden und $Select waehlen
function Complete-HMPresetChange([object[]]$Own, [string]$Select) {
    if (-not (Save-HMOwnPresets $Own)) { return }
    Save-LocalSetting 'LastPreset' $Select
    Update-PresetList
}
function Read-HMPresetName([string]$Title, [string]$Text) {
    $n = Show-TextInputDialog -Title $Title -Label 'Name der Vorlage (z. B. Notebook, Verwaltung):' -Text $Text
    if ($null -eq $n) { return $null }
    $n = ($n -replace '[\x00-\x1F]', '').Trim()
    if (-not $n) { Out-Console 'Kein Name eingegeben - nichts gespeichert.' 'Warning'; return $null }
    if ($n.Length -gt 60) { $n = $n.Substring(0, 60).Trim() }
    if (Test-HMBuiltinPreset $n) { Out-Console "'$n' ist eine eingebaute Vorlage - bitte einen anderen Namen waehlen." 'Warning'; return $null }
    return $n
}
function Save-HMPresetAs {
    $ids = Get-HMCheckedBackupIds
    if (-not $ids.Count) { Out-Console 'Keine Module angehakt - nichts zu speichern.' 'Warning'; return }
    $cur = "$($ui.cmbPreset.SelectedItem)"
    $n = Read-HMPresetName 'Als Vorlage speichern' $(if (Test-HMOwnPreset $cur) { $cur } else { '' })
    if (-not $n) { return }
    if ((Test-HMOwnPreset $n) -and -not (Confirm-Action "Vorlage '$n' gibt es schon.`n`nMit der aktuellen Auswahl ($($ids.Count) Module) ueberschreiben?")) { return }
    $own = @($script:OwnPresets | Where-Object { "$($_.Name)".Trim() -ne $n }) + [pscustomobject][ordered]@{ Name = $n; Modules = @($ids) }
    Complete-HMPresetChange $own $n
    Out-Console "Vorlage '$n' gespeichert ($($ids.Count) Module)" 'Success'
}
function Update-HMPresetFromSelection {
    $n = "$($ui.cmbPreset.SelectedItem)"
    if (-not (Test-HMOwnPreset $n)) { return }
    $ids = Get-HMCheckedBackupIds
    if (-not $ids.Count) { Out-Console 'Keine Module angehakt - nichts zu speichern.' 'Warning'; return }
    if (-not (Confirm-Action "Vorlage '$n' mit der aktuellen Auswahl ($($ids.Count) Module) ueberschreiben?")) { return }
    $own = @($script:OwnPresets | ForEach-Object { if ("$($_.Name)".Trim() -eq $n) { [pscustomobject][ordered]@{ Name = $n; Modules = @($ids) } } else { $_ } })
    Complete-HMPresetChange $own $n
    Out-Console "Vorlage '$n' aktualisiert ($($ids.Count) Module)" 'Success'
}
function Rename-HMPreset {
    $old = "$($ui.cmbPreset.SelectedItem)"
    if (-not (Test-HMOwnPreset $old)) { return }
    $n = Read-HMPresetName 'Vorlage umbenennen' $old
    if (-not $n -or $n -ceq $old) { return }
    if (($n -ne $old) -and (Test-HMOwnPreset $n)) { Out-Console "Vorlage '$n' gibt es schon - bitte anderen Namen waehlen." 'Warning'; return }
    $own = @($script:OwnPresets | ForEach-Object { if ("$($_.Name)".Trim() -eq $old) { $c = $_.PSObject.Copy(); $c.Name = $n; $c } else { $_ } })
    Complete-HMPresetChange $own $n
    Out-Console "Vorlage '$old' umbenannt in '$n'" 'Success'
}
function Remove-HMPreset {
    $n = "$($ui.cmbPreset.SelectedItem)"
    if (-not (Test-HMOwnPreset $n)) { return }
    if (-not (Confirm-Action "Vorlage '$n' loeschen?`n`n(Die Module selbst bleiben unveraendert.)")) { return }
    $own = @($script:OwnPresets | Where-Object { "$($_.Name)".Trim() -ne $n })
    Complete-HMPresetChange $own 'Standard'
    Out-Console "Vorlage '$n' geloescht - Standard gewaehlt" 'Success'
}
# Eingetragene Zusaetzliche Ordner -> Modul 'Zusaetzliche Ordner' bleibt angehakt (auch nach 'Keine' oder Vorlagenwechsel)
function Sync-ExtraFoldersCheck {
    if ($ui.lstExtra.Items.Count -and $script:BackupChecks.ContainsKey('ExtraFolders')) { $script:BackupChecks['ExtraFolders'].IsChecked = $true }
}
# Angehakte Backup-Module; sind Ordner eingetragen, gehoert 'Zusaetzliche Ordner' immer dazu
function Get-BackupModules {
    $mods = @(Get-CheckedModules $script:BackupChecks)
    if ($ui.lstExtra.Items.Count -and -not @($mods | Where-Object { $_.Id -eq 'ExtraFolders' }).Count) {
        $m = @($script:Modules | Where-Object { $_.Id -eq 'ExtraFolders' })[0]
        if ($m -and $script:BackupChecks.ContainsKey('ExtraFolders') -and $script:BackupChecks['ExtraFolders'].IsEnabled) {
            $script:BackupChecks['ExtraFolders'].IsChecked = $true
            $mods += $m
            Out-Console "Zusaetzliche Ordner sind eingetragen - Modul 'Zusaetzliche Ordner' wurde angehakt (nicht sichern: Ordner aus der Liste entfernen)" 'Info'
        }
    }
    return $mods
}
$ui.cmbPreset.Add_SelectionChanged({
    $p = Get-HMPreset "$($ui.cmbPreset.SelectedItem)"
    if (-not $p) { return }
    $all = @($p.Modules) -contains '*'
    foreach ($k in $script:BackupChecks.Keys) { $script:BackupChecks[$k].IsChecked = ($all -or (@($p.Modules) -contains $k)) }
    Sync-ExtraFoldersCheck
    if ($p.Hint) { $ui.cmbPreset.ToolTip = "$($p.Hint)" } else { $ui.cmbPreset.ToolTip = $null }
    if (-not $script:SuppressPresetSave) { Save-LocalSetting 'LastPreset' "$($p.Name)" }
})
Update-PresetList
$ui.btnPresetSave.Add_Click({ try { Save-HMPresetAs } catch { Out-Console "Vorlage: $($_.Exception.Message)" 'Error' } })
# Rechtsklick auf die Vorlagen-Liste: eigene Vorlagen verwalten (eingebaute sind fest)
$cmPre = New-Object System.Windows.Controls.ContextMenu
$miPreInfo = New-Object System.Windows.Controls.MenuItem; $miPreInfo.IsEnabled = $false
$miPreRen = New-Object System.Windows.Controls.MenuItem; $miPreRen.Header = 'Umbenennen ...'; $miPreRen.Add_Click({ try { Rename-HMPreset } catch { Out-Console "Vorlage: $($_.Exception.Message)" 'Error' } })
$miPreUpd = New-Object System.Windows.Controls.MenuItem; $miPreUpd.Header = 'Mit aktueller Auswahl ueberschreiben'; $miPreUpd.Add_Click({ try { Update-HMPresetFromSelection } catch { Out-Console "Vorlage: $($_.Exception.Message)" 'Error' } })
$miPreDel = New-Object System.Windows.Controls.MenuItem; $miPreDel.Header = 'Loeschen ...'; $miPreDel.Add_Click({ try { Remove-HMPreset } catch { Out-Console "Vorlage: $($_.Exception.Message)" 'Error' } })
$miPreNew = New-Object System.Windows.Controls.MenuItem; $miPreNew.Header = 'Neue Vorlage aus aktueller Auswahl ...'; $miPreNew.Add_Click({ try { Save-HMPresetAs } catch { Out-Console "Vorlage: $($_.Exception.Message)" 'Error' } })
foreach ($m in @($miPreInfo, (New-Object System.Windows.Controls.Separator), $miPreRen, $miPreUpd, $miPreDel, (New-Object System.Windows.Controls.Separator), $miPreNew)) { [void]$cmPre.Items.Add($m) }
$cmPre.Add_Opened({
    $n = "$($ui.cmbPreset.SelectedItem)"; $own = Test-HMOwnPreset $n
    $miPreInfo.Header = $(if (-not $n) { 'Keine Vorlage gewaehlt' } elseif ($own) { "Eigene Vorlage: $n" } else { "$n (eingebaut, nicht aenderbar)" })
    foreach ($m in @($miPreRen, $miPreUpd, $miPreDel)) { $m.IsEnabled = $own }
})
$ui.cmbPreset.ContextMenu = $cmPre
$ui.btnAllOn.Add_Click({ foreach ($c in $script:BackupChecks.Values) { $c.IsChecked = $true } })
$ui.btnAllOff.Add_Click({ foreach ($c in $script:BackupChecks.Values) { $c.IsChecked = $false }; Sync-ExtraFoldersCheck })
$ui.btnRestoreAllOn.Add_Click({ [void](Set-HMModuleChecks $script:RestoreChecks $true) })
$ui.btnRestoreAllOff.Add_Click({ [void](Set-HMModuleChecks $script:RestoreChecks $false) })

foreach ($t in @(1, 4, 8, 16, 32, 64, 128)) { [void]$ui.cmbThreads.Items.Add("$t") }
$ui.cmbThreads.SelectedItem = "$([int]$script:Settings.Threads)"
if (-not $ui.cmbThreads.SelectedItem) { $ui.cmbThreads.SelectedItem = '32' }
$ui.cmbThreads.Add_SelectionChanged({ if ($ui.cmbThreads.SelectedItem -and -not $script:SuppressThreadSave) { Save-LocalSetting 'Threads' ([int]$ui.cmbThreads.SelectedItem) } })

# Zusaetzliche Ordner
# Ordner am QUELL-PC waehlen: startet im Profil des gewaehlten Benutzers, Baum ab "Dieser PC" - nicht die eigenen
# Ordner (Desktop, Downloads ...) des Kontos, unter dem HUMig laeuft (z.B. Admin-Konto). Remote: ueber \\PC\C$,
# Rueckgabe immer als Pfad am Quell-PC (C:\...). $null = abgebrochen
function Select-HMSourceFolder([string]$Description, [string]$Start = '', [switch]$AllowNew) {
    $comp = Get-TargetComputer
    $remote = -not (Test-HMIsLocal $comp)
    $p = Get-SelectedProfile
    $start = if ($p -and "$($p.LocalPath)") { "$($p.LocalPath)" } else { "$env:SystemDrive\" }
    # vorgegebener Startordner (z.B. bisheriges Ziel): den naechsten vorhandenen Ordner darueber nehmen
    if ($Start -match '^[A-Za-z]:\\') {
        $c = $Start.TrimEnd('\')
        while ($c -and $c -match '^[A-Za-z]:') {
            $t = if ($remote -and $c -match '^([A-Za-z]):(.*)$') { "\\$comp\$($Matches[1])`$$($Matches[2])" } else { $c }
            if (Test-Path -LiteralPath "$t\") { $start = $c; break }
            $up = Split-Path $c -Parent; if (-not $up -or $up -eq $c) { break }; $c = $up.TrimEnd('\')
        }
        if ($start -match '^[A-Za-z]:$') { $start += '\' }
    }
    if ($remote -and $start -match '^([A-Za-z]):(.*)$') { $start = "\\$comp\$($Matches[1])`$$($Matches[2])" }
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = $Description + $(if ($p -and -not $remote) { "  -  Profil von $($p.Folder): $($p.LocalPath)" } elseif ($remote) { "  -  $comp ueber Admin-Freigabe" } else { '' })
    $d.ShowNewFolderButton = [bool]$AllowNew
    if (-not $remote) { $d.RootFolder = [System.Environment+SpecialFolder]::MyComputer }
    if (Test-Path -LiteralPath $start) { $d.SelectedPath = $start }
    if ($d.ShowDialog() -ne 'OK' -or -not $d.SelectedPath) { return $null }
    $r = "$($d.SelectedPath)"
    if ($r -match '^\\\\[^\\]+\\([A-Za-z])\$(\\.*)?$') { $r = "$($Matches[1].ToUpper()):$(if ($Matches[2]) { $Matches[2] } else { '\' })" }
    return $r
}
$ui.btnExtraAdd.Add_Click({
    $sel = Select-HMSourceFolder 'Zusaetzlichen Ordner am Quell-PC waehlen'
    if ($sel) {
        [void]$ui.lstExtra.Items.Add($sel)
        if ($script:BackupChecks.ContainsKey('ExtraFolders')) { $script:BackupChecks['ExtraFolders'].IsChecked = $true }
    }
})
$ui.btnExtraAdd.Add_MouseRightButtonUp({
    $p = Show-TextInputDialog -Title 'Zusaetzlicher Ordner' -Label 'Pfad am Quell-PC eingeben (z.B. D:\Messdaten):' -Owner $script:Window
    if ($p) { [void]$ui.lstExtra.Items.Add($p.Trim()); if ($script:BackupChecks.ContainsKey('ExtraFolders')) { $script:BackupChecks['ExtraFolders'].IsChecked = $true } }
})
$ui.btnExtraDel.Add_Click({ if ($ui.lstExtra.SelectedItem) { $ui.lstExtra.Items.Remove($ui.lstExtra.SelectedItem) } })

# Einzelne Pfade ausschliessen
function Add-ExcludePath([string]$Path) {
    $p = "$Path".Trim().Trim('"').TrimEnd('\')
    if (-not $p -or $p -notmatch '^[A-Za-z]:\\') { return $false }
    foreach ($i in @($ui.lstExclude.Items)) { if ("$i" -ieq $p) { return $false } }
    [void]$ui.lstExclude.Items.Add($p)
    return $true
}
$ui.btnExclAdd.Add_Click({
    $sel = Select-HMSourceFolder 'Ordner, der NICHT gesichert werden soll (Rechtsklick auf + Ordner = Pfad eintippen)'
    if ($sel) { [void](Add-ExcludePath $sel) }
})
$ui.btnExclAdd.Add_MouseRightButtonUp({
    $p = Show-TextInputDialog -Title 'Pfad ausschliessen' -Label 'Pfad am Quell-PC (Ordner oder Datei), z.B. C:\Users\max\Videos:' -Owner $script:Window
    if ($p -and -not (Add-ExcludePath $p)) { Out-Console "Ungueltiger oder doppelter Pfad: $p (vollstaendiger Pfad mit Laufwerk, z.B. C:\...)" 'Warning' }
})
$ui.btnExclDel.Add_Click({ if ($ui.lstExclude.SelectedItem) { $ui.lstExclude.Items.Remove($ui.lstExclude.SelectedItem) } })
# Gemessene Groesse wird ungueltig, sobald sich Ausschluesse, Zusaetzliche Ordner oder Ausnahme-Optionen aendern
foreach ($lst in @($ui.lstExclude, $ui.lstExtra)) { ([System.Collections.Specialized.INotifyCollectionChanged]$lst.Items).add_CollectionChanged({ Update-SizeDisplayIfStale }) }
foreach ($cb in @($ui.chkMinProfileExc, $ui.chkNoProfileFileExc, $ui.chkMinSystemExc, $ui.chkNoSystemFileExc, $ui.chkOneDriveLocal)) { if ($cb) { $cb.Add_Checked({ Update-SizeDisplayIfStale }); $cb.Add_Unchecked({ Update-SizeDisplayIfStale }) } }
$ui.btnBigFiles.Add_Click({
    if (-not (Test-SizeCacheValid)) { Out-Console 'Zuerst "Groesse ermitteln" fuer diesen Benutzer.' 'Warning'; return }
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($x in @($script:SizeCache.Top)) { $rows.Add(@($x.Kind, [Math]::Round(([double]$x.Size / 1MB), 1), $x.Path, $x.Module)) }
    Show-DataGridWindow -Title "Grosse Ordner und Dateien - $(Get-TargetComputer)" -Columns @('Art', 'MB', 'Pfad', 'Modul') -ColumnTypes @{ MB = [double] } -Rows $rows.ToArray() `
        -Sort 'MB DESC' -CountText "$($rows.Count) Eintraege (Ordner = Summe inkl. Unterordner)" -Width 1150 -Height 640 `
        -Actions @(@{ Text = 'Markierte ausschliessen'; Color = '#FFFAB387'; Handler = {
            param($rows, $win, $ctx)
            $n = 0
            foreach ($r in @($rows)) { if (Add-ExcludePath "$($r.Pfad)") { $n++ } }
            Out-Console "$n Pfad(e) ausgeschlossen - die bisher gemessene Groesse ist damit veraltet; 'Groesse ermitteln' (oder die Vorab-Pruefung) misst neu." 'Success'
            [void](Show-HMDialogBox -Owner $win -Text "$n Pfad(e) in 'Pfade ausschliessen' eingetragen." -Title 'Ausschliessen' -Mode 'OK' -Icon 'Information')
        } })
})

# Optionen: Startwerte aus den Einstellungen, jede Aenderung wird sofort gespeichert
function Set-OptionDefaults {
    $b = $script:Settings.Backup
    $ui.chkIncremental.IsChecked   = ($null -eq $b -or $b.Incremental -ne $false)
    $ui.chkSpaceCheck.IsChecked    = ($null -eq $b -or $b.SpaceCheck -ne $false)
    $ui.chkVerify.IsChecked        = ($null -eq $b -or $b.Verify -ne $false)
    $ui.chkCatalog.IsChecked       = [bool]($b -and $b.Catalog)
    $ui.chkOneDriveLocal.IsChecked = [bool]($b -and $b.OneDriveLocal)
    $ui.chkMinProfileExc.IsChecked    = [bool]($b -and $b.MinimalProfileExceptions)
    $ui.chkNoProfileFileExc.IsChecked = [bool]($b -and $b.NoProfileFileExceptions)
    $ui.chkMinSystemExc.IsChecked     = [bool]($b -and $b.MinimalSystemExceptions)
    $ui.chkNoSystemFileExc.IsChecked  = [bool]($b -and $b.NoSystemFileExceptions)
}
function Save-BackupOptionSettings {
    $h = [ordered]@{}
    if ($script:Settings.Backup) { foreach ($x in $script:Settings.Backup.PSObject.Properties) { $h[$x.Name] = $x.Value } }
    $h.Incremental = [bool]$ui.chkIncremental.IsChecked
    $h.SpaceCheck = [bool]$ui.chkSpaceCheck.IsChecked
    $h.Verify = [bool]$ui.chkVerify.IsChecked
    $h.Catalog = [bool]$ui.chkCatalog.IsChecked
    $h.OneDriveLocal = [bool]$ui.chkOneDriveLocal.IsChecked
    $h.MinimalProfileExceptions = [bool]$ui.chkMinProfileExc.IsChecked
    $h.NoProfileFileExceptions = [bool]$ui.chkNoProfileFileExc.IsChecked
    $h.MinimalSystemExceptions = [bool]$ui.chkMinSystemExc.IsChecked
    $h.NoSystemFileExceptions = [bool]$ui.chkNoSystemFileExc.IsChecked
    Save-LocalSetting 'Backup' ([pscustomobject]$h)
}
Set-OptionDefaults
foreach ($c in @($ui.chkIncremental, $ui.chkSpaceCheck, $ui.chkVerify, $ui.chkCatalog, $ui.chkOneDriveLocal, $ui.chkMinProfileExc, $ui.chkNoProfileFileExc, $ui.chkMinSystemExc, $ui.chkNoSystemFileExc)) {
    $c.Add_Click({ Save-BackupOptionSettings; Update-IncrementalInfo })
}

# ============================================================================
# COMPUTER / BENUTZER
# ============================================================================
$script:ComputerHistoryFile = Join-Path $script:ConfigDir 'computer_history.json'
function Initialize-ComputerList {
    $ui.cmbComputer.Items.Clear()
    [void]$ui.cmbComputer.Items.Add($env:COMPUTERNAME)
    foreach ($c in @(Read-JsonFile $script:ComputerHistoryFile)) { if ($c -and $c -ne $env:COMPUTERNAME) { [void]$ui.cmbComputer.Items.Add("$c") } }
    $ui.cmbComputer.Text = $env:COMPUTERNAME
}
function Add-ComputerHistory([string]$Name) {
    if (-not $Name -or (Test-HMIsLocal $Name)) { return }
    # beschaedigte Datei nicht ueberschreiben (bisheriger Verlauf ginge verloren)
    $bad = Test-HMJsonBroken $script:ComputerHistoryFile -AnyValue
    if ($bad) { Write-HMConfigWarning "computer_history.json ist fehlerhaft - Verlauf nicht gespeichert (Datei bleibt unveraendert): $bad" }
    else {
        $h = @(@($Name) + @(Read-JsonFile $script:ComputerHistoryFile | Where-Object { $_ -and $_ -ne $Name }) | Select-Object -First 25)
        Write-JsonFile $script:ComputerHistoryFile $h
    }
    if (-not $ui.cmbComputer.Items.Contains($Name)) { $ui.cmbComputer.Items.Insert(1, $Name) }
}
#region HMZiel - reine Funktionen (ohne Fenster testbar, .github\tests\Ziel.Tests.ps1)
# Eine Regel fuer "derselbe PC" (Abgleich Feld gegen Ziel und Gedaechtnis PC -> Benutzer): gleich ohne Beachtung von Gross/klein,
# oder beide sind nach der Regel von Test-HMIsLocal dieser PC. Kurzname gegen FQDN gilt nicht als gleich (die Domaene eines
# Kurznamens ist unbekannt).
function Test-HMSameComputer([string]$A, [string]$B, [string]$Local = $env:COMPUTERNAME) {
    return ((Get-HMComputerKey $A $Local) -eq (Get-HMComputerKey $B $Local))
}
# Schluessel eines Computernamens: '.' fuer diesen PC - dieselbe Regel wie Test-HMIsLocal in der Engine (leer, '.', localhost,
# 127.0.0.1, eigener Name, eigener Name mit beliebiger Domaene), damit Anzeige und Ausfuehrung uebereinstimmen; sonst Grossbuchstaben
function Get-HMComputerKey([string]$Name, [string]$Local = $env:COMPUTERNAME) {
    $c = "$Name".Trim().ToUpperInvariant()
    $l = "$Local".Trim().ToUpperInvariant()
    if (-not $c -or $c -in @('.', 'LOCALHOST', '127.0.0.1') -or ($l -and ($c -eq $l -or $c -like "$l.*"))) { return '.' }
    return $c
}
# Gedaechtnis "PC -> zuletzt gewaehlter Benutzer" (SID, Konto). Gilt beim Verbinden nur fuer denselben PC.
function Set-HMUserMemoryEntry([hashtable]$Memory, [string]$Computer, $Entry, [string]$Local = $env:COMPUTERNAME) {
    if ($null -eq $Memory -or -not "$Computer".Trim() -or -not $Entry -or -not ("$($Entry.SID)" -or "$($Entry.Account)")) { return }
    $Memory[(Get-HMComputerKey $Computer $Local)] = [pscustomobject]@{ SID = "$($Entry.SID)"; Account = "$($Entry.Account)"; NoProfile = [bool]$Entry.NoProfile }
}
# Taugt der Benutzer fuers Gedaechtnis? Profil aus der Liste (SID) oder vollstaendig eingetragenes Konto (DOM\name bzw. name@domaene)
function Test-HMMemorableProfile($P) {
    if (-not $P) { return $false }
    if ("$($P.SID)") { return $true }
    return ([bool]$P.NoProfile -and "$($P.Account)".Trim() -match '^[^\\\s]+\\[^\\\s]+$|^[^@\s]+@[^@\s]+$')
}
function Get-HMUserMemoryEntry([hashtable]$Memory, [string]$Computer, [string]$Local = $env:COMPUTERNAME) {
    if ($null -eq $Memory) { return $null }
    $k = Get-HMComputerKey $Computer $Local
    if ($Memory.ContainsKey($k)) { return $Memory[$k] }
    return $null
}
# Feld Computer gegen Ziel. Kind: Match | Differs | None (noch nie verbunden). Conn: Connected | Connecting | Failed | None
function Get-HMTargetState([string]$Field, $Target, [string]$Local = $env:COMPUTERNAME) {
    $f = "$Field".Trim(); if (-not $f) { $f = $Local }   # leeres Feld = dieser PC (wie bisher)
    $c = $(if ($Target) { "$($Target.Computer)".Trim() } else { '' })
    $kind = $(if (-not $c) { 'None' } elseif (Test-HMSameComputer $f $c $Local) { 'Match' } else { 'Differs' })
    $conn = $(if (-not $c) { 'None' } elseif ($Target.Connected) { 'Connected' } elseif ($Target.Connecting) { 'Connecting' } elseif ($Target.Chosen) { 'Chosen' } else { 'Failed' })
    return [pscustomobject]@{ Kind = $kind; Field = $f; Computer = $c; Conn = $conn }
}
# Dauerhafte Anzeige unter dem Feld Computer (wird von der Statuszeile nicht ueberschrieben)
function Get-HMTargetLabel($State) {
    $t = switch ("$($State.Conn)") {
        'Connected'  { "verbunden mit $($State.Computer)" }
        'Connecting' { "verbinde mit $($State.Computer) ..." }
        'Failed'     { "nicht verbunden: $($State.Computer) (Verbindung fehlgeschlagen, Benutzerliste leer)" }
        'Chosen'     { "gewaehlt: $($State.Computer) (nicht verbunden, Benutzerliste leer)" }
        default      { 'nicht verbunden' }
    }
    $col = switch ("$($State.Conn)") { 'Connected' { '#FFA6E3A1' } 'Connecting' { '#FFF9E2AF' } 'Failed' { '#FFFAB387' } 'Chosen' { '#FFF9E2AF' } default { '#FFA6ADC8' } }
    $tip = 'Auf diesen Computer und seine Benutzerliste wirken Backup, Restore und Werkzeuge.'
    if ("$($State.Kind)" -eq 'Differs') {
        # kurz halten (lange Namen, schmales Fenster): Namen vor dem ersten Punkt, wenn sie sich dann noch unterscheiden;
        # der ganze Satz mit den vollen Namen steht im Tooltip
        $sh = { param($n) if ("$n" -match '^\d{1,3}(\.\d{1,3}){3}$') { "$n" } else { ("$n" -split '\.')[0] } }
        $sf = & $sh $State.Field; $sc = & $sh $State.Computer
        if ($sf -ieq $sc) { $sf = $State.Field; $sc = $State.Computer }
        $base = switch ("$($State.Conn)") { 'Connected' { "verbunden mit $sc" } 'Connecting' { "verbinde mit $sc ..." } 'Failed' { "nicht verbunden: $sc (fehlgeschlagen)" } 'Chosen' { "gewaehlt: $sc (nicht verbunden)" } default { 'nicht verbunden' } }
        $t = "$base   |   im Feld: $sf (Enter = verbinden)"
        $tip = "Im Feld Computer steht $($State.Field), Ziel ist aber $($State.Computer). Enter oder Verbinden = mit $($State.Field) verbinden. Werkzeuge, die nur den PC brauchen, laufen auf $($State.Field); Backup, Restore und Werkzeuge mit Benutzer fragen nach.`n`n$tip"
        if ("$($State.Conn)" -ne 'Failed') { $col = '#FFF9E2AF' }
    }
    return [pscustomobject]@{ Text = $t; Color = $col; Tip = $tip }
}
# Rueckfrage, wenn ein Vorgang startet, waehrend im Feld ein anderer PC steht als das Ziel ($null = keine Rueckfrage noetig)
# Beide Varianten gleich belegt: Ja = auf dem Ziel ausfuehren, Nein = nichts tun (Standard). -RunningJob: Backup/Restore laeuft
function Get-HMTargetQuestion($State, [string]$Action, [string]$RunningJob = '', [switch]$FieldLocked) {
    if ("$($State.Kind)" -ne 'Differs') { return $null }
    $f = $State.Field; $c = $State.Computer
    $was = switch ("$($State.Conn)") {
        'Connected'  { "verbunden ist $c" }
        'Connecting' { "die Verbindung zu $c wird gerade aufgebaut" }
        default      { "gewaehlt ist $c (nicht verbunden)" }
    }
    # -FieldLocked: ein Vorgang laeuft, Feld und Verbinden sind gesperrt
    $hint = $(if ($RunningJob -and $FieldLocked) { "Waehrend '$RunningJob' laeuft, wird nicht neu verbunden. Fuer ${f}: Nein, nach dem Vorgang im Feld Enter oder Verbinden." }
        elseif ($RunningJob) { "Waehrend '$RunningJob' laeuft, schaltet HUMig nicht von selbst um. Fuer ${f}: Nein, dann im Feld Enter oder Verbinden." }
        elseif ($FieldLocked) { "Fuer ${f}: Nein, nach dem laufenden Vorgang im Feld Enter oder Verbinden." }
        else { "Fuer ${f}: Nein, dann im Feld Enter oder Verbinden." })
    return ("Im Feld Computer steht $f, $was.`n`n$Action wuerde auf $c laufen, nicht auf $f.`n`n" +
        "Ja = $Action auf $c ausfuehren (das Feld wird auf $c zurueckgesetzt)`n" +
        "Nein = nichts tun`n`n$hint")
}
# Laeuft ein Vorgang, der PC oder Profil belegt? Nur Backup und Restore (Groesse ermitteln, Pruefen, Vergleichen, App-Updates,
# Server-Backup usw. zaehlen nicht)
function Test-HMIsBackupRestoreJob([string]$Title) { return ("$Title" -in @('Backup', 'Restore')) }
# Art des Werkzeugs: User = braucht Benutzer/SID/Profilpfad des Ziels, Pc = braucht nur den PC, None = wirkt nicht auf den gewaehlten PC.
# Entscheidung bei abweichendem Feld: None/Match -> Run, Pc ohne Backup/Restore -> Switch (still auf den PC im Feld), sonst Ask
function Get-HMToolDecision([string]$Kind, $State, [bool]$BackupRestoreRunning) {
    if ($Kind -eq 'None' -or "$($State.Kind)" -ne 'Differs') { return 'Run' }
    if ($Kind -eq 'Pc' -and -not $BackupRestoreRunning) { return 'Switch' }
    return 'Ask'
}
# Rueckfrage fuer eingreifende Werkzeuge waehrend Backup oder Restore
function Get-HMBusyQuestion([string]$JobTitle, [string]$Tool) {
    return "Es laeuft gerade: $JobTitle.`n`n$Tool greift in den PC bzw. das Benutzerprofil ein und kann den laufenden Vorgang stoeren.`n`nTrotzdem ausfuehren?"
}
# Antwort eines Verbindens noch gueltig? Nur die Antwort des neuesten Verbindens zaehlt.
function Test-HMConnectCurrent([int]$Seq, [int]$Current) { return ($Seq -eq $Current) }
# Vorauswahl nach dem Verbinden (Index in $Profiles, -1 = keine).
# Gleicher PC wie vorher (z.B. nach dem Restore oder einem Profil-Werkzeug): bisherige Auswahl behalten - zuerst ueber die SID,
# sonst ueber das Konto (ein Konto ohne Profil hat nach dem Restore mit USMT eine SID). Sonst: lokal der eigene angemeldete
# Benutzer, dann ein angemeldeter, dann einer mit geladener Registry, dann der zuletzt verwendete.
# Kennzeichnet am anderen PC das Profil des Kontos, mit dem HUMig verbunden ist (Remote-Anmeldedaten bzw. eigenes Konto), wenn es
# dort nicht angemeldet ist: seine Registry hat nur die Verbindung von HUMig geladen (WinRM). ByConnection = $true heisst: nicht
# vorwaehlen, nicht "[aktiv]" anzeigen, kein Abmelden. Loaded bleibt fuer Backup und Restore unveraendert.
function Set-HMConnectionProfile($Profiles, [string]$Computer, $Credential, [string]$Sid = '') {
    if (Test-HMIsLocal $Computer) { return }
    $u = $(if ($Credential) { "$($Credential.UserName)" } else { "$env:USERDOMAIN\$env:USERNAME" })
    $short = "$Computer".Trim().Split('.')[0]
    $names = @("$u")
    if ($u -notmatch '\\' -and $u -notmatch '@') { $names += "$short\$u" }   # nur "Konto" = lokales Konto des Ziel-PCs
    if ($u -match '^\.\\(.+)$') { $names += "$short\$($Matches[1])" }      # ".\Konto"
    foreach ($p in @($Profiles | Where-Object { $_ })) {
        # zuerst ueber die SID (vom Ziel-PC gemeldet, wirkt auch bei IP, UPN und Microsoft-Konto), sonst ueber den Namen
        $hit = $(if ($Sid) { "$($p.SID)" -eq $Sid } else { $names -icontains "$($p.Account)" })
        $by = (-not $p.Interactive -and $p.Loaded -and $hit)
        $p | Add-Member -NotePropertyName ByConnection -NotePropertyValue ([bool]$by) -Force
    }
}
function Select-HMProfileIndex($Profiles, $Previous, [bool]$SamePc, [bool]$IsLocal, [string]$MySid) {
    $list = @($Profiles | Where-Object { $_ })
    if (-not $list.Count) { return -1 }
    if ($SamePc -and $Previous) {
        if ("$($Previous.SID)") { for ($i = 0; $i -lt $list.Count; $i++) { if ("$($list[$i].SID)" -eq "$($Previous.SID)") { return $i } } }
        $acc = "$($Previous.Account)".Trim()
        if ($acc) {
            for ($i = 0; $i -lt $list.Count; $i++) { if ("$($list[$i].Account)" -ieq $acc) { return $i } }
            if ($acc -notmatch '\\') { for ($i = 0; $i -lt $list.Count; $i++) { if ("$($list[$i].Account)".Split('\')[-1] -ieq $acc) { return $i } } }
        }
    }
    $sel = $null
    if ($IsLocal -and $MySid) { $sel = @($list | Where-Object { "$($_.SID)" -eq $MySid -and $_.Interactive })[0] }
    if (-not $sel) { $sel = @($list | Where-Object { $_.Interactive })[0] }
    if (-not $sel) { $sel = @($list | Where-Object { $_.Loaded -and -not $_.ByConnection })[0] }
    if (-not $sel) { $sel = @($list | Where-Object { -not $_.ByConnection } | Sort-Object { "$($_.LastUse)" } -Descending)[0] }
    if (-not $sel) { $sel = @($list | Sort-Object { "$($_.LastUse)" } -Descending)[0] }
    if (-not $sel) { return -1 }
    return [array]::IndexOf($list, $sel)
}
# Ist $Profile der bisher gewaehlte Benutzer? Gleiche Regeln wie Select-HMProfileIndex (SID, Konto, Konto ohne Domaene)
function Test-HMProfileKept($Candidate, $Previous) {
    if (-not $Candidate -or -not $Previous) { return $false }
    if ("$($Previous.SID)" -and "$($Candidate.SID)" -eq "$($Previous.SID)") { return $true }
    $acc = "$($Previous.Account)".Trim()
    if (-not $acc) { return $false }
    if ("$($Candidate.Account)" -ieq $acc) { return $true }
    return ($acc -notmatch '\\' -and "$($Candidate.Account)".Split('\')[-1] -ieq $acc)
}
# Liegt einer der Pfade A im oder ueber einem der Pfade B (oder ist gleich)? Rueckgabe: erster Treffer (Pfad aus A) oder $null
function Get-HMPathConflict([string[]]$A, [string[]]$B) {
    $n = { param($p) "$p".Trim().Replace('/', '\').TrimEnd('\').ToUpperInvariant() }
    # Schleifenvariablen nicht $a/$b nennen: PowerShell unterscheidet nicht nach Gross/klein, sie wuerden $A/$B ueberschreiben
    $listB = @($B | Where-Object { "$_".Trim() })
    foreach ($pa in @($A | Where-Object { "$_".Trim() })) {
        $x = & $n $pa
        foreach ($pb in $listB) {
            $y = & $n $pb
            if ($x -eq $y -or $x.StartsWith("$y\") -or $y.StartsWith("$x\")) { return $pa }
        }
    }
    return $null
}
# Backup-Pfade, die ein Vorgang benutzt (Backup: Ziel und weitergefuehrtes Backup; Restore, Pruefen, Vergleichen: Quelle)
function Get-HMCtxPaths($Ctx) {
    if (-not $Ctx) { return @() }
    $out = @()
    foreach ($k in @('BackupPath', 'ExistingBackup', 'CompareA', 'CompareB')) { try { if ("$($Ctx[$k])") { $out += "$($Ctx[$k])" } } catch { } }
    try { if ($Ctx['Backup'] -and "$($Ctx['Backup'].Path)") { $out += "$($Ctx['Backup'].Path)" } } catch { }
    return $out
}
function Get-HMDeleteWarning([string]$Name, [string]$JobTitle) {
    $use = switch ("$JobTitle") {
        'Backup' { 'das Backup schreibt hinein' }
        'Restore' { 'der Restore liest daraus' }
        'Backup pruefen' { 'die Pruefung liest daraus' }
        'Backups vergleichen' { 'der Vergleich liest daraus' }
        'Restore-Vorschau' { 'die Vorschau liest daraus' }
        default { 'der Vorgang arbeitet damit' }
    }
    return "ACHTUNG: Das Backup '$Name' wird gerade vom laufenden Vorgang '$JobTitle' benutzt ($use).`n`nLoeschen bricht den Vorgang nicht ab. Er laeuft mit fehlenden Dateien weiter und kann unvollstaendig oder mit Fehlern enden.`n`nTrotzdem jetzt loeschen?"
}
function Get-HMDeletingWarning([string]$Name, [string]$Action) {
    return "ACHTUNG: Das Backup '$Name' wird gerade geloescht.`n`n$Action wuerde damit arbeiten, waehrend Dateien verschwinden. Das Ergebnis waere unvollstaendig.`n`nTrotzdem starten?"
}
#endregion HMZiel
# PC -> zuletzt gewaehlter Benutzer (Get-HMUserMemoryEntry); gemerkt bei jeder Auswahl, solange der PC verbunden ist
$script:HMUserMemory = @{}
function Save-HMUserMemory {
    # gemerkt wird der WIRKSAME Benutzer (Listenauswahl oder vollstaendig eingetragenes Konto wie DOM\name) - nur zu festen
    # Zeitpunkten: Start von Backup, Restore oder einem Werkzeug mit Benutzer, vor dem Neuladen durch HUMig und vor stillem Umschalten.
    # Nicht bei Auswahlwechsel, Tastendruck oder automatischer Vorauswahl.
    if (-not ($script:Target -and "$($script:Target.Computer)")) { return }
    try { $p = Get-SelectedProfile } catch { return }
    if (Test-HMMemorableProfile $p) { Set-HMUserMemoryEntry $script:HMUserMemory "$($script:Target.Computer)" $p }
}

# Text im Feld Computer (nur fuer Verbinden, Anmeldedaten und die Anzeige - Ziel einer Aktion ist Get-TargetComputer)
function Get-HMFieldComputer {
    $c = "$($ui.cmbComputer.Text)".Trim()
    if (-not $c) { $c = $env:COMPUTERNAME }
    return $c
}
# Ziel aller Aktionen: der verbundene bzw. zuletzt gewaehlte PC (auch wenn das Verbinden scheiterte, z.B. fuer
# Wake-on-LAN, Fernwartung aktivieren, Netzwerktest). Vor dem ersten Verbinden: der Text im Feld.
function Get-TargetComputer {
    if ($script:Target -and "$($script:Target.Computer)") { return "$($script:Target.Computer)" }
    return (Get-HMFieldComputer)
}
# Beschriftung fuer Fenster, die das Ziel nur anzeigen (z.B. "Gewaehlter Computer: $(Get-HMTargetCaption)"): "PC01" bzw.
# "PC01, im Feld: PC02". Umgeschaltet wird erst beim Klick auf eine Aktion (Use-HMPcTarget).
function Get-HMTargetCaption {
    $st = Get-HMTargetState (Get-HMFieldComputer) $script:Target
    if ("$($st.Kind)" -eq 'Differs') { return "$($st.Computer), im Feld: $($st.Field)" }
    return (Get-TargetComputer)
}
function Update-HMTargetLabel {
    if (-not $ui.lblConnected) { return }
    if ($script:UserMode) { $ui.lblConnected.Text = "Benutzer-Modus: eigenes Profil auf $env:COMPUTERNAME"; $ui.lblConnected.Foreground = Get-ConsoleBrush '#FFA6ADC8'; return }
    $l = Get-HMTargetLabel (Get-HMTargetState (Get-HMFieldComputer) $script:Target)
    $ui.lblConnected.Text = $l.Text
    $ui.lblConnected.Foreground = Get-ConsoleBrush $l.Color
    $ui.lblConnected.ToolTip = $l.Tip
    if (Get-Command Update-HMToolHeads -ErrorAction SilentlyContinue) { Update-HMToolHeads }
}
# Vor jedem Vorgang: steht im Feld ein anderer PC als das Ziel, nachfragen statt still zu mischen. $true = Vorgang starten
# $script:HMTargetDeclined: $true, wenn der Anwender die Rueckfrage abgelehnt hat (fuer den Umzugs-Assistenten)
function Confirm-HMTarget([string]$Action) {
    $script:HMTargetDeclined = $false
    if ($script:UserMode) { return $true }
    $st = Get-HMTargetState (Get-HMFieldComputer) $script:Target
    # waehrend Backup/Restore wird nie neu verbunden (das Ziel wuerde mitten im Vorgang wechseln)
    $job = Get-HMBackupRestoreTitle
    $q = Get-HMTargetQuestion $st $Action $job -FieldLocked:([bool]$script:JobRunning)
    if (-not $q) { Save-HMUserMemory; return $true }
    if ("$((Show-HMDialogBox -Owner $script:Window -Text $q -Title 'Welcher Computer?' -Mode 'YesNo' -Icon 'Question' -Default 'No'))" -ne 'Yes') { $script:HMTargetDeclined = $true; return $false }
    $ui.cmbComputer.Text = $st.Computer; Update-HMTargetLabel; Out-Console "$Action auf $($st.Computer) (Feld Computer zurueckgesetzt)" 'Info'
    Save-HMUserMemory
    return $true
}
# Backup oder Restore laeuft - dazu gehoert die Phase "erst fehlende Programme installieren, dann Restore" ($script:RestoreAfterInstall,
# gesetzt in UI-Apps.ps1, auf jedem Ausgang zurueckgesetzt)
function Test-HMBackupRestoreRunning { return (([bool]$script:JobRunning -and (Test-HMIsBackupRestoreJob "$($script:JobTitle)")) -or [bool]$script:RestoreAfterInstall) }
function Get-HMBackupRestoreTitle {
    if ([bool]$script:JobRunning -and (Test-HMIsBackupRestoreJob "$($script:JobTitle)")) { return "$($script:JobTitle)" }
    if ($script:RestoreAfterInstall) { return 'Restore (vorher Programme installieren)' }
    return ''
}
# Benutzt ein laufender Vorgang (auch die Installationsphase vor dem Restore) einen der Pfade? Rueckgabe @{ Hit; Title } oder $null
function Get-HMUsedBackupConflict([string[]]$Paths) {
    if ($script:JobRunning) { $h = Get-HMPathConflict $Paths @(Get-HMCtxPaths $script:JobCtx); if ($h) { return @{ Hit = $h; Title = "$($script:JobTitle)" } } }
    if ($script:RestoreAfterInstall) { $h = Get-HMPathConflict $Paths @(Get-HMCtxPaths $script:RestoreAfterInstall); if ($h) { return @{ Hit = $h; Title = 'Restore' } } }
    return $null
}
# Werkzeug, das nur den PC braucht: still auf den PC im Feld umschalten (wie bisher lief es auf dem Feldtext). Der PC wird
# gewaehlt, ohne Benutzerliste - die Benutzer des bisherigen PCs werden verworfen, nichts kann sich mischen.
function Select-HMFieldTarget([string]$Action) {
    $f = Get-HMFieldComputer
    # gespeicherte Anmeldedaten dieses PCs verwenden, die eines anderen PCs nicht mitnehmen (wie beim Verbinden)
    Use-HMSavedCredForConnect $f
    Save-HMUserMemory   # beim Zurueckverbinden auf den bisherigen PC ist derselbe Benutzer wieder gewaehlt
    $script:ConnectSeq++
    $script:Target = @{ Computer = $f; Connected = $false; Connecting = $false; Chosen = $true; Seq = $script:ConnectSeq }
    $script:Profiles = @(); $ui.cmbUser.Items.Clear(); $ui.cmbUser.Text = ''; $ui.lblSid.Text = ''
    Set-ConnectStatus "Gewaehlt: $f (nicht verbunden)" '#FFF9E2AF'
    Update-HMTargetLabel
    try { Update-RestoreTargetLabel } catch { }
    Out-Console "$Action auf $f (gewaehlt, nicht verbunden - fuer Backup/Restore: Enter oder Verbinden)" 'Info'
}
# Laeuft gerade ein Vorgang, der dieses Backup benutzt, bzw. wird es gerade geloescht? Warnung mit Standard Nein. $true = weiter
function Confirm-HMBackupNotInUse([string[]]$Paths, [string]$Name) {
    $c = Get-HMUsedBackupConflict $Paths
    if (-not $c) { return $true }
    $ok = "$((Show-HMDialogBox -Owner $script:Window -Text (Get-HMDeleteWarning $Name $c.Title) -Title 'Backup wird benutzt' -Mode 'YesNo' -Icon 'Warning' -Default 'No'))" -eq 'Yes'
    if ($ok) { Out-Console "Backup '$Name' wird trotz laufendem Vorgang '$($c.Title)' geloescht (bestaetigt)." 'Warning' }
    return $ok
}
function Add-HMDeleting([string[]]$Paths) { foreach ($p in @($Paths)) { if ("$p") { $script:HMDeleting.Add("$p") } } }
function Remove-HMDeleting([string[]]$Paths) { foreach ($p in @($Paths)) { if ("$p") { [void]$script:HMDeleting.Remove("$p") } } }
function Format-ProfileEntry($p, [switch]$NoSize) {
    $s = $p.Folder
    if ($p.Account -and ($p.Account.Split('\')[-1] -ne $p.Folder)) { $s += "  ($($p.Account))" } elseif ($p.Account) { $s += "  ($($p.Account.Split('\')[0]))" }
    if ($p.Interactive) { $s += '  [angemeldet]' } elseif ($p.Loaded -and -not $p.ByConnection) { $s += '  [aktiv]' }
    if (-not $NoSize) { $h = Get-HMProfileSizeHint $p; if ($h) { $s += "  $([char]0x00B7) ~$(Format-HMSize $h.Bytes)" } }
    return $s
}
# Profilgroesse ohne zu messen: zuletzt gemessene Groesse (Groesse ermitteln) oder Groesse des neuesten brauchbaren Backups
function Get-HMProfileSizeHint($p) {
    if (-not $p -or -not $p.SID) { return $null }
    $c = Get-TargetComputer; if (Test-HMIsLocal $c) { $c = $env:COMPUTERNAME }
    $k = ("{0}|{1}" -f $c, $p.SID).ToUpperInvariant()
    if ($script:ProfileMeasured -and $script:ProfileMeasured.ContainsKey($k)) { return $script:ProfileMeasured[$k] }
    $short = ($c -split '\.')[0]
    $b = @(@($script:BackupInfos) | Where-Object { $_ -and "$($_.Sid)" -eq "$($p.SID)" -and ("$($_.Computer)" -split '\.')[0] -ieq $short -and "$($_.Status)" -in @('OK', 'Warning') -and [long]$_.SizeBytes -gt 0 } | Sort-Object { "$($_.Created)" } -Descending)[0]
    if ($b) { return [pscustomobject]@{ Bytes = [long]$b.SizeBytes; Source = "letztes Backup $("$($b.Created)".Substring(0, [Math]::Min(10, "$($b.Created)".Length)))" } }
    return $null
}
# Ampel: Profilgroesse gegen freien Platz am Backup-Ziel. Rueckgabe Text + Farbe (oder $null)
function Get-HMProfileSizeAmpel($p) {
    $h = Get-HMProfileSizeHint $p
    if (-not $h) { return $null }
    $free = Get-BackupFree
    $t = "Profil ~$(Format-HMSize $h.Bytes) ($($h.Source))"
    if ($free -lt 0) { return [pscustomobject]@{ Text = $t; Color = '' } }
    if ($h.Bytes -gt $free) { return [pscustomobject]@{ Text = "$t - passt NICHT aufs Backup-Ziel (frei $(Format-HMSize $free))"; Color = '#FFF38BA8' } }
    if ($h.Bytes -gt ($free * 0.8)) { return [pscustomobject]@{ Text = "$t - knapp (frei $(Format-HMSize $free))"; Color = '#FFFAB387' } }
    if ($h.Bytes -ge 20GB) { return [pscustomobject]@{ Text = "$t - grosses Profil"; Color = '#FFF9E2AF' } }
    return [pscustomobject]@{ Text = $t; Color = '' }
}
# Gewaehltes Profil (oder eingegebenes Konto ohne Profil)
function Get-SelectedProfile {
    $i = $ui.cmbUser.SelectedIndex
    $t = ("$($ui.cmbUser.Text)" -replace "\s+$([char]0x00B7)\s+~.*$", '').Trim()   # Groessen-Hinweis abschneiden
    if ($i -ge 0 -and $i -lt $script:Profiles.Count -and (Format-ProfileEntry $script:Profiles[$i] -NoSize) -eq $t) { return $script:Profiles[$i] }
    $hit = @($script:Profiles | Where-Object { $_.Folder -eq $t -or $_.Account -eq $t })
    if ($hit.Count) { return $hit[0] }
    if ($t) { return [pscustomobject]@{ SID = $null; LocalPath = $null; Folder = $t.Split('\')[-1]; Account = $t; Loaded = $false; LastUse = ''; NoProfile = $true } }
    return $null
}
function Update-SidLabel {
    $p = Get-SelectedProfile
    # Abmelden nur, wenn der gewaehlte Benutzer angemeldet ist (Desktop-Sitzung oder Registry geladen, z.B. getrennte Sitzung)
    if ($ui.btnUserLogoff) { $ui.btnUserLogoff.Visibility = $(if (-not $script:UserMode -and $p -and -not $p.NoProfile -and ($p.Interactive -or ($p.Loaded -and -not $p.ByConnection))) { 'Visible' } else { 'Collapsed' }) }
    if (Get-Command Update-HMToolHeads -ErrorAction SilentlyContinue) { Update-HMToolHeads }   # Ueberschriften im Reiter Werkzeuge
    if (-not $p) { $ui.lblSid.Text = ''; return }
    if ($p.NoProfile) { $ui.lblSid.Text = 'kein Profil an diesem PC (nur Restore mit USMT)'; $ui.lblSid.Foreground = Get-ConsoleBrush '#FFF9E2AF' }
    else {
        $ui.lblSid.Text = "$($p.LocalPath)$(if ($p.LastUse) { "   zuletzt $($p.LastUse)" })$(if ($p.Interactive) { '   (angemeldet)' } elseif ($p.Loaded -and $p.ByConnection) { '   (Registry geladen durch die Verbindung von HUMig)' } elseif ($p.Loaded) { '   (aktiv - Registry geladen, z.B. getrennte Sitzung)' })"
        $ui.lblSid.Foreground = Get-ConsoleBrush $(if ($p.Loaded) { '#FFF9E2AF' } else { '#FFA6ADC8' })
        $amp = $null; try { $amp = Get-HMProfileSizeAmpel $p } catch { }
        if ($amp) { $ui.lblSid.Text += "   |   $($amp.Text)"; if ($amp.Color) { $ui.lblSid.Foreground = Get-ConsoleBrush $amp.Color } }
    }
    $ui.lblSid.ToolTip = "Konto: $($p.Account)`nSID: $($p.SID)`nProfil: $($p.LocalPath)$(if ($p.LastUse) { "`nZuletzt verwendet: $($p.LastUse)" })`n`nKlick = SID kopieren"
    Update-RestoreTargetLabel
    Show-ModuleSizes
    Update-IncrementalInfo
    # feste Programm-Module: bei anderem PC/Benutzer neu pruefen (Hintergrund, nur bei geaendertem Schluessel)
    if (Get-Command Start-HMFixedDetect -ErrorAction SilentlyContinue) { try { Start-HMFixedDetect } catch { } }
}
$ui.lblSid.Add_MouseLeftButtonUp({ $p = Get-SelectedProfile; if ($p -and $p.SID) { [System.Windows.Clipboard]::SetText("$($p.SID)"); Out-Console "SID kopiert: $($p.SID)" 'Success' } })
$ui.cmbUser.Add_SelectionChanged({ $script:Window.Dispatcher.BeginInvoke([action]{ Update-SidLabel }) | Out-Null })
$ui.cmbUser.Add_KeyUp({ Update-SidLabel })

# Verbinden. -FromField: mit dem PC im Feld Computer (Verbinden, Enter, Lokal, Geraete-Dialog).
# Ohne Schalter: das bisherige Ziel neu laden (nach dem Restore, nach Profil-Werkzeugen, beim Start) - die Auswahl bleibt.
# -NoMemory: Neuverbinden nach der Abfrage der Anmeldedaten - die Benutzerliste ist dann leer, der gemerkte Benutzer bleibt
function Connect-Target([switch]$FromField, [switch]$NoMemory) {
    # Ergebnis des gerade beendeten Vorgangs (nur waehrend dessen OnFinished gesetzt) beim Verbinden vorn behalten
    $script:ConnectKeepStatus = $script:JobEndStatus
    $script:ConnectSeq++
    if ($script:UserMode) {
        # Benutzer-Modus: nur das eigene Profil auf diesem PC (keine Profil-Abfrage anderer Benutzer)
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $ui.cmbComputer.Text = $env:COMPUTERNAME; $script:RemoteCred = $null; $script:HMCredFor = ''
        $script:Profiles = @([pscustomobject]@{ SID = $id.User.Value; LocalPath = $env:USERPROFILE; Folder = (Split-Path $env:USERPROFILE -Leaf)
            Account = $id.Name; Loaded = $true; Interactive = $true; LastUse = (Get-Date).ToString('yyyy-MM-dd HH:mm') })
        $script:Target = @{ Computer = $env:COMPUTERNAME; Connected = $true; Connecting = $false; Seq = $script:ConnectSeq }
        $ui.cmbUser.Items.Clear(); [void]$ui.cmbUser.Items.Add((Format-ProfileEntry $script:Profiles[0])); $ui.cmbUser.SelectedIndex = 0
        Out-Console "Benutzer-Modus: $($id.Name) auf $env:COMPUTERNAME - vor dem Backup/Restore offene Programme (Outlook, Browser, Office) schliessen" 'Info'
        Set-ConnectStatus "Benutzer-Modus: $($id.Name)" '#FFA6E3A1'
        $script:ConnectKeepStatus = $null
        Update-HMTargetLabel
        Update-SidLabel
        Start-HMAppDetect
        return
    }
    $old = $script:Target
    $comp = $(if ($FromField -or -not $old -or -not "$($old.Computer)") { Get-HMFieldComputer } else { "$($old.Computer)" })
    # eigener Klick auf Verbinden (Feld, Enter, Lokal): die automatische Abfrage der Anmeldedaten darf wieder kommen
    if ($FromField -and $script:HMCredAsk) { $script:HMCredAsk.Remove("$comp".ToUpper()) }
    # HUMig laedt von sich aus neu (nach Restore, Profil-Werkzeugen, beim Start): wirksamen Benutzer vorher merken.
    # Verbinden aus dem Feld (Enter, Verbinden, Lokal) merkt nichts - dort gilt, was zuletzt gestartet wurde.
    if (-not $FromField -and -not $NoMemory) { Save-HMUserMemory }
    $same = [bool]($old -and (Test-HMSameComputer $comp "$($old.Computer)"))
    # anderer PC: gehaltene Verbindung zum bisherigen trennen
    if (-not $same) { Close-HMHeldShare }
    # gespeicherte Anmeldedaten fuer diesen PC (Anmeldeinformationsverwaltung) verwenden, fremde aus dem Speicher nicht mitnehmen
    Use-HMSavedCredForConnect $comp
    $seq = $script:ConnectSeq
    $script:Target = @{ Computer = $comp; Connected = $false; Connecting = $true; Seq = $seq }
    Set-ConnectStatus "Verbinde mit $comp ..." '#FFF9E2AF'
    Out-Console "Benutzerprofile von $comp laden ..." 'Info'
    $ui.cmbUser.Items.Clear(); $script:Profiles = @(); $ui.lblSid.Text = ''
    # anderer PC: ein eingetipptes Konto des bisherigen PCs nicht stehen lassen
    if (-not $same) { $ui.cmbUser.Text = '' }
    Update-HMTargetLabel
    try { Update-RestoreTargetLabel } catch { }
    Invoke-AsyncCommand -ScriptBlock {
        param($eng, $comp, $cred)
        . $eng
        $out = [ordered]@{ Profiles = @(); Laptop = $false; Error = $null; Smb = $null; WinRM = $null; ConnSid = '' }
        # unbekannter Name: DCOM meldete sonst "RPC-Server nicht verfuegbar" (fuehrte auf die Firewall statt auf das DNS)
        $dn = Get-HMNameError $comp
        if ($dn) { $out.Error = $dn; return [pscustomobject]$out }
        try { $out.Profiles = @(Get-HMUserProfiles -Computer $comp -Credential $cred) } catch { $out.Error = $_.Exception.Message }
        # Profile nicht lesbar: keine weiteren Anmeldeversuche (WinRM, C$) mit denselben Daten - bei einem falschen Kennwort
        # zaehlte sonst jeder Versuch als Fehlanmeldung (Kontosperre bei Domaenenkonten)
        if ($out.Error -and -not @($out.Profiles).Count) { return [pscustomobject]$out }
        try {
            $sb = { [bool](@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count) -or [bool](@((Get-CimInstance Win32_SystemEnclosure -ErrorAction SilentlyContinue).ChassisTypes | Where-Object { $_ -in 8, 9, 10, 14, 30, 31, 32 }).Count) }
            if (Test-HMIsLocal $comp) { $out.Laptop = & $sb }
            else {
                # zugleich die SID des Kontos, mit dem HUMig verbunden ist (Profil der eigenen Verbindung erkennen, Set-HMConnectionProfile)
                $sbr = [scriptblock]::Create("@{ Laptop = (& { $($sb.ToString()) }); Sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value }")
                $p = @{ ComputerName = $comp; ScriptBlock = $sbr; ErrorAction = 'Stop' }; if ($cred) { $p.Credential = $cred }
                try { $rr = Invoke-Command @p; $out.Laptop = [bool]$rr.Laptop; $out.ConnSid = "$($rr.Sid)"; $out.WinRM = $true } catch { $out.WinRM = $false }
                $out.Smb = Test-HMAdminShare $comp $cred
            }
        } catch { }
        [pscustomobject]$out
    } -ArgumentList @($script:Engine, $comp, (Get-HMCredFor $comp)) -TimeoutSec 90 -State @{ Comp = $comp; Seq = $seq; User = [bool]($FromField -or $NoMemory) } -OnComplete {
        param($r, $st)
        $comp = $st.Comp
        # inzwischen wird ein anderer PC verbunden (oder derselbe neu): diese Antwort ist veraltet und wird verworfen.
        # Statuszeile, Benutzerliste und $script:ConnectKeepStatus gehoeren dem neueren Verbinden.
        if (-not (Test-HMConnectCurrent $st.Seq $script:ConnectSeq)) { Out-Console "Antwort von $comp verworfen - inzwischen ist $(Get-TargetComputer) das Ziel" 'Info'; return }
        $script:Target.Connecting = $false
        if ($r -is [string]) { Out-Console "Verbindung zu ${comp}: $r" 'Error'; Set-ConnectStatus 'Fehler' '#FFF38BA8'; $script:ConnectKeepStatus = $null; Update-HMTargetLabel; return }
        if ($r.Error -and -not @($r.Profiles).Count) {
            Close-HMHeldShare
            Out-Console "Profile von $comp nicht lesbar: $(Format-RemoteError "$($r.Error)" -Remote:(-not (Test-HMIsLocal $comp)))" 'Error'; Set-ConnectStatus 'Fehler' '#FFF38BA8'; $script:ConnectKeepStatus = $null; Update-HMTargetLabel
            # Zugriff verweigert an einem anderen PC: wie der Explorer bei C$ nach Anmeldedaten fragen und gleich neu verbinden
            # (hoechstens 3 Mal hintereinander fuer denselben PC, Abbrechen beendet)
            if (Test-HMAskCredential $comp "$($r.Error)") {
                $script:HMCredAsk[$comp.ToUpper()] = 1 + [int]$script:HMCredAsk[$comp.ToUpper()]
                $c = Request-HMRemoteCred $comp (Get-HMCredPromptText $comp "$($r.Error)")
                # waehrend das Fenster offen war, kann ein anderes Verbinden oder ein Vorgang gestartet sein - dann nicht neu verbinden
                if ($c -and (Test-HMConnectCurrent $st.Seq $script:ConnectSeq) -and -not (Test-HMBackupRestoreRunning)) {
                    Close-HMHeldShare; $script:HMUserExplorerDone = @{}
                    $script:RemoteCred = $c; $script:HMCredFromStore = ''; $script:HMCredFor = "$comp".Trim().ToUpper()
                    Out-Console "Remote-Anmeldedaten: $($c.UserName) (nur diese Sitzung) - verbinde neu ..." 'Info'; Connect-Target -NoMemory
                } else { $script:HMCredSavePending = $null }   # Anmeldedaten verworfen (anderes Verbinden, laufender Vorgang): Speicher-Entscheidung gilt nicht mehr
            }
            return
        }
        if ($script:HMCredAsk) { $script:HMCredAsk.Remove($comp.ToUpper()) }
        # Verbindung mit den Anmeldedaten halten, damit auch Explorer und Ordnerdialoge (\\PC\C$) sie nutzen
        # nur wenn C$ eben erreichbar war (sonst wartete das Fenster auf den Verbindungs-Timeout, z.B. Port 445 gesperrt)
        if ($script:RemoteCred -and -not (Test-HMIsLocal $comp) -and $r.Smb) { $hs = Open-HMHeldShare $comp (Get-HMCredFor $comp); if ($hs) { Out-Console "   $hs" 'Warning' } } else { Close-HMHeldShare }
        # Benutzername (nie das Kennwort) fuer diesen PC merken, damit die naechste Abfrage ihn vorschlaegt
        if ($script:RemoteCred -and -not (Test-HMIsLocal $comp)) { Save-HMCredUser $comp "$($script:RemoteCred.UserName)" }
        Complete-HMCredSave $comp
        $script:Profiles = @($r.Profiles)
        # Profil des Kontos, mit dem HUMig selbst verbunden ist: dessen Registry ist nur durch diese Verbindung geladen
        Set-HMConnectionProfile $script:Profiles $comp (Get-HMCredFor $comp) "$($r.ConnSid)"
        foreach ($cp in @($script:Profiles | Where-Object { $_.ByConnection })) { Out-Console "   Registry von $($cp.Account) ist nur durch die Verbindung von HUMig geladen - gilt nicht als angemeldet" 'Info' }
        $script:Target.Connected = $true
        foreach ($p in $script:Profiles) { [void]$ui.cmbUser.Items.Add((Format-ProfileEntry $p)) }
        # Vorauswahl: fuer diesen PC gemerkter Benutzer (Gedaechtnis PC -> Benutzer); sonst lokal der Benutzer, der das Tool startet
        # (wenn angemeldet), sonst angemeldeter Benutzer, sonst Registry geladen, sonst zuletzt verwendet
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $prev = Get-HMUserMemoryEntry $script:HMUserMemory $comp
        $ix = Select-HMProfileIndex $script:Profiles $prev ([bool]$prev) (Test-HMIsLocal $comp) $me
        if ($ix -ge 0) { $ui.cmbUser.SelectedIndex = $ix }
        # gemerkter Benutzer statt der ueblichen Vorauswahl: sagen, warum
        if ($prev -and $ix -ge 0 -and (Test-HMProfileKept $script:Profiles[$ix] $prev) -and $ix -ne (Select-HMProfileIndex $script:Profiles $null $false (Test-HMIsLocal $comp) $me)) {
            Out-Console "Benutzer $($script:Profiles[$ix].Account) wie zuletzt an diesem PC gewaehlt" 'Info'
        }
        if ($prev -and "$($prev.Account)" -and $ix -ge 0 -and -not (Test-HMProfileKept $script:Profiles[$ix] $prev)) {
            if ($prev.NoProfile) { Out-Console "Konto $($prev.Account) hat an $comp noch kein Profil - Auswahl: $($script:Profiles[$ix].Account)" 'Warning' }
            else { Out-Console "Benutzer $($prev.Account) hat an $comp kein Profil mehr - Auswahl: $($script:Profiles[$ix].Account)" 'Warning' }
        }
        Out-Console "$($script:Profiles.Count) Benutzerprofile auf $comp" 'Success'
        if ($null -ne $r.WinRM) {
            Out-Console ("   Admin-Freigabe C`$: {0}   PowerShell-Remoting (WinRM): {1}" -f $(if ($r.Smb) { 'OK' } else { 'NICHT erreichbar' }), $(if ($r.WinRM) { 'OK' } else { 'NICHT erreichbar (Registry/USMT/Drucker/WLAN remote nicht moeglich) - Werkzeuge > Fernwartung aktivieren' })) $(if ($r.Smb -and $r.WinRM) { 'Success' } else { 'Warning' })
            Add-ComputerHistory $comp
        }
        if ($script:BackupChecks.ContainsKey('Wlan')) {
            $wm = @($script:Modules | Where-Object { $_.Id -eq 'Wlan' })[0]
            if ($wm.AutoOnLaptop) { $script:BackupChecks['Wlan'].IsChecked = [bool]$r.Laptop }
        }
        Set-ConnectStatus "Verbunden: $comp" '#FFA6E3A1'
        $script:ConnectKeepStatus = $null
        Update-HMTargetLabel
        Update-SidLabel
        # Programm-Katalog: installierte Programme erkennen, passende Module einblenden
        if ($null -eq $r.WinRM -or $r.WinRM) { Start-HMAppDetect }
        # Explorer: nach eigenem Klick auf Verbinden einmal je PC fragen, wie er an die Anmeldedaten kommt (nur angehoben, mit Anmeldedaten, nicht lokal)
        if (Test-HMAskExplorerAtConnect $st.User $comp) { try { [void](Request-HMExplorerAccess $comp) } catch { Out-Console "Explorer-Frage: $($_.Exception.Message)" 'Warning' } }
    }
}
$ui.btnConnect.Add_Click({ Connect-Target -FromField })
# Anmeldedaten fuer einen anderen PC abfragen (eigenes Fenster, auch unter PowerShell 7). Vorschlag: bisheriges Konto, sonst "PC\"
# Vorschlag: zuletzt an diesem PC verwendeter Benutzer (Config\remote_users.json, nur Namen), sonst "PC\", bei einer IP leer
function Get-HMCredUserHint([string]$Comp) {
    $k = "$Comp".Trim().ToUpper()
    if (-not $k) { return '' }
    $m = Read-HMCredUsers
    if ($m -and $m.PSObject.Properties[$k] -and "$($m.$k)") { return "$($m.$k)" }
    $ip = $null
    if ([System.Net.IPAddress]::TryParse($k, [ref]$ip)) { return '' }
    return ("$Comp".Trim().Split('.')[0] + '\')
}
function Read-HMCredUsers {
    $p = Join-Path $script:ConfigDir 'remote_users.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Save-HMCredUser([string]$Comp, [string]$User) {
    $k = "$Comp".Trim().ToUpper()
    if (-not $k -or -not "$User".Trim()) { return }
    $m = [ordered]@{}
    $old = Read-HMCredUsers
    if ($old) { foreach ($p in $old.PSObject.Properties) { $m[$p.Name] = "$($p.Value)" } }
    if ("$($m[$k])" -eq "$User") { return }
    $m[$k] = "$User"
    try { Write-JsonFile (Join-Path $script:ConfigDir 'remote_users.json') ([pscustomobject]$m) } catch { }
}
# Fragt Anmeldedaten ab, mit Haken "in der Anmeldeinformationsverwaltung speichern" (vorbelegt, wenn fuer diesen PC schon etwas gespeichert ist).
# Die Wahl merkt sich HUMig in $script:HMCredSavePending und setzt sie erst nach dem naechsten ERFOLGREICHEN Verbinden um (Complete-HMCredSave).
function Request-HMRemoteCred([string]$Comp, [string]$Text) {
    $k = "$Comp".Trim().ToUpper()
    $own = ''; try { $own = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name } catch { }
    $had = $false; try { $had = [bool](Read-HMSavedCred $k) } catch { }
    $saveText = "In der Anmeldeinformationsverwaltung von $own fuer $Comp speichern - HUMig fragt dann nicht mehr"
    $r = Show-HMCredentialBox -Owner $script:Window -Title "Anmeldedaten fuer $Comp" -Text $Text -UserName (Get-HMCredUserHint $Comp) -SaveText $saveText -SaveChecked $had
    if (-not $r) { return $null }
    if ($r -is [System.Management.Automation.PSCredential]) { $cred = $r; $sv = $had } else { $cred = $r.Credential; $sv = [bool]$r.Save }
    if (-not $cred) { return $null }
    $script:HMCredSavePending = @{ Comp = $k; Save = $sv; Cred = $cred }   # an das Anmeldedaten-Objekt gebunden: ersetzt etwas sie (AD-Anmeldung, anderer PC), wird nichts gespeichert
    return $cred
}
# Text der automatischen Abfrage nach einem Fehlschlag. Kamen die Anmeldedaten aus der Anmeldeinformationsverwaltung, sagt er das.
function Get-HMCredPromptText([string]$Comp, [string]$ErrorText) {
    $denied = ("$ErrorText" -match '(?i)Zugriff verweigert|Access is denied|0x80070005')
    $head = "$(if ($denied) { 'Zugriff' } else { 'Anmeldung' }) auf $Comp $(if ($denied) { 'verweigert' } else { 'abgelehnt (Benutzer oder Kennwort)' })"
    if ($script:RemoteCred -and $script:HMCredFromStore -and $script:HMCredFromStore -eq "$Comp".Trim().ToUpper()) {
        return "$head.`n`nDie gespeicherten Anmeldedaten fuer $Comp (Konto $($script:RemoteCred.UserName)) haben nicht funktioniert, vermutlich wurde das Kennwort geaendert.`n`nAnmeldedaten eines Administrators von $Comp eingeben. Mit gesetztem Haken ersetzen sie die gespeicherten, ohne Haken wird der gespeicherte Eintrag nach erfolgreicher Anmeldung geloescht. HUMig verwendet sie, bis es beendet wird."
    }
    return "$head$(if ($script:RemoteCred) { " (Konto $($script:RemoteCred.UserName))" } else { ' (mit deinem eigenen Konto)' }).`n`nAnmeldedaten eines Administrators von $Comp eingeben. HUMig verwendet sie, bis es beendet wird."
}
# Beim Verbinden: gespeicherte Anmeldedaten fuer diesen PC verwenden, wenn noch keine gesetzt sind (nie lokal, nie im Benutzer-Modus).
# Anmeldedaten, die aus dem Speicher fuer einen ANDEREN PC kamen, werden nicht weiterverwendet; eingetippte bleiben wie bisher.
$script:HMCredFromStore = ''
$script:HMCredSavePending = $null
# PC, fuer den die EINGETIPPTEN Anmeldedaten abgefragt wurden (leer = unbekannt, z.B. AD-Anmeldung): ein gespeicherter Eintrag des neuen PCs hat Vorrang
$script:HMCredFor = ''
function Use-HMSavedCredForConnect([string]$Comp) {
    $k = "$Comp".Trim().ToUpper()
    $canStore = [bool]($k -and -not $script:UserMode -and -not (Test-HMIsLocal $Comp))
    if (-not $script:RemoteCred) { $script:HMCredFromStore = ''; $script:HMCredFor = '' }
    elseif ($script:HMCredFromStore -and $script:HMCredFromStore -ne $k) { $script:RemoteCred = $null; $script:HMCredFromStore = ''; $script:HMCredFor = '' }
    elseif (-not $script:HMCredFromStore -and "$($script:HMCredFor)" -and "$($script:HMCredFor)" -ne $k -and $canStore) {
        # eingetippte Anmeldedaten gehoeren zu einem anderen PC: gibt es fuer diesen PC einen gespeicherten Eintrag, gilt er; sonst bleiben sie wie bisher
        $sc = $null; try { $sc = Read-HMSavedCred $k } catch { }
        if ($sc) {
            Out-Console "Gespeicherte Anmeldedaten fuer $k (Konto $($sc.UserName)) haben Vorrang vor den eingegebenen fuer $($script:HMCredFor)" 'Info'
            $script:RemoteCred = $sc; $script:HMCredFromStore = $k; $script:HMCredFor = ''
            $script:HMCredSavePending = $null
            return
        }
    }
    # Speicher-Entscheidung gehoert zu den Anmeldedaten, bei denen sie gewaehlt wurde: sind sie ersetzt oder weg, verfaellt sie
    if ($script:HMCredSavePending -and -not [object]::ReferenceEquals($script:HMCredSavePending.Cred, $script:RemoteCred)) { $script:HMCredSavePending = $null }
    if ($script:RemoteCred -or -not $canStore) { return }
    $c = $null; try { $c = Read-HMSavedCred $k } catch { }
    if ($c) {
        $script:RemoteCred = $c; $script:HMCredFromStore = $k
        Out-Console "Anmeldedaten fuer $k aus der Anmeldeinformationsverwaltung (Konto $($c.UserName))" 'Info'
    }
}
# Text nach Abbrechen im Fenster der Anmeldedaten (Rechtsklick auf Verbinden): gibt es einen gespeicherten Eintrag fuer den PC, wird er beim naechsten Verbinden wieder verwendet
function Get-HMCredCancelText([string]$Comp) {
    $has = $false; try { $has = [bool](Read-HMSavedCred "$Comp".Trim().ToUpper()) } catch { }
    if ($has) { return "Remote-Anmeldedaten entfernt - beim naechsten Verbinden mit $Comp werden die gespeicherten Anmeldedaten verwendet" }
    return 'Remote-Anmeldedaten entfernt - eigene Anmeldung wird verwendet'
}
# Nach erfolgreichem Verbinden: die beim Abfragen gewaehlte Speicher-Entscheidung umsetzen (nie nach einem Fehlschlag)
function Complete-HMCredSave([string]$Comp) {
    $p = $script:HMCredSavePending
    if (-not $p) { return }
    $k = "$Comp".Trim().ToUpper()
    if ("$($p.Comp)" -ne $k) { return }
    $script:HMCredSavePending = $null
    if ((Test-HMIsLocal $Comp) -or -not $script:RemoteCred) { return }
    # nur die Anmeldedaten speichern, die beim Abfragen eingegeben wurden (nicht AD-Anmeldedaten oder Eintraege eines anderen PCs)
    if (-not [object]::ReferenceEquals($p.Cred, $script:RemoteCred)) { return }
    if ($p.Save) {
        if ($script:HMCredFromStore -eq $k) { return }
        $err = "$(Save-HMSavedCred $k $script:RemoteCred)"
        if ($err) { Out-Console "Anmeldedaten fuer $k konnten nicht gespeichert werden: $err" 'Warning' }
        else {
            # ab jetzt gelten sie wie gespeicherte: nur fuer diesen PC (sonst ginge das Kennwort in dieser Sitzung an andere PCs)
            $script:HMCredFromStore = $k
            Out-Console "Anmeldedaten fuer $k gespeichert (Konto $($script:RemoteCred.UserName)) - HUMig fragt dafuer nicht mehr" 'Success'
        }
    } else {
        $had = $null; try { $had = Read-HMSavedCred $k } catch { }
        if ($had) {
            if (Remove-HMSavedCred $k) { Out-Console "Gespeicherte Anmeldedaten fuer $k entfernt" 'Info' }
            else { Out-Console "Gespeicherte Anmeldedaten fuer $k konnten nicht entfernt werden" 'Warning' }
        }
    }
}
# Nach Anmeldedaten fragen? Nur an einem anderen PC, nur bei "Zugriff verweigert", hoechstens 3 Mal hintereinander je PC
$script:HMCredAsk = @{}
function Test-HMAskCredential([string]$Comp, [string]$ErrorText) {
    if (-not "$Comp" -or (Test-HMIsLocal $Comp) -or $script:UserMode) { return $false }
    if ("$ErrorText" -notmatch '(?i)Zugriff verweigert|Access is denied|0x80070005|UserName.*Format|user ?name.*format|Benutzername oder (das )?Kennwort ist falsch|user name or password is incorrect|0x8007052E|0x80070523|Format f.r einen Kontennamen|format for an account name') { return $false }
    return ([int]$script:HMCredAsk["$Comp".ToUpper()] -lt 3)
}
$ui.btnConnect.Add_MouseRightButtonUp({
    $c = Request-HMRemoteCred (Get-HMFieldComputer) "Anmeldedaten fuer $(Get-HMFieldComputer). HUMig verwendet sie, bis es beendet wird.`n`nAbbrechen = eigene Anmeldung verwenden."
    # andere Anmeldedaten: die mit den alten gehaltene Verbindung trennen (sonst liefe SMB weiter mit dem alten Konto)
    Close-HMHeldShare; $script:HMUserExplorerDone = @{}
    $script:RemoteCred = $c; $script:HMCredFromStore = ''; $script:HMCredFor = $(if ($c) { "$(Get-HMFieldComputer)".Trim().ToUpper() } else { '' })
    # Abbrechen: auch eine fruehere Wahl "speichern" bzw. "nicht mehr speichern" gilt nicht mehr
    if (-not $c) { $script:HMCredSavePending = $null }
    Out-Console $(if ($c) { "Remote-Anmeldedaten: $($c.UserName) (nur diese Sitzung$(if ($script:HMCredSavePending) { ', Speichern nach dem naechsten erfolgreichen Verbinden' }))" } else { $(Get-HMCredCancelText (Get-HMFieldComputer)) }) 'Info'
})
$ui.btnLocal.Add_Click({ $ui.cmbComputer.Text = $env:COMPUTERNAME; $script:RemoteCred = $null; $script:HMCredFromStore = ''; $script:HMCredFor = ''; Connect-Target -FromField })
$ui.cmbComputer.Add_KeyDown({ if ($_.Key -eq 'Return') { Connect-Target -FromField } })
# Anzeige "verbunden mit" sofort nachziehen, wenn sich der Text im Feld aendert (Tippen oder Auswahl aus der Liste)
$ui.cmbComputer.AddHandler([System.Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent, [System.Windows.Controls.TextChangedEventHandler]{ Update-HMTargetLabel })
$ui.cmbComputer.Add_SelectionChanged({ $script:Window.Dispatcher.BeginInvoke([action]{ Update-HMTargetLabel }) | Out-Null })
$ui.btnADDevices.Add_Click({ Show-HMMultiDialog })

# ============================================================================
# LANGE JOBS (Backup, Restore, Groesse)
# ============================================================================
function Set-JobUi([bool]$Running) {
    $script:JobRunning = $Running
    # Live-Anzeige (Durchsatz, CPU, RAM) in Backup/Restore
    try { if ($Running) { Start-HMMonitor } else { Stop-HMMonitor } } catch { }
    foreach ($b in @($ui.btnBackup, $ui.btnRestore, $ui.btnProfileSize, $ui.btnConnect, $ui.btnLocal, $ui.btnDeleteBackup, $ui.btnCleanupBackups, $ui.btnEmptyDeleted, $ui.btnUpdate, $ui.btnPrecheck)) { $b.IsEnabled = -not $Running }
    # waehrend des Mehrfach-Loeschens bleiben Loeschen und Alte loeschen gesperrt, auch wenn ein anderer Vorgang endet (B48)
    if ($script:MultiDelBusy) { foreach ($b in @($ui.btnDeleteBackup, $ui.btnCleanupBackups)) { if ($b) { $b.IsEnabled = $false } } }
    $ui.cmbComputer.IsEnabled = -not $Running -and -not $script:UserMode
    $ui.cmbUser.IsEnabled = -not $Running -and -not $script:UserMode
    foreach ($b in @($script:SbButtons)) { if ($b) { $b.IsEnabled = -not $Running } }
    foreach ($b in @($script:AuButtons)) { if ($b) { $b.IsEnabled = -not $Running } }
    # Start und Abbrechen teilen sich je Reiter eine Zelle: im Lauf ist der Startknopf unsichtbar (behaelt seinen Platz)
    # und Abbrechen liegt an seiner Stelle, im Leerlauf ist Abbrechen ausgeblendet. Es laeuft immer nur ein Vorgang, und
    # jeder Abbrechen-Knopf bricht ihn ab (wie bisher) - deshalb steht Abbrechen in jedem Reiter, mit dem Namen des Vorgangs.
    foreach ($pair in @(@($ui.btnBackup, $ui.btnCancel), @($ui.btnRestore, $ui.btnCancelRestore), @($ui.btnSbBackup, $ui.btnSbCancel), @($ui.btnAuUpdateSel, $ui.btnAuCancel))) {
        $startBtn = $pair[0]; $cancelBtn = $pair[1]
        if (-not $cancelBtn) { continue }
        if ($null -eq $cancelBtn.Tag) { $cancelBtn.Tag = @{ Text = $cancelBtn.Content; Tip = $cancelBtn.ToolTip } }   # Text und Tooltip aus dem XAML
        if ($Running) {
            $jt = "$($script:JobTitle)".Trim()
            $tb = New-Object System.Windows.Controls.TextBlock
            $tb.Text = $(if ($jt) { "Abbrechen: $jt" } else { "$($cancelBtn.Tag.Text)" }); $tb.TextTrimming = 'CharacterEllipsis'
            $cancelBtn.Content = $tb
            # Tooltip: der laufende Vorgang; gehoert er zu diesem Reiter, dazu der Hinweis aus dem XAML (z.B. "nach dem laufenden Programm")
            # Vergleich ueber die Objekt-Identitaet (switch wuerde die Knoepfe als Text vergleichen, dann traefen mehrere Zweige zu)
            $own = '^$'
            if ([object]::ReferenceEquals($cancelBtn, $ui.btnCancel)) { $own = '^Backup$' } elseif ([object]::ReferenceEquals($cancelBtn, $ui.btnCancelRestore)) { $own = '^Restore$' } elseif ([object]::ReferenceEquals($cancelBtn, $ui.btnSbCancel)) { $own = '^(Server-Backup|VM-Export)$' } elseif ([object]::ReferenceEquals($cancelBtn, $ui.btnAuCancel)) { $own = '^App-Updates' }
            $cancelBtn.ToolTip = $(if (-not $jt) { $cancelBtn.Tag.Tip } elseif ($jt -match $own) { "Laufenden Vorgang '$jt' abbrechen, wirkt aus jedem Reiter.`n$($cancelBtn.Tag.Tip)" } else { "Laufenden Vorgang '$jt' abbrechen (mit Rueckfrage), wirkt aus jedem Reiter." })
            # die Breite begrenzt das XAML (MaxWidth = Breite des Startknopfs), langer Text wird mit ... gekuerzt
        } else {
            $cancelBtn.Content = $cancelBtn.Tag.Text; $cancelBtn.ToolTip = $cancelBtn.Tag.Tip
        }
        $cancelBtn.IsEnabled = $Running
        $cancelBtn.Visibility = $(if ($Running) { 'Visible' } else { 'Collapsed' })
        if ($startBtn) { $startBtn.Visibility = $(if ($Running) { 'Hidden' } else { 'Visible' }) }
    }
    # mehrere Backups markiert: Restore/Geloeschte leeren bleiben gesperrt
    if (-not $Running -and (Get-Command Update-HMBackupMultiUi -ErrorAction SilentlyContinue)) { try { Update-HMBackupMultiUi } catch { } }
}
function Start-EngineJob {
    param([string]$Command, [hashtable]$Ctx, [string]$Title, [scriptblock]$OnFinished, [string[]]$ScriptFiles = @())
    if (-not @($ScriptFiles).Count) { $ScriptFiles = @($script:Engine, $script:EngineQuality) }
    # Backup, das gerade geloescht wird: nicht still damit arbeiten (Warnung, Standard Nein)
    $hit = Get-HMPathConflict @(Get-HMCtxPaths $Ctx) @($script:HMDeleting)
    if ($hit) {
        $go = "$((Show-HMDialogBox -Owner $script:Window -Text (Get-HMDeletingWarning (Split-Path $hit -Leaf) $Title) -Title 'Backup wird geloescht' -Mode 'YesNo' -Icon 'Warning' -Default 'No'))" -eq 'Yes'
        if (-not $go) { Out-Console "$Title nicht gestartet - das Backup wird gerade geloescht." 'Warning'; return }
        Out-Console "$Title startet trotz laufender Loeschung von $(Split-Path $hit -Leaf) (bestaetigt)." 'Warning'
    }
    $job = New-JobState
    $script:CurrentJob = $job
    $script:JobCtx = $Ctx
    $script:JobTitle = $Title   # vor Set-JobUi: die Abbrechen-Knoepfe nennen den Vorgang
    Set-JobUi $true
    $ui.pbMain.Value = 0
    Set-Status "$Title ..." '#FFF9E2AF'
    $script:JobOnFinished = $OnFinished
    $script:JobReport = $null   # Bericht des Vorgangs (fuer den Verlauf am Handy) - setzt OnFinished bei Bedarf
    try {
    Start-LongJob -ScriptFiles $ScriptFiles -Command $Command -Ctx $Ctx -Job $job -OnTick {
        param($j)
        $n = 0
        while ($j.Log.Count -gt 0 -and $n -lt 200) { $e = $j.Log.Dequeue(); Out-Console $e.Msg $e.Lvl; $n++ }
        $ui.pbMain.Value = [Math]::Min(100, [int]$j.Progress)
        Set-HMTaskbarProgress ([double]$j.Progress / 100) 'Normal'
        if ($j.Status) { $ui.lblStatus.Text = "$($script:JobTitle) - $($j.Status)" }
        $ui.lblElapsed.Text = ((Get-Date) - $j.Started).ToString('hh\:mm\:ss')
    } -OnDone {
        param($j)
        $j.Ended = Get-Date   # Ende des Vorgangs (Dialoge in OnFinished zaehlen nicht zur Dauer)
        Set-JobUi $false
        $script:CurrentJob = $null
        $script:JobCtx = $null
        $ttl = $script:JobTitle
        # Ergebnis einmal bestimmen - Statuszeile, Farbe, Fortschritt, Hinweis und Handy zeigen dasselbe
        $res = $j.Result
        $rs = if ($j.Cancel) { 'Cancelled' } elseif ($j.Error) { 'Error' } elseif ($res -and $res.Status) { "$($res.Status)" } else { 'OK' }
        $kind = switch ($rs) { 'OK' { 'Info' } 'Created' { 'Info' } 'Warning' { 'Warning' } 'NoCatalog' { 'Warning' } default { 'Error' } }
        $stTxt = switch ($rs) { 'OK' { 'erfolgreich' } 'Created' { 'erstellt' } 'NoCatalog' { 'ohne Katalog - nur Kurzpruefung' } 'Warning' { 'mit Warnungen' } 'NoSpace' { 'nicht gestartet - zu wenig Platz' } 'Cancelled' { 'abgebrochen' } default { 'mit Fehlern' } }
        # gruen nur bei Erfolg, Hinweisfarbe bei Warnung, rot bei Fehler, zu wenig Platz und Abbruch
        $stCol = switch ($kind) { 'Info' { '#FFA6E3A1' } 'Warning' { '#FFF9E2AF' } default { '#FFF38BA8' } }
        Set-Status "$ttl $stTxt" $stCol
        # Endzustand: Balken voll bei durchgelaufenem Vorgang, leer bei Abbruch/nicht gestartet; Laufzeit = Dauer des Vorgangs
        $ui.pbMain.Value = $(if ($rs -in @('Cancelled', 'NoSpace')) { 0 } else { 100 })
        $ui.lblElapsed.Text = ($j.Ended - $j.Started).ToString('hh\:mm\:ss')
        Set-HMTaskbarProgress 0 'None'
        # verbindet OnFinished neu (Restore), bleibt das Ergebnis vorn in der Statuszeile (Set-ConnectStatus)
        $script:JobEndStatus = @{ Text = "$ttl $stTxt"; Color = $stCol }
        try { if ($script:JobOnFinished) { & $script:JobOnFinished $j } } finally { $script:JobEndStatus = $null }
        # Benachrichtigung (Ton, Windows-Hinweis, Taskleiste blinkt) - bei laengeren Vorgaengen oder wenn das Fenster nicht aktiv ist
        $det = "Dauer $(Format-HMDuration ($j.Ended - $j.Started))"
        if ($res -and $res.SizeBytes) { $det = "$(Format-HMSize ([long]$res.SizeBytes)), $det" } elseif ($res -and $res.Total) { $det = "$(Format-HMSize ([long]$res.Total)), $det" }
        $long = ($j.Ended - $j.Started).TotalSeconds -gt 20
        if ($rs -eq 'NoSpace') { }
        elseif ($long -or -not $script:Window.IsActive) { Show-HMNotification "HUMig - $ttl $stTxt" $det $kind }
        elseif ($rs -eq 'OK') { [System.Media.SystemSounds]::Asterisk.Play() }
        # Handy-Fernbedienung: letzter Vorgang
        $script:HMRemoteLast = @{ Title = $ttl; Result = $stTxt; Time = (Get-Date).ToString('dd.MM. HH:mm') }
        # Verlauf fuer das Handy (letzte 10 Vorgaenge, mit Bericht)
        if ($long -or $rs -ne 'OK') { try { Add-HMRemoteHistory $j $ttl $stTxt $rs $res } catch { } }
        # Push-Meldung ans Handy (nur bei laengeren Vorgaengen, nur wenn dort eingeschaltet)
        if ($long -and $script:HMRemote) {
            try {
                $pb = [long]0
                try { if ($res -and $res.SizeBytes) { $pb = [long]$res.SizeBytes } elseif ($res -and $res.Total) { $pb = [long]$res.Total } elseif ($j.DoneBytes) { $pb = [long]$j.DoneBytes } } catch { }
                Send-HMRemotePush -Text (New-HMRemotePushText $ttl $stTxt ($j.Ended - $j.Started).TotalSeconds $pb)
            } catch { }
        }
    }
    } catch {
        # Start gescheitert: Oberflaeche nicht gesperrt lassen ("Vorgang laeuft" zuruecksetzen)
        $err = $_.Exception.Message
        Set-JobUi $false
        $script:CurrentJob = $null; $script:JobCtx = $null
        Set-Status "$Title nicht gestartet" '#FFF38BA8'
        Out-Console "$Title konnte nicht gestartet werden: $err" 'Error'
        # OnFinished wie bei einem abgebrochenen Vorgang aufrufen, damit Folgeaktionen sauber enden
        # (z.B. Installation vor dem Restore: Merkmal zurueck, Restore wird nicht gestartet)
        $job.Cancel = $true; $job.Error = "$err"; $job.Ended = Get-Date
        # Statuszeile "... nicht gestartet" bleibt vorn, auch wenn OnFinished neu verbindet (Set-ConnectStatus)
        $script:JobEndStatus = @{ Text = "$Title nicht gestartet"; Color = '#FFF38BA8' }
        if ($OnFinished) { try { & $OnFinished $job } catch { Out-Console "${Title}: $($_.Exception.Message)" 'Error' } finally { $script:JobEndStatus = $null } } else { $script:JobEndStatus = $null }
    }
}
# Laufenden Vorgang abbrechen. -Confirmed: ohne Rueckfrage (z.B. am Handy schon bestaetigt)
function Invoke-HMJobCancel([switch]$Confirmed) {
    if ($script:CurrentJob -and ($Confirmed -or (Confirm-Action "Laufenden Vorgang ($($script:JobTitle)) abbrechen? Bereits kopierte Daten bleiben erhalten."))) {
        $script:CurrentJob.Cancel = $true
        Stop-HMJobProcess $script:CurrentJob
        Out-Console 'Abbruch angefordert ...' 'Warning'
        # haengt Robocopy trotzdem (z.B. wartet Windows auf einen Cloud-Download), nach 15 s erneut beenden und Hinweis geben
        $script:CancelJob = $script:CurrentJob
        $t = New-Object System.Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromSeconds(15)
        $t.Add_Tick({
            param($src)
            $src.Stop()
            $j = $script:CancelJob
            if ($j -and $script:CurrentJob -eq $j) {
                Stop-HMJobProcess $j
                Out-Console 'Vorgang reagiert noch nicht: Windows wartet evtl. auf einen Cloud-Download - in der Windows-Meldung "Automatische Dateidownloads" auf "Download abbrechen" klicken. Robocopy wurde erneut beendet.' 'Warning'
            }
        })
        $t.Start()
    }
}
$cancelAction = { Invoke-HMJobCancel }
# Robocopy-Prozess samt Unterprozessen hart beenden (taskkill /T /F), auch wenn Kill() nicht greift
function Stop-HMJobProcess($Job) {
    $p = $null
    try { $p = $Job.Process } catch { }
    if (-not $p) { return }
    try { if (-not $p.HasExited) { $p.Kill() } } catch { }
    try { if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } } catch { }
}
$ui.btnCancel.Add_Click($cancelAction)
$ui.btnCancelRestore.Add_Click($cancelAction)

function Get-BackupOptions {
    return @{
        ExtraFolders = @($ui.lstExtra.Items | ForEach-Object { "$_" })
        MinimalProfileExceptions = [bool]$ui.chkMinProfileExc.IsChecked
        NoProfileFileExceptions  = [bool]$ui.chkNoProfileFileExc.IsChecked
        MinimalSystemExceptions  = [bool]$ui.chkMinSystemExc.IsChecked
        NoSystemFileExceptions   = [bool]$ui.chkNoSystemFileExc.IsChecked
        ExcludePaths             = @($ui.lstExclude.Items | ForEach-Object { "$_" })
        OneDriveLocal            = [bool]$ui.chkOneDriveLocal.IsChecked
        SkipSpaceCheck           = -not [bool]$ui.chkSpaceCheck.IsChecked
        Verify                   = [bool]$ui.chkVerify.IsChecked
        RestoreOneDrive          = [bool]$ui.chkRestoreOneDrive.IsChecked
        Catalog                  = [bool]$ui.chkCatalog.IsChecked
        KeepNewer                = [bool]$ui.chkKeepNewer.IsChecked
        VerifySamples            = $(if ($script:Settings.Backup -and $script:Settings.Backup.VerifySamples) { [int]$script:Settings.Backup.VerifySamples } else { 30 })
    }
}
function New-BaseCtx {
    $p = Get-SelectedProfile
    return @{
        ToolVersion = $script:Version; ToolRoot = $script:AppRoot; Computer = (Get-TargetComputer); Credential = (Get-HMCredFor (Get-TargetComputer)); UserMode = [bool]$script:UserMode
        UserSid = $p.SID; ProfilePath = $p.LocalPath; UserFolder = $p.Folder; Account = $p.Account
        Settings = $script:Settings; Exceptions = $script:Exceptions; Threads = [int]$ui.cmbThreads.SelectedItem
        BackupRoot = (Get-BackupRoot); Options = (Get-BackupOptions); AppCatalog = @($script:AppCatalog)
    }
}

# ============================================================================
# BACKUP
# ============================================================================
$ui.btnBackup.Add_Click({
    if (-not (Confirm-HMTarget 'Backup')) { return }
    $p = Get-SelectedProfile
    if (-not $p -or $p.NoProfile) { Out-Console 'Bitte zuerst einen Benutzer mit Profil waehlen (Verbinden).' 'Warning'; return }
    $mods = @(Get-BackupModules)
    if (-not $mods.Count) { Out-Console 'Keine Module gewaehlt.' 'Warning'; Write-ModuleDiag $script:BackupChecks; return }
    if (@($mods | Where-Object { $_.Id -eq 'ExtraFolders' }).Count -and -not $ui.lstExtra.Items.Count) { Out-Console "Modul 'Zusaetzliche Ordner' gewaehlt, aber kein Ordner eingetragen." 'Warning' }
    $blk = Get-HMBackupRootBlock -Create
    if ($blk) { Out-Console $blk 'Error'; return }
    $root = Get-BackupRoot
    $ctx = New-BaseCtx
    $name = '{0}_{1}_{2}' -f (Get-Date -Format 'yyyy-MM-dd_HHmm'), (ConvertTo-HMSafeName $ctx.Computer), (ConvertTo-HMSafeName $p.Folder)
    $ctx.BackupPath = [System.IO.Path]::Combine($root, $name)   # reiner Text (Join-Path prueft das Laufwerk und kann bei fehlendem Laufwerk nichts liefern)
    if (-not "$($ctx.BackupPath)".Trim()) { Out-Console 'Backup nicht gestartet: Backup-Ziel ist leer - bitte einen Backup-Ordner waehlen.' 'Error'; return }
    if ($p.Loaded) {
        if (-not $p.ByConnection -and -not (Confirm-Action "$($p.Folder) ist an $($ctx.Computer) angemeldet.`n`nGeoeffnete Dateien (Outlook-PST, Browser-Profile ...) koennen nicht gesichert werden - bitte Programme schliessen oder Benutzer abmelden.`n`nTrotzdem starten?")) { return }
    }
    if (@($mods | Where-Object { $_.Id -eq 'Usmt' }).Count -and -not $isAdmin) { Out-Console 'USMT braucht Administratorrechte - Modul wird fehlschlagen.' 'Warning' }
    $ctx.Modules = $mods
    # Inkrementell: vorhandenes Backup dieses PCs/Benutzers weiterfuehren
    if ($ui.chkIncremental.IsChecked) {
        $prev = Find-PreviousBackup
        if ($prev) { $ctx.ExistingBackup = $prev.Path }
    }
    # Platz: ohne Pruefung im Engine wenigstens die gemessenen Werte vergleichen
    if (-not $ui.chkSpaceCheck.IsChecked -and (Test-SizeCacheValid)) {
        $sum = [long]0; foreach ($m in $mods) { $v = [long]$script:SizeCache.Modules[$m.Id]; if ($v -gt 0) { $sum += $v } }
        $free = Get-BackupFree
        if ($free -ge 0 -and $sum -gt $free -and -not (Confirm-Action "Die gemessene Auswahl ($(Format-HMSize $sum)) ist groesser als der freie Platz ($(Format-HMSize $free)).`n`nTrotzdem starten?")) { return }
    }
    if ((Test-BackupDriveUnencrypted) -and $script:Settings.Backup.WarnUnencryptedUsb -ne $false) {
        Out-Console 'Hinweis: Das Backup-Laufwerk (USB) ist NICHT verschluesselt - Benutzerdaten sind bei Verlust lesbar. Knopf "Verschluesseln ..." neben dem Backup-Ordner.' 'Warning'
    }
    Out-Separator
    # Katalog-Programme, die vorher geschlossen werden sollen: Sammelabfrage, danach Start-BackupJob
    Invoke-HMProcCheck -Ctx $ctx -Kind 'Backup'
})
function Start-BackupJob([hashtable]$Ctx) {
    $script:LastBackupCtx = $Ctx
    $script:LastBackupTarget = $Ctx.BackupPath
    Start-EngineJob -Command 'Start-HMBackup -Ctx $Ctx -Job $Job' -Ctx $Ctx -Title 'Backup' -OnFinished {
        param($j)
        if ($j.Result -and "$($j.Result.Status)" -eq 'NoSpace') {
            $msg = "Zu wenig Platz am Backup-Ziel:`n  benoetigt ca. $(Format-HMSize ([long]$j.Result.Need))`n  frei $(Format-HMSize ([long]$j.Result.Free))`n`nTipp: 'Groesse ermitteln' und 'Grosse Dateien ...' zeigen, was sich ausschliessen laesst.`n`nTrotzdem starten?"
            if (Confirm-Action $msg 'Zu wenig Platz') {
                $c = $script:LastBackupCtx
                $c.Options.SkipSpaceCheck = $true
                $c.BackupPath = $script:LastBackupTarget
                $script:Window.Dispatcher.BeginInvoke([action]{ Start-BackupJob $script:LastBackupCtx }) | Out-Null
            }
            return
        }
        Update-BackupList; Update-BackupRootInfo; Update-IncrementalInfo
        if ($script:Settings.OverviewAuto -ne $false) { Update-HMBackupOverview -Quiet }
        try { Update-HMWizardAfterJob 'Backup' $j "$($script:LastBackupCtx.BackupPath)" } catch { }
        $rep = if ($j.Result -and $j.Result.Status -and $script:LastBackupCtx.BackupPath) { Join-Path $script:LastBackupCtx.BackupPath 'Bericht_Backup.html' } else { $null }
        if ($rep -and (Test-Path -LiteralPath $rep)) { Out-Console "Protokoll: $rep  (Reiter Restore > Protokoll)" 'Info'; $script:JobReport = $rep }
        # Massenloeschung erkannt: Teams-Benachrichtigung (wenn auf diesem PC eingetragen, nur als Administrator)
        if ($isAdmin -and $script:LastBackupCtx.BackupPath) {
            try {
                $mf = Read-JsonFile (Join-Path $script:LastBackupCtx.BackupPath 'manifest.json')
                $ma = @(); if ($mf -and $mf.MassDeleteAlert) { $ma = @($mf.MassDeleteAlert | Where-Object { $_ }) }
                if ($ma.Count) {
                    $n = Send-HMNotify -Title "HUMig: Massenloeschung erkannt - $($script:LastBackupCtx.Computer) \ $($script:LastBackupCtx.UserFolder)" -Lines (@('An der Quelle fehlen auf einmal sehr viele Dateien - typisches Zeichen fuer einen Verschluesselungstrojaner. Nichts wurde beiseitegelegt, das Backup behaelt den alten Stand.') + @($ma | Select-Object -First 5) + @("Backup: $($script:LastBackupCtx.BackupPath)")) -Level 'Error' -Category 'MassDelete'
                    if ($n) { Out-Console $n 'Info' }
                }
            } catch { }
        }
    }
}

# Letztes Backup dieses PCs/Benutzers (fuer inkrementelles Backup)
function Find-PreviousBackup {
    $p = Get-SelectedProfile
    if (-not $p -or -not $p.SID -or $p.NoProfile) { return $null }
    $c = Get-TargetComputer
    if (Test-HMIsLocal $c) { $c = $env:COMPUTERNAME }
    $cand = @($script:BackupInfos | Where-Object { -not $_.Legacy -and $_.Sid -eq $p.SID -and ("$($_.Computer)" -ieq $c -or "$($_.Computer)".Split('.')[0] -ieq $c.Split('.')[0]) } | Sort-Object Name -Descending)
    # neuestes ist ein Archiv: nicht weiterfuehren (neues Backup)
    if ($cand.Count -and -not $cand[0].Archived) { return $cand[0] }
    return $null
}
# Neuestes Backup dieses PCs/Benutzers ist ein Archiv? (Hinweis beim fortlaufenden Backup)
function Find-PreviousArchive {
    $p = Get-SelectedProfile
    if (-not $p -or -not $p.SID -or $p.NoProfile) { return $null }
    $c = Get-TargetComputer
    if (Test-HMIsLocal $c) { $c = $env:COMPUTERNAME }
    $cand = @($script:BackupInfos | Where-Object { -not $_.Legacy -and $_.Sid -eq $p.SID -and ("$($_.Computer)" -ieq $c -or "$($_.Computer)".Split('.')[0] -ieq $c.Split('.')[0]) } | Sort-Object Name -Descending)
    if ($cand.Count -and $cand[0].Archived) { return $cand[0] }
    return $null
}
function Update-IncrementalInfo {
    if (-not $ui.lblIncremental) { return }
    $prev = Find-PreviousBackup
    if (-not $prev) {
        $arc = Find-PreviousArchive
        $ui.lblIncremental.Text = $(if ($arc) { "Neuestes Backup ($($arc.Name)) ist ein Archiv und bleibt unveraendert - es wird ein neues angelegt." } else { 'Kein frueheres Backup - es wird ein neues angelegt.' })
        return
    }
    $d = "$($prev.Created)"; if ($d.Length -gt 16) { $d = $d.Substring(0, 16) }
    $sz = if ($prev.SizeBytes) { ", $(Format-HMSize $prev.SizeBytes)" } else { '' }
    if ($ui.chkIncremental.IsChecked) { $ui.lblIncremental.Text = "Wird aktualisiert: Backup vom $d$sz" }
    else { $ui.lblIncremental.Text = "Neues Backup (vorhandenes vom $d bleibt unveraendert)" }
}

function Start-SizeMeasure([bool]$All) {
    $p = Get-SelectedProfile
    if (-not $p -or $p.NoProfile) { Out-Console 'Bitte zuerst einen Benutzer waehlen.' 'Warning'; return }
    $ctx = New-BaseCtx
    # @(...) um das if: sonst wird eine Auswahl mit genau einem Modul zum Einzelobjekt (PS 5.1: .Count fehlt -> 'Keine Module')
    $ctx.Modules = @(if ($All) { $script:Modules | Where-Object { $script:BackupChecks.ContainsKey($_.Id) } } else { Get-BackupModules })
    if (-not $ctx.Modules.Count) { Out-Console 'Keine Module gewaehlt.' 'Warning'; return }
    $script:MeasureKey = Get-SizeKey
    Start-EngineJob -Command 'Measure-HMBackup -Ctx $Ctx -Job $Job' -Ctx $ctx -Title 'Groesse ermitteln' -OnFinished {
        param($j)
        $r = $j.Result
        if (-not $r -or $r.Cancelled -or -not $r.Modules) { return }
        if (-not $script:SizeCache -or $script:SizeCache.Key -ne $script:MeasureKey) { $script:SizeCache = @{ Key = $script:MeasureKey; Modules = @{}; Top = @() } }
        foreach ($id in @($r.Modules.Keys)) { $script:SizeCache.Modules[$id] = [long]$r.Modules[$id] }
        # gemessene Profilgroesse fuer die Ampel in der Benutzerauswahl merken (diese Sitzung)
        if ($r.Total -and -not $script:ProfileMeasured) { $script:ProfileMeasured = @{} }
        try { $mk = "$($script:MeasureKey)".Split('|'); if ($r.Total -and $mk.Count -ge 2) { $script:ProfileMeasured[("{0}|{1}" -f $mk[0], $mk[1])] = [pscustomobject]@{ Bytes = [long]$r.Total; Source = "gemessen $(Get-Date -Format 'HH:mm')" } } } catch { }
        try { Update-SidLabel } catch { }
        $script:SizeCache.Top = @($r.Top)
        Show-ModuleSizes
        $free = Get-BackupFree
        if ($free -ge 0) {
            if ($free -lt [long]$r.Total) { Out-Console "ACHTUNG: Zu wenig Platz am Backup-Ziel ($(Format-HMSize $free) frei)!" 'Error' }
            else { Out-Console "Platz am Backup-Ziel reicht ($(Format-HMSize $free) frei)." 'Success' }
        }
        if (@($r.Top).Count) { Out-Console "Groesste Ordner/Dateien: Knopf 'Grosse Dateien ...' (dort direkt ausschliessen)" 'Info' }
    }
}
$ui.btnProfileSize.Add_Click({ if (Confirm-HMTarget 'Groesse ermitteln') { Start-SizeMeasure $false } })
$ui.btnProfileSize.Add_MouseRightButtonUp({ if (Confirm-HMTarget 'Groesse ermitteln') { Start-SizeMeasure $true } })

$ui.btnPrecheck.Add_Click({
    if (-not (Confirm-HMTarget 'Vorab-Pruefung')) { return }
    $p = Get-SelectedProfile
    $ctx = New-BaseCtx
    Out-Separator
    Out-Console "VORAB-PRUEFUNG  $($ctx.Computer)" 'Header'
    if ($script:UserMode) { Out-Console 'INFO Benutzer-Modus: nur eigenes Profil, Module mit Systemzugriff sind ausgeblendet' 'Info' }
    else { Out-Console $(if ($isAdmin) { 'OK Tool laeuft als Administrator' } else { 'WARN Tool laeuft NICHT als Administrator' }) $(if ($isAdmin) { 'Success' } else { 'Warning' }) }
    $u = Find-HMUsmt @{ Settings = $script:Settings; ToolRoot = $script:AppRoot }
    Out-Console $(if ($u) { "OK USMT gefunden: $u" } else { 'INFO USMT nicht gefunden (nur fuer das Modul Windows-Einstellungen noetig) - Windows ADK installieren oder nach BIN\USMT\amd64 kopieren' }) $(if ($u) { 'Success' } else { 'Debug' })
    # Katalog-Module, deren Programm vor dem Backup geschlossen werden soll
    $procSpec = @(foreach ($m in @(Get-CheckedModules $script:BackupChecks)) { $cp = @(@($m.CloseProcess) | Where-Object { "$_".Trim() }); if ($cp.Count) { [pscustomobject]@{ Name = "$($m.Name)"; Procs = $cp } } })
    Invoke-AsyncCommand -ScriptBlock {
        param($eng, $comp, $cred, $sid, $pp, $procSpec, $um)
        . $eng
        $o = @()
        $isL = Test-HMIsLocal $comp
        if (-not $isL) {
            $o += if (Test-Connection -ComputerName $comp -Count 1 -Quiet) { 'OK Ping' } else { 'WARN Ping ohne Antwort (Firewall?)' }
            $o += if (Test-Path -LiteralPath "\\$comp\C$\Windows") { 'OK Admin-Freigabe C$' } else { 'FEHLER Admin-Freigabe C$ nicht erreichbar (Datei-/Druckerfreigabe, Firewall, Rechte)' }
            try { $p = @{ ComputerName = $comp; ScriptBlock = { $env:COMPUTERNAME }; ErrorAction = 'Stop' }; if ($cred) { $p.Credential = $cred }; [void](Invoke-Command @p); $o += 'OK PowerShell-Remoting (WinRM)' }
            catch { $o += "FEHLER WinRM: $($_.Exception.Message.Split([char]10)[0]) - Abhilfe: Werkzeuge > Fernwartung aktivieren" }
        }
        if ($sid) {
            $ctx = @{ Computer = $comp; IsRemote = -not $isL; Credential = $cred }
            try {
                $r = Invoke-HMTarget $ctx {
                    param($s, $pp)
                    $res = @()
                    $loaded = Test-Path -LiteralPath "Registry::HKEY_USERS\$s"
                    $res += if ($loaded) { 'WARN Benutzer ist angemeldet - offene Programme schliessen' } else { 'OK Benutzer nicht angemeldet (Registry wird geladen)' }
                    if ($loaded) {
                        $usf = Get-Item -LiteralPath "Registry::HKEY_USERS\$s\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" -ErrorAction SilentlyContinue
                        $raw = { param($n) if ($usf) { [regex]::Replace([string]$usf.GetValue($n, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames), '%USERPROFILE%', $pp.Replace('$', '$$'), 'IgnoreCase') } }
                        foreach ($n in @('Desktop', 'Personal', 'My Pictures')) { $v = & $raw $n; if ($v -match 'OneDrive') { $res += "INFO OneDrive: $n -> $v" } }
                        $ad = & $raw 'AppData'
                        if ("$ad" -match '^\\\\') { $res += "WARN AppData umgeleitet: $ad" }
                    }
                    $pst = @(Get-ChildItem -LiteralPath (Join-Path $pp 'AppData\Local\Microsoft\Outlook') -Filter *.pst -ErrorAction SilentlyContinue)
                    if ($pst.Count) { $res += "INFO $($pst.Count) PST-Datei(en) in AppData\Local\Microsoft\Outlook" }
                    $sys = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':')) -ErrorAction SilentlyContinue
                    if ($sys) { $res += "INFO Systemlaufwerk: $([math]::Round($sys.Used / 1GB, 1)) GB belegt, $([math]::Round($sys.Free / 1GB, 1)) GB frei" }
                    $res
                } @($sid, $pp)
                $o += @($r)
                # Cloud-Ordner wie im Backup erkennen (alle Anbieter, nicht nur OneDrive)
                foreach ($cr in @(Get-HMSyncRoots $ctx $sid $pp)) { $o += "INFO Cloud-Ordner: $cr - wird ausgelassen (mit Option 'OneDrive/SharePoint: lokale Dateien mitsichern' nur lokal vorhandene Dateien, ohne Download)" }
            } catch { $o += "FEHLER Pruefung am Ziel: $($_.Exception.Message)" }
        }
        foreach ($s in @($procSpec | Where-Object { $_ })) {
            try {
                $run = @(Get-HMRunningProcs @{ Computer = $comp; IsRemote = -not $isL; Credential = $cred; UserMode = [bool]$um } @($s.Procs) $sid)
                if ($run.Count) { $o += "WARN Programm laeuft: $($s.Name) ($(@($run | ForEach-Object { $_.Name } | Select-Object -Unique) -join ', ')) - beim Start wird gefragt: schliessen, ueberspringen oder trotzdem kopieren" }
            } catch { }
        }
        $o -join "`n"
    } -ArgumentList @($script:Engine, $ctx.Computer, (Get-HMCredFor $ctx.Computer), $p.SID, $p.LocalPath, $procSpec, [bool]$script:UserMode) -TimeoutSec 90 -OnComplete {
        param($r)
        foreach ($l in ("$r" -split "`n")) {
            if (-not $l.Trim()) { continue }
            $lvl = if ($l -match '^(FEHLER)') { 'Error' } elseif ($l -match '^WARN') { 'Warning' } elseif ($l -match '^OK') { 'Success' } else { 'Info' }
            Out-Console $l $lvl
        }
        # Groesse des Backups (aus 'Groesse ermitteln') - fehlt sie, wird sie jetzt gemessen
        if (Test-SizeCacheValid) {
            Update-SizeTotal
            Out-Console "INFO Backup-Groesse (gewaehlte Module): $($ui.lblSizeTotal.Text)" $(if ("$($ui.lblSizeTotal.Text)" -match 'ZU WENIG') { 'Warning' } else { 'Info' })
            Out-Console 'Vorab-Pruefung fertig' 'Debug'
        } elseif (-not $script:JobRunning) {
            Out-Console 'Vorab-Pruefung fertig - Backup-Groesse wird jetzt ermittelt (Summe oben neben der Vorlage, je Modul neben dem Haken) ...' 'Info'
            Start-SizeMeasure $false
        } else { Out-Console 'Vorab-Pruefung fertig - Backup-Groesse: Knopf "Groesse ermitteln"' 'Info' }
    }
})

# ============================================================================
# RESTORE
# ============================================================================
$script:BackupInfos = @()
function Update-BackupList {
    $root = Get-BackupRoot
    $sel = if ($script:SelectedBackup) { $script:SelectedBackup.Path } else { $null }
    # Rueckfrage zum Backup-Ordner offen: nichts auflisten (und damit nichts loeschen), bis sie beantwortet ist
    $script:BackupInfos = $(if ($script:HMBackupRootPending) { @() } else { @(Get-HMBackupList -Root $root -Modules $script:Modules) })
    if ($script:UserMode) {
        # Benutzer-Modus: nur eigene Backups anzeigen (gleiche SID oder gleicher Benutzername) - Zugriffsschutz regeln die Ordnerrechte
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $script:BackupInfos = @($script:BackupInfos | Where-Object {
            ($_.Sid -and $_.Sid -eq $me.User.Value) -or ("$($_.Account)" -split '\\')[-1] -ieq $env:USERNAME -or "$($_.User)" -ieq (Split-Path $env:USERPROFILE -Leaf) })
    }
    $rows = foreach ($b in $script:BackupInfos) {
        [pscustomobject]@{
            Datum = $(if ($b.Legacy) { $b.Created } else { "$($b.Created)".Substring(0, [Math]::Min(16, "$($b.Created)".Length)) })
            Computer = $b.Computer; Benutzer = $(if ($b.Account) { $b.Account } else { $b.User })
            Groesse = $(if ($b.SizeBytes) { Format-HMSize $b.SizeBytes } else { '' })
            Status = $b.Status; Anzahl = @($b.Modules).Count; Name = $b.Name; Info = $b
            Archiv = $(if ($b.Archived) { "$([char]::ConvertFromUtf32(0x1F512)) Archiv" } else { '' })
            # beiseitegelegte (an der Quelle geloeschte) Dateien laut manifest.json; Massenloeschung deutlich markieren
            Geloescht = $(
                $gx = ''
                if ($b.Manifest -and $b.Manifest.Deleted -and [int]$b.Manifest.Deleted.Files -gt 0) { $gx = "$([int]$b.Manifest.Deleted.Files) ($(Format-HMSize ([long]$b.Manifest.Deleted.Bytes)))" }
                if ($b.Manifest -and $b.Manifest.MassDeleteAlert) { $gx = ("ALARM Massenloeschung " + $gx).Trim() }
                $gx)
        }
    }
    $ui.dgBackups.ItemsSource = @($rows)
    if ($sel) { foreach ($r in @($rows)) { if ($r.Info.Path -eq $sel) { $ui.dgBackups.SelectedItem = $r } } }
    Update-IncrementalInfo
}
function Update-RestoreTargetLabel {
    $p = Get-SelectedProfile
    $c = Get-TargetComputer
    if (-not $p) { $ui.lblRestoreTarget.Text = "$c`nBenutzer: keiner gewaehlt"; return }
    $t = "$c`nBenutzer: $($p.Folder)"
    if ($p.NoProfile) { $t += "`n(noch kein Profil - Modul 'Windows-Einstellungen (USMT)' legt es an)" }
    if ($script:SelectedBackup -and $script:SelectedBackup.User -and ($script:SelectedBackup.User -ne $p.Folder)) { $t += "`nACHTUNG: Backup stammt von '$($script:SelectedBackup.User)'" }
    $ui.lblRestoreTarget.Text = $t
}
# Mehrere Backups markiert? (Loeschen gilt dann fuer alle markierten, die anderen Knoepfe brauchen genau eines)
function Test-HMBackupMulti { return (@($ui.dgBackups.SelectedItems).Count -gt 1) }
$script:BackupSingleButtons = @('btnReport', 'btnVerifyBackup', 'btnCompare', 'btnBackupSearch', 'btnArchiveBackup', 'btnEmptyDeleted', 'btnRestore')
function Update-HMBackupMultiUi {
    $n = @($ui.dgBackups.SelectedItems).Count
    foreach ($bn in $script:BackupSingleButtons) {
        if (-not $ui.$bn) { continue }
        # Restore/Geloeschte leeren sperrt auch ein laufender Vorgang (Set-JobUi)
        $ui.$bn.IsEnabled = ($n -le 1) -and -not $script:MultiDelBusy -and -not ($script:JobRunning -and $bn -in @('btnRestore', 'btnEmptyDeleted'))
    }
    $ui.btnDeleteBackup.Content = $(if ($n -gt 1) { "Loeschen ($n)" } else { 'Loeschen' })
}
$ui.dgBackups.Add_SelectionChanged({
    Update-HMBackupMultiUi
    Update-HMRestoreSelButtons
    if (Test-HMBackupMulti) {
        $script:SelectedBackup = $null
        $ui.lblRestoreInfo.Text = "$(@($ui.dgBackups.SelectedItems).Count) Backups markiert - 'Loeschen' gilt fuer alle markierten; Restore, Bericht, Pruefen usw. brauchen genau ein markiertes Backup"
        Update-RestoreTargetLabel
        Update-HMExtraTargetsUi
        return
    }
    $row = $ui.dgBackups.SelectedItem
    if (-not $row) { $script:SelectedBackup = $null; $ui.btnArchiveBackup.Content = 'Als Archiv'; Update-HMExtraTargetsUi; return }
    $b = $row.Info
    $script:SelectedBackup = $b
    $ui.btnArchiveBackup.Content = $(if ($b.Archived) { 'Archiv aufheben' } else { 'Als Archiv' })
    # Module im Backup, die ausgeblendet sind (Programm-Katalog, ausgeblendete Standardmodule) -> einblenden
    $known = @($script:Modules | ForEach-Object { $_.Id })
    $hidden = @(@($b.Modules) | Where-Object { $_ -and -not $script:RestoreChecks.ContainsKey($_) -and $known -contains $_ })
    if ($hidden.Count) {
        $script:RestoreExtraIds = @(@($script:RestoreExtraIds) + $hidden | Where-Object { $_ } | Select-Object -Unique)
        Build-ModulePanel $ui.pnlRestoreModules $script:RestoreChecks -Restore -Extra $script:RestoreExtraIds
    }
    $absent = Set-HMRestoreModulesForBackup $b
    $txt = "Backup: $($b.Name)"
    if ($absent) { $txt += "  |  $absent Module nicht in diesem Backup (ausgeblendet)" }
    if ($b.Archived) { $txt += '  |  ARCHIV: kein fortlaufendes Backup schreibt mehr hinein, nicht geloescht, _GELOESCHT bleibt erhalten' }
    if ($b.Legacy) { $txt += '  |  Format der Vorgaengerversion' }
    if ($b.Manifest -and $b.Manifest.SourceOS) { $txt += "  |  Quelle: $($b.Manifest.SourceOS)" }
    if ($b.Manifest -and $b.Manifest.OneDriveFolders) { $txt += "  |  OneDrive-Ordner nicht enthalten" }
    if ($b.Manifest -and $b.Manifest.Deleted -and [int]$b.Manifest.Deleted.Files -gt 0) { $txt += "  |  $([int]$b.Manifest.Deleted.Files) beiseitegelegte (am Quell-PC geloeschte) Dateien werden nicht zurueckgespielt" }
    if ($b.Manifest -and $b.Manifest.MassDeleteAlert) { $txt += "  |  ACHTUNG: Massenloeschung an der Quelle erkannt (typisches Zeichen fuer einen Verschluesselungstrojaner) - Stand pruefen" }
    $ui.lblRestoreInfo.Text = $txt
    Update-RestoreTargetLabel
    Update-HMExtraTargetsUi
})
$ui.btnRefreshBackups.Add_Click({ Clear-HMBackupModuleSetCache; Update-BackupList; Update-BackupRootInfo })   # Neu laden: Ordnerpruefung der Module neu
# markiertes Backup oeffnen, sonst den Backup-Ordner
$ui.btnOpenBackup.Add_Click({
    $f = if ($script:SelectedBackup -and (Test-Path -LiteralPath "$($script:SelectedBackup.Path)")) { "$($script:SelectedBackup.Path)" } else { Get-BackupRoot }
    if ($f -and (Test-Path -LiteralPath $f)) { Start-Process explorer.exe -ArgumentList "`"$f`"" } else { Out-Console "Backup-Ordner nicht erreichbar: $f" 'Warning' }
})
$ui.btnReport.Add_Click({
    $b = $script:SelectedBackup
    if (-not $b) { Out-Console 'Bitte zuerst ein Backup waehlen.' 'Warning'; return }
    $reps = @(Get-ChildItem -LiteralPath $b.Path -Filter 'Bericht_*.html' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    if (-not $reps.Count) { Out-Console 'Kein Protokoll in diesem Backup (erst ab Version 0.0.3).' 'Info'; return }
    if ($reps.Count -eq 1) { Open-HMFile $reps[0].FullName; return }
    $m = New-Object System.Windows.Controls.ContextMenu
    foreach ($r in $reps) {
        $mi = New-Object System.Windows.Controls.MenuItem
        $mi.Header = "$($r.BaseName -replace '_', ' ')  ($($r.LastWriteTime.ToString('dd.MM.yyyy HH:mm')))"; $mi.Tag = $r.FullName
        $mi.Add_Click({ param($src) Open-HMFile "$($src.Tag)" })
        [void]$m.Items.Add($mi)
    }
    $m.PlacementTarget = $ui.btnReport; $m.IsOpen = $true
})
$ui.btnDeleteBackup.Add_Click({
    $blk = Get-HMBackupRootBlock; if ($blk) { Out-Console $blk 'Warning'; return }
    if (Test-HMBackupMulti) { Remove-HMSelectedBackups; return }
    $b = $script:SelectedBackup
    if (-not $b) { return }
    if (Test-HMBackupArchived $b.Path) { Out-Console "Backup '$($b.Name)' ist als Archiv markiert und wird nicht geloescht - zuerst 'Archiv aufheben'." 'Warning'; return }
    if (-not (Confirm-HMBackupNotInUse @("$($b.Path)") "$($b.Name)")) { return }
    # unvollstaendig bzw. "laeuft": z.B. ein geplantes Backup in einem anderen Prozess schreibt gerade hinein
    $runTxt = $(if ("$($b.Status)" -eq 'Running') { "`n`nACHTUNG: Dieses Backup ist unvollstaendig oder wird gerade geschrieben (z.B. von einem geplanten Backup)." } else { '' })
    # Angaben wie in der Backup-Liste (markierte Zeile)
    $det = @(); $rw = $ui.dgBackups.SelectedItem
    if ($rw) { foreach ($pair in @(@('Datum', 'Datum'), @('Computer', 'PC'), @('Benutzer', 'Benutzer'), @('Groesse', 'Groesse'), @('Status', 'Status'))) { $v = "$($rw.($pair[0]))".Trim(); if ($v) { $det += "$($pair[1]): $v" } } }
    if (-not (Confirm-Action "Backup '$($b.Name)' endgueltig loeschen?$(if ($det.Count) { "`n`n" + ($det -join "`n") })$runTxt" -Labels @{ Yes = 'Endgueltig loeschen'; No = 'Nicht loeschen' })) { return }
    Out-Console "Loesche $($b.Path) ..." 'Warning'
    Add-HMDeleting @("$($b.Path)")
    Invoke-AsyncCommand -ScriptBlock { param($eng, $p) . $eng; Remove-HMBackupFolder $p } -ArgumentList @($script:Engine, $b.Path) -TimeoutSec 3600 -State "$($b.Path)" -OnComplete {
        param($r, $dp) Remove-HMDeleting @($dp); Out-Console $(if ($r -eq 'OK') { 'Backup geloescht' } else { "$r" }) $(if ($r -eq 'OK') { 'Success' } else { 'Error' }); $script:SelectedBackup = $null; Update-BackupList; Update-BackupRootInfo
    }
})
# Mehrere markierte Backups loeschen: eine Rueckfrage (Anzahl, Groesse, Namen), Archive und unvollstaendige ausgelassen, Ergebnis je Backup
function Remove-HMSelectedBackups {
    $sel = @(@($ui.dgBackups.SelectedItems) | ForEach-Object { $_.Info } | Where-Object { $_ -and "$($_.Path)" })
    if (-not $sel.Count) { return }
    if ($script:JobRunning -or $script:MultiDelBusy) { Out-Console 'Waehrend ein Vorgang laeuft, wird nichts geloescht - bitte nach Abschluss.' 'Warning'; return }
    $arch = @($sel | Where-Object { Test-HMBackupArchived $_.Path })
    $run = @($sel | Where-Object { "$($_.Status)" -eq 'Running' -and -not (Test-HMBackupArchived $_.Path) })
    $todo = @($sel | Where-Object { -not (Test-HMBackupArchived $_.Path) -and "$($_.Status)" -ne 'Running' })
    foreach ($a in $arch) { Out-Console "Backup '$($a.Name)' ist als Archiv markiert und wird nicht geloescht - zuerst 'Archiv aufheben'." 'Warning' }
    if (-not $todo.Count) { Out-Console 'Keines der markierten Backups kann geloescht werden (Archiv bzw. wird gerade geschrieben).' 'Warning'; return }
    $sum = [long]0; foreach ($t in $todo) { $sum += [long]"0$($t.SizeBytes)" }
    $names = @($todo | Select-Object -First 15 | ForEach-Object { "  $($_.Name)" })
    if ($todo.Count -gt 15) { $names += "  ... und $($todo.Count - 15) weitere" }
    $skip = @()
    if ($arch.Count) { $skip += "$($arch.Count) Archiv(e) - werden nicht geloescht" }
    if ($run.Count) { $skip += "$($run.Count) unvollstaendige(s)/laufende(s) - $(if ($run.Count -eq 1) { 'wird' } else { 'werden' }) einzeln geloescht, wenn wirklich gewollt" }
    $msg = "$($todo.Count) Backups endgueltig loeschen$(if ($sum -gt 0) { " (zusammen ca. $(Format-HMSize $sum))" })?`n`n$($names -join "`n")$(if ($skip.Count) { "`n`nAusgelassen: $($skip -join '; ')" })"
    if (-not (Confirm-Action $msg)) { return }
    Out-Console "Loesche $($todo.Count) Backups ..." 'Warning'
    $script:MultiDelNames = @{}; foreach ($t in $todo) { $script:MultiDelNames["$($t.Path)"] = "$($t.Name)" }
    # waehrend des Loeschens Liste und Backup-Knoepfe sperren - sonst koennte ein gerade geloeschtes Backup markiert und gestartet werden (B46)
    $script:MultiDelBusy = $true; $ui.dgBackups.IsEnabled = $false
    foreach ($bn in @($script:BackupSingleButtons + @('btnDeleteBackup', 'btnCleanupBackups'))) { if ($ui.$bn) { $ui.$bn.IsEnabled = $false } }
    $script:MultiDelPaths = @($todo | ForEach-Object { "$($_.Path)" })
    Add-HMDeleting $script:MultiDelPaths
    Invoke-AsyncCommand -ScriptBlock {
        param($eng, $paths)
        . $eng
        foreach ($p in @($paths)) { $r = 'FEHLER: unbekannt'; try { $r = Remove-HMBackupFolder $p } catch { $r = "FEHLER: $($_.Exception.Message)" }; [pscustomobject]@{ Path = $p; Result = "$r" } }
    } -ArgumentList @($script:Engine, @($todo | ForEach-Object { "$($_.Path)" })) -TimeoutSec 7200 -BusyTag 'Del' -BusyText 'Backups werden geloescht ...' -OnComplete {
        param($res)
        Remove-HMDeleting $script:MultiDelPaths; $script:MultiDelPaths = @()
        $script:MultiDelBusy = $false; $ui.dgBackups.IsEnabled = $true
        foreach ($bn in @('btnDeleteBackup', 'btnCleanupBackups')) { if ($ui.$bn) { $ui.$bn.IsEnabled = -not $script:JobRunning } }
        $ok = 0; $bad = 0
        foreach ($x in @($res | Where-Object { $_ -and $_.PSObject.Properties['Path'] })) {
            $nm = $script:MultiDelNames["$($x.Path)"]; if (-not $nm) { $nm = Split-Path "$($x.Path)" -Leaf }
            if ("$($x.Result)" -eq 'OK') { $ok++; Out-Console "   Backup '$nm' geloescht" 'Success' } else { $bad++; Out-Console "   Backup '$nm': $($x.Result)" 'Error' }
        }
        if ($res -is [string]) { $bad++; Out-Console "Loeschen: $res" 'Error' }
        Out-Console "Loeschen fertig: $ok geloescht$(if ($bad) { ", $bad mit Fehler" })" $(if ($bad) { 'Warning' } else { 'Success' })
        $script:SelectedBackup = $null; Update-BackupList; Update-BackupRootInfo
        try { Update-HMBackupMultiUi } catch { }
    }
}
$ui.btnCleanupBackups.Add_Click({ Start-HMRetentionCleanup })
# Backup als Archiv markieren (einfrieren) bzw. Markierung aufheben
$ui.btnArchiveBackup.Add_Click({
    $b = $script:SelectedBackup
    if (-not $b) { Out-Console 'Zuerst ein Backup markieren.' 'Warning'; return }
    $on = -not (Test-HMBackupArchived $b.Path)
    if ($on) {
        if ($script:JobRunning) { Out-Console 'Waehrend ein Vorgang laeuft, wird nichts als Archiv markiert - bitte nach Abschluss.' 'Warning'; return }
        if ("$($b.Status)" -eq 'Running') { Out-Console "Backup '$($b.Name)' wird gerade geschrieben oder ist unvollstaendig - erst nach Abschluss als Archiv markieren." 'Warning'; return }
        if (-not (Confirm-Action "Backup '$($b.Name)' als ARCHIV markieren?`n`nDanach:`n- schreibt kein fortlaufendes Backup (auch Zeitplan) mehr hinein - ist es das neueste, legt der naechste Lauf ein neues Backup an`n- schlaegt die Aufbewahrung es nicht vor und es kann nicht geloescht werden`n- bleiben die beiseitegelegten Dateien (_GELOESCHT) erhalten`n`nRestore, Suchen und Pruefen gehen weiter. Aufheben jederzeit mit 'Archiv aufheben'." 'Archiv')) { return }
    } else {
        if (-not (Confirm-Action "Archiv-Markierung von '$($b.Name)' aufheben?`n`nDanach kann ein fortlaufendes Backup wieder hineinschreiben (abgewaehlte und an der Quelle geloeschte Dateien wandern nach _GELOESCHT und werden nach der eingestellten Frist entfernt), und die Aufbewahrung kann es zum Loeschen vorschlagen bzw. ein Zeitplan es loeschen." 'Archiv aufheben')) { return }
    }
    $r = Set-HMBackupArchive $b.Path $on
    if ($r -eq 'OK') { Out-Console $(if ($on) { "Backup '$($b.Name)' ist jetzt ein Archiv (Datei $($script:HMArchiveFile) im Backup-Ordner)" } else { "Archiv-Markierung von '$($b.Name)' aufgehoben" }) 'Success' }
    else { Out-Console "Archiv: $r" 'Error' }
    Update-BackupList
    if ($script:Settings.OverviewAuto -ne $false) { try { Update-HMBackupOverview -Quiet } catch { } }
})
# Beiseitegelegte (an der Quelle geloeschte) Dateien eines fortlaufenden Backups endgueltig loeschen
$ui.btnEmptyDeleted.Add_Click({
    $blk = Get-HMBackupRootBlock; if ($blk) { Out-Console $blk 'Warning'; return }
    $b = $script:SelectedBackup
    if (-not $b) { Out-Console 'Zuerst ein Backup markieren.' 'Warning'; return }
    if (Test-HMBackupArchived $b.Path) { Out-Console "Backup '$($b.Name)' ist als Archiv markiert - beiseitegelegte Dateien bleiben erhalten. Zum Leeren zuerst 'Archiv aufheben'." 'Warning'; return }
    $gd = Join-Path $b.Path '_GELOESCHT'
    if (-not (Test-Path -LiteralPath $gd)) { Out-Console "Backup '$($b.Name)': keine beiseitegelegten (geloeschten) Dateien." 'Info'; return }
    $script:EmptyDelCtx = [pscustomobject]@{ Dir = $gd; Name = $b.Name }
    Invoke-AsyncCommand -ScriptBlock {
        param($gd)
        $n = 0; $s = [long]0
        foreach ($f in @(Get-ChildItem -LiteralPath $gd -Recurse -File -Force -ErrorAction SilentlyContinue)) { $n++; $s += [long]$f.Length }
        $runs = @(Get-ChildItem -LiteralPath $gd -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{8}_\d{6}$' } | Sort-Object Name)
        [pscustomobject]@{ Files = $n; Bytes = $s; Runs = $runs.Count; First = $(if ($runs.Count) { $runs[0].Name } else { '' }); Last = $(if ($runs.Count) { $runs[-1].Name } else { '' }) }
    } -ArgumentList @($gd) -TimeoutSec 600 -OnComplete {
        param($r)
        $c = $script:EmptyDelCtx
        if (-not $r -or $r -is [string]) { Out-Console "Beiseitegelegte nicht lesbar: $r" 'Error'; return }
        $fmt = { param($x) if ("$x" -match '^(\d{4})(\d{2})(\d{2})_(\d{2})(\d{2})') { "$($Matches[3]).$($Matches[2]).$($Matches[1]) $($Matches[4]):$($Matches[5])" } else { "$x" } }
        if (-not (Confirm-Action "Backup '$($c.Name)': $($r.Files) beiseitegelegte Datei(en) ($(Format-HMSize $r.Bytes)) aus $($r.Runs) Lauf/Laeufen$(if ($r.First) { " ($(& $fmt $r.First) bis $(& $fmt $r.Last))" }).`n`nDas sind Dateien, die am Quell-PC geloescht wurden. Endgueltig loeschen?`n`nDanach sind sie auch ueber 'Im Backup suchen' nicht mehr auffindbar. Der aktuelle Stand des Backups bleibt unveraendert." 'Geloeschte leeren')) { return }
        # waehrend der Rueckfrage kann ein Vorgang gestartet worden sein, der in dieses Backup schreibt
        if (-not (Confirm-HMBackupNotInUse @("$($c.Dir)") "$($c.Name) (beiseitegelegte Dateien)")) { return }
        Out-Console "Loesche beiseitegelegte Dateien in $($c.Name) ..." 'Warning'
        Add-HMDeleting @("$($c.Dir)")
        Invoke-AsyncCommand -ScriptBlock {
            param($eng, $p)
            . $eng
            $r = Remove-HMBackupFolder $p
            try { Update-HMManifestDeleted (Split-Path $p -Parent) } catch { }
            $r
        } -ArgumentList @($script:Engine, $c.Dir) -TimeoutSec 3600 -State "$($c.Dir)" -OnComplete {
            param($r2, $dp) Remove-HMDeleting @($dp); Out-Console $(if ($r2 -eq 'OK') { 'Beiseitegelegte Dateien geloescht' } else { "$r2" }) $(if ($r2 -eq 'OK') { 'Success' } else { 'Error' }); Update-BackupList; Update-BackupRootInfo
        }
    }
})
$ui.btnPostScript.Add_Click({
    $d = New-Object Microsoft.Win32.OpenFileDialog
    $d.Filter = 'PowerShell (*.ps1)|*.ps1'
    if ($d.ShowDialog() -eq $true) { $ui.txtPostScript.Text = $d.FileName; Save-RestoreOptionSettings }
})
function Set-RestoreDefaults {
    $ui.chkGpUpdate.IsChecked = [bool]$script:Settings.Restore.GpUpdate
    $ui.chkWUDrivers.IsChecked = [bool]$script:Settings.Restore.DisableWUDrivers
    $ui.chkNumLock.IsChecked = [bool]$script:Settings.Restore.NumLockOn
    $ui.chkFavorites.IsChecked = [bool]$script:Settings.Restore.ExplorerFavorites
    $ui.chkFastBoot.IsChecked = [bool]$script:Settings.Restore.FastBootOff
    $ui.txtPostScript.Text = "$($script:Settings.Restore.PostScript)"
    $ui.chkRestoreOneDrive.IsChecked = [bool]$script:Settings.Restore.OneDriveToFolder
    $ui.chkKeepNewer.IsChecked = [bool]$script:Settings.Restore.KeepNewer
    if ($script:UserMode) {
        # Benutzer-Modus: Nacharbeiten mit Systemzugriff nie ausfuehren
        foreach ($c in @($ui.chkGpUpdate, $ui.chkWUDrivers, $ui.chkNumLock, $ui.chkFastBoot)) { $c.IsChecked = $false }
        $ui.txtPostScript.Text = ''
    }
}
Set-RestoreDefaults
# Aenderungen im Reiter Restore sofort als Vorauswahl speichern (gleiche Werte wie Einstellungen > Restore)
function Save-RestoreOptionSettings {
    if ($script:UserMode) { return }   # Benutzer-Modus aendert die gemeinsamen Vorgaben nicht
    $h = [ordered]@{}
    if ($script:Settings.Restore) { foreach ($x in $script:Settings.Restore.PSObject.Properties) { $h[$x.Name] = $x.Value } }
    $h.GpUpdate = [bool]$ui.chkGpUpdate.IsChecked
    $h.DisableWUDrivers = [bool]$ui.chkWUDrivers.IsChecked
    $h.NumLockOn = [bool]$ui.chkNumLock.IsChecked
    $h.ExplorerFavorites = [bool]$ui.chkFavorites.IsChecked
    $h.FastBootOff = [bool]$ui.chkFastBoot.IsChecked
    $h.PostScript = ConvertTo-HMStoredPath "$($ui.txtPostScript.Text)".Trim() $script:AppRoot   # im Programmordner: relativ speichern
    $h.OneDriveToFolder = [bool]$ui.chkRestoreOneDrive.IsChecked
    $h.KeepNewer = [bool]$ui.chkKeepNewer.IsChecked
    Save-LocalSetting 'Restore' ([pscustomobject]$h)
}
foreach ($c in @($ui.chkGpUpdate, $ui.chkWUDrivers, $ui.chkNumLock, $ui.chkFavorites, $ui.chkFastBoot, $ui.chkRestoreOneDrive, $ui.chkKeepNewer)) { $c.Add_Click({ Save-RestoreOptionSettings }) }
$ui.txtPostScript.Add_LostFocus({ if ("$($ui.txtPostScript.Text)".Trim() -ne "$($script:Settings.Restore.PostScript)".Trim()) { Save-RestoreOptionSettings } })

$ui.btnRestore.Add_Click({
    if ($script:RestoreAfterInstall) { Out-Console 'Es werden gerade fehlende Programme installiert - der Restore startet danach automatisch.' 'Warning'; return }
    if (-not (Confirm-HMTarget 'Restore')) { return }
    $b = $script:SelectedBackup
    if (-not $b) { Out-Console 'Bitte zuerst ein Backup waehlen.' 'Warning'; return }
    $p = Get-SelectedProfile
    if (-not $p) { Out-Console 'Bitte Zielbenutzer waehlen (oder DOMAENE\Benutzer eintragen).' 'Warning'; return }
    $mods = @(Get-CheckedModules $script:RestoreChecks)
    if (-not $mods.Count) { Out-Console 'Keine Module gewaehlt.' 'Warning'; return }
    $comp = Get-TargetComputer
    # Konto des Backups als Ziel vorschlagen, fehlendes lokales Konto anlegen (kann die Auswahl oben aendern)
    if (-not (Invoke-HMRestoreAccountCheck $b $p $mods $comp)) { Out-Console 'Restore abgebrochen.' 'Warning'; return }
    $p = Get-SelectedProfile
    Save-HMUserMemory   # Gedaechtnis: das nach der Kontopruefung gesetzte Konto (z.B. Konto des Backups ohne Profil)
    if (-not $p) { Out-Console 'Bitte Zielbenutzer waehlen (oder DOMAENE\Benutzer eintragen).' 'Warning'; return }
    if ($p.NoProfile -and -not @($mods | Where-Object { $_.Id -eq 'Usmt' }).Count -and @($mods | Where-Object { $_.Scope -eq 'User' }).Count) {
        Out-Console "$($p.Account) hat an $comp noch kein Profil: Benutzer einmal anmelden lassen oder 'Windows-Einstellungen (USMT)' mitwaehlen." 'Warning'
        if (-not (Confirm-Action "$($p.Account) hat an $comp noch kein Profil. Ohne Profil werden nur die Computer-Module wiederhergestellt." -Labels @{ Yes = 'Nur Computer-Module'; No = 'Nicht starten' })) { return }
    }
    $msg = "Restore von`n  $($b.Name)`nnach`n  $comp \ $($p.Folder)`n`nModule: $(($mods | ForEach-Object { $_.Name }) -join ', ')"
    if ($b.User -and $b.User -ne $p.Folder) { $msg += "`n`nACHTUNG: anderer Benutzer als im Backup ($($b.User))!" }
    $xt = Get-HMExtraTargetsText $b; if ($xt -and @($mods | Where-Object { $_.Id -eq 'ExtraFolders' }).Count) { $msg += "`n`nZusaetzliche Ordner:`n$xt" }
    if ($p.Loaded) { $msg += "`n`nDer Benutzer ist angemeldet: offene Programme schliessen, Einstellungen wirken nach Neuanmeldung." }
    if (-not (Confirm-Action ($msg + "`n`nStarten?") 'Restore')) { return }
    # Backup mit Fehlern (nicht alles gesichert) oder abgebrochen: ausdruecklich bestaetigen, mit den gewaehlten Modulen mit Fehlern
    $bst = "$(if ($b.Manifest) { $b.Manifest.Status })"
    $bad = @(if ($b.Manifest) { Get-HMRestoreErrorModuleNames $b.Manifest $mods })
    $wm = Get-HMRestoreIncompleteText $bst $bad
    if ($wm) {
        if ("$((Show-HMDialogBox -Owner $script:Window -Text $wm -Title 'Restore aus unvollstaendigem Backup' -Mode 'YesNo' -Icon 'Warning' -Default 'No'))" -ne 'Yes') { Out-Console "Restore abgebrochen (Backup $(if ($bst -eq 'Cancelled') { 'abgebrochen' } else { 'mit Fehlern' }), nicht vollstaendig)." 'Warning'; return }
        Out-Console "Restore aus unvollstaendigem Backup ($bst) bestaetigt." 'Warning'
    }
    $ctx = New-HMRestoreCtx
    if (-not $ctx) { return }
    # Maschinen-Module (Aufgaben, Treiber, Drucker ...) laufen mit Adminrechten: Backup nicht von einem Administrator angelegt -> nachfragen
    $ctx.SkipUntrustedMachine = @()
    if (-not $script:UserMode) {
        $ut = @(Get-HMUntrustedBackupItems $b.Path $ctx.Modules)
        if ($ut.Count) {
            $own = @($ut | ForEach-Object { "$($_.Owner)" } | Select-Object -Unique) -join ', '
            $um = "Dieses Backup wurde nicht von einem Administrator angelegt (Besitzer: $own).`n`nFolgende Teile laufen mit Adminrechten:`n$(@($ut | ForEach-Object { "  $($_.Name)" }) -join "`n")`n`nNur uebernehmen, wenn du dem Backup vertraust. Ausgelassen wird nur dieser Teil, der Rest wird wiederhergestellt."
            if ("$((Show-HMDialogBox -Owner $script:Window -Text $um -Title 'Restore - Backup pruefen' -Mode 'YesNo' -Icon 'Warning' -Default 'No' -Labels @{ Yes = 'Admin-Teile uebernehmen'; No = 'Admin-Teile auslassen' }))" -ne 'Yes') {
                $ctx.SkipUntrustedMachine = @($ut | ForEach-Object { "$($_.Id)" })
                Out-Console "Ausgelassen (Backup nicht von einem Administrator angelegt, Besitzer: $own): $(@($ut | ForEach-Object { $_.Name }) -join ', ')" 'Warning'
            } else { Out-Console "Backup-Besitzer $own - Uebernahme der Admin-Teile bestaetigt." 'Warning' }
        }
    }
    Out-Separator
    $script:RestoreBackupForChecklist = $b
    # Zuerst fehlende Programme (Angebot: installieren, dann Restore), Programm-Module ohne Programm auslassen,
    # danach Katalog-Programme am Ziel-PC, die vorher geschlossen werden sollen (Sammelabfrage) und Start-RestoreJob
    Start-HMRestorePrep $ctx
})
function Start-RestoreJob([hashtable]$Ctx) {
    Start-EngineJob -Command 'Start-HMRestore -Ctx $Ctx -Job $Job' -Ctx $Ctx -Title 'Restore' -OnFinished {
        param($j)
        if ($j.Result -and $j.Result.Report) { Out-Console "Protokoll: $($j.Result.Report)  (Knopf 'Bericht')" 'Info' }
        Connect-Target
        if ($script:Settings.OverviewAuto -ne $false) { Update-HMBackupOverview -Quiet }
        # Hinweis 'Im Backup mit Fehlern gesichert' steht schon am Anfang des Laufs in der Konsole (Protokollzeile des Restore)
        if ($j.Result -and [int]$j.Result.MissingFiles -gt 0) { Out-Console "Kontrolle nach dem Restore: $([int]$j.Result.MissingFiles) Datei(en) aus dem Backup fehlen am Ziel - Liste: $($j.Result.MissingList)" 'Warning' }
        try { Update-HMWizardAfterJob 'Restore' $j } catch { }
        $skNames = @(@($script:RestoreSkippedApps) | Where-Object { $_ } | ForEach-Object { "$($_.Name)" })
        if (-not $j.Cancel) { Set-HMRestoreChecksForSkippedApps } else { $script:RestoreSkippedApps = @() }
        if (-not $j.Cancel -and $j.Result -and $j.Result.Report -and (Test-Path -LiteralPath "$($j.Result.Report)") -and $script:Settings.RestoreChecklistAuto -ne $false) {
            $extra = @()
            if (Get-Command Get-HMAppAfterSteps -ErrorAction SilentlyContinue) { try { $extra = @(Get-HMAppAfterSteps $script:RestoreBackupForChecklist) } catch { } }
            if ($skNames.Count) { $extra = @("Programm(e) installieren, dann Restore nur mit den Programm-Modulen wiederholen: $($skNames -join ', ')") + $extra }
            if ([int]$j.Result.MissingFiles -gt 0) { $extra = @("Kontrolle: $([int]$j.Result.MissingFiles) Datei(en) fehlen am Ziel - Liste pruefen ($(Split-Path "$($j.Result.MissingList)" -Leaf))") + $extra }
            $script:PendingChecklist = @{ Report = "$($j.Result.Report)"; Extra = $extra }
            $script:Window.Dispatcher.BeginInvoke([action]{ $pc = $script:PendingChecklist; $script:PendingChecklist = $null; if ($pc) { Show-HMChecklist -ReportPath $pc.Report -Extra $pc.Extra } }) | Out-Null
        }
    }
}
$ui.btnRestorePreview.Add_Click({ if (-not $script:JobRunning -and (Confirm-HMTarget 'Restore-Vorschau')) { Start-HMRestorePreviewUi } })
$ui.btnExtraTargets.Add_Click({ if (-not $script:JobRunning -and (Confirm-HMTarget 'Ziele der Zusaetzlichen Ordner')) { Show-HMExtraTargetsDialog } })
$ui.btnChecklist.Add_Click({ Show-HMChecklist })
$ui.btnVerifyBackup.Add_Click({ if (-not $script:JobRunning) { Start-HMVerifyBackup $false } })
$ui.btnVerifyBackup.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; if (-not $script:JobRunning) { Start-HMVerifyBackup $true } })
$ui.btnCompare.Add_Click({ if (-not $script:JobRunning) { Start-HMCompareBackups } })
$ui.btnBackupSearch.Add_Click({ if (-not $script:JobRunning) { Start-HMBackupSearch } })
$ui.btnFileSearch.Add_Click({ if (-not $script:JobRunning -and (Use-HMPcTarget 'Wichtige Dateien suchen')) { Start-HMFileSearch } })
$ui.btnOverview.Add_Click({ Update-HMBackupOverview -Open })
$ui.btnApps.Add_Click({ if (Confirm-HMTarget 'Programme erkennen') { Start-HMAppDetect -Show } })
$ui.btnFeedback.Add_Click({ Start-HMAppFeedback -Source 'Detected' })
$ui.btnFeedbackR.Add_Click({ Start-HMAppFeedback -Source 'Backup' })
$ui.btnBackupSchedule.Add_Click({ if (Confirm-HMTarget 'Zeitplan') { New-HMBackupSchedule } })
# Knopf "Abmelden" neben der Benutzerauswahl: meldet den gewaehlten Benutzer am verbundenen PC ab (Rueckfrage); laeuft ein
# Backup oder Restore, fragt HUMig erst nach (Abmelden schliesst die Dateien des Benutzers mitten im Vorgang)
$ui.btnUserLogoff.Add_Click({ if (Test-HMToolStart @{ Kind = 'User'; Busy = $true; Name = 'Benutzer abmelden' }) { Start-HMUserLogoff (Get-SelectedProfile) } })
$ui.btnBackupSchedule.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Show-HMBackupSchedules })
$ui.btnApps.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Show-HMAppCatalog })
$ui.btnReinstall.Add_Click({ if (Use-HMPcTarget 'Neu installieren') { Start-HMAppReinstall } })

# ============================================================================
# WERKZEUGE
# ============================================================================
function Get-SelectedProfilePath([string]$Sub) {
    if (-not (Confirm-HMTarget 'Ordner oeffnen')) { return $null }
    $p = Get-SelectedProfile
    if (-not $p -or -not $p.LocalPath) { Out-Console 'Kein Profil gewaehlt.' 'Warning'; return $null }
    $path = if ($Sub) { Join-Path $p.LocalPath $Sub } else { $p.LocalPath }
    $ctx = @{ Computer = (Get-TargetComputer); IsRemote = -not (Test-HMIsLocal (Get-TargetComputer)) }
    return (Convert-HMPath $ctx $path)
}
$ui.btnToolUserAppData.Add_Click({ $x = Get-SelectedProfilePath 'AppData'; if ($x) { Open-HMDrivePath $x } })
$ui.btnToolUserStartup.Add_Click({ $x = Get-SelectedProfilePath 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'; if ($x) { Open-HMDrivePath $x } })
$ui.btnToolProfileFolder.Add_Click({ $x = Get-SelectedProfilePath ''; if ($x) { Open-HMDrivePath $x } })
$ui.btnToolCredWiz.Add_Click({
    Out-Console 'Assistent fuer Anmeldeinformationen (credwiz) - sichert/stellt die Anmeldedaten des ANGEMELDETEN Windows-Benutzers her. Sicherungsdatei am besten in den Backup-Ordner legen.' 'Info'
    Start-Process credwiz.exe
})
$ui.btnToolCredList.Add_Click({ Show-HMCredentials })   # nur dieser PC (cmdkey, eigenes Konto)

# Werkzeug-Knoepfe (Text, Stil, Tooltip, Linksklick, Rechtsklick).
# -Busy: greift in PC oder Profil ein - waehrend Backup/Restore Rueckfrage "Trotzdem ausfuehren?" (Standard Nein).
# Ohne Schalter: braucht nur den PC - steht im Feld ein anderer PC, laeuft es still auf diesem (ausser waehrend Backup/Restore).
# -User: braucht Benutzer, SID oder Profilpfad - bei anderem PC im Feld Rueckfrage (sonst mischten sich PC und Benutzer).
# -NoTarget: wirkt nicht auf den gewaehlten PC (mehrere PCs, dieser PC, ein Backup) - keine Pruefung des Felds.
function Add-ToolButton($Panel, [string]$Text, [string]$Style, [string]$Tip, [scriptblock]$Click, [scriptblock]$Right = $null, [switch]$Busy, [switch]$User, [switch]$NoTarget) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text; $b.Style = $script:Window.FindResource($Style); $b.ToolTip = $Tip
    $b.Tag = @{ Click = $Click; Right = $Right; Busy = [bool]$Busy; Kind = $(if ($NoTarget) { 'None' } elseif ($User) { 'User' } else { 'Pc' }); Name = $Text }
    $b.Add_Click({ param($src) if (-not (Test-HMToolStart $src.Tag)) { return }; try { & $src.Tag.Click } catch { Out-Console "$($src.Content): $($_.Exception.Message)" 'Error' } })
    if ($Right) { $b.Add_MouseRightButtonUp({ param($src, $e) $e.Handled = $true; if (-not (Test-HMToolStart $src.Tag)) { return }; try { & $src.Tag.Right } catch { Out-Console "$($src.Content): $($_.Exception.Message)" 'Error' } }) }
    [void]$Panel.Children.Add($b)
}
# Knoepfe ausserhalb der Werkzeug-Leisten, die nur den PC brauchen (wie Add-ToolButton ohne Schalter)
function Use-HMPcTarget([string]$Action) { return (Test-HMToolStart @{ Kind = 'Pc'; Busy = $false; Name = $Action }) }
# Vor jedem Werkzeug: laufender Vorgang (nur eingreifende Werkzeuge) und Feld Computer gegen Ziel. $true = ausfuehren
function Test-HMToolStart($Tag) {
    if ($Tag.Busy -and (Test-HMBackupRestoreRunning)) {
        $a = "$((Show-HMDialogBox -Owner $script:Window -Text (Get-HMBusyQuestion (Get-HMBackupRestoreTitle) "'$($Tag.Name)'") -Title 'Vorgang laeuft' -Mode 'YesNo' -Icon 'Warning' -Default 'No'))"
        if ($a -ne 'Yes') { return $false }
        Out-Console "'$($Tag.Name)' waehrend '$(Get-HMBackupRestoreTitle)' ausgefuehrt (bestaetigt)." 'Warning'
    }
    if ($script:UserMode) { return $true }
    $d = Get-HMToolDecision "$($Tag.Kind)" (Get-HMTargetState (Get-HMFieldComputer) $script:Target) (Test-HMBackupRestoreRunning)
    if ($d -eq 'Switch') { Select-HMFieldTarget "'$($Tag.Name)'"; return $true }
    if ($d -eq 'Ask') { return (Confirm-HMTarget "'$($Tag.Name)'") }
    if ("$($Tag.Kind)" -eq 'User') { Save-HMUserMemory }   # mit diesem Benutzer wird gearbeitet
    return $true
}
# Abschnitte folgen der Einstufung jedes Werkzeugs (Schalter von Add-ToolButton): ohne Schalter = gewaehlter PC ($tc, Diagnose $td),
# -User = gewaehlter Benutzer ($tp), -NoTarget = mehrere PCs ($tm) oder ohne Ziel-PC ($tn). Ein Test prueft, dass beides zusammenpasst.
$tc = $ui.pnlToolsComputer
Add-ToolButton $tc 'Fernwartung aktivieren' 'BtnChange' 'Am gewaehlten PC WinRM, Remotedesktop, SMB/C$, Remoteregistrierung und Firewall-Regeln aktivieren - Start ueber WMI (Port 135), auch wenn WinRM noch aus ist' { Start-HMEnableRemote }
Add-ToolButton $tc 'Umbenennen' 'BtnChange' 'Computernamen aendern (Domaenen-PC: Domaenen-Anmeldedaten), optional Neustart' { Start-HMRenameComputer } -Busy
Add-ToolButton $tc 'IP-Adresse / DHCP' 'BtnChange' 'Statische IP oder DHCP - wird als SYSTEM-Aufgabe am Ziel ausgefuehrt (Verbindungsabbruch egal)' { Start-HMNetworkConfig } -Busy
Add-ToolButton $tc 'Lokale Gruppen' 'BtnDefault' 'Administratoren, Netzwerkkonfigurations-Operatoren, Remotedesktopbenutzer, Benutzer: anzeigen, hinzufuegen, entfernen' { Show-HMLocalGroups }
Add-ToolButton $tc 'Autologon' 'BtnChange' 'Automatische Anmeldung setzen/aufheben/anzeigen (Kennwort als LSA-Geheimnis)' { Start-HMAutologon }
Add-ToolButton $tc 'Sperrbildschirm / Energie' 'BtnChange' 'Links: Sperrbildschirm, automatisches Sperren, Bildschirm aus, Energiesparen, Schnellstart setzen | Rechts: aktuelle Werte' { Start-HMPowerSettings } { Show-HMPowerSettings }
Add-ToolButton $tc 'Firewall / Netzwerkprofil' 'BtnChange' 'Firewall-Profile und Netzwerkkategorie (Privat/Oeffentlich) anzeigen und aendern' { Show-HMFirewall }
Add-ToolButton $tc 'Angemeldete Benutzer' 'BtnDefault' 'Wer ist angemeldet? Sitzungen abmelden (z.B. vor einem Backup)' { Show-HMSessions }
Add-ToolButton $tc 'Nachricht senden' 'BtnDefault' 'Nachricht an alle angemeldeten Benutzer' { Start-HMMessage }
Add-ToolButton $tc 'Neustart / Herunterfahren' 'BtnDanger' 'Mit Wartezeit und Nachricht - oder geplanten Neustart abbrechen' { Start-HMShutdown } -Busy
Add-ToolButton $tc 'Netzwerktest' 'BtnDefault' 'Von diesem PC zum Ziel: DNS (vor/rueckwaerts), Ping, Ports 445/5985/135/3389, WinRM' { Start-HMNetTest }
Add-ToolButton $tc 'Remote-PowerShell' 'BtnDefault' 'Links: PowerShell-Sitzung am gewaehlten PC (Enter-PSSession) | Rechts: CMD (winrs)' { Start-HMRemoteShell $false } { Start-HMRemoteShell $true }
Add-ToolButton $tc 'Uebermittlungsoptimierung' 'BtnDefault' 'Delivery Optimization: Updates zwischen PCs im Netz teilen (LAN/Gruppe) - lokale Richtlinie setzen und Status anzeigen' { Start-HMDeliveryOpt }
Add-ToolButton $tc 'Ordnerfreigaben' 'BtnDefault' 'Freigaben mit Freigabe- und NTFS-Rechten anzeigen, Freigaben aus einem Backup uebernehmen' { Show-HMShares }
Add-ToolButton $tc 'BitLocker-Schluessel' 'BtnDefault' 'Status und Schluesselschutz aller Laufwerke, Wiederherstellungskennwort in AD oder Entra ID sichern' { Show-HMBitLockerKeys }
Add-ToolButton $tc 'Autopilot-Hash' 'BtnDefault' 'Hardware-Hash fuer Intune/Autopilot als CSV (Backup-Ordner\Autopilot) - ist HUPilot eingetragen, auf Wunsch auch an HUPilot uebergeben' { Start-HMAutopilotHash }
Add-ToolButton $tc 'Wake-on-LAN' 'BtnDefault' 'PC aufwecken (MAC aus Inventar/Backup) - optional ueber einen PC im Zielnetz senden' { Start-HMWakeOnLan }
Add-ToolButton $tc 'Laufwerke (C$)' 'BtnDefault' 'Links: Laufwerk C: des gewaehlten PCs im Explorer oeffnen (remote \\PC\C$) | Rechts: Laufwerk oder Freigabe waehlen - auch USB-Sticks am Remote-PC. Der Explorer laeuft unter dem angemeldeten Windows-Benutzer. Hat HUMig eigene Anmeldedaten fuer den PC, fragt es einmal, wie sich der Explorer anmelden soll.' { Open-HMAdminShare } { Show-HMDriveMenu }
Add-ToolButton $tc 'Profil zurueckholen' 'BtnChange' 'Erneuerte Profile anzeigen und das alte Profil wiederherstellen (Test-Profil wird beiseitegelegt)' { Show-HMProfileRestore } -Busy
Add-ToolButton $tc 'Aufgaben aus Backup importieren' 'BtnChange' 'Geplante Aufgaben aus dem im Reiter Restore markierten Backup einzeln importieren' { Show-HMTaskImport }
Add-ToolButton $tc 'Alte Profile loeschen' 'BtnDanger' 'Alle Profile mit letzter Anmeldung anzeigen, markierte sauber loeschen (Ordner + Registry)' { Show-HMOldProfiles } -Busy
Add-ToolButton $tc 'Wichtige Dateien suchen' 'BtnDefault' 'PST, KeePass, Access, OneNote, CAD ... ausserhalb der gesicherten Bereiche finden und als Zusaetzliche Ordner aufnehmen' { Start-HMFileSearch }
$tm = $ui.pnlToolsMulti
Add-ToolButton $tm 'Geraete (AD) / Mehrfach' 'BtnDefault' 'PCs aus dem Active Directory (Filter, OU) anhaken und Aktionen parallel ausfuehren: Online-Check, Fernwartung, Inventar, Autopilot, Uebermittlungsoptimierung, Aufraeumen, Software, GPUpdate, Intune, Nachricht, Neustart' { Show-HMMultiDialog } -NoTarget
Add-ToolButton $tm 'Inventar (mehrere PCs)' 'BtnDefault' 'Links: Hardware, Windows, BitLocker, TPM, IP/MAC mehrerer PCs parallel (WinRM) - Tabelle + CSV im Backup-Ordner\Inventar | Rechts: zusaetzlich installierte Software' { Start-HMInventory $false } { Start-HMInventory $true } -NoTarget
$tp = $ui.pnlToolsProfile
Add-ToolButton $tp 'Profil erneuern (Test)' 'BtnChange' 'Profilordner umbenennen + Registry-Eintrag sichern/entfernen: Benutzer bekommt beim Anmelden ein frisches Profil (z.B. bei defektem Profil). Rueckgaengig: Profil zurueckholen' { Start-HMProfileRenew } -Busy -User
Add-ToolButton $tp 'Profilordner umbenennen' 'BtnChange' 'Ordnernamen des Profils aendern (z.B. nach Namensaenderung) und ProfileList anpassen' { Start-HMProfileRename } -Busy -User
Add-ToolButton $tp 'Profil anderem Konto zuweisen' 'BtnChange' 'Profil bleibt am Ort und gehoert danach einem anderen Konto (z.B. Domaene -> lokal): Rechte, Registry, ProfileList' { Start-HMProfileAssign } -Busy -User
Add-ToolButton $tp 'Windows-Apps neu registrieren' 'BtnChange' 'Store-Apps, Startmenue, Einstellungen reparieren - im Kontext des Benutzers (sofort oder bei Anmeldung)' { Start-HMAppxReregister } -User
Add-ToolButton $tp 'Gruppenrichtlinien-Ergebnis' 'BtnDefault' 'gpresult als HTML fuer PC + gewaehlten Benutzer' { Start-HMGpResult } -User
Add-ToolButton $tp 'Datenbanken suchen' 'BtnDefault' 'Lokale Datenbanken (SQLite, Access, KeePass, SQL Server, Firebird ...) und Datenbank-Dienste am PC finden - als Zusaetzliche Ordner oder als Katalog-Eintrag uebernehmen (Programm wird dann vor dem Backup geschlossen)' { Start-HMDbSearch } -User
$td = $ui.pnlToolsDiag
Add-ToolButton $td 'Ereignisse (Fehler)' 'BtnDefault' 'Links: Fehler der letzten 3 Tage | Rechts: 14 Tage inkl. Warnungen' { Show-HMEventLog 3 $false } { Show-HMEventLog 14 $true }
Add-ToolButton $td 'Akku-Bericht' 'BtnDefault' 'Ladestand, Akku-Zustand in %, Ladezyklen + ausfuehrlicher Windows-Akku-Bericht (HTML)' { Start-HMBatteryReport }
Add-ToolButton $td 'Aktivierung' 'BtnDefault' 'Windows- und Office-Lizenzstatus (KMS, Abo)' { Show-HMActivation }
Add-ToolButton $td 'Entra ID / Intune' 'BtnDefault' 'Links: Status (dsregcmd, MDM-Registrierung) | Rechts: Intune-Synchronisierung anstossen' { Start-HMIntune $false } { Start-HMIntune $true }
Add-ToolButton $td 'Domaene / Zeit / Kerberos' 'BtnDefault' 'Vertrauensstellung pruefen/reparieren, Zeit synchronisieren, Kerberos-Tickets des Computers leeren' { Start-HMDomainRepair }
Add-ToolButton $td 'Druckwarteschlange leeren' 'BtnChange' 'Druckspooler stoppen, haengende Auftraege loeschen, neu starten' { Start-HMSpoolerReset }
Add-ToolButton $td 'Speicher aufraeumen' 'BtnChange' 'Temp, Windows-Update-Cache, Fehlerberichte, Papierkorb, Komponentenspeicher - mit Anzeige des freigegebenen Platzes' { Start-HMCleanup }
Add-ToolButton $td 'Systemdateien reparieren' 'BtnChange' 'Links: DISM /RestoreHealth + SFC /scannow im Hintergrund starten | Rechts: Status/Ergebnis' { Start-HMSystemRepair $false } { Start-HMSystemRepair $true }
$tn = $ui.pnlToolsNoTarget
Add-ToolButton $tn 'USMT einrichten (ADK)' 'BtnChange' 'User State Migration Tool aus dem Windows ADK nach BIN\USMT kopieren - ohne ADK: nur USMT still installieren' { Start-HMUsmtSetup } -NoTarget
Add-ToolButton $tn 'HUPilot ...' 'BtnDefault' 'Links: HUPilot-Setup an diesem PC oeffnen (Autopilot per USB-Stick - eigenes Werkzeug; noch nicht eingetragen: suchen oder Anleitung) | Rechts: HUPilot-Ordner neu waehlen' { Start-HMHUPilot } { Start-HMHUPilot -Choose } -NoTarget
Add-ToolButton $tn 'Im Backup suchen' 'BtnDefault' 'Dateien im markierten Backup suchen und einzeln herauskopieren' { Start-HMBackupSearch } -NoTarget
# die drei Ordner-Knoepfe aus dem XAML (Benutzerbezug) stehen am Ende des Benutzer-Abschnitts
foreach ($b in @($ui.btnToolUserAppData, $ui.btnToolUserStartup, $ui.btnToolProfileFolder)) { if ($b) { [void]$tp.Children.Remove($b); [void]$tp.Children.Add($b) } }
# Ueberschriften der Werkzeug-Abschnitte nennen PC und Benutzer, auf die die Knoepfe wirken (nach Verbinden, Umschalten, Benutzerwahl)
function Update-HMToolHeads {
    if (-not $ui.lblToolsPc) { return }
    $pc = $(if ($script:UserMode) { $env:COMPUTERNAME } else { Get-HMTargetCaption })
    $acc = ''
    try { $sp = Get-SelectedProfile; if ($sp -and "$($sp.Account)") { $acc = "$($sp.Account)" } } catch { }
    if (-not $acc) { $acc = "$($ui.cmbUser.Text)".Trim() }
    $ui.lblToolsPc.Text = "GEWAEHLTER PC: $pc"
    $ui.lblToolsDiag.Text = "DIAGNOSE UND WARTUNG: $pc"
    $ui.lblToolsSoft.Text = "SOFTWARE UND TREIBER: $pc"
    $ui.lblToolsUser.Text = $(if ($acc) { "GEWAEHLTER BENUTZER: $acc auf $pc" } else { "GEWAEHLTER BENUTZER: keiner gewaehlt (auf $pc)" })
    # Bezug im Reiter Backup, direkt ueber dem Startknopf
    if ($ui.lblScopeBackup) { $ui.lblScopeBackup.Text = $(if ($acc) { "Sichert $acc von $pc" } else { "Kein Benutzer gewaehlt - oben einen Benutzer waehlen." }) }
}
Update-HMToolHeads
$sysTools = @(
    @('Taskmanager', 'taskmgr.exe', ''), @('Autostart-Apps', 'ms-settings:startupapps', ''), @('Netzwerkadapter', 'ncpa.cpl', ''),
    @('Systemsteuerung', 'control.exe', ''), @('Verwaltung', 'control.exe', 'admintools'), @('Firewall', 'firewall.cpl', ''),
    @('Ereignisanzeige', 'eventvwr.msc', ''), @('Maus', 'main.cpl', ''), @('Geraete-Manager', 'devmgmt.msc', ''), @('Dienste', 'services.msc', ''),
    @('Programme (alt)', 'appwiz.cpl', ''), @('Computerverwaltung', 'compmgmt.msc', ''), @('Lokale Sicherheit', 'secpol.msc', ''),
    @('Zertifikate (PC)', 'certlm.msc', ''), @('Zertifikate (Benutzer)', 'certmgr.msc', ''), @('Speicherdiagnose', 'mdsched.exe', ''),
    @('Treiberueberpruefung', 'verifiergui.exe', ''), @('Schrittaufzeichnung', 'psr.exe', ''), @('Datentraeger', 'diskmgmt.msc', ''), @('Registry', 'regedit.exe', '')
)
foreach ($t in $sysTools) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $t[0]; $b.Style = $script:Window.FindResource('BtnDefault')
    $b.Tag = @($t[1], $t[2])
    $b.Add_Click({
        param($src)
        $cmd = $src.Tag[0]; $arg = $src.Tag[1]
        # immer mit Administratorrechten (manche Werkzeuge zeigen/erlauben als Admin mehr) - .msc ueber mmc.exe, .cpl ueber
        # control.exe, damit "Als Administrator" sicher greift. Laeuft HUMig schon als Administrator, kommt keine Rueckfrage.
        # ms-settings: (Einstellungen-App) laeuft immer im Benutzerkontext.
        try {
            if ($cmd -like 'ms-settings:*') { Start-Process $cmd }
            else {
                $exe = $cmd; $al = @()
                if ($cmd -like '*.msc') { $exe = Join-Path $env:SystemRoot 'System32\mmc.exe'; $al = @($cmd) }
                elseif ($cmd -like '*.cpl') { $exe = Join-Path $env:SystemRoot 'System32\control.exe'; $al = @($cmd) }
                if ($arg) { $al += $arg }
                if ($al.Count) { Start-Process -FilePath $exe -ArgumentList $al -Verb RunAs } else { Start-Process -FilePath $exe -Verb RunAs }
            }
        } catch { Out-Console "$cmd : $($_.Exception.Message)" 'Error' }
    })
    [void]$ui.pnlSysTools.Children.Add($b)
}
$bx = New-Object System.Windows.Controls.Button
$bx.Content = '.exe als Admin starten'; $bx.Style = $script:Window.FindResource('BtnDefault')
$bx.ToolTip = 'Programm, Installer oder Skript (.exe, .msi, .cmd, .bat) waehlen und an diesem PC als Administrator starten'
$bx.Add_Click({ $d = New-Object Microsoft.Win32.OpenFileDialog; $d.Filter = 'Programme (*.exe;*.msi;*.cmd;*.bat)|*.exe;*.msi;*.cmd;*.bat'; if ($d.ShowDialog() -eq $true) { Start-Process -FilePath $d.FileName -Verb RunAs } })
[void]$ui.pnlSysTools.Children.Add($bx)
# "Alle offenen Programme schliessen": bittet jedes Programm mit Fenster (CloseMainWindow), sich zu schliessen. Programme mit
# ungespeicherten Daten zeigen ihre eigene Speichern-Abfrage und bleiben. Laeuft ein gebetenes Programm danach ohne Fenster weiter
# (Browser im Hintergrund), wird der Rest nach etwa 10 s beendet. Programme, die nie ein Fenster hatten, und andere Sitzungen bleiben.
function Get-HMCloseCandidates {
    return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -and $_.Id -ne $PID -and $_.ProcessName -notmatch '^(powershell|pwsh|powershell_ise|explorer)$' })
}
# Bittet die Programme, sich zu schliessen; Rueckgabe: Prozess-IDs, bei denen die Aufforderung ankam (CloseMainWindow = $true)
function Request-HMCloseWindows($Processes) {
    $ids = New-Object System.Collections.Generic.List[int]
    foreach ($pr in @($Processes)) { try { if ($pr.CloseMainWindow()) { $ids.Add([int]$pr.Id) } } catch { } }
    return $ids.ToArray()
}
# Wie viele der angefragten Programme haben ihr Fenster noch offen (laufen und zeigen ein Hauptfenster)?
function Get-HMStillOpenCount([int[]]$Ids) {
    $n = 0
    foreach ($id in @($Ids)) { $p = Get-Process -Id $id -ErrorAction SilentlyContinue; if ($p -and $p.MainWindowTitle) { $n++ } }
    return $n
}
# Meldung der Konsole: Rueckgabe @(Text, Stufe). Asked = Aufforderungen, StillOpen = davon noch mit offenem Fenster
function Get-HMCloseReport([int]$Asked, [int]$StillOpen, [int]$Found = 0) {
    if ($Asked -le 0 -and $Found -gt 0) { return @($(if ($Found -eq 1) { '1 Programm mit Fenster gefunden, es hat die Aufforderung zum Schliessen aber nicht angenommen' } else { "$Found Programme mit Fenster gefunden, aber keines hat die Aufforderung zum Schliessen angenommen" }), 'Info') }
    if ($Asked -le 0) { return @('Kein Programm mit Fenster gefunden', 'Info') }
    $a = $(if ($Asked -eq 1) { '1 Programm' } else { "$Asked Programme" })
    $open = [Math]::Max(0, [Math]::Min($StillOpen, $Asked))
    if ($open -eq 0) { return @("$a zum Schliessen aufgefordert: $(if ($Asked -eq 1) { 'das Fenster ist zu' } else { 'alle Fenster sind zu' })", 'Success') }
    $closed = $Asked - $open
    return @("$a zum Schliessen aufgefordert: $closed zu, $open noch offen (z.B. wegen einer Speichern-Abfrage)", 'Info')
}
# Programme, die der Knopf nie beendet: Windows-eigene Fensterwirte und Konsolen (HUMig selbst laeuft in PowerShell), Sammelwirte
# (cmd, rundll32, dllhost ...), Office (ein beendetes Outlook kann eine offene PST/OST beschaedigen, Office laedt nach dem
# Schliessen evtl. noch hoch) und Kennwortverwaltungen (schliessen oft nur in den Infobereich, Datenbank evtl. ungespeichert)
$script:HMCloseKeepRx = '^(powershell|pwsh|powershell_ise|explorer|ApplicationFrameHost|TextInputHost|SystemSettings|ShellExperienceHost|StartMenuExperienceHost|SearchHost|LockApp|dwm|sihost|RuntimeBroker|svchost|conhost|OpenConsole|WindowsTerminal|cmd|rundll32|dllhost|mmc|msiexec|java|javaw|python|pythonw|node|msedgewebview2|OUTLOOK|WINWORD|EXCEL|POWERPNT|ONENOTE|MSACCESS|MSPUB|VISIO|WINPROJ|KeePass|KeePassXC|Enpass|1Password|Bitwarden)$'
# Reste nach der Bitte: NUR die gebetenen Prozesse selbst (Nummer und Name wie bei der Bitte), die in der eigenen Sitzung noch laufen und
# kein Fenster mehr zeigen. Zeigt irgendein Prozess dieses Namens noch ein Fenster (z.B. Speichern-Abfrage), bleibt das Programm
# unangetastet. Andere gleichnamige Prozesse (fremde Hintergrundprogramme) werden nie angefasst; Unterprozesse enden mit dem Hauptprozess.
# Asked: Objekte mit Id und Name (ProcessName bei der Bitte).
function Get-HMCloseLeftovers($Asked) {
    $a = @($Asked | Where-Object { $_ -and "$($_.Name)" -and "$($_.Name)" -notmatch $script:HMCloseKeepRx -and [int]$_.Id -ne $PID })
    if (-not $a.Count) { return @() }
    $me = Get-Process -Id $PID -ErrorAction SilentlyContinue
    if (-not $me) { return @() }
    $sess = [int]$me.SessionId
    $all = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_ -and [int]$_.SessionId -eq $sess })
    $out = @()
    foreach ($x in $a) {
        $nm = "$($x.Name)"
        $pr = @($all | Where-Object { [int]$_.Id -eq [int]$x.Id -and "$($_.ProcessName)" -eq $nm })[0]
        if (-not $pr) { continue }
        if (@($all | Where-Object { "$($_.ProcessName)" -eq $nm -and $_.MainWindowHandle.ToInt64() -ne 0 }).Count) { continue }
        $out += $pr
    }
    return @($out)
}
# Beendet die Reste; Rueckgabe @{ Killed = Namen; Failed = Namen }. Ein Prozess, der inzwischen von selbst weg ist, zaehlt als beendet.
function Stop-HMCloseLeftovers($Processes) {
    $k = New-Object System.Collections.Generic.List[string]; $f = New-Object System.Collections.Generic.List[string]
    foreach ($pr in @($Processes | Where-Object { $_ })) {
        $nm = "$($pr.ProcessName)"; $ok = $true
        try { Stop-Process -Id ([int]$pr.Id) -Force -ErrorAction Stop } catch { if (Get-Process -Id ([int]$pr.Id) -ErrorAction SilentlyContinue) { $ok = $false } }
        if ($ok) { if (-not $k.Contains($nm)) { $k.Add($nm) } } elseif (-not $f.Contains($nm)) { $f.Add($nm) }
    }
    return @{ Killed = @($k.ToArray() | Where-Object { -not $f.Contains($_) }); Failed = $f.ToArray() }
}
# Meldungen dazu: Objekte mit Text und Level, leer wenn es keine Reste gab
function Get-HMLeftoverReport([string[]]$Killed, [string[]]$Failed) {
    $r = @()
    $k = @($Killed | Where-Object { "$_" }); $f = @($Failed | Where-Object { "$_" })
    if ($k.Count -eq 1) { $r += [pscustomobject]@{ Text = "1 Programm lief ohne Fenster weiter und wurde beendet: $($k[0])"; Level = 'Info' } }
    elseif ($k.Count -gt 1) { $r += [pscustomobject]@{ Text = "$($k.Count) Programme liefen ohne Fenster weiter und wurden beendet: $($k -join ', ')"; Level = 'Info' } }
    if ($f.Count -eq 1) { $r += [pscustomobject]@{ Text = "1 Programm laeuft ohne Fenster weiter und liess sich nicht beenden: $($f[0])"; Level = 'Warning' } }
    elseif ($f.Count -gt 1) { $r += [pscustomobject]@{ Text = "$($f.Count) Programme laufen ohne Fenster weiter und liessen sich nicht beenden: $($f -join ', ')"; Level = 'Warning' } }
    return @($r)
}
$bc = New-Object System.Windows.Controls.Button; $script:BtnCloseApps = $bc
$bc.Content = 'Alle offenen Programme schliessen'; $bc.Style = $script:Window.FindResource('BtnDanger')
$bc.ToolTip = "Bittet alle Programme mit Fenster, sich zu schliessen (ausser PowerShell, HUMig und Explorer), z.B. vor einem lokalen Backup. Programme mit ungespeicherten Daten fragen selbst nach. Laeuft ein so geschlossenes Programm ohne Fenster weiter (z.B. Edge im Hintergrund), wird es nach etwa 10 Sekunden beendet (nie Office und Kennwortverwaltungen). Programme, die nur im Infobereich laufen und kein Fenster hatten, bleiben offen. Die Konsole meldet das Ergebnis."
$bc.Add_Click({
    if (-not (Confirm-Action "Alle Programme mit Fenster bitten, sich zu schliessen (ausser PowerShell, HUMig und Explorer)?`n`nProgramme mit nicht gespeicherten Daten fragen selbst nach, ob gespeichert werden soll. Laeuft ein so geschlossenes Programm ohne Fenster weiter (z.B. Edge im Hintergrund), wird es nach etwa 10 Sekunden beendet (nie Office und Kennwortverwaltungen). Programme, die nur im Infobereich laufen und kein Fenster hatten, bleiben offen.")) { return }
    $cand = @(Get-HMCloseCandidates)
    $ids = @(Request-HMCloseWindows $cand)
    if (-not $ids.Count) { $r = Get-HMCloseReport 0 0 $cand.Count; Out-Console $r[0] $r[1]; return }
    # bis zur Meldung gesperrt: ein zweiter Klick wuerde die gemerkten Programme ueberschreiben (zwei Meldungen)
    $script:BtnCloseApps.IsEnabled = $false
    # Ergebnis nach kurzer Wartezeit, ohne die Oberflaeche anzuhalten (Zeitgeber statt Warten)
    $script:CloseAskedIds = $ids
    $script:CloseAsked = @($cand | Where-Object { $ids -contains [int]$_.Id } | ForEach-Object { [pscustomobject]@{ Id = [int]$_.Id; Name = "$($_.ProcessName)" } })
    $script:CloseStage = 0
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromSeconds(3)
    $t.Add_Tick({
        param($src)
        # Stufe 0 (nach 3 s): melden, wie viele Fenster zu sind. Stufe 1 (nach weiteren 7 s, Zeit zum sauberen Beenden):
        # Reste der geschlossenen Programme, die ohne Fenster weiterlaufen, beenden und nennen
        if ($script:CloseStage -eq 0) {
            $script:CloseStage = 1
            # zuerst die Wartezeit der zweiten Stufe setzen: auch wenn die Meldung scheitert, wird nie schon nach 3 s beendet
            try { $src.Interval = [TimeSpan]::FromSeconds(7) } catch { }
            try { $r = Get-HMCloseReport @($script:CloseAskedIds).Count (Get-HMStillOpenCount $script:CloseAskedIds); Out-Console $r[0] $r[1] } catch { }
            return
        }
        $src.Stop()
        try {
            $res = Stop-HMCloseLeftovers @(Get-HMCloseLeftovers $script:CloseAsked)
            foreach ($m in @(Get-HMLeftoverReport $res.Killed $res.Failed)) { Out-Console "$($m.Text)" "$($m.Level)" }
        } catch { try { Out-Console "Programme ohne Fenster liessen sich nicht pruefen: $($_.Exception.Message)" 'Warning' } catch { } } finally { try { $script:BtnCloseApps.IsEnabled = $true } catch { } }
    })
    $t.Start()
})
[void]$ui.pnlSysTools.Children.Add($bc)

function Get-LocalSerial { try { return "$((Get-CimInstance Win32_BIOS).SerialNumber)".Trim() } catch { return '' } }
# Link oeffnen: {SERIAL}/{COMPUTER} vom GEWAEHLTEN Computer (remote: WinRM, sonst WMI/DCOM)
function Open-HMLinkNow([string]$Url, [bool]$CopySerial, [string]$Serial, [string]$Computer) {
    if ($CopySerial -and $Serial) { Set-Clipboard -Value $Serial; Out-Console "Seriennummer $Serial ($Computer) in die Zwischenablage kopiert" 'Info' }
    Open-HMUrl ($Url.Replace('{SERIAL}', [uri]::EscapeDataString($Serial)).Replace('{COMPUTER}', $Computer))
}
function Open-HMLink([string]$Url, [bool]$CopySerial) {
    # reiner Web-Link ohne Platzhalter: kein PC noetig, weder umschalten noch fragen
    if (-not $CopySerial -and $Url -notmatch '\{(COMPUTER|SERIAL)\}') { Open-HMLinkNow $Url $false '' ''; return }
    if (-not (Use-HMPcTarget 'Link')) { return }
    $comp = Get-TargetComputer
    $isLocal = ($comp -eq '.' -or $comp -ieq 'localhost' -or $comp -ieq $env:COMPUTERNAME -or $comp -ilike "$($env:COMPUTERNAME).*")
    if (-not $CopySerial -and $Url -notmatch '\{SERIAL\}') { Open-HMLinkNow $Url $false '' $comp; return }
    if ($isLocal) { Open-HMLinkNow $Url $CopySerial (Get-LocalSerial) $env:COMPUTERNAME; return }
    Out-Console "Seriennummer von $comp lesen ..." 'Info'
    Invoke-AsyncCommand -ScriptBlock {
        param($h, $cred)
        $err = @()
        try {
            $p = @{ ComputerName = $h; ScriptBlock = { "$((Get-CimInstance Win32_BIOS).SerialNumber)".Trim() }; ErrorAction = 'Stop'; SessionOption = (New-PSSessionOption -OpenTimeout 15000 -OperationTimeout 30000) }
            if ($cred) { $p.Credential = $cred }
            $sn = "$(Invoke-Command @p)".Trim()
            if ($sn) { return "OK|$sn" }
        } catch { $err += "WinRM: $($_.Exception.Message)" }
        $cs = $null
        try {
            $o = @{ ComputerName = $h; SessionOption = (New-CimSessionOption -Protocol Dcom); ErrorAction = 'Stop'; OperationTimeoutSec = 20 }
            if ($cred) { $o.Credential = $cred }
            $cs = New-CimSession @o
            $sn = "$((Get-CimInstance -CimSession $cs -ClassName Win32_BIOS -ErrorAction Stop).SerialNumber)".Trim()
            if ($sn) { return "OK|$sn" }
            $err += 'WMI: keine Seriennummer'
        } catch { $err += "WMI: $($_.Exception.Message)" }
        finally { if ($cs) { Remove-CimSession $cs -ErrorAction SilentlyContinue } }
        "FEHLER|$(($err -join ' / ') -replace '[\r\n]+', ' ')"
    } -ArgumentList @($comp, (Get-HMCredFor $comp)) -TimeoutSec 90 -State @{ Url = $Url; Copy = $CopySerial; Comp = $comp } -OnComplete {
        param($r, $st)
        $t = "$r"
        if ($t -like 'OK|*') { Open-HMLinkNow $st.Url $st.Copy $t.Substring(3) $st.Comp; return }
        Out-Console "Seriennummer von $($st.Comp) nicht lesbar: $(Format-RemoteError ($t -replace '^FEHLER[|:]\s*', '')) - Link ohne Seriennummer geoeffnet" 'Warning'
        Open-HMLinkNow $st.Url $false '' $st.Comp
    }
}
function Build-LinksPanel {
$ui.pnlLinks.Children.Clear()
foreach ($l in @($script:Settings.Links)) {
    if (-not $l.Name -or -not $l.Url) { continue }
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $l.Name; $b.Style = $script:Window.FindResource('BtnDefault')
    $b.ToolTip = "$($l.Url)"
    $b.Tag = @("$($l.Url)", [bool]$l.CopySerial)
    $b.Add_Click({
        param($src)
        Open-HMLink -Url $src.Tag[0] -CopySerial ([bool]$src.Tag[1])
    })
    [void]$ui.pnlLinks.Children.Add($b)
}
}
Build-LinksPanel

# Software
$ui.btnToolSoftDeploy.Add_Click({ if (Use-HMPcTarget 'Softwareverteilung') { Show-SoftwareWindow } })
$ui.btnToolDrvDeploy.Add_Click({ if (Use-HMPcTarget 'Treiber') { Show-DriverWindow } })
$ui.btnToolSoftList.Add_Click({ if (Use-HMPcTarget 'Installierte Software') { Show-InstalledSoftware (Get-TargetComputer) } })

# ============================================================================
# EINSTELLUNGEN / AUSNAHMEN (JSON im Editor)
# ============================================================================
function Edit-ConfigFile([string]$Name, [string]$DefaultName) {
    $p = Join-Path $script:ConfigDir $Name
    if (-not (Test-Path -LiteralPath $p)) {
        $def = Read-JsonFile (Join-Path $script:ConfigDir $DefaultName)
        if ($Name -eq 'modules.json') { $def = [pscustomobject]@{ _Info = 'Eigene Module/Vorlagen. Gleiche Id wie in modules.default.json ueberschreibt das Standardmodul. Beispiele siehe modules.default.json.'; Modules = @(); Presets = @() } }
        Write-JsonFile $p $def 8
    }
    Out-Console "Bearbeite $p - nach dem Speichern und Schliessen des Editors wird neu geladen." 'Info'
    $script:EditProcs += [pscustomobject]@{ Proc = (Start-Process notepad.exe -ArgumentList "`"$p`"" -PassThru); Name = $Name }
    if (-not $script:EditTimer.IsEnabled) { $script:EditTimer.Start() }
}
$script:EditProcs = @()
$script:EditTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:EditTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:EditTimer.Add_Tick({
    $closed = @($script:EditProcs | Where-Object { $_.Proc.HasExited })
    if (-not $closed.Count) { return }
    $script:EditProcs = @($script:EditProcs | Where-Object { -not $_.Proc.HasExited })
    if (-not $script:EditProcs.Count) { $script:EditTimer.Stop() }
    Import-AppConfig
    if ($script:ConfigErrors.Count) { foreach ($e in $script:ConfigErrors) { Out-Console "Konfigurationsfehler: $e" 'Error' } }
    else { foreach ($c in $closed) { Out-Console "$($c.Name) neu geladen" 'Success' } }
    Build-ModulePanel $ui.pnlBackupModules $script:BackupChecks -Extra $script:DetectedModuleIds -Hide $script:AbsentModuleIds
    Build-ModulePanel $ui.pnlRestoreModules $script:RestoreChecks -Restore -Extra $script:RestoreExtraIds
    Update-PresetList
    Show-ModuleSizes
    Update-BackupRootInfo
    Update-BackupList
})
function Update-UiFromConfig {
    Build-ModulePanel $ui.pnlBackupModules $script:BackupChecks -Extra $script:DetectedModuleIds -Hide $script:AbsentModuleIds
    Build-ModulePanel $ui.pnlRestoreModules $script:RestoreChecks -Restore -Extra $script:RestoreExtraIds
    Update-PresetList
    Set-OptionDefaults
    Show-ModuleSizes
    $script:SuppressThreadSave = $true
    $ui.cmbThreads.SelectedItem = "$([int]$script:Settings.Threads)"
    $script:SuppressThreadSave = $false
    Set-RestoreDefaults
    Build-LinksPanel
    Update-BackupRootInfo
    Update-BackupList
    if ($script:SelectedBackup) { $ui.dgBackups.SelectedItem = $null }
    Update-SchoolUi
}
# Standort-Profile (Kopfzeile)
function Update-SchoolUi {
    $names = @($script:SettingsBase.Profiles | Where-Object { $_ -and "$($_.Name)".Trim() } | ForEach-Object { "$($_.Name)".Trim() })
    $script:SuppressSchool = $true
    $ui.cmbSchool.Items.Clear()
    if ($names.Count) {
        [void]$ui.cmbSchool.Items.Add('(keine)')
        foreach ($n in $names) { [void]$ui.cmbSchool.Items.Add($n) }
        $ui.cmbSchool.SelectedItem = $(if ($script:ActiveSchool) { "$($script:ActiveSchool.Name)" } else { '(keine)' })
        $ui.pnlSchool.Visibility = 'Visible'
    } else { $ui.pnlSchool.Visibility = 'Collapsed' }
    $script:SuppressSchool = $false
    $ui.lblSubTitle.Text = "Benutzerprofil-Migration  v$($script:Version)" + $(if ($script:ActiveSchool) { "  -  $($script:ActiveSchool.Name)" } else { '' })
}
$ui.cmbSchool.Add_SelectionChanged({
    if ($script:SuppressSchool -or $null -eq $ui.cmbSchool.SelectedItem) { return }
    $n = "$($ui.cmbSchool.SelectedItem)"; if ($n -eq '(keine)') { $n = '' }
    if ($n -eq "$($script:SettingsBase.ActiveProfile)") { return }
    if ($script:JobRunning) { Out-Console 'Waehrend eines Vorgangs kann der Standort nicht gewechselt werden.' 'Warning'; Update-SchoolUi; return }
    $script:PathRescan = $true   # anderer Standort: Befunde neu suchen
    Save-LocalSetting 'ActiveProfile' $n
    $script:SelectedBackup = $null
    Update-UiFromConfig
    try { Invoke-HMPathCopyCheck } catch { Out-Console "Pfade: $($_.Exception.Message)" 'Warning' }
    Out-Console "Standort: $(if ($n) { $n } else { '(keiner - Grundeinstellungen)' }) - Backup-Ordner $(Get-BackupRoot)" 'Success'
})
function Open-Settings([string]$Tab = '') {
    if (Show-SettingsDialog -Tab $Tab) {
        Import-AppConfig
        $v = 0.0; try { $v = [double]$script:Settings.UiScale } catch { }
        $script:UiScaleAuto = ($v -le 0); Set-HMUiScale $(if ($v -le 0) { Get-HMAutoScale } else { $v }) -Quiet
        foreach ($e in $script:ConfigErrors) { Out-Console "Konfigurationsfehler: $e" 'Error' }
        Update-UiFromConfig
        try { Set-HMStatusTabVisibility; Update-HMStatusPage } catch { }
        if (-not $script:UserMode) { Invoke-UpdateCheck -Force }
    }
}
$ui.btnEditExceptions.Add_Click({ Open-Settings 'Ausnahmen' })
$ui.btnSettings.Add_Click({ Open-Settings })
$ui.btnSettings.Add_MouseRightButtonUp({
    $m = New-Object System.Windows.Controls.ContextMenu
    foreach ($e in @(@('Einstellungen (settings.json)', 'settings.json', 'settings.default.json'), @('Ausnahmelisten (exceptions.json)', 'exceptions.json', 'exceptions.default.json'), @('Eigene Module (modules.json)', 'modules.json', 'modules.default.json'))) {
        $mi = New-Object System.Windows.Controls.MenuItem
        $mi.Header = $e[0]; $mi.Tag = @($e[1], $e[2])
        $mi.Add_Click({ param($src) Edit-ConfigFile $src.Tag[0] $src.Tag[1] })
        [void]$m.Items.Add($mi)
    }
    $mi = New-Object System.Windows.Controls.MenuItem; $mi.Header = 'Config-Ordner oeffnen'
    $mi.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$($script:ConfigDir)`"" }); [void]$m.Items.Add($mi)
    $mi = New-Object System.Windows.Controls.MenuItem; $mi.Header = 'Log-Ordner oeffnen'
    $mi.Add_Click({ Start-Process explorer.exe -ArgumentList "`"$($script:LogDir)`"" }); [void]$m.Items.Add($mi)
    $m.PlacementTarget = $ui.btnSettings; $m.IsOpen = $true
})

# ============================================================================
# INFO
# ============================================================================
function Show-About {
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Info" Width="480" Height="410" WindowStartupLocation="CenterOwner" ResizeMode="NoResize" Background="#FF1E1E2E">
  <StackPanel Margin="20">
    <Image x:Name="img" Width="110" Height="110" RenderOptions.BitmapScalingMode="HighQuality"/>
    <TextBlock Text="HUMig v2" FontSize="28" FontWeight="Bold" Foreground="#FFCDD6F4" HorizontalAlignment="Center" Margin="0,8,0,0"/>
    <TextBlock Text="Benutzerprofil-Migration" FontSize="14" Foreground="#FFA6ADC8" HorizontalAlignment="Center"/>
    <TextBlock x:Name="ver" FontSize="12" Foreground="#FF89B4FA" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" Margin="0,8,0,0"/>
    <TextBlock x:Name="src" FontSize="11" Foreground="#FF89B4FA" HorizontalAlignment="Center" Margin="0,4,0,0" Cursor="Hand" TextDecorations="Underline" ToolTip="Projektseite im Browser oeffnen"/>
    <TextBlock x:Name="lic" Text="Nutzungslizenz - siehe LICENSE" FontSize="11" Foreground="#FF89B4FA" HorizontalAlignment="Center" Margin="0,2,0,0" Cursor="Hand" TextDecorations="Underline" ToolTip="Lizenz anzeigen"/>
  </StackPanel>
</Window>
"@
    $w = [System.Windows.Markup.XamlReader]::Parse($x)
    if ($script:LogoImage) { $w.FindName('img').Source = $script:LogoImage }
    if ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $inst = Get-HMInstalledInfo
    $uc = Get-HMUpdateConfig $script:ConfigDir
    $chk = if ($inst -and "$($inst.Check)") { "$($inst.Check)" -replace '\b([0-9A-Fa-f]{8})[0-9A-Fa-f]{32}\b', '$1...' } else { '' }
    $w.FindName('ver').Text = "Version $($script:Version)  |  PowerShell $($PSVersionTable.PSVersion)`nKanal $(if ($uc.UseBranch) { "Branch $($uc.Branch)" } else { Format-HMChannel $uc.Channel })$(if ($uc.RequireSignature) { ', nur signierte Updates' })" + $(if ($chk) { "`ninstalliert $($inst.Date), geprueft: $chk" } else { '' })
    $w.FindName('src').Text = "github.com/$($script:UpdateOwner)/$($script:UpdateRepo)"
    # ueber den Explorer oeffnen -> Browser laeuft als angemeldeter Benutzer, nicht erhoeht
    $w.FindName('src').Add_MouseLeftButtonUp({ try { Open-HMUrl "https://github.com/$($script:UpdateOwner)/$($script:UpdateRepo)" } catch { } })
    $w.FindName('lic').Add_MouseLeftButtonUp({
        $lf = Join-Path $script:AppRoot 'LICENSE'
        try { if (Test-Path -LiteralPath $lf) { Start-Process -FilePath notepad.exe -ArgumentList "`"$lf`"" } else { Open-HMUrl "https://github.com/$($script:UpdateOwner)/$($script:UpdateRepo)/blob/main/LICENSE" } } catch { }
    })
    $w.Owner = $script:Window; Set-HMWindowScale $w
    [void]$w.ShowDialog()
}
# Anleitung (F1 / Knopf): zuerst die Online-Fassung (GitHub Pages, immer der neueste Stand); ohne Internet die Fassung
# aus dem Repo zur eigenen Version, sonst die lokale Kopie
$script:ManualUrl = 'https://chiliapple.github.io/HUMig/Docs/Anleitung.html'
function Show-HMManual {
    # Ziele der Reihe nach: Kopie im Tool-Ordner (bleibt aktuell) -> sonst eine Ablage, die dem aktuellen Benutzer gehoert
    # (Benutzer-Modus: eigenes LocalAppData; Administrator: Oeffentliche Dokumente, lesbar fuer den angemeldeten Benutzer)
    $script:ManualLocal = Join-Path $script:AppRoot 'Docs\Anleitung.html'
    $alt = if ($script:UserMode) { Join-Path $env:LOCALAPPDATA 'HUMig\Anleitung.html' } else { Join-Path ([Environment]::GetFolderPath('CommonDocuments')) 'HUMig_Anleitung.html' }
    Out-Console 'Anleitung wird geladen ...' 'Debug'
    Invoke-AsyncCommand -ScriptBlock {
        param($url, $token, $owner, $repo, $branch, $targets)
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        # Online-Anleitung erreichbar? (GitHub Pages, immer aktuell) - dann im Browser oeffnen
        try {
            $h = Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
            if ([int]$h.StatusCode -eq 200) { return "URL:$url" }
        } catch { }
        $dl = Join-Path $env:TEMP ('HUMig_Anleitung_{0}.html' -f [guid]::NewGuid().ToString('N'))
        try {
            $rel = 'Docs/Anleitung.html'
            if ($token) {
                $h = @{ Accept = 'application/vnd.github.v3.raw'; 'User-Agent' = 'HUMig'; Authorization = "token $token" }
                Invoke-WebRequest "https://api.github.com/repos/$owner/$repo/contents/${rel}?ref=$branch" -Headers $h -UseBasicParsing -TimeoutSec 20 -OutFile $dl -ErrorAction Stop
            } else {
                Invoke-WebRequest "https://raw.githubusercontent.com/$owner/$repo/$branch/$rel" -Headers @{ 'User-Agent' = 'HUMig' } -UseBasicParsing -TimeoutSec 20 -OutFile $dl -ErrorAction Stop
            }
            if ((Get-Item -LiteralPath $dl).Length -lt 1000) { return 'ERR:Datei leer' }
            $why = ''
            foreach ($t in @($targets)) {
                try {
                    $d = Split-Path $t
                    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force -ErrorAction Stop | Out-Null }
                    # ueberschreiben (Inhalt ersetzen) statt verschieben: klappt auch, wenn die alte Datei einem anderen Konto gehoert
                    Copy-Item -LiteralPath $dl -Destination $t -Force -ErrorAction Stop
                    if ((Get-Item -LiteralPath $t).Length -eq (Get-Item -LiteralPath $dl).Length) { return "OK:$t" }
                } catch { $why = $_.Exception.Message }
            }
            return "ERR:nicht speicherbar ($why)"
        } catch { return "ERR:$($_.Exception.Message)" }
        finally { Remove-Item -LiteralPath $dl -Force -ErrorAction SilentlyContinue }
    } -ArgumentList @($script:ManualUrl, (Read-GitHubToken), $script:UpdateOwner, $script:UpdateRepo, $(if ($script:UpdateCfg -and $script:UpdateCfg.UseBranch) { $script:UpdateBranch } else { "v$($script:Version)" }), @($script:ManualLocal, $alt)) -TimeoutSec 30 -OnComplete {
        param($r)
        $f = $null
        if ("$r" -match '^URL:(.+)$') {
            Out-Console 'Anleitung geoeffnet (online, immer der neueste Stand)' 'Debug'
            try { Open-HMUrl $Matches[1] } catch { Out-Console "Anleitung konnte nicht geoeffnet werden: $($_.Exception.Message)" 'Error' }
            return
        }
        if ("$r" -match '^OK:(.+)$') { $f = $Matches[1]; Out-Console 'Anleitung geoeffnet (Fassung zur eigenen Version von GitHub)' 'Debug' }
        elseif (Test-Path -LiteralPath $script:ManualLocal) { $f = $script:ManualLocal; Out-Console "Aktuelle Anleitung nicht ladbar ($("$r" -replace '^ERR:', '')) - lokale Anleitung geoeffnet" 'Warning' }
        else { Out-Console "Anleitung nicht verfuegbar: $("$r" -replace '^ERR:', '')" 'Error'; return }
        # ueber den Explorer oeffnen: Browser startet im Kontext des angemeldeten Benutzers (nicht erhoeht);
        # laeuft HUMig unter einem anderen Konto: Standard-Browser des Desktop-Benutzers (sonst fragt Windows jedes Mal)
        try { Open-HMFile $f } catch { Out-Console "Anleitung konnte nicht geoeffnet werden: $($_.Exception.Message)" 'Error' }
    }
}
$ui.btnAbout.Add_Click({ Show-About })
$ui.btnWizard.Add_Click({ Show-HMWizard })
$ui.btnRemote.Add_Click({ Show-HMRemoteDialog })
$ui.btnHelp.Add_Click({ Show-HMManual })
$script:Window.Add_PreviewKeyDown({ param($s, $e) if ("$($e.Key)" -eq 'F1') { $e.Handled = $true; Show-HMManual } })
$ui.imgLogo.Add_MouseLeftButtonUp({ Show-About })

# ============================================================================
# UPDATE (GitHub)
# ============================================================================
function Get-GitHubTokenFile { return (Join-Path $script:ConfigDir ('GitHubToken_{0}.xml' -f ("$($env:USERDOMAIN)_$($env:USERNAME)" -replace '[^\w\.\-]', '_'))) }
function Read-GitHubToken {
    if ("$env:HUMIG_GITHUB_TOKEN".Trim()) { return "$env:HUMIG_GITHUB_TOKEN".Trim() }
    $f = Get-GitHubTokenFile
    if (Test-Path -LiteralPath $f) { try { $c = Import-Clixml -Path $f; if ($c -is [System.Management.Automation.PSCredential]) { return $c.GetNetworkCredential().Password.Trim() } } catch { } }
    return ''
}
function Get-HMInstalledInfo {
    $f = Join-Path $script:ConfigDir 'installed.json'
    if (Test-Path -LiteralPath $f) { try { return (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
    return $null
}
function Format-HMChannel([string]$Channel) { if ($Channel -eq 'Test') { return 'Test' } elseif ($Channel -eq 'Branch') { return 'Entwicklung (Branch)' } else { return 'Stabil' } }
# Update-Pruefung: Kanal Stabil = neuestes freigegebenes Release, Test = neuestes Release inkl. Vorab-Releases
# Ergebnis 30 Minuten merken (%LOCALAPPDATA%\HUMig\updatecheck.json) - ohne Anmeldung erlaubt GitHub nur 60 Abfragen je Stunde
# und oeffentlicher IP, die sich alle Geraete eines Standorts teilen. Ist die Grenze erreicht, wird bis zu ihrem Ende nicht
# mehr gefragt. -Force: immer neu fragen (nach Einstellungen, Token, Signieren).
function Get-HMUpdateCacheFile { return (Join-Path $env:LOCALAPPDATA 'HUMig\updatecheck.json') }
function Read-HMUpdateCache {
    try { $f = Get-HMUpdateCacheFile; if (Test-Path -LiteralPath $f) { return (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json) } } catch { }
    return $null
}
function Save-HMUpdateCache($Obj) {
    try {
        $f = Get-HMUpdateCacheFile; $d = Split-Path $f -Parent
        if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
        [IO.File]::WriteAllText($f, (ConvertTo-Json -InputObject $Obj -Depth 4), (New-Object Text.UTF8Encoding $false))
    } catch { }
}
function Get-HMUpdateCacheKey($Cfg) { return "$($Cfg.Owner)/$($Cfg.Repo)|$($Cfg.Channel)|$([bool]$Cfg.RequireSignature)|$([bool]$Cfg.UseBranch)|$($Cfg.Branch)" }
function Format-HMRateUntil([string]$Until) {
    $d = [datetime]::MinValue
    if ([datetime]::TryParse($Until, [ref]$d)) { return $(if ($d.Date -eq (Get-Date).Date) { $d.ToString('HH:mm') } else { $d.ToString('dd.MM. HH:mm') }) }
    return 'in einer Stunde'
}
function Invoke-UpdateCheck([switch]$Force) {
    $cfg = Get-HMUpdateConfig $script:ConfigDir
    $script:UpdateCfg = $cfg
    $key = Get-HMUpdateCacheKey $cfg
    $c = Read-HMUpdateCache
    if (-not $Force -and $c) {
        $until = [datetime]::MinValue
        if ("$($c.RateUntil)" -and [datetime]::TryParse("$($c.RateUntil)", [ref]$until) -and $until -gt (Get-Date)) {
            Out-Console "Update-Check: GitHub-Abfragegrenze erreicht - naechster Versuch ab $(Format-HMRateUntil "$($c.RateUntil)") (Abhilfe: Rechtsklick auf 'Update' > GitHub-Token)" 'Debug'
            return
        }
        $t = [datetime]::MinValue
        if ("$($c.Key)" -eq $key -and $c.Result -and [datetime]::TryParse("$($c.Time)", [ref]$t) -and ((Get-Date) - $t).TotalMinutes -lt 30 -and $t -le (Get-Date)) {
            Show-HMUpdateCheckResult $c.Result
            return
        }
    }
    Invoke-AsyncCommand -ScriptBlock {
        param($lib, $token, $cfg)
        try {
            . $lib
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
            if ($cfg.UseBranch) {
                $h = @{ Accept = 'application/vnd.github.v3.raw'; 'User-Agent' = 'HUMig' }
                if ($token) { $h.Authorization = "token $token" }
                $r = Invoke-WebRequest "https://api.github.com/repos/$($cfg.Owner)/$($cfg.Repo)/contents/HUMig.ps1?ref=$($cfg.Branch)" -Headers $h -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop
                $text = if ($r.Content -is [byte[]]) { [System.Text.Encoding]::UTF8.GetString($r.Content) } else { [string]$r.Content }
                if ($text -match "\`$script:Version\s*=\s*'([0-9\.]+)'") { return [pscustomobject]@{ Version = $Matches[1]; Tag = "Branch $($cfg.Branch)"; Prerelease = $false; Branch = $true } }
                return 'ERR:Version im Branch nicht gefunden'
            }
            $rel = Select-HMRelease @(Get-HMReleases $cfg.Owner $cfg.Repo $token) $cfg.Channel -SignedOnly:$cfg.RequireSignature
            if (-not $rel) { return 'NONE' }
            return [pscustomobject]@{ Version = "$($rel.Version)"; Tag = $rel.Tag; Prerelease = $rel.Prerelease; Branch = $false; Manifest = [bool]$rel.ManifestUrl }
        } catch {
            $rl = ''; try { $rl = Get-HMGitHubRateLimit $_ } catch { }
            if ($rl) { return "RATE:$rl" }
            $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch { }
            if ($code -in 401, 403, 404) { return "AUTH:$code" }
            return "ERR:$($_.Exception.Message)"
        }
    } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), (Read-GitHubToken), $cfg) -TimeoutSec 40 -State @{ Key = $key } -OnComplete {
        param($r, $st)
        if ("$r" -match '^RATE:(.+)$') { Save-HMUpdateCache ([ordered]@{ Key = $st.Key; Time = (Get-Date).ToString('s'); RateUntil = $Matches[1]; Result = $null }) }
        elseif ($r -and ($r -isnot [string] -or "$r" -eq 'NONE')) { Save-HMUpdateCache ([ordered]@{ Key = $st.Key; Time = (Get-Date).ToString('s'); RateUntil = ''; Result = $r }) }
        Show-HMUpdateCheckResult $r
    }
}
function Show-HMUpdateCheckResult($r) {
    $cfg = $script:UpdateCfg
    $chan = if ($cfg.UseBranch) { "Branch $($cfg.Branch)" } else { "Kanal $(Format-HMChannel $cfg.Channel)" }
    if ($r -and $r -isnot [string] -and $r.Version) {
        $cmp = 0; try { $cmp = ([Version]"$($r.Version)").CompareTo([Version]$script:Version) } catch { }
        if ($cmp -gt 0) {
            Out-Console "UPDATE VERFUEGBAR: v$($r.Version)$(if ($r.Prerelease) { ' (Test)' }) - aktuell v$($script:Version), $chan - Button 'Update' druecken" 'Warning'
            $ui.btnUpdate.Content = "Update v$($r.Version)$(if ($r.Prerelease) { ' (Test)' })"
            $ui.btnUpdate.Background = [System.Windows.Media.Brushes]::Gold
            $ui.btnUpdate.Foreground = Get-ConsoleBrush '#FF1E1E2E'
        } else {
            Out-Console "Version aktuell: v$($script:Version) ($chan)" 'Debug'
            $ui.btnUpdate.Content = 'Update'
            $ui.btnUpdate.ClearValue([System.Windows.Controls.Control]::BackgroundProperty)
            $ui.btnUpdate.ClearValue([System.Windows.Controls.Control]::ForegroundProperty)
        }
    } elseif ("$r" -eq 'NONE') { Out-Console "Update-Check: kein $(if ($cfg.RequireSignature) { 'signiertes ' })Release im $chan" 'Debug' }
    elseif ("$r" -match '^RATE:(.+)$') { Out-Console "Update-Check: GitHub-Abfragegrenze erreicht (ohne Anmeldung 60 Abfragen je Stunde fuer alle Geraete hinter derselben Internet-Adresse) - wieder ab $(Format-HMRateUntil $Matches[1]). Abhilfe: Rechtsklick auf 'Update' > GitHub-Token (Nur-Lese-Token)" 'Warning' }
    elseif ("$r" -match '^AUTH:') { Out-Console "Update-Check: Repo $($cfg.Owner)/$($cfg.Repo) nicht erreichbar (privat? Rechtsklick auf 'Update' > GitHub-Token)" 'Debug' }
    else { Out-Console "Update-Check nicht moeglich: $("$r" -replace '^ERR:', '')" 'Debug' }
}
function Start-HMPull([string]$Version = '') {
    if ($script:JobRunning) { Out-Console 'Waehrend eines Backups/Restores kein Update.' 'Warning'; return }
    $pull = Join-Path $script:AppRoot 'Pull.ps1'
    if (-not (Test-Path -LiteralPath $pull)) { Out-Console 'Pull.ps1 fehlt im Tool-Ordner.' 'Error'; return }
    $cfg = Get-HMUpdateConfig $script:ConfigDir
    $what = if ($Version) { "Version $Version" } elseif ($cfg.UseBranch) { "den Entwicklungsstand (Branch $($cfg.Branch), ohne Pruefsumme)" } else { "die neueste Version im Kanal $(Format-HMChannel $cfg.Channel)" }
    if (-not (Confirm-Action "HUMig schliessen, $what von GitHub laden$(if ($Version -or -not $cfg.UseBranch) { ', pruefen' }) und neu starten?`n`nEigene Daten und Einstellungen bleiben erhalten.")) { return }
    $pa = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$pull`"", '-WaitPid', $PID)
    if ($Version) { $pa += @('-Version', $Version) }
    if ($script:UserMode) {
        # Benutzer-Modus: Update braucht Administratorrechte (Tool-Ordner ist fuer Benutzer nur lesbar).
        # Ein Hilfsprozess im Benutzerkonto startet Pull.ps1 erhoeht (UAC, Admin-Anmeldung) ohne Neustart
        # und startet danach HUMig wieder im Benutzer-Modus - auch wenn die UAC-Abfrage abgelehnt wird.
        if (-not (Confirm-Action "Das Update braucht Administratorrechte - Windows fragt gleich nach der Anmeldung eines Administrators.`n`nDanach startet HUMig wieder im Benutzer-Modus. Fortfahren?")) { return }
        $pa += '-NoStart'
        $argList = ($pa | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ','
        $uexe = Join-Path $script:AppRoot 'HUMig-Benutzer.exe'
        $ucmd = Join-Path $script:AppRoot 'Start-Benutzer.cmd'
        $helper = @"
`$ErrorActionPreference = 'SilentlyContinue'
try { Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @($argList) -WorkingDirectory '$($script:AppRoot -replace "'", "''")' -ErrorAction Stop } catch { }
Wait-Process -Id $PID -Timeout 60
if (Test-Path -LiteralPath '$($uexe -replace "'", "''")') { Start-Process -FilePath '$($uexe -replace "'", "''")' -WorkingDirectory '$($script:AppRoot -replace "'", "''")' }
elseif (Test-Path -LiteralPath '$($ucmd -replace "'", "''")') { Start-Process -FilePath '$($ucmd -replace "'", "''")' -WorkingDirectory '$($script:AppRoot -replace "'", "''")' -WindowStyle Hidden }
"@
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($helper))
        Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-EncodedCommand', $enc) -WorkingDirectory $script:AppRoot -WindowStyle Hidden
        $script:Window.Close()
        return
    }
    Start-Process powershell.exe -ArgumentList $pa -WorkingDirectory $script:AppRoot
    $script:Window.Close()
}
# Andere Version / Vorversion waehlen
function Show-HMVersionPicker {
    if ($script:JobRunning) { Out-Console 'Waehrend eines Backups/Restores nicht moeglich.' 'Warning'; return }
    Out-Console 'Versionen werden von GitHub gelesen ...' 'Info'
    Invoke-AsyncCommand -ScriptBlock {
        param($lib, $token, $owner, $repo)
        . $lib
        try { @(Get-HMReleases $owner $repo $token) }
        catch {
            $rl = ''; try { $rl = Get-HMGitHubRateLimit $_ } catch { }
            if ($rl) { "FEHLER: RATE:$rl" } else { "FEHLER: $($_.Exception.Message)" }
        }
    } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), (Read-GitHubToken), $script:UpdateOwner, $script:UpdateRepo) -TimeoutSec 40 -OnComplete {
        param($r)
        if ($r -is [string]) {
            if ("$r" -match 'RATE:(.+)$') { Out-Console "Versionen nicht lesbar: GitHub-Abfragegrenze erreicht (ohne Anmeldung 60 Abfragen je Stunde fuer alle Geraete hinter derselben Internet-Adresse) - wieder ab $(Format-HMRateUntil $Matches[1]). Abhilfe: Rechtsklick auf 'Update' > GitHub-Token (Nur-Lese-Token)" 'Warning' }
            else { Out-Console "Versionen nicht lesbar: $($r -replace '^FEHLER: ', '')" 'Error' }
            return
        }
        $list = @($r | Where-Object { $_ -and $_.Version })
        if (-not $list.Count) { Out-Console 'Keine Releases gefunden.' 'Warning'; return }
        $rows = New-Object System.Collections.Generic.List[object]
        foreach ($x in $list) {
            $cmp = 0; try { $cmp = ([Version]"$($x.Version)").CompareTo([Version]$script:Version) } catch { }
            $first = @("$($x.Notes)" -split "`r?`n" | Where-Object { "$_".Trim() -and "$_" -notmatch '^\s*#' } | ForEach-Object { ("$_".Trim().TrimStart('-', ' ', '*') -replace '\*\*|`', '') })[0]
            $rows.Add(@("$($x.Version)", $(if ($x.Prerelease) { 'Test' } else { 'Stabil' }), $(if ($cmp -eq 0) { 'installiert' } elseif ($cmp -lt 0) { 'aelter' } else { 'neuer' }), "$($x.Date)", $(if ($x.ManifestUrl) { 'ja' } else { 'nein' }), $(if ($x.SignatureUrl) { 'ja' } else { 'nein' }), "$first"))
        }
        Show-DataGridWindow -Title 'HUMig - Version waehlen (Vorversion / Test-Version)' -Width 1100 -Height 520 `
            -Columns @('Version', 'Kanal', 'Stand', 'Datum', 'Pruefsumme', 'Signatur', 'Aenderungen') -Rows $rows.ToArray() `
            -CountText "Installiert: v$($script:Version) - Version markieren, dann 'Diese Version installieren'. Eigene Daten und Einstellungen bleiben erhalten.$(if ($script:UpdateCfg.RequireSignature) { ' Nur signierte Versionen sind installierbar.' } else { ' Versionen bis 2.0.52 haben keine Pruefsumme.' })" `
            -Actions @(@{ Text = 'Diese Version installieren'; Color = '#FFA6E3A1'; Handler = {
                param($sel, $win, $ctx)
                $v = "$(@($sel)[0].Version)"
                if (-not $v) { return }
                if ((Get-HMUpdateConfig $script:ConfigDir).RequireSignature -and "$(@($sel)[0].Signatur)" -ne 'ja') {
                    [void](Show-HMDialogBox -Owner $win -Text "Version $v ist nicht signiert und kann nicht installiert werden (nur signierte Updates - Einstellungen > Update)." -Title 'HUMig' -Mode 'OK' -Icon 'Warning'); return
                }
                try { $win.Close() } catch { }
                Start-HMPull -Version $v
            } })
    }
}
# Release signieren - nur auf dem PC des Herausgebers (privater Schluessel des Signatur-Zertifikats vorhanden)
function Get-HMSignTokenFile { return (Join-Path $env:APPDATA 'HUMig\GitHubSignToken.xml') }
function Read-HMSignToken {
    $f = Get-HMSignTokenFile
    if (Test-Path -LiteralPath $f) { try { $c = Import-Clixml -Path $f; if ($c -is [System.Management.Automation.PSCredential]) { return $c.GetNetworkCredential().Password.Trim() } } catch { } }
    return ''
}
function Test-HMCanSign { return [bool](Get-HMSigningCert (Get-HMUpdateConfig $script:ConfigDir).SignerThumbprint) }
# Schreib-Token (Signieren/Freigeben): gespeicherten nehmen oder abfragen und verschluesselt speichern (DPAPI, nur dieser Benutzer)
function Get-HMSignTokenOrPrompt($Cfg) {
    $tok = Read-HMSignToken
    if ($tok) { return $tok }
    $c = Get-Credential -UserName 'github' -Message "GitHub-Token mit Schreibrecht fuer $($Cfg.Owner)/$($Cfg.Repo) als Kennwort eingeben (Fine-grained PAT, 'Contents: Read and write'). Wird verschluesselt nur fuer deinen Windows-Benutzer gespeichert."
    if (-not $c) { return '' }
    $tok = $c.GetNetworkCredential().Password.Trim()
    if (-not $tok) { return '' }
    $f = Get-HMSignTokenFile
    try { New-Item -ItemType Directory -Path (Split-Path $f -Parent) -Force | Out-Null; $c | Export-Clixml -Path $f -Force } catch { Out-Console "Token nicht gespeichert: $($_.Exception.Message)" 'Warning' }
    return $tok
}
#region HMSign - reine Funktionen fuer "Release signieren" (ohne Fenster testbar, .github\tests\Signieren.Tests.ps1)
# Eine Zeile je Release fuer die Bestaetigung: Ergebnis des Abgleichs der Pruefsummen-Datei mit dem lokalen Stand
function Get-HMSignCheckLine([string]$Tag, $Check) {
    if (-not $Check) { return "${Tag}: nicht abgeglichen" }
    switch ("$($Check.State)") {
        'gleich' { return "${Tag}: gleich wie der lokale Stand" }
        'abweichend' { return "${Tag}: WEICHT vom lokalen Stand ab ($(@($Check.Diff).Count) Datei(en))" }
    }
    $why = "$($Check.Text)".Trim()
    # Ordner des lokalen Stands am Ende weglassen: letzte " (" vor einem Pfad (Laufwerk oder \\), Klammern im Pfad
    # wie "Program Files (x86)" bleiben dabei Teil des weggelassenen Ordners
    if ($why.EndsWith(')')) {
        $ms = [regex]::Matches($why, '\s\((?=[A-Za-z]:\\|\\\\)')
        if ($ms.Count) { $why = $why.Substring(0, $ms[$ms.Count - 1].Index).TrimEnd() }
    }
    if ($why -match '^nicht mit lokalem Stand abgeglichen, (.+)$') { return "${Tag}: nicht abgeglichen, $($Matches[1])" }
    if ($why -match '^nicht abgleichbar: (.+)$') { $why = $Matches[1] }
    return "${Tag}: nicht abgeglichen: $(if ($why) { $why } else { 'unbekannter Grund' })"
}
# Abgleich je Release aus dem Ergebnis des Hintergrundlaufs. Fehlt er (Fehler, Zeitgrenze), gilt das Release als nicht abgeglichen
# und wird wie bisher signiert - der Abgleich verhindert das Signieren nie.
function Get-HMSignChecks([string[]]$Tags, $Result) {
    $why = ''
    if (-not $Result) { $why = 'keine Antwort' }
    elseif ($Result -is [string]) { $why = "$Result" -replace '^FEHLER:\s*', '' }
    elseif ("$($Result.Err)") { $why = "$($Result.Err)" }
    $by = @{}
    if (-not $why) { foreach ($c in @($Result.Checks | Where-Object { $_ -and "$($_.Tag)" })) { $by["$($c.Tag)"] = $c } }
    return @(foreach ($tg in @($Tags | Where-Object { $_ })) {
        if ($by.ContainsKey($tg)) { $by[$tg] }
        else { [pscustomobject]@{ Tag = $tg; State = 'Fehler'; Text = $(if ($why) { $why } else { 'kein Ergebnis' }); Diff = @() } }
    })
}
# Was gefragt und was signiert wird. Mismatch: Releases mit gleicher Version und anderem Inhalt (nur dann zweite Rueckfrage).
function Get-HMSignPlan([string[]]$Tags, $Checks) {
    $tags = @($Tags | Where-Object { $_ })
    $by = @{}; foreach ($c in @($Checks | Where-Object { $_ })) { $by["$($c.Tag)"] = $c }
    $lines = @(foreach ($tg in $tags) { Get-HMSignCheckLine $tg $by[$tg] })
    $bad = @(foreach ($tg in $tags) { if ($by.ContainsKey($tg) -and "$($by[$tg].State)" -eq 'abweichend') { $by[$tg] } })
    $confirm = "Diese Releases jetzt mit deinem Zertifikat signieren?`n`n$($lines -join "`n")`n`nDanach werden sie allen HUMig-Installationen als Update angeboten (je nach Kanal Stabil/Test)."
    $mis = ''
    if ($bad.Count) {
        $det = @(foreach ($b in $bad) {
            $dl = @($b.Diff)
            "$($b.Tag):`n" + (@($dl | Select-Object -First 8 | ForEach-Object { "   $_" }) -join "`n") + $(if ($dl.Count -gt 8) { "`n   ... und $($dl.Count - 8) weitere" } else { '' })
        })
        $mis = "Die Pruefsummen-Datei auf GitHub weicht bei gleicher Version vom lokalen Stand ab:`n`n$($det -join "`n`n")`n`nTrotzdem signieren? Die Signatur bestaetigt dann den Stand auf GitHub, nicht deinen lokalen.`n`nJa = trotzdem signieren`nNein = diese Releases auslassen, die anderen signieren"
    }
    return [pscustomobject]@{ Tags = $tags; Lines = $lines; ConfirmText = $confirm; Mismatch = @($bad | ForEach-Object { "$($_.Tag)" }); MismatchText = $mis }
}
# Antwort auf die zweite Rueckfrage -> Parameter fuer Invoke-HMReleaseSigning, ausgelassene und zu signierende Releases.
# OnMismatch 'Sign' NUR nach ausdruecklichem Ja in der zweiten Rueckfrage, sonst 'Skip': findet erst der Signier-Lauf eine echte
# Abweichung (Abgleich vorher gescheitert, Datei inzwischen ersetzt), wird dieses Release nicht ohne Rueckfrage signiert.
# 'Skip' laesst dort nur wirklich abweichende aus (gleiche Version, anderer Inhalt), nicht abgleichbare werden signiert.
# SignTags ist nie leer, wenn signiert wird: leer heisst "nichts signieren" (eine leere Liste wuerde in Core-Update ALLE
# unsignierten Releases signieren).
function Get-HMSignDecision($Plan, [string]$Answer) {
    $skip = @()
    $mode = $(if (@($Plan.Mismatch).Count -and $Answer -eq 'Yes') { 'Sign' } else { 'Skip' })
    if ($mode -eq 'Skip') { $skip = @($Plan.Mismatch) }
    $sign = @(@($Plan.Tags) | Where-Object { $_ -and $skip -notcontains $_ })
    return [pscustomobject]@{ OnMismatch = $mode; Skipped = $skip; SignTags = $sign }
}
# Zeile je Ergebnis des Signier-Laufs: erst dort erkannte Abweichung ist kein Fehler, sondern ein Hinweis mit dem naechsten Schritt
function Get-HMSignResultLine($Item) {
    if ($Item.Ok) { return [pscustomobject]@{ Text = "$($Item.Tag): $($Item.Text)"; Level = 'Success' } }
    if ("$($Item.Text)" -match '^nicht signiert: weicht vom lokalen Stand') { return [pscustomobject]@{ Text = "$($Item.Tag): weicht ab, nicht signiert: Release signieren erneut starten, dann kommt die Rueckfrage"; Level = 'Info' } }
    return [pscustomobject]@{ Text = "$($Item.Tag): $($Item.Text)"; Level = 'Error' }
}
#endregion HMSign
# Merkmal "Signieren laeuft": ein zweiter Klick startet keinen zweiten Ablauf. Jeder Ausgang setzt es zurueck (Stop-HMSigning).
$script:SignBusy = $false
function Stop-HMSigning { $script:SignBusy = $false }
function Start-HMReleaseSigning {
    if ($script:JobRunning) { Out-Console 'Waehrend eines Backups/Restores nicht moeglich.' 'Warning'; return }
    if ($script:SignBusy) { Out-Console 'Signieren laeuft bereits - bitte warten, bis der laufende Ablauf fertig ist.' 'Warning'; return }
    $cfg = Get-HMUpdateConfig $script:ConfigDir
    if (-not (Get-HMSigningCert $cfg.SignerThumbprint)) { Out-Console "Signatur-Zertifikat $($cfg.SignerThumbprint) mit privatem Schluessel ist auf diesem PC nicht vorhanden." 'Error'; return }
    $tok = Get-HMSignTokenOrPrompt $cfg
    if (-not $tok) { return }
    # ohne Hintergrund-Pool kehrt Invoke-AsyncCommand sofort zurueck (kein OnComplete) - das Merkmal bliebe sonst haengen
    if (-not $script:RunspacePool) { Out-Console 'Signieren nicht moeglich: Hintergrundlaeufe sind nicht bereit - HUMig neu starten.' 'Error'; return }
    $script:SignBusy = $true
    # Kontext je Lauf (State der Hintergrundlaeufe), kein gemeinsamer Zustand zwischen zwei Starts
    $ctx = [pscustomobject]@{ Owner = $cfg.Owner; Repo = $cfg.Repo; Thumb = $cfg.SignerThumbprint; Token = $tok; Tags = @(); Releases = @() }
    Out-Console 'Releases ohne Signatur werden gesucht ...' 'Info'
    try {
        Invoke-AsyncCommand -ScriptBlock {
            param($lib, $tok, $owner, $repo)
            try {
                . $lib
                try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
                $l = @(Get-HMReleases $owner $repo $tok | Where-Object { $_.ManifestUrl -and -not $_.SignatureUrl })
                return [pscustomobject]@{ Tags = @($l | ForEach-Object { "$($_.Tag)" }); Releases = $l; Err = '' }
            } catch { return [pscustomobject]@{ Tags = @(); Releases = @(); Err = "$($_.Exception.Message)" } }
        } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), $tok, $cfg.Owner, $cfg.Repo) -TimeoutSec 40 -State $ctx -OnComplete {
            param($r, $ctx)
            try {
                if (-not $r -or $r -is [string] -or $r.Err) { Out-Console "Releases nicht lesbar: $(if ($r -is [string]) { $r } else { $r.Err })" 'Error'; Stop-HMSigning; return }
                $tags = @($r.Tags | Where-Object { $_ })
                if (-not $tags.Count) { Out-Console 'Alle Releases mit Pruefsumme sind bereits signiert.' 'Success'; Stop-HMSigning; return }
                $ctx.Tags = $tags; $ctx.Releases = @($r.Releases)
                # Abgleich mit dem lokalen Stand als eigener Lauf mit eigener Zeitgrenze (je Release eine Pruefsummen-Datei):
                # scheitert er oder dauert er zu lange, wird wie bisher signiert ("nicht abgeglichen")
                Out-Console 'Pruefsummen-Dateien werden mit dem lokalen Stand abgeglichen ...' 'Info'
                Invoke-AsyncCommand -ScriptBlock {
                    param($lib, $tok, $rels)
                    try {
                        . $lib
                        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
                        return [pscustomobject]@{ Checks = @(Get-HMReleaseSignCheck $rels $tok); Err = '' }
                    } catch { return [pscustomobject]@{ Checks = @(); Err = "$($_.Exception.Message)" } }
                } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), $ctx.Token, @($ctx.Releases)) -TimeoutSec ([Math]::Min(300, 30 + 30 * $tags.Count)) -State $ctx -OnComplete {
                    param($cr, $ctx)
                    try {
                        $plan = Get-HMSignPlan $ctx.Tags (Get-HMSignChecks $ctx.Tags $cr)
                        if (-not (Confirm-Action $plan.ConfirmText 'Release signieren' -YesColor '#FFFAB387')) { Stop-HMSigning; return }
                        $ans = ''
                        if (@($plan.Mismatch).Count) { $ans = "$((Show-HMDialogBox -Owner $script:Window -Text $plan.MismatchText -Title 'Release signieren' -Mode 'YesNo' -Icon 'Warning' -Default 'No' -YesColor '#FFFAB387'))" }
                        $dec = Get-HMSignDecision $plan $ans
                        # ausgelassene Releases sind kein Fehler (Hinweis) und gehen gar nicht erst an den Signier-Lauf
                        if (-not @($dec.SignTags).Count) {
                            Out-Console "Nichts signiert: $(@($dec.Skipped) -join ', ') ausgelassen (weicht vom lokalen Stand ab)." 'Info'
                            Stop-HMSigning; return
                        }
                        if (@($dec.Skipped).Count) { Out-Console "Ausgelassen (weicht vom lokalen Stand ab): $(@($dec.Skipped) -join ', ')" 'Info' }
                        Out-Console "Signiere $(@($dec.SignTags) -join ', ') ..." 'Info'
                        Invoke-AsyncCommand -ScriptBlock {
                            param($lib, $owner, $repo, $tp, $tok, $tags, $onMis)
                            try { . $lib; return [pscustomobject]@{ Items = @(Invoke-HMReleaseSigning $owner $repo $tp $tok $tags -OnMismatch $onMis); Err = '' } }
                            catch { return [pscustomobject]@{ Items = @(); Err = "$($_.Exception.Message)" } }
                        } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), $ctx.Owner, $ctx.Repo, $ctx.Thumb, $ctx.Token, [string[]]@($dec.SignTags), $dec.OnMismatch) -TimeoutSec 180 -State $ctx -OnComplete {
                            param($res, $ctx)
                            try {
                                if (-not $res -or $res -is [string] -or $res.Err) { Out-Console "Signieren fehlgeschlagen: $(if ($res -is [string]) { $res } else { $res.Err })" 'Error'; return }
                                $items = @($res.Items | Where-Object { $_ })
                                foreach ($x in $items) { $ln = Get-HMSignResultLine $x; Out-Console $ln.Text $ln.Level }
                                if (@($items | Where-Object { -not $_.Ok -and "$($_.Text)" -match 'Schreibrecht' }).Count) {
                                    Remove-Item -LiteralPath (Get-HMSignTokenFile) -Force -ErrorAction SilentlyContinue
                                    Out-Console 'Gespeicherter Schreib-Token geloescht - beim naechsten Signieren neu eingeben.' 'Warning'
                                }
                                if (@($items | Where-Object { $_.Ok }).Count) { Out-Console 'Naechster Schritt: testen, dann Rechtsklick auf Update > Release freigeben.' 'Info' }
                                Invoke-UpdateCheck -Force
                            } finally { Stop-HMSigning }
                        }
                    } catch { Out-Console "Signieren: $($_.Exception.Message)" 'Error'; Stop-HMSigning }
                }
            } catch { Out-Console "Signieren: $($_.Exception.Message)" 'Error'; Stop-HMSigning }
        }
    } catch { Out-Console "Signieren: $($_.Exception.Message)" 'Error'; Stop-HMSigning }
}
# Release freigeben: neuestes signiertes Vorab-Release (Kanal Test), das neuer als die freigegebene Version ist -> Kanal Stabil
function Start-HMReleasePublish {
    if ($script:JobRunning) { Out-Console 'Waehrend eines Backups/Restores nicht moeglich.' 'Warning'; return }
    $cfg = Get-HMUpdateConfig $script:ConfigDir
    if (-not (Get-HMSigningCert $cfg.SignerThumbprint)) { Out-Console "Signatur-Zertifikat $($cfg.SignerThumbprint) mit privatem Schluessel ist auf diesem PC nicht vorhanden." 'Error'; return }
    $tok = Get-HMSignTokenOrPrompt $cfg
    if (-not $tok) { return }
    $script:PubCtx = [pscustomobject]@{ Owner = $cfg.Owner; Repo = $cfg.Repo; Thumb = $cfg.SignerThumbprint; Token = $tok }
    Out-Console 'Signierte Vorab-Releases werden gesucht ...' 'Info'
    Invoke-AsyncCommand -ScriptBlock {
        param($lib, $tok, $owner, $repo)
        try {
            . $lib
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
            $l = @(Get-HMReleases $owner $repo $tok)
            $stable = @($l | Where-Object { -not $_.Prerelease } | Select-Object -First 1)[0]
            $cand = @($l | Where-Object { $_.Prerelease -and $_.ManifestUrl -and $_.SignatureUrl -and (-not $stable -or $_.Version -gt $stable.Version) } | Select-Object -First 1)[0]
            $uns = @($l | Where-Object { $_.Prerelease -and -not $_.SignatureUrl -and (-not $stable -or $_.Version -gt $stable.Version) } | ForEach-Object { "$($_.Tag)" })
            return [pscustomobject]@{ Tag = $(if ($cand) { "$($cand.Tag)" } else { '' }); Stable = $(if ($stable) { "$($stable.Tag)" } else { '' }); Unsigned = $uns; Err = '' }
        } catch { return [pscustomobject]@{ Tag = ''; Stable = ''; Unsigned = @(); Err = "$($_.Exception.Message)" } }
    } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), $tok, $cfg.Owner, $cfg.Repo) -TimeoutSec 40 -OnComplete {
        param($r)
        if (-not $r -or $r -is [string] -or $r.Err) { Out-Console "Releases nicht lesbar: $(if ($r -is [string]) { $r } else { $r.Err })" 'Error'; $script:PubCtx = $null; return }
        $stable = if ($r.Stable) { $r.Stable } else { '-' }
        $uns = @($r.Unsigned | Where-Object { $_ })
        if (-not $r.Tag) {
            Out-Console "Kein signiertes Vorab-Release neuer als $stable.$(if ($uns.Count) { " Noch nicht signiert: $($uns -join ', ') - zuerst 'Release signieren'." })" 'Warning'
            $script:PubCtx = $null; return
        }
        $tag = $r.Tag
        if (-not (Confirm-Action "$tag jetzt freigeben?`n`nDanach ist es im Kanal Stabil die neueste Version und wird ALLEN HUMig-Installationen als Update angeboten.`nBisher freigegeben: $stable" 'Release freigeben')) { $script:PubCtx = $null; return }
        Out-Console "Gebe $tag frei ... (Signatur wird vorher erneut geprueft)" 'Info'
        $script:PubCtx | Add-Member -NotePropertyName Tag -NotePropertyValue $tag -Force
        $pc = $script:PubCtx
        Invoke-AsyncCommand -ScriptBlock {
            param($lib, $owner, $repo, $tag, $tp, $tok)
            try { . $lib; Publish-HMRelease $owner $repo $tag $tp $tok; return [pscustomobject]@{ Ok = $true; Auth = $false; Err = '' } }
            catch {
                $code = 0; try { $code = [int]$_.Exception.Response.StatusCode } catch { }
                if ($code -in 401, 403, 404) { return [pscustomobject]@{ Ok = $false; Auth = $true; Err = "kein Schreibrecht (HTTP $code) - Token pruefen" } }
                return [pscustomobject]@{ Ok = $false; Auth = $false; Err = "$($_.Exception.Message)" }
            }
        } -ArgumentList @((Join-Path $script:AppRoot 'Functions\Core-Update.ps1'), $pc.Owner, $pc.Repo, $tag, $pc.Thumb, $pc.Token) -TimeoutSec 60 -OnComplete {
            param($res)
            $tag = if ($script:PubCtx) { "$($script:PubCtx.Tag)" } else { '' }
            $script:PubCtx = $null
            if ($res -and $res -isnot [string] -and $res.Ok) { Out-Console "$tag ist freigegeben (Kanal Stabil) und wird allen Installationen als Update angeboten." 'Success'; Invoke-UpdateCheck -Force; return }
            $msg = if ($res -is [string]) { $res } elseif ($res) { $res.Err } else { 'keine Antwort' }
            Out-Console "Freigabe fehlgeschlagen: $msg" 'Error'
            if ($res -and $res -isnot [string] -and $res.Auth) {
                Remove-Item -LiteralPath (Get-HMSignTokenFile) -Force -ErrorAction SilentlyContinue
                Out-Console 'Gespeicherter Schreib-Token geloescht - beim naechsten Versuch neu eingeben.' 'Warning'
            }
        }
    }
}
$ui.btnUpdate.Add_Click({ Start-HMPull })
# Rechtsklick auf Update: andere Version / Einstellungen / Token
$cmUpd = New-Object System.Windows.Controls.ContextMenu
$miV = New-Object System.Windows.Controls.MenuItem; $miV.Header = 'Andere Version / Vorversion installieren ...'; $miV.Add_Click({ Show-HMVersionPicker })
$miS = New-Object System.Windows.Controls.MenuItem; $miS.Header = 'Update-Einstellungen (Kanal Stabil/Test, Signatur) ...'; $miS.Add_Click({ Open-Settings 'Update' })
$miT = New-Object System.Windows.Controls.MenuItem; $miT.Header = 'GitHub-Token (nur privates Repo) ...'
$miT.Add_Click({
    $f = Get-GitHubTokenFile
    $a = (Show-HMDialogBox -Owner $script:Window -Text ("Update-Quelle: $($script:UpdateOwner)/$($script:UpdateRepo)`nGespeicherter Token: $(if (Test-Path -LiteralPath $f) { 'vorhanden' } else { 'keiner' })`n`nNur fuer PRIVATE Repos noetig (Fine-grained PAT, nur 'Contents: Read').") -Title 'GitHub-Token' -Mode 'YesNoCancel' -Icon 'Question' -Labels @{ Yes = 'Token eingeben'; No = 'Token loeschen'; Cancel = 'Abbrechen' })
    if ($a -eq 'Yes') {
        $c = Get-Credential -UserName 'github' -Message 'GitHub-Token als Kennwort eingeben (wird verschluesselt gespeichert)'
        if ($c) { $c | Export-Clixml -Path $f -Force; Out-Console 'GitHub-Token gespeichert (DPAPI)' 'Success'; Invoke-UpdateCheck -Force }
    } elseif ($a -eq 'No') { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue; Out-Console 'GitHub-Token geloescht' 'Info' }
})
$miSep2 = New-Object System.Windows.Controls.Separator
$miSign = New-Object System.Windows.Controls.MenuItem; $miSign.Header = 'Release signieren (Herausgeber) ...'; $miSign.Add_Click({ Start-HMReleaseSigning })
$miPub = New-Object System.Windows.Controls.MenuItem; $miPub.Header = 'Release freigeben (Herausgeber) ...'; $miPub.Add_Click({ Start-HMReleasePublish })
foreach ($m in @($miV, $miS, (New-Object System.Windows.Controls.Separator), $miT, $miSep2, $miSign, $miPub)) { [void]$cmUpd.Items.Add($m) }
# "Release signieren/freigeben" nur zeigen, wenn auf diesem PC der private Schluessel des Signatur-Zertifikats liegt
$cmUpd.Add_Opened({ $v = $(if (Test-HMCanSign) { 'Visible' } else { 'Collapsed' }); $miSign.Visibility = $v; $miPub.Visibility = $v; $miSep2.Visibility = $v })
$ui.btnUpdate.ContextMenu = $cmUpd

# ============================================================================
# BENUTZER-MODUS (ohne Administratorrechte): nur eigenes Profil auf diesem PC
# ============================================================================
function Set-HMUserModeUi {
    $hide = { param($c) if ($c) { $c.Visibility = 'Collapsed' } }
    # Kopfzeile / Ziel: fest dieser PC und der angemeldete Benutzer
    foreach ($c in @($ui.btnSettings, $ui.btnConnect, $ui.btnLocal, $ui.btnADDevices, $ui.btnBitLocker, $ui.btnDeleteBackup, $ui.btnEmptyDeleted)) { & $hide $c }
    # Update bleibt sichtbar (wird gelb bei neuer Version) - Installation mit Admin-Anmeldung (UAC), kein Rechtsklick-Menue
    $ui.btnUpdate.ContextMenu = $null
    $ui.btnUpdate.ToolTip = 'Neue Version installieren - braucht die Anmeldung eines Administrators (Windows fragt nach). Danach startet HUMig wieder im Benutzer-Modus.'
    $ui.cmbComputer.IsEnabled = $false; $ui.cmbUser.IsEnabled = $false
    # Backup / Restore: Funktionen mit Systemzugriff ausblenden
    foreach ($c in @($ui.btnEditExceptions, $ui.chkMinSystemExc, $ui.chkNoSystemFileExc, $ui.btnCleanupBackups, $ui.btnReinstall,
                     $ui.chkGpUpdate, $ui.chkWUDrivers, $ui.chkNumLock, $ui.chkFastBoot, $ui.txtPostScript, $ui.btnPostScript, $ui.btnUserLogoff)) { & $hide $c }
    # Werkzeuge: nur Suche und Ordner/Anmeldedaten des eigenen Profils (gleiche Auswahl wie bisher, in welchem Abschnitt sie auch stehen)
    $keep = @('Im Backup suchen', 'Wichtige Dateien suchen', 'Datenbanken suchen')
    $keepUi = @($ui.btnToolCredWiz, $ui.btnToolCredList, $ui.btnToolUserAppData, $ui.btnToolUserStartup, $ui.btnToolProfileFolder)
    foreach ($p in @($ui.pnlToolsComputer, $ui.pnlToolsMulti, $ui.pnlToolsProfile, $ui.pnlToolsDiag, $ui.pnlToolsSoft, $ui.pnlToolsNoTarget, $ui.pnlSysTools)) {
        if (-not $p) { continue }
        foreach ($b in @($p.Children)) { if ($p -eq $ui.pnlSysTools -or ($keep -notcontains "$($b.Content)" -and -not ($keepUi | Where-Object { [object]::ReferenceEquals($_, $b) }))) { $b.Visibility = 'Collapsed' } }
        # Abschnitt ohne sichtbaren Knopf ganz ausblenden (Border um die Leiste)
        if (-not @($p.Children | Where-Object { $_.Visibility -eq 'Visible' }).Count) {
            $e = $p
            while ($e -and -not ($e -is [System.Windows.Controls.Border])) { $e = $e.Parent }
            & $hide $(if ($e) { $e } else { $p })
        }
    }
    if (Get-Command Update-HMToolHeads -ErrorAction SilentlyContinue) { Update-HMToolHeads }
    Out-Console 'BENUTZER-MODUS: eigenes Profil sichern/wiederherstellen, Dateien im Backup suchen. Alle anderen Funktionen brauchen Administratorrechte.' 'Warning'
}

# ============================================================================
# START / ENDE
# ============================================================================
# Nach Abbruch auf das Ende des Hintergrundvorgangs warten (finally-Bloecke: Registry entladen, Dienste starten ...)
function Wait-HMJobEnd($Job, [int]$Seconds) {
    if (-not $Job) { return }
    $t0 = Get-Date
    while (-not $Job.Done -and ((Get-Date) - $t0).TotalSeconds -lt $Seconds) { Start-Sleep -Milliseconds 300 }
}
# HUMig-Ordner: duerfen Nicht-Administratoren dort schreiben/anlegen? Laeuft normalerweise schon vor dem Laden der Funktionen
# (Invoke-HMAppFolderCheck, oben) - hier nur, falls die fruehe Pruefung nicht gelaufen ist.
function Test-HMAppFolderSecurity {
    $r = Invoke-HMAppFolderCheck $script:Window
    if ($r.CheckOff) { Save-LocalSetting 'AclCheckOff' $true }
    foreach ($x in $r.Msgs) { Out-Console "$($x.Text)" "$($x.Level)" }
}
# Zuletzt gewaehlten Reiter merken (pro Windows-Benutzer, %APPDATA%\HUMig\ui-state.json - nicht im Programmordner)
$script:UiStateFile = Join-Path $env:APPDATA 'HUMig\ui-state.json'
function Save-HMUiState {
    try {
        $t = $ui.tabMain.SelectedItem
        if (-not $t) { return }
        $o = $null
        if (Test-Path -LiteralPath $script:UiStateFile) { try { $o = Get-Content -LiteralPath $script:UiStateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $o = $null } }
        $h = [ordered]@{}
        if ($o) { foreach ($x in $o.PSObject.Properties) { $h[$x.Name] = $x.Value } }
        $h.LastTab = "$($t.Header)"
        $d = Split-Path $script:UiStateFile -Parent
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [pscustomobject]$h | ConvertTo-Json | Set-Content -LiteralPath $script:UiStateFile -Encoding UTF8
    } catch { }
}
function Restore-HMLastTab {
    try {
        if (-not (Test-Path -LiteralPath $script:UiStateFile)) { return }
        $want = "$((Get-Content -LiteralPath $script:UiStateFile -Raw -Encoding UTF8 | ConvertFrom-Json).LastTab)"
        if (-not $want) { return }
        # nur sichtbare, verfuegbare Reiter (Benutzer-Modus blendet einige aus)
        $t = @($ui.tabMain.Items | Where-Object { $_ -is [System.Windows.Controls.TabItem] -and "$($_.Header)" -eq $want -and $_.Visibility -eq 'Visible' -and $_.IsEnabled })[0]
        if ($t) { $ui.tabMain.SelectedItem = $t }
    } catch { }
}
$script:Window.Add_Loaded({
    Restore-HMLastTab
    # Kopierte Installation: Pfade, die noch in einen anderen HUMig-Ordner zeigen (Rueckfrage zum Backup-Ordner, vor allem anderen)
    [void]$script:Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [action]{ try { Invoke-HMPathCopyCheck } catch { Out-Console "Pfade: $($_.Exception.Message)" 'Warning' } })
    # Startseite + Hinweise beim Start erst nach dem Anzeigen (Fenster erscheint sofort)
    [void]$script:Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [action]{ try { Update-HMStatusPage -StartUp } catch { Out-Console "Status: $($_.Exception.Message)" 'Warning' } })
    # Handy-Fernbedienung: Reste aufraeumen, ggf. automatisch einschalten
    [void]$script:Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [action]{ try { Initialize-HMRemote } catch { Out-Console "Fernbedienung: $($_.Exception.Message)" 'Warning' } })
})
# Beim Start: Uebergabedateien eines abgestuerzten Laufs entfernen (aelter als 10 Minuten, eine zweite HUMig-Instanz bleibt unberuehrt)
try { Get-ChildItem -LiteralPath $env:TEMP -Filter 'HUMig-cred-*.xml' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-10) } | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }
# ... voruebergehende Eintraege fuer den Explorer aus 2.1.39-Teststaenden (Anmeldeinformationsverwaltung von HUMig) und
# uebrig gebliebene Anmeldekonsolen (enthalten kein Kennwort)
try { Clear-HMExplorerCredLeftovers } catch { }
try { Get-ChildItem -LiteralPath (Join-Path $env:ProgramData 'HUMig\Start') -Filter 'hm-*.cmd' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-10) } | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }
# Beim Beenden: gehaltene Verbindung trennen, uebergebene Anmeldedaten-Dateien (Remote-PowerShell) entfernen
$script:Window.Add_Closed({ try { Close-HMHeldShare } catch { }; try { Remove-HMCredHandoff } catch { }; try { Remove-HMUserExplorerFiles } catch { } })
$script:Window.Add_Closing({
    param($s, $e)
    if ($script:JobRunning -and "$($script:JobTitle)" -like 'Server-Backup*') {
        # wbadmin laeuft als Windows-Dienst weiter, auch wenn HUMig beendet wird
        $m = "Eine Server-Sicherung laeuft noch (Windows Server-Sicherung).`n`nJa = Sicherung STOPPEN (wbadmin stop job) und HUMig beenden`nNein = Sicherung im Hintergrund weiterlaufen lassen und HUMig beenden - HUMig traegt den Lauf dann nicht in Verlauf/Bericht ein; Ergebnis: Versionen auf der Platte bzw. wbadmin.msc`nAbbrechen = HUMig offen lassen"
        $a = "$((Show-HMDialogBox -Owner $script:Window -Text $m -Title 'HUMig beenden' -Mode 'YesNoCancel' -Icon 'Warning'))"
        if ($a -eq 'Cancel') { $e.Cancel = $true; return }
        if ($a -eq 'Yes') {
            $cj = $script:CurrentJob
            # nur stoppen, wenn gerade HUMigs EIGENE Sicherung laeuft (wbadmin stop job wirkt auf jede Sicherung am Host -
            # wartet HUMig noch auf eine fremde Sicherung, bleibt diese unberuehrt)
            $own = $false
            try { $own = [bool]($cj -and $cj.Process -and -not $cj.Process.HasExited -and "$($cj.Process.StartInfo.Arguments)" -match 'start\s+backup') } catch { }
            if ($cj) { $cj.Cancel = $true }
            if ($own) { try { $sp = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\wbadmin.exe') -ArgumentList 'stop job -quiet' -WindowStyle Hidden -PassThru -ErrorAction Stop; [void]$sp.WaitForExit(60000) } catch { } }
            if ($cj) { Stop-HMJobProcess $cj }
            Wait-HMJobEnd $cj 30
        } elseif ($a -eq 'No') {
            # Sicherung laeuft bewusst ohne HUMig weiter - beim naechsten Start nicht als Abbruch melden
            try { Clear-HMSbRunMarker @{ LocalHistory = $script:SbHistFile; Profile = "$($script:SbRunProfile)" } } catch { }
        }
    } elseif ($script:JobRunning) {
        if (-not (Confirm-Action "'$(if ("$($script:JobTitle)") { $script:JobTitle } else { 'Backup/Restore' })' laeuft noch. Beim Beenden wird der Vorgang abgebrochen." -Labels @{ Yes = 'Abbrechen und beenden'; No = 'Weiterlaufen lassen' })) { $e.Cancel = $true; return }
        if ($script:CurrentJob) { $script:CurrentJob.Cancel = $true; Stop-HMJobProcess $script:CurrentJob }
        # Aufraeumen abwarten (u.a. Benutzer-Registry entladen - bliebe sonst bis zum Neustart geladen)
        Wait-HMJobEnd $script:CurrentJob 30
    }
    try { Stop-HMRemote 'HUMig beendet' } catch { }
    try { Clear-HMViewCopies } catch { }   # Ansicht-Kopien von Berichten (%ProgramData%\HUMig\Ansicht) dieser Sitzung loeschen
    Save-HMWindowState
    try { $us = Get-HMUiScaleSetting; if ([double]$us -ne [double]$script:SettingsBase.UiScale) { Save-LocalSetting 'UiScale' $us } } catch { }
    Remove-HMNotification
    try { Close-AsyncPool } catch { }
})
# Fenster beim Start in den Vordergrund holen. Windows verhindert das sonst oft (Start ueber UAC-Abfrage, Starter,
# Neustart nach Update): kurz "immer im Vordergrund", Eingabe-Thread des aktiven Fensters anhaengen, SetForegroundWindow.
function Set-HMForeground($Win) {
    try {
        if (-not ('HMFg' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HMFg {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    public static bool Bring(IntPtr h) {
        if (IsIconic(h)) ShowWindow(h, 9);   // SW_RESTORE
        IntPtr fg = GetForegroundWindow();
        if (fg == h) return true;
        uint fgT = GetWindowThreadProcessId(fg, IntPtr.Zero), me = GetCurrentThreadId();
        bool att = fgT != 0 && fgT != me && AttachThreadInput(me, fgT, true);
        BringWindowToTop(h);
        bool ok = SetForegroundWindow(h);
        if (att) AttachThreadInput(me, fgT, false);
        return ok;
    }
}
'@ -ErrorAction Stop
        }
        $h = (New-Object System.Windows.Interop.WindowInteropHelper($Win)).Handle
        if ($Win.WindowState -eq 'Minimized') { $Win.WindowState = 'Normal' }
        $Win.Topmost = $true
        [void][HMFg]::Bring($h)
        $Win.Activate() | Out-Null
        $Win.Topmost = $false
        [void]$Win.Focus()
    } catch { try { $Win.Activate() | Out-Null } catch { } }
}
$script:Window.Add_ContentRendered({
    Close-HUSplash -Animate
    Set-HMForeground $script:Window
    # nach einer UAC-Abfrage liegt der Fokus manchmal noch kurz woanders - einmal nachfassen
    $script:FgTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:FgTimer.Interval = [TimeSpan]::FromMilliseconds(700)
    $script:FgTimer.Add_Tick({ $script:FgTimer.Stop(); Set-HMForeground $script:Window })
    $script:FgTimer.Start()
    if (-not $script:AclChecked) { $script:AclChecked = $true; try { Test-HMAppFolderSecurity } catch { } }
    # Benutzer-Registry, die ein hart beendetes HUMig an diesem PC geladen gelassen hat, entladen (nur wenn der Benutzer nicht angemeldet ist)
    if ($isAdmin -and -not $script:UserMode -and -not $script:HiveChecked) {
        $script:HiveChecked = $true
        try { foreach ($l in @(Clear-HMStaleHives $null | Where-Object { $_ })) { Out-Console "$l" 'Warning' } } catch { }
    }
})

Initialize-HMUiScale
Restore-HMWindowState
Initialize-ComputerList
Update-SchoolUi
Update-BackupRootInfo
Out-Console "HUMig v$($script:Version) - $env:USERDOMAIN\$env:USERNAME auf $env:COMPUTERNAME$(if ($script:UserMode) { ' (Benutzer-Modus)' } elseif ($isAdmin) { ' (Administrator)' } else { ' (OHNE Administratorrechte)' })" 'Header'
foreach ($e in $script:ConfigErrors) { Out-Console "Konfigurationsfehler: $e" 'Error' }
# Ergebnis der Ordnerrechte-Pruefung beim Start (lief vor dem Fenster)
if ($script:AclEarly) { foreach ($x in $script:AclEarly.Msgs) { Out-Console "$($x.Text)" "$($x.Level)" } }
if ($script:ActiveSchool) { Out-Console "Standort: $($script:ActiveSchool.Name) - Backup-Ordner $(Get-BackupRoot)" 'Info' }
if ($script:UserMode) { Set-HMUserModeUi }
Initialize-HMServerBackupTab -IsAdmin $isAdmin
Initialize-HMAppUpdatesTab -IsAdmin $isAdmin
Initialize-HMStatusTab
Initialize-HMMonitor
try { Update-HMBsLabel } catch { }
# Ereignisquelle HUMig im Anwendungsprotokoll (geplante Backups ohne Adminrechte schreiben dort; anlegen geht nur als Administrator)
if ($isAdmin -and -not $script:UserMode) { try { if (-not [System.Diagnostics.EventLog]::SourceExists('HUMig')) { New-EventLog -LogName Application -Source 'HUMig' -ErrorAction Stop } } catch { } }
# Teams-Meldung der Profil-Backups: vorhandenes SYSTEM-Skript auf den Stand dieser Version bringen
if ($isAdmin -and -not $script:UserMode) { try { $rr = Update-HMNotifyRelay -RefreshOnly; if ($rr) { Out-Console $rr 'Info' } } catch { Out-Console "Teams-Meldung Profil-Backups: $($_.Exception.Message)" 'Warning' } }
Update-BackupList
Connect-Target
Invoke-UpdateCheck
if (-not (Test-Path -LiteralPath (Join-Path $script:AppRoot 'HUMig-Benutzer.exe'))) { [void](New-HMLauncher -Name 'HUMig-Benutzer.exe') }
if (-not $script:UserMode -and -not (Test-Path -LiteralPath (Join-Path $script:AppRoot 'HUMig.exe'))) {
    if (New-HMLauncher) { Out-Console 'Starter HUMig.exe mit Logo erstellt - in Zukunft damit starten (kein Konsolenfenster, an Taskleiste anheftbar).' 'Success' }
    else { Out-Console 'Starter HUMig.exe konnte nicht erstellt werden - Start.cmd verwenden (Details: Einstellungen > Allgemein > HUMig.exe neu erstellen).' 'Warning' }
}

[void]$script:Window.ShowDialog()
Save-HMUiState
if ($script:InstanceMutex) { try { $script:InstanceMutex.ReleaseMutex() } catch { }; try { $script:InstanceMutex.Dispose() } catch { } }
