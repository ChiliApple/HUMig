#Requires -Version 5.1
<#
.SYNOPSIS
    App-Updates: WinGet im Konto des angemeldeten Benutzers bzw. als SYSTEM ausfuehren (von HUMig als einmalige geplante Aufgabe gestartet).
.DESCRIPTION
    WinGet ist pro Benutzer registriert - Programme, die nur fuer einen Benutzer installiert sind, sieht es nur in dessen Konto.
    Programme fuer alle Benutzer werden als SYSTEM aktualisiert (Modul Microsoft.WinGet.Client, ohne UAC-Abfrage).
    Austausch ueber den Ordner -Dir: request.json (Auftrag), log.txt (Fortschritt), result.json (Ergebnis), cancel (Abbruch).
.NOTES
    Zielmaschine: der PC, an dem HUMig die Aufgabe anlegt. Laeuft ohne Oberflaeche.
#>
param([Parameter(Mandatory)][string]$Dir)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
function Write-WLog([string]$m) { try { Add-Content -LiteralPath (Join-Path $Dir 'log.txt') -Value $m -Encoding UTF8 } catch { } }
# Produktcode {GUID} -> gepackte Schreibweise, unter der Windows Installer ein Produkt registriert ('' = kein Produktcode)
function ConvertTo-WPackedGuid([string]$Guid) {
    $g = [guid]::Empty
    if ("$Guid" -notmatch '^\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}$' -or -not [guid]::TryParse("$Guid", [ref]$g)) { return '' }
    $h = $g.ToString('N').ToUpper()
    $rev = { param($s) $a = "$s".ToCharArray(); [array]::Reverse($a); -join $a }
    $out = (& $rev $h.Substring(0, 8)) + (& $rev $h.Substring(8, 4)) + (& $rev $h.Substring(12, 4))
    for ($i = 16; $i -lt 32; $i += 2) { $out += (& $rev $h.Substring($i, 2)) }
    return $out
}
# MSI-Programm mit Deinstallations-Eintrag unter HKLM, das Windows Installer aber nur fuer DIESEN Benutzer kennt (z.B. Blender,
# von einem Benutzer ohne Adminrechte installiert und dabei von einem Administrator bestaetigt): SYSTEM kann es weder entfernen
# noch aktualisieren (0x8A150030) - es gehoert ins Benutzerkonto. Im Zweifel (Fehler, kein Produktcode) $false = wie bisher.
function Test-WUserOnlyMsi($Entry, [string]$MachineProducts, [string]$UserProducts) {
    try {
        if (-not $Entry -or "$($Entry.WindowsInstaller)" -ne '1') { return $false }
        $p = ConvertTo-WPackedGuid "$($Entry.PSChildName)"
        if (-not $p) { return $false }
        if (Test-Path -LiteralPath (Join-Path $MachineProducts $p)) { return $false }
        return [bool](Test-Path -LiteralPath (Join-Path $UserProducts $p))
    } catch { return $false }
}
# Bereich aus der Registry: Deinstallations-Eintrag unter HKLM = fuer alle Benutzer, unter HKCU = nur dieser Benutzer.
# Ausnahme: MSI-Programme unter HKLM, die nur fuer diesen Benutzer registriert sind (Test-WUserOnlyMsi) = nur dieser Benutzer.
# Sie stehen in einer eigenen Liste UserMsi: Get-WScope vergleicht sie nur genau bzw. ueber den Vergleichsschluessel (nicht ueber
# Teilnamen), und ein gleichnamiger Eintrag fuer alle Benutzer geht vor - sonst wanderten aehnlich benannte Programme mit.
# Die Pfade sind Parameter, damit die Tests mit einem eigenen Registry-Zweig arbeiten koennen.
function Get-WScopeMap {
    param(
        [string[]]$MachineKeys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'),
        [string]$UserKey = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        [string]$MachineProducts = 'HKLM:\SOFTWARE\Classes\Installer\Products',
        [string]$UserProducts = 'HKCU:\Software\Microsoft\Installer\Products'
    )
    $m = @{ Machine = @(); User = @(); UserMsi = @() }
    foreach ($k in @($MachineKeys)) {
        foreach ($e in @(Get-ItemProperty -Path "$k\*" -ErrorAction SilentlyContinue)) {
            $n = "$($e.DisplayName)".Trim()
            if (-not $n) { continue }
            if (Test-WUserOnlyMsi $e $MachineProducts $UserProducts) { $m.UserMsi += $n } else { $m.Machine += $n }
        }
    }
    $m.User += @(Get-ItemProperty -Path "$UserKey\*" -ErrorAction SilentlyContinue | ForEach-Object { "$($_.DisplayName)".Trim() } | Where-Object { $_ })
    return $m
}
function ConvertTo-WKey([string]$n) {
    # Vergleichsschluessel: ohne Klammerzusaetze (Sprache, Architektur), Versionsnummern und Sonderzeichen
    $k = ("$n" -replace '(?i)(^|\s)\.NET(\s|$)', ' ' -replace '\([^)]*\)', ' ' -replace '\b(x64|x86|64-bit|32-bit|amd64|arm64)\b', ' ' -replace '\b\d+(\.\d+)+\b', ' ').ToLower()
    return ($k -replace '[^a-z0-9]', '')
}
# Wie Get-WScope, dazu Known: $true = Bereich aus einem Deinstallations-Eintrag (genau oder ueber den Vergleichsschluessel),
# $false = Annahme ohne Eintrag oder nur ueber einen Teilnamen. Ein Programm mit Eintrag fuer alle Benutzer, das winget als SYSTEM nicht findet (0x8A150014),
# gehoert nicht ins Benutzerkonto (dort fehlen meist die Adminrechte) - siehe AppUpdates-Target.ps1.
function Get-WScopeInfo($Map, [string]$Name) {
    $n = "$Name".Trim()
    if (-not $n) { return [pscustomobject]@{ Scope = 'User'; Known = $false } }
    if ($Map.User -contains $n) { return [pscustomobject]@{ Scope = 'User'; Known = $true } }
    if ($Map.Machine -contains $n) { return [pscustomobject]@{ Scope = 'Machine'; Known = $true } }
    $um = @($Map.UserMsi | Where-Object { $_ })   # nur fuer diesen Benutzer registrierte MSI (aeltere Aufrufer: fehlt = leer)
    if ($um -contains $n) { return [pscustomobject]@{ Scope = 'User'; Known = $true } }
    $k = ConvertTo-WKey $n
    if ($k.Length -lt 4) { return [pscustomobject]@{ Scope = 'User'; Known = $false } }
    $uk = @($Map.User | ForEach-Object { ConvertTo-WKey $_ })
    $mk = @($Map.Machine | ForEach-Object { ConvertTo-WKey $_ })
    if ($uk -contains $k) { return [pscustomobject]@{ Scope = 'User'; Known = $true } }
    if ($mk -contains $k) { return [pscustomobject]@{ Scope = 'Machine'; Known = $true } }
    if (@($um | ForEach-Object { ConvertTo-WKey $_ }) -contains $k) { return [pscustomobject]@{ Scope = 'User'; Known = $true } }
    # Teilname (z.B. "Adobe Acrobat Reader" <-> "Adobe Acrobat", "PuTTY" <-> "PuTTY release"): der kuerzere Name mind. 5 Zeichen
    $pre = { param($a, $b) $a.Length -ge 5 -and $b.Length -ge 5 -and ($a.StartsWith($b) -or $b.StartsWith($a)) }
    # Teilname gilt nicht als bekannt: eine Store-App wie "Microsoft Teams" neben "Microsoft Teams Meeting Add-in ..." behielte sonst
    # den Versuch im Benutzerkonto nicht
    if (@($uk | Where-Object { & $pre $_ $k }).Count) { return [pscustomobject]@{ Scope = 'User'; Known = $false } }
    if (@($mk | Where-Object { & $pre $_ $k }).Count) { return [pscustomobject]@{ Scope = 'Machine'; Known = $false } }
    return [pscustomobject]@{ Scope = 'Machine'; Known = $false }   # nicht gefunden: zuerst fuer alle Benutzer (SYSTEM) - maschinenweite Installer unter anderem Namen (VC++ "v14" vs.
                       # "2015-2022", ASP.NET Core) warteten sonst im Benutzerkonto auf eine UAC-Bestaetigung; Pakete, die nur im
                       # Benutzerkonto sichtbar sind (MSIX wie Outlook, Terminal), wandern ueber 0x8A150014 automatisch dorthin
}
function Get-WScope($Map, [string]$Name) { return (Get-WScopeInfo $Map $Name).Scope }
# winget.exe fuer SYSTEM (dort nicht als Befehl registriert): aus dem App-Installer-Paketordner
function Get-WWingetExe {
    $c = @(Get-ChildItem -Path (Join-Path $env:ProgramFiles 'WindowsApps') -Filter 'Microsoft.DesktopAppInstaller_*_8wekyb3d8bbwe' -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'winget.exe') } |
        Sort-Object { try { [version](($_.Name -split '_')[1]) } catch { [version]'0.0' } } -Descending)
    if ($c.Count) { return (Join-Path $c[0].FullName 'winget.exe') }
    $g = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($g) { return $g.Source }
    return ''
}
# Reaktion je winget-Rueckgabecode (Hex). Action:
#   Wait     = auf das Ende der anderen Installation warten und wiederholen (mehrfach, mit Pausen)
#   Settings = winget-Einstellung setzen (Entpacker tar, nur als SYSTEM) und EINMAL wiederholen
#   NoScope  = EINMAL ohne --scope wiederholen (nur Installation, dort setzt HUMig --scope machine)
# Weitere Codes kommen hier ohne Umbau dazu (Eintrag in $WRetryTable, Reaktion in Invoke-WAction).
$WBusyAttempts = 3                # kurze Grundwerte (Standard von Invoke-WRetry)
$WBusyDelays = @(30, 60, 120)
# Werte, mit denen der Worker wirklich wartet: bis zu 6 Laeufe, Pausen 30+60+120+180+210 s = 10 Minuten; endet frueher, sobald die MSI-Sperre frei ist
$WWaitAttempts = 6
$WWaitDelays = @(30, 60, 120, 180, 210)
$WRetryTable = @{
    '0x8A150102' = @{ Action = 'Wait'; Why = 'andere Installation laeuft' }                   # APPINSTALLER_CLI_ERROR_INSTALL_INSTALL_IN_PROGRESS
    '0x8A15005C' = @{ Action = 'Settings'; Why = 'Archiv nicht entpackbar' }                  # APPINSTALLER_CLI_ERROR_EXTRACT_ARCHIVE_FAILED
    '0x8A150010' = @{ Action = 'NoScope'; Why = 'kein Installer fuer alle Benutzer' }         # APPINSTALLER_CLI_ERROR_NO_APPLICABLE_INSTALLER
}
function ConvertTo-WHex($Code) { try { return ('0x{0:X8}' -f [uint32]([int64]$Code -band 4294967295)) } catch { return '' } }
function Get-WRetryRule($Code) { $h = ConvertTo-WHex $Code; if ($h -and $WRetryTable.ContainsKey($h)) { return $WRetryTable[$h] }; return $null }
# Ist der Windows Installer gerade belegt? (benannter Mutex Global\_MSIExecute, so sperrt msiexec andere MSI-Installationen)
function Test-WMsiBusy {
    try { $m = [System.Threading.Mutex]::OpenExisting('Global\_MSIExecute'); $m.Dispose(); return $true }
    catch [System.UnauthorizedAccessException] { return $true }   # existiert, ist nur nicht zu oeffnen
    catch { return $false }
}
# Fuehrt $Run (liefert Objekt mit Code) aus und reagiert nach der Tabelle. $Run bekommt $Ctx (Argumente u. a.).
# Wait: bis $Attempts Laeufe, davor Pause laut $Delays; war die MSI-Sperre ($MsiBusy) zu Beginn der Pause belegt, endet die Pause
# sofort, sobald sie frei ist (Abfrage alle 5 s). Die Pause prueft jede Sekunde $Cancelled (Abbruch wirkt sofort).
# Settings/NoScope: je Code genau einmal, $OnAction($Rule, $Result) liefert $true, wenn die Wiederholung sinnvoll ist.
# NoWait: ein vorheriges Paket desselben Laufs hat die volle Wartezeit schon ausgeschoepft und ist trotzdem gescheitert - dann gibt es bei "Wait"
# keine Pause und keine Wiederholung (nur dieser eine Versuch).
# Rueckgabe: Result (letzter Lauf), Attempts (Laeufe insgesamt), Cancelled, Exhausted (volle Wartezeit genutzt und trotzdem gescheitert),
# WaitSkipped (wegen NoWait nicht gewartet, obwohl der Code "andere Installation laeuft" meldete)
function Invoke-WRetry {
    param([scriptblock]$Run, [int[]]$Delays = $WBusyDelays, [int]$Attempts = $WBusyAttempts, [scriptblock]$Cancelled, [scriptblock]$OnWait, [scriptblock]$Sleep,
          [scriptblock]$OnAction = $null, [scriptblock]$MsiBusy = $null, $Ctx = $null, [bool]$NoWait = $false)
    $n = 0; $w = 0; $done = @{}
    while ($true) {
        $n++
        $r = & $Run $Ctx
        $rule = Get-WRetryRule $r.Code
        if (-not $rule) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $false; Exhausted = $false; WaitSkipped = $false } }
        if ("$($rule.Action)" -eq 'Wait') {
            $w++
            if ($NoWait) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $false; Exhausted = $false; WaitSkipped = ($Attempts -gt 1) } }
            if ($w -ge $Attempts) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $false; Exhausted = ($Attempts -gt 1); WaitSkipped = $false } }
            $d = if (@($Delays).Count -ge $w) { [int]$Delays[$w - 1] } elseif (@($Delays).Count) { [int]$Delays[-1] } else { 0 }
            if (& $Cancelled) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $true; Exhausted = $false; WaitSkipped = $false } }
            & $OnWait ($w + 1) $Attempts $d
            $watch = $false
            if ($MsiBusy) { try { $watch = [bool](& $MsiBusy) } catch { $watch = $false } }
            for ($s = 0; $s -lt $d; $s++) {
                if (& $Cancelled) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $true; Exhausted = $false; WaitSkipped = $false } }
                if ($watch -and $s -gt 0 -and ($s % 5) -eq 0) { $busy = $true; try { $busy = [bool](& $MsiBusy) } catch { }; if (-not $busy) { break } }
                & $Sleep 1
            }
        } else {
            $hex = ConvertTo-WHex $r.Code
            if ($done.ContainsKey($hex) -or -not $OnAction) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $false; Exhausted = $false; WaitSkipped = $false } }
            $done[$hex] = $true
            $go = $false; try { $go = [bool](& $OnAction $rule $r) } catch { $go = $false }
            if (-not $go) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $false; Exhausted = $false; WaitSkipped = $false } }
            if (& $Cancelled) { return [pscustomobject]@{ Result = $r; Attempts = $n; Cancelled = $true; Exhausted = $false; WaitSkipped = $false } }
        }
    }
}
# --- Reaktion Settings: winget-Einstellung archiveExtractionMethod = tar (nur SYSTEM, nie die Einstellungen eines Benutzers) ---
# Steht ausserhalb von Zeichenketten ein Kommentar (// oder /* */)? winget erlaubt JSONC, ein Neuschreiben wuerde ihn verlieren.
function Test-WJsonComment([string]$Text) {
    $inStr = $false; $i = 0; $len = $Text.Length
    while ($i -lt $len) {
        $c = $Text[$i]
        if ($inStr) { if ($c -eq '\') { $i++ } elseif ($c -eq '"') { $inStr = $false } }
        elseif ($c -eq '"') { $inStr = $true }
        elseif ($c -eq '/' -and ($i + 1) -lt $len -and ($Text[$i + 1] -eq '/' -or $Text[$i + 1] -eq '*')) { return $true }
        $i++
    }
    return $false
}
# Eine Einstellungsdatei bearbeiten. Rueckgabe @{ Status = Written|Created|AlreadySet|Unreadable|Error; Backup = ''; Text = '' }
function Set-WArchiveTarInFile([string]$Path, [bool]$Create) {
    $new = '{ "$schema": "https://aka.ms/winget-settings.schema.json", "installBehavior": { "archiveExtractionMethod": "tar" } }'
    $enc = New-Object System.Text.UTF8Encoding($false)
    try {
        $exists = Test-Path -LiteralPath $Path -PathType Leaf
        $raw = ''
        if ($exists) { $raw = [System.IO.File]::ReadAllText($Path) }
        if (-not $exists -or -not "$raw".Trim()) {
            if (-not $exists -and -not $Create) { return @{ Status = 'Unreadable'; Backup = ''; Text = 'Datei fehlt' } }
            $dir = [System.IO.Path]::GetDirectoryName($Path)
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            [System.IO.File]::WriteAllText($Path, $new, $enc)
            return @{ Status = 'Created'; Backup = ''; Text = '' }
        }
        if (Test-WJsonComment $raw) { return @{ Status = 'Unreadable'; Backup = ''; Text = 'enthaelt Kommentare' } }
        $o = $null; try { $o = $raw | ConvertFrom-Json -ErrorAction Stop } catch { return @{ Status = 'Unreadable'; Backup = ''; Text = 'kein gueltiges JSON' } }
        if ($o -isnot [pscustomobject]) { return @{ Status = 'Unreadable'; Backup = ''; Text = 'unerwarteter Aufbau' } }
        $ib = $o.PSObject.Properties['installBehavior']
        if ($ib -and $null -ne $ib.Value -and $ib.Value -isnot [pscustomobject]) { return @{ Status = 'Unreadable'; Backup = ''; Text = 'installBehavior hat unerwarteten Aufbau' } }
        if ($ib -and $null -ne $ib.Value) {
            $am = $ib.Value.PSObject.Properties['archiveExtractionMethod']
            if ($am -and "$($am.Value)" -eq 'tar') { return @{ Status = 'AlreadySet'; Backup = ''; Text = '' } }
            if ($am) { $am.Value = 'tar' } else { $ib.Value | Add-Member -NotePropertyName 'archiveExtractionMethod' -NotePropertyValue 'tar' }
        } elseif ($ib) { $ib.Value = [pscustomobject]@{ archiveExtractionMethod = 'tar' } }
        else { $o | Add-Member -NotePropertyName 'installBehavior' -NotePropertyValue ([pscustomobject]@{ archiveExtractionMethod = 'tar' }) }
        $json = $o | ConvertTo-Json -Depth 20
        $null = $json | ConvertFrom-Json -ErrorAction Stop   # das Ergebnis muss wieder lesbar sein
        $bak = "$Path.HUMig-vorher"
        if (-not (Test-Path -LiteralPath $bak)) { Copy-Item -LiteralPath $Path -Destination $bak -ErrorAction Stop } else { $bak = "$bak (aus einem frueheren Lauf)" }
        $tmp = "$Path.HUMig-neu"
        [System.IO.File]::WriteAllText($tmp, $json, $enc)
        Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
        return @{ Status = 'Written'; Backup = $bak; Text = '' }
    } catch { return @{ Status = 'Error'; Backup = ''; Text = "$($_.Exception.Message)" } }
}
# Einstellungsdateien von winget als SYSTEM: Haupt-Datei aus "winget settings export" (userSettingsFile, nur wenn sie im Profil dieses
# Kontos liegt), sonst %LOCALAPPDATA%\Microsoft\WinGet\Settings\defaultState\settings.json; dazu die Datei im Paketordner des App
# Installers (LocalState), aber nur wenn sie dort schon existiert (winget mit Paketidentitaet).
function Get-WSettingsTargets([string]$Wg) {
    $la = "$env:LOCALAPPDATA"
    if (-not $la) { $la = Join-Path $env:SystemRoot 'System32\config\systemprofile\AppData\Local' }
    $la = [System.IO.Path]::GetFullPath($la).TrimEnd('\')
    $main = ''
    try {
        $txt = (@(& $Wg settings export 2>&1 | ForEach-Object { "$_" }) -join "`n")
        $m = [regex]::Match($txt, '"userSettingsFile"\s*:\s*"((?:[^"\\]|\\.)*)"')
        if ($m.Success) { $main = [System.IO.Path]::GetFullPath(("{`"p`":`"$($m.Groups[1].Value)`"}" | ConvertFrom-Json).p) }
    } catch { $main = '' }
    if (-not $main -or -not $main.StartsWith($la + '\', [StringComparison]::OrdinalIgnoreCase) -or [System.IO.Path]::GetFileName($main) -ne 'settings.json') {
        $main = Join-Path $la 'Microsoft\WinGet\Settings\defaultState\settings.json'
    }
    $t = @(@{ Path = $main; Create = $true })
    $pk = Join-Path $la 'Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\settings.json'
    if ((Test-Path -LiteralPath $pk -PathType Leaf) -and $pk -ne $main) { $t += @{ Path = $pk; Create = $false } }
    return $t
}
# Reaktion auf einen Code. $Ctx: Id, Mode, Args (Liste, wird geaendert), IsSystem, Wg, TarExe, Targets (Tests). Rueckgabe @{ Retry; Log; Note }
function Invoke-WAction($Rule, $Ctx) {
    $out = @{ Retry = $false; Log = ''; Note = '' }
    switch ("$($Rule.Action)") {
        'NoScope' {
            $a = @($Ctx.Args); $ix = [array]::IndexOf($a, '--scope')
            if ("$($Ctx.Mode)" -ne 'Install' -or $ix -lt 0) { return $out }   # Update setzt kein --scope, dort gibt es nichts zu lockern
            $Ctx.Args = @(for ($i = 0; $i -lt $a.Count; $i++) { if ($i -eq $ix -or $i -eq ($ix + 1)) { continue }; $a[$i] })
            $out.Retry = $true; $out.Log = "RETRYX|$($Ctx.Id)|NoScope"
            $Ctx.NoScopeUsed = $true   # merkt: dieses Programm lief ohne --scope (siehe Get-WNoScopeNote)
        }
        'Settings' {
            if (-not [bool]$Ctx.IsSystem) { return $out }   # Einstellungen eines Benutzers nie anfassen
            $tar = if ($Ctx.TarExe) { "$($Ctx.TarExe)" } else { Join-Path $env:SystemRoot 'System32\tar.exe' }
            if (-not (Test-Path -LiteralPath $tar -PathType Leaf)) { $out.Note = "$($Ctx.Id): zweiter Entpacker nicht moeglich (tar.exe fehlt)"; return $out }
            $targets = if ($Ctx.Targets) { @($Ctx.Targets) } else { @(Get-WSettingsTargets "$($Ctx.Wg)") }
            $ok = $false; $notes = @()
            foreach ($t in $targets) {
                $s = Set-WArchiveTarInFile "$($t.Path)" ([bool]$t.Create)
                switch ($s.Status) {
                    'Written' { $ok = $true; $notes += "Einstellung archiveExtractionMethod=tar in $($t.Path) gesetzt (Sicherung: $($s.Backup))" }
                    'Created' { $ok = $true; $notes += "Einstellung archiveExtractionMethod=tar neu angelegt: $($t.Path)" }
                    'AlreadySet' { $notes += "Einstellung archiveExtractionMethod=tar war in $($t.Path) schon gesetzt" }
                    default { $notes += "Einstellungsdatei $($t.Path) nicht angefasst ($($s.Text))" }
                }
            }
            $out.Note = "$($Ctx.Id): " + ($notes -join '; ')
            if ($ok) { $out.Retry = $true; $out.Log = "RETRYX|$($Ctx.Id)|Archive" }
        }
    }
    return $out
}
# Hinweis zu einer Installation ohne --scope als SYSTEM: gelang der zweite Versuch, ist das Programm evtl. nur fuer das Systemkonto
# (nicht fuer den Benutzer) vorhanden - das darf nicht wie ein normaler Erfolg aussehen. Rueckgabe: Text oder '' (kein Hinweis noetig)
function Get-WNoScopeNote($Ctx, $Code) {
    if (-not $Ctx -or -not [bool]$Ctx.NoScopeUsed -or -not [bool]$Ctx.IsSystem) { return '' }
    $h = ConvertTo-WHex $Code
    if ($Code -ne 0 -and $h -ne '0x8A150109') { return '' }   # nur ein gelungener Versuch (0 bzw. Erfolg mit Neustart)
    return "Hinweis $($Ctx.Id): ohne Festlegung auf alle Benutzer installiert (zweiter Versuch ohne --scope als SYSTEM) - am Ziel pruefen, ob das Programm fuer den Benutzer vorhanden ist"
}
$res = [ordered]@{ Account =[Security.Principal.WindowsIdentity]::GetCurrent().Name; Items = @(); Results = @(); Errors = @(); Sources = @(); Notes = @() }
try {
    $req = Get-Content -LiteralPath (Join-Path $Dir 'request.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not [bool]$req.Cli) {
        # Modul in der festen Version (Pfad aus dem Auftrag); fehlt er oder laedt er nicht, wie bisher nach Namen (mit Hinweis)
        if ([bool]$req.ModuleBlocked) { throw 'WinGet-Modul nicht nutzbar: die feste Version hat eine ungueltige Signatur und wird nicht geladen' }
        $mp = "$($req.ModulePath)"; $mok = $false
        if ($mp -and (Test-Path -LiteralPath $mp)) { try { Import-Module $mp -ErrorAction Stop; $mok = $true } catch { $res.Notes += "Warnung: WinGet-Modul $mp nicht ladbar ($($_.Exception.Message)) - die vorhandene Version wird verwendet" } }
        if (-not $mok) { try { Import-Module Microsoft.WinGet.Client -ErrorAction Stop } catch { Import-Module (Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules\Microsoft.WinGet.Client') -ErrorAction Stop } }
    }
    if ("$($req.Mode)" -eq 'SourceAdd') {
        $p = @{ Name = "$($req.Name)"; Argument = "$($req.Argument)"; ErrorAction = 'Stop' }
        if ("$($req.Type)") { $p.Type = "$($req.Type)" }
        try { Add-WinGetSource @p } catch { $res.Errors += "Quelle $($req.Name): $($_.Exception.Message)" }
    } elseif ("$($req.Mode)" -eq 'SourceRemove') {
        try { Remove-WinGetSource -Name "$($req.Name)" -ErrorAction Stop } catch { $res.Errors += "Quelle $($req.Name): $($_.Exception.Message)" }
    } elseif ("$($req.Mode)" -eq 'List') {
        try { $res.Sources = @(Get-WinGetSource -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = "$($_.Name)"; Argument = "$($_.Argument)"; Type = "$($_.Type)" } }) } catch { $res.Errors += "Quellen: $($_.Exception.Message)" }
        $seen = @{}
        $smap = Get-WScopeMap
        foreach ($src in @($req.Sources | Where-Object { $_ })) {
            try {
                foreach ($p in @(Get-WinGetPackage -Source "$src" -ErrorAction Stop)) {
                    if (-not $p -or -not "$($p.Id)" -or $seen.ContainsKey("$($p.Id)")) { continue }
                    $avail = @($p.AvailableVersions | Where-Object { $_ })
                    $inst = "$($p.InstalledVersion)"
                    $unknown = (-not $inst -or $inst -eq 'Unknown')
                    if (-not [bool]$p.IsUpdateAvailable -and -not ([bool]$req.IncludeUnknown -and $unknown -and $avail.Count)) { continue }
                    $seen["$($p.Id)"] = $true
                    $sci = Get-WScopeInfo $smap "$($p.Name)"
                    $res.Items += [pscustomobject]@{ Id = "$($p.Id)"; Name = "$($p.Name)"; Installed = $(if ($unknown) { 'unbekannt' } else { $inst }); Available = $(if ($avail.Count) { "$($avail[0])" } else { '' }); Source = "$src"; Unknown = $unknown; Scope = $sci.Scope; ScopeKnown = [bool]$sci.Known }
                }
            } catch { $res.Errors += "Quelle ${src}: $($_.Exception.Message)" }
        }
    } elseif ([bool]$req.Cli) {
        # als SYSTEM: Modul geht unter Windows PowerShell nicht -> winget.exe direkt (nur Ausgabe-Code, keine Textauswertung)
        $wg = Get-WWingetExe
        if (-not $wg) { throw 'winget.exe nicht gefunden (App Installer fuer alle Benutzer?)' }
        # Als SYSTEM findet winget.exe die Visual-C++-Laufzeit des App-Pakets nicht (Exitcode 0xC0000135 "DLL nicht gefunden",
        # z.B. Windows Server 2022 ohne VC++ Redistributable): Ordner des VCLibs-Pakets fuer diesen Prozess in den Suchpfad
        $arch = if ("$env:PROCESSOR_ARCHITECTURE" -eq 'ARM64') { 'arm64' } else { 'x64' }
        $vcl = @(Get-ChildItem -Path (Join-Path $env:ProgramFiles 'WindowsApps') -Filter "Microsoft.VCLibs.140.00.UWPDesktop_*_${arch}__8wekyb3d8bbwe" -Directory -ErrorAction SilentlyContinue |
            Sort-Object { try { [version](($_.Name -split '_')[1]) } catch { [version]'0.0' } } -Descending)
        foreach ($d in @(@($vcl | Select-Object -First 1 | ForEach-Object { $_.FullName }) + @(Split-Path $wg -Parent))) { if ($d -and "$env:PATH" -notlike "*$d*") { $env:PATH = "$d;$env:PATH" } }
        $waitSpent = $false   # je Lauf: hat ein Paket die volle Wartezeit (andere Installation laeuft) ausgeschoepft und ist gescheitert, warten die folgenden nicht mehr
        foreach ($it in @($req.Items | Where-Object { $_ })) {
            if (Test-Path -LiteralPath (Join-Path $Dir 'cancel')) { Write-WLog 'CANCEL'; break }
            Write-WLog "START|$($it.Id)"
            $r = [ordered]@{ Id = "$($it.Id)"; Status = ''; InstallerErrorCode = 0; ExtendedErrorCode = 0; Reboot = $false; Text = ''; Code = 0 }
            try {
                if ("$($it.Id)" -notmatch '^[^\s\-"][^\s"]{0,254}\z') { throw "ungueltige Paket-ID '$($it.Id)' - nicht ausgefuehrt" }
                if ("$($it.Source)" -notmatch '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z') { throw "ungueltige Quelle '$($it.Source)' - nicht ausgefuehrt" }
                $a = if ("$($req.Mode)" -eq 'Install') { @('install', '--id', "$($it.Id)", '--exact', '--source', "$($it.Source)", '--scope', 'machine') } else { @('upgrade', '--id', "$($it.Id)", '--exact', '--source', "$($it.Source)") }
                $a += @('--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
                if ([bool]$it.Unknown) { $a += '--include-unknown' }
                # Installation und Update gleich: Reaktion je Rueckgabecode laut $WRetryTable (andere Installation laeuft -> warten und wiederholen,
                # Archiv nicht entpackbar -> Einstellung tar und einmal wiederholen, kein Installer fuer alle Benutzer -> einmal ohne --scope)
                $wctx = @{ Id = "$($it.Id)"; Mode = "$($req.Mode)"; Args = $a; IsSystem = [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem; Wg = $wg }
                $run = { param($c) $o = @(& $wg @($c.Args) 2>&1 | ForEach-Object { "$_" }); [pscustomobject]@{ Code = [int]$LASTEXITCODE; Out = $o } }
                $delays = $WWaitDelays; $attempts = $WWaitAttempts
                if ($req.PSObject.Properties['RetryDelays'] -and $null -ne $req.RetryDelays) { $delays = @(@($req.RetryDelays) | ForEach-Object { [int]$_ }); $attempts = [Math]::Max(1, $delays.Count + 1) }
                $rt = Invoke-WRetry -Run $run -Ctx $wctx -Delays $delays -Attempts $attempts -NoWait $waitSpent -Cancelled { Test-Path -LiteralPath (Join-Path $Dir 'cancel') } `
                    -OnWait { param($k, $m, $d) Write-WLog "RETRY|$($it.Id)|$k|$m|$d" } -Sleep { param($s) Start-Sleep -Seconds $s } -MsiBusy { Test-WMsiBusy } `
                    -OnAction { param($rule, $r0) $x = Invoke-WAction $rule $wctx; if ($x.Log) { Write-WLog $x.Log }; if ($x.Note) { $res.Notes += $x.Note }; [bool]$x.Retry }
                if ($rt.Exhausted) { $waitSpent = $true; $res.Notes += "$($it.Id): andere Installation lief nach der vollen Wartezeit noch - die folgenden Programme dieses Laufs bekommen nur noch einen Versuch" }
                if ($rt.WaitSkipped) { $res.Notes += "$($it.Id): andere Installation laeuft noch, nur ein Versuch (ein vorheriges Programm hat die volle Wartezeit schon ausgeschoepft)" }
                $out = @($rt.Result.Out)
                $code = [int]$rt.Result.Code
                $nsn = Get-WNoScopeNote $wctx $code; if ($nsn) { $res.Notes += $nsn }
                if ($rt.Cancelled) { $stopRun = $true }
                $r.Code = $code
                $last = @($out | Where-Object { "$_".Trim() -and "$_" -notmatch '^[\s\-\\|/]+$' -and "$_" -notmatch '[\u2580-\u259F]' } | Select-Object -Last 2) -join ' / '
                $r.Status = 'Cli'; $r.Text = $last
            } catch { $r.Status = 'Exception'; $r.Text = "$($_.Exception.Message)" }
            $res.Results += [pscustomobject]$r
            Write-WLog "DONE|$($it.Id)|$($r.Status)|$($r.Code)|$($r.InstallerErrorCode)|$($r.ExtendedErrorCode)|$($r.Reboot)"
            if ($stopRun) { Write-WLog 'CANCEL'; break }
        }
    } else {
        foreach ($it in @($req.Items | Where-Object { $_ })) {
            if (Test-Path -LiteralPath (Join-Path $Dir 'cancel')) { Write-WLog 'CANCEL'; break }
            Write-WLog "START|$($it.Id)"
            $r = [ordered]@{ Id = "$($it.Id)"; Status = ''; InstallerErrorCode = 0; ExtendedErrorCode = 0; Reboot = $false; Text = ''; Code = 0 }
            try {
                if ("$($it.Id)" -notmatch '^[^\s\-"][^\s"]{0,254}\z') { throw "ungueltige Paket-ID '$($it.Id)' - nicht ausgefuehrt" }
                if ("$($it.Source)" -notmatch '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z') { throw "ungueltige Quelle '$($it.Source)' - nicht ausgefuehrt" }
                $up = @{ Id = "$($it.Id)"; Source = "$($it.Source)"; MatchOption = 'Equals'; Mode = 'Silent'; ErrorAction = 'Stop' }
                if ([bool]$it.Unknown) { $up.IncludeUnknown = $true }
                $u = Update-WinGetPackage @up
                $r.Status = "$($u.Status)"
                try { $r.InstallerErrorCode = [int64]$u.InstallerErrorCode } catch { }
                try { $r.ExtendedErrorCode = "$($u.ExtendedErrorCode)" } catch { }
                $r.Reboot = [bool]$u.RebootRequired
            } catch { $r.Status = 'Exception'; $r.Text = "$($_.Exception.Message)" }
            $res.Results += [pscustomobject]$r
            Write-WLog "DONE|$($it.Id)|$($r.Status)|$($r.Code)|$($r.InstallerErrorCode)|$($r.ExtendedErrorCode)|$($r.Reboot)"
        }
    }
} catch { $res.Errors += "WinGet ($($res.Account)): $($_.Exception.Message)" }
$tmp = Join-Path $Dir 'result.tmp'
[pscustomobject]$res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $tmp -Encoding UTF8
Move-Item -LiteralPath $tmp -Destination (Join-Path $Dir 'result.json') -Force
