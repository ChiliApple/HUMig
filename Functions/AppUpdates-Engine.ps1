#Requires -Version 5.1
<#
.SYNOPSIS
    App-Updates (WinGet): Status pruefen, WinGet einrichten, verfuegbare Updates lesen, Programme aktualisieren.
.DESCRIPTION
    Verwendet das offizielle PowerShell-Modul Microsoft.WinGet.Client (Objekte statt Textausgabe von winget.exe -
    dort sind Spalten uebersetzt und Paket-IDs gekuerzt). Das Modul laeuft unter Windows PowerShell 5.1.
    Laeuft im Hintergrund-Runspace (Invoke-AsyncCommand / Start-LongJob) - kein WPF-Code hier.
.NOTES
    Zielmaschine: dieser PC, HUMig als Administrator (Modul fuer alle Benutzer installieren, Programme fuer alle Benutzer aktualisieren).
    Programme, die nur fuer einen anderen Benutzer installiert sind, sieht WinGet in diesem Konto nicht.
#>

$script:HMAuModule = 'Microsoft.WinGet.Client'
$script:HMAuAppInstaller = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
# Feste Versionen fremder Werkzeuge (PowerShell 7, WinGet-Modul): nur diese Fassungen werden geladen, neue kommen mit einem Release
$script:HMAuToolsFile = Join-Path (Split-Path $PSScriptRoot -Parent) 'Config\tools.json'

# ----------------------------------------------------------------------------
# Feste Versionen (Config\tools.json) lesen und pruefen. Der Ziel-PC hat das Repo nicht: das Ergebnis geht als Payload.Tools
# mit jedem Auftrag zum Ziel-Skript (nur Hashtables und Texte, uebersteht den Fernzugriff).
#   Rueckgabe @{ Ok; Errors; Pwsh = @{ Version; Pakete = @{ x64|arm64 = @{ Datei; Url; Sha256 } } } | $null;
#                WinGet = @{ Version; Name; Herausgeber } | $null }
#   Ein ungueltiger Eintrag fehlt (= $null), der andere bleibt nutzbar.
# ----------------------------------------------------------------------------
function Test-HMAuFixedVersion([string]$Version) { return ("$Version" -match '^\d+\.\d+\.\d+$') }
function Test-HMAuToolUrl([string]$Url, [string]$Version) {
    $u = "$Url".Trim()
    return ($u -match '^https://[^\s]+$' -and $u -notmatch '(?i)latest' -and $Version -and $u.Contains($Version))
}
function ConvertTo-HMAuTools($Data) {
    $r = @{ Ok = $false; Errors = @(); Pwsh = $null; WinGet = $null }
    $items = @()
    if ($Data -and $Data.PSObject.Properties['dateien']) { $items = @($Data.dateien | Where-Object { $_ }) }
    if (-not $items.Count) { $r.Errors += 'keine Eintraege (dateien)'; return $r }
    # PowerShell 7: Version x.y.z, je Architektur Datei, Adresse mit genau dieser Version (nie "latest"), SHA256 mit 64 Zeichen
    $ps = @($items | Where-Object { "$($_.id)" -eq 'powershell7' })[0]
    if (-not $ps) { $r.Errors += 'powershell7: Eintrag fehlt' }
    else {
        $v = "$($ps.version)".Trim(); $pk = @{}; $bad = @()
        if (-not (Test-HMAuFixedVersion $v)) { $bad += "Version '$v' ist keine feste Version (x.y.z)" }
        foreach ($a in @('x64', 'arm64')) {
            $p = $null; if ($ps.pakete -and $ps.pakete.PSObject.Properties[$a]) { $p = $ps.pakete.$a }
            if (-not $p) { $bad += "Paket $a fehlt"; continue }
            $url = "$($p.url)".Trim(); $sha = "$($p.sha256)".Trim(); $dat = "$($p.datei)".Trim()
            if (-not (Test-HMAuToolUrl $url $v)) { $bad += "Paket ${a}: Adresse ohne feste Version oder nicht https" }
            elseif ($sha -notmatch '^[0-9a-fA-F]{64}$') { $bad += "Paket ${a}: SHA256 ungueltig" }
            elseif (-not $dat -or -not $url.EndsWith("/$dat")) { $bad += "Paket ${a}: Dateiname passt nicht zur Adresse" }
            else { $pk[$a] = @{ Datei = $dat; Url = $url; Sha256 = $sha.ToUpperInvariant() } }
        }
        if ($bad.Count) { $r.Errors += @($bad | ForEach-Object { "powershell7: $_" }) } else { $r.Pwsh = @{ Version = $v; Pakete = $pk } }
    }
    # WinGet-Modul: Name, Version x.y.z, Herausgeber (Ende des Zertifikat-Subjects)
    $wg = @($items | Where-Object { "$($_.id)" -eq 'winget-modul' })[0]
    if (-not $wg) { $r.Errors += 'winget-modul: Eintrag fehlt' }
    else {
        $v = "$($wg.version)".Trim(); $n = "$($wg.name)".Trim(); $h = "$($wg.herausgeber)"
        if (-not (Test-HMAuFixedVersion $v)) { $r.Errors += "winget-modul: Version '$v' ist keine feste Version (x.y.z)" }
        elseif ($n -notmatch '^[A-Za-z0-9\.]+$') { $r.Errors += 'winget-modul: Name ungueltig' }
        elseif ($h -notmatch '^, O=.+') { $r.Errors += 'winget-modul: Herausgeber ungueltig' }
        else { $r.WinGet = @{ Version = $v; Name = $n; Herausgeber = $h } }
    }
    $r.Ok = (-not $r.Errors.Count)
    return $r
}
function Get-HMAuTools([string]$Path = $script:HMAuToolsFile) {
    try { $d = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop }
    catch { return @{ Ok = $false; Errors = @("Config\tools.json nicht lesbar: $($_.Exception.Message)"); Pwsh = $null; WinGet = $null } }
    return (ConvertTo-HMAuTools $d)
}
# WinGet-Modul auf diesem PC: Signaturen der Moduldateien (nur signierbare Dateitypen) und Pruefung (rein, gleiche Regel wie am
# Ziel-PC in AppUpdates-Target.ps1). Rueckgabe @{ State = Ok | Ungueltig | NichtPruefbar; Reason }, Zuordnung der Statuswerte dort
function Get-HMAuModuleSigFiles([string]$Dir) {
    return @(Get-ChildItem -LiteralPath $Dir -Recurse -File -ErrorAction Stop | Where-Object { @('.psd1', '.psm1', '.ps1', '.ps1xml', '.dll', '.winmd', '.cat') -contains $_.Extension.ToLowerInvariant() } |
        ForEach-Object { $s = Get-AuthenticodeSignature -LiteralPath $_.FullName; @{ Path = $_.FullName; Status = "$($s.Status)"; Subject = "$($s.SignerCertificate.Subject)" } })
}
# Eigene Dateien des Moduls (.psd1, .psm1, .ps1xml, DLLs "Microsoft.WinGet.*", WindowsPackageManager.dll,
# Microsoft.Management.Deployment.dll/.winmd, winrtact.dll) brauchen den Herausgeber, sonst laden mit Hinweis; fremde
# mitgelieferte Bibliotheken zaehlen nur mit dem Status. Gesperrt nur bei HashMismatch, NotSigned, ohne .psd1.
# Gleiche Regel wie Test-TModuleOwnFile am Ziel-PC.
function Test-HMAuModuleOwnFile([string]$Name) {
    return ($Name -match '(?i)\.(psd1|psm1|ps1xml)$' -or $Name -match '(?i)^Microsoft\.WinGet\..*\.dll$' -or
        $Name -match '(?i)^(WindowsPackageManager\.dll|Microsoft\.Management\.Deployment\.(dll|winmd)|winrtact\.dll)$')
}
# Hinweistext beim Laden fuer ein nicht eindeutiges Pruefergebnis (gleich wie Get-TModuleSigNote am Ziel-PC)
function Get-HMAuModuleSigNote($Sig) {
    if ("$($Sig.Kind)" -eq 'Herausgeber') { return "Signatur gueltig, aber von einem anderen Herausgeber als erwartet ($($Sig.Reason)) - wird wie bisher geladen" }
    return "Signatur nicht pruefbar ($($Sig.Reason)) - wird wie bisher geladen"
}
function Test-HMAuModuleSignature($Sigs, [string]$Publisher) {
    $all = @($Sigs | Where-Object { $_ })
    if (-not $all.Count) { return @{ State = 'Ungueltig'; Reason = 'keine signierten Dateien' } }
    if (-not @($all | Where-Object { "$($_.Path)" -like '*.psd1' }).Count) { return @{ State = 'Ungueltig'; Reason = 'Modulbeschreibung (.psd1) fehlt' } }
    $bad = ''; $pub = ''; $unk = ''
    foreach ($s in $all) {
        $n = Split-Path "$($s.Path)" -Leaf
        switch ("$($s.Status)") {
            'Valid' { if (-not $pub -and (Test-HMAuModuleOwnFile $n) -and (-not $Publisher -or -not "$($s.Subject)".EndsWith($Publisher, [StringComparison]::OrdinalIgnoreCase))) { $pub = "${n}: $("$($s.Subject)" -replace ',.*$', '')" } }
            'HashMismatch' { if (-not $bad) { $bad = "${n}: HashMismatch" } }
            'NotSigned' { if (-not $bad) { $bad = "${n}: NotSigned" } }
            default { if (-not $unk) { $unk = "${n}: $($s.Status)" } }
        }
    }
    if ($bad) { return @{ State = 'Ungueltig'; Reason = $bad; Kind = '' } }
    if ($pub) { return @{ State = 'NichtPruefbar'; Reason = $pub; Kind = 'Herausgeber' } }
    if ($unk) { return @{ State = 'NichtPruefbar'; Reason = $unk; Kind = '' } }
    return @{ State = 'Ok'; Reason = ''; Kind = '' }
}
# Pruefergebnis der festen Version, einmal je Lauf: Reset-HMAuModuleCheck an jedem Einstieg (Status, Einrichten, Hilfsaufgabe)
$script:HMAuSigCache = $null
function Reset-HMAuModuleCheck { $script:HMAuSigCache = $null }
function Get-HMAuModuleSigState($Fixed) {
    $root = Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"
    $psd = if ($Fixed) { Join-Path $root "$($Fixed.Version)\$($script:HMAuModule).psd1" } else { '' }
    if ($script:HMAuSigCache -and $script:HMAuSigCache.Psd -eq $psd) { return $script:HMAuSigCache.R }
    $r = @{ State = 'Fehlt'; Reason = '' }
    if ($psd -and (Test-Path -LiteralPath $psd)) {
        try { $r = Test-HMAuModuleSignature (Get-HMAuModuleSigFiles (Split-Path $psd -Parent)) "$($Fixed.Herausgeber)" } catch { $r = @{ State = 'NichtPruefbar'; Reason = "$($_.Exception.Message)" } }
    }
    $script:HMAuSigCache = @{ Psd = $psd; R = $r }
    return $r
}
# welches Modul laden (fuer alle Benutzer, Programme\WindowsPowerShell\Modules)? Rueckgabe @{ Path; Note; Blocked; Missing; Other }
#   Missing = die feste Version ist nicht installiert (nicht: ungueltig), die vorhandene Version Other wird verwendet
#   feste Version gueltig: ihr Pfad. Nicht pruefbar: ihr Pfad mit Warnung (laeuft wie bisher).
#   eindeutig ungueltig oder fehlt: die hoechste andere Version (Hinweis). Eindeutig ungueltig und keine andere: gesperrt.
#   sonst '' (wie bisher nach Namen). Geloescht wird nichts.
function Get-HMAuModuleLoad($Fixed = (Get-HMAuTools).WinGet) {
    $root = Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"
    $note = ''
    if ($Fixed) {
        $psd = Join-Path $root "$($Fixed.Version)\$($script:HMAuModule).psd1"
        if (Test-Path -LiteralPath $psd) {
            $sg = Get-HMAuModuleSigState $Fixed
            if ($sg.State -eq 'Ok') { return @{ Path = $psd; Note = ''; Blocked = $false } }
            if ($sg.State -eq 'NichtPruefbar') { return @{ Path = $psd; Note = "WinGet-Modul $($Fixed.Version): $(Get-HMAuModuleSigNote $sg)"; Blocked = $false } }
            $note = "WinGet-Modul $($Fixed.Version) wird nicht geladen, Signatur ungueltig ($($sg.Reason)), Ordner $(Split-Path $psd -Parent)"
        }
    }
    $oth = Get-HMAuModuleOther $Fixed
    if ($oth) {
        $why = if ($note) { $note } elseif ($Fixed) { "WinGet-Modul: feste Version $($Fixed.Version) fehlt" } else { 'WinGet-Modul: keine gueltige feste Version' }
        return @{ Path = $oth.Path; Note = "$why - die vorhandene Version $($oth.Name) wird verwendet"; Blocked = $false; Missing = [bool]($Fixed -and -not $note); Other = "$($oth.Name)" }
    }
    # feste Version mit ungueltiger Signatur und keine andere: gesperrt (nie nach Namen laden, wie ohne Modul)
    return @{ Path = ''; Note = $note; Blocked = [bool]$note }
}
# andere Version fuer alle Benutzer (nicht die feste), wie sie geladen wird: hoechster Versionsordner, sonst eine
# Modulbeschreibung direkt im Modulordner (aeltere Ablage ohne Versionsordner). Rueckgabe @{ Path; Name } oder $null.
# Eine Definition fuer Einrichten und Laden (gleiche Regel wie Get-TModOther am Ziel-PC).
function Get-HMAuModuleOther($Fixed) {
    $root = Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"
    $d = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -match '^\d+(\.\d+){1,3}$' -and (-not $Fixed -or $_.Name -ne "$($Fixed.Version)") -and (Test-Path -LiteralPath (Join-Path $_.FullName "$($script:HMAuModule).psd1")) } |
        Sort-Object { [version]$_.Name } -Descending)[0]
    if ($d) { return @{ Path = (Join-Path $d.FullName "$($script:HMAuModule).psd1"); Name = "$($d.Name)" } }
    $r = Join-Path $root "$($script:HMAuModule).psd1"
    if (Test-Path -LiteralPath $r) { return @{ Path = $r; Name = '(ohne Versionsordner)' } }
    return $null
}
# feste Version in einen Ordner laden, ohne zu installieren (ersetzbar in den Tests)
function Save-HMAuModuleTo([string]$Version, [string]$Path) { Save-Module -Name $script:HMAuModule -RequiredVersion $Version -Repository PSGallery -Path $Path -Force -ErrorAction Stop }
# eindeutig ungueltige feste Version ersetzen (gleiches Vorgehen wie Repair-TModuleFixed am Ziel-PC): in einen Nachbarordner
# ausserhalb der Modulsuche laden (Programme\WindowsPowerShell\HUMig-Modulreparatur, gleiches Laufwerk), Signatur pruefen,
# Versionsordner per Umbenennen tauschen. Die bisherige Fassung bleibt unter ...\alt\<Version>_<Zeit> liegen, nichts wird
# geloescht. Scheitert ein Schritt, bleibt der alte Zustand - ausser Einsetzen und Zurueckbenennen scheitern beide: dann fehlt
# die feste Version, der Fehlertext nennt die Ablage, und die frisch geladene Fassung bleibt in "neu" liegen.
# Rueckgabe @{ Error = '' oder Fehlertext; Alt = Ablage; Fetched = frische Fassung geholt; StagedInvalid; Lost = feste fehlt }
function Repair-HMAuModuleFixed($Fixed) {
    $root = Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"
    $rep = Join-Path $env:ProgramFiles 'WindowsPowerShell\HUMig-Modulreparatur'
    $dst = Join-Path $root "$($Fixed.Version)"
    $neu = Join-Path $rep 'neu'
    $alt = Join-Path $rep ("alt\$($Fixed.Version)_" + (Get-Date).ToString('yyyyMMdd-HHmmss'))
    $r = @{ Error = ''; Alt = ''; Fetched = $false; StagedInvalid = $false; Lost = $false }
    $keepNeu = $false
    try {
        if (Test-Path -LiteralPath $neu) { Remove-Item -LiteralPath $neu -Recurse -Force -ErrorAction Stop }
        New-Item -ItemType Directory -Path $neu -Force | Out-Null
        Save-HMAuModuleTo "$($Fixed.Version)" $neu
        $r.Fetched = $true
        $src = Join-Path $neu "$($script:HMAuModule)\$($Fixed.Version)"
        if (-not (Test-Path -LiteralPath (Join-Path $src "$($script:HMAuModule).psd1"))) { throw "Modulbeschreibung nach dem Laden nicht gefunden ($src)" }
        $sg = Test-HMAuModuleSignature (Get-HMAuModuleSigFiles $src) "$($Fixed.Herausgeber)"
        if ($sg.State -eq 'Ungueltig') { $r.StagedInvalid = $true; throw "auch die geladene Fassung ist ungueltig ($($sg.Reason))" }
        if (Test-Path -LiteralPath $alt) { throw "Ablage $alt gibt es schon" }
        New-Item -ItemType Directory -Path (Split-Path $alt -Parent) -Force | Out-Null
        Move-HMAuDir $dst $alt
        try { Move-HMAuDir $src $dst }
        catch {
            $e = $_.Exception.Message
            try { Move-HMAuDir $alt $dst }
            catch {
                $keepNeu = Test-Path -LiteralPath (Join-Path $src "$($script:HMAuModule).psd1")
                $r.Lost = $true; $r.Alt = $alt
                throw "Tausch fehlgeschlagen ($e), Zurueckbenennen ebenfalls ($($_.Exception.Message)): die feste Version $($Fixed.Version) fehlt in $root, die bisherige Fassung liegt in $alt$(if ($keepNeu) { ", die frisch geladene, gepruefte Fassung in $src" })"
            }
            throw "Tausch fehlgeschlagen ($e)"
        }
        $r.Alt = $alt
        return $r
    } catch { $r.Error = "$($_.Exception.Message)"; return $r }
    finally { if (-not $keepNeu) { try { if (Test-Path -LiteralPath $neu) { Remove-Item -LiteralPath $neu -Recurse -Force -ErrorAction Stop } } catch { } } }
}
# Ordner umbenennen mit kurzer Wiederholung (ein Virenscanner haelt frische Dateien oft einen Moment offen), wie Move-TDir
# am Ziel-PC: drei Versuche, 0,7 s Pause (ersetzbar in den Tests)
function Move-HMAuDir([string]$From, [string]$To) {
    for ($i = 1; ; $i++) { try { Move-Item -LiteralPath $From -Destination $To -ErrorAction Stop; return } catch { if ($i -ge 3) { throw }; Start-Sleep -Milliseconds 700 } }
}
# Ergebnis einer Quellen-Aktion (Rueckgabe von Invoke-AsyncCommand) fuer die Oberflaeche: @{ Ok; Text; Notes }.
# Erfolg ist nur ein Objekt mit Status 'OK'; alles andere (Fehlertext, Zeitlimit) ist ein Fehler mit diesem Text.
function Read-HMAuSourceResult($R) {
    if ($R -and $R.PSObject.Properties['Status'] -and "$($R.Status)" -eq 'OK') {
        return @{ Ok = $true; Text = ''; Notes = @(@($R.Notes) | Where-Object { "$_" } | ForEach-Object { "$_" }) }
    }
    return @{ Ok = $false; Text = "$R"; Notes = @() }
}
# Argument fuer Import-Module in den Skripten fuer den eigenen Prozess: Pfad der festen Version, sonst der Modulname (wie bisher)
function Get-HMAuImportArg($Load) {
    $x = if ($Load -and "$($Load.Path)") { "$($Load.Path)" } else { $script:HMAuModule }
    return "'" + ($x -replace "'", "''") + "'"
}

# ----------------------------------------------------------------------------
# Reine Hilfsfunktionen (auch fuer die automatischen Tests)
# ----------------------------------------------------------------------------
# Ausnahme: Muster (Platzhalter * ?) passt auf Paket-ID oder Programmname. Rueckgabe: passender Eintrag oder $null
function Find-HMAuExclusion($Item, $Exclusions) {
    foreach ($e in @($Exclusions | Where-Object { $_ -and "$($_.Pattern)".Trim() })) {
        $p = "$($e.Pattern)".Trim()
        # ungueltiges Muster (z.B. "Tool [Beta") darf den Lauf nicht abbrechen - dann als Text vergleichen
        $hit = $false
        try { $hit = ("$($Item.Id)" -like $p -or "$($Item.Name)" -like $p) } catch { $hit = ("$($Item.Id)" -eq $p -or "$($Item.Name)" -eq $p) }
        if ($hit) { return $e }
    }
    return $null
}
# Hinweis, wenn ein Programm fuer alle Benutzer (Eintrag in der Programmliste, ScopeKnown) im Benutzerkonto gescheitert ist: als SYSTEM
# hat winget es nicht der Paket-ID zugeordnet (0x8A150014, z.B. GIMP 2 -> 3), im Benutzerkonto brauchte der Installer dann meist
# Adminrechte (am PC niemand, der die Abfrage bestaetigt). Der Versuch im Benutzerkonto bleibt (auf anderen PCs gelingt er so).
# Rueckgabe: Text zum Anhaengen oder ''
function Get-HMAuAdminHint([string]$Status, $Result, $Item) {
    if ($Status -ne 'Error' -or -not $Result -or -not $Item) { return '' }
    # nur, wenn der Installer selbst einen Fehler meldet (nicht Download, Quelle, kein Update ...), ohne "andere Installation laeuft"
    # (1618) und "andere Version installiert" (1638)
    if ("$($Result.Status)" -ne 'InstallError') { return '' }
    $ic = 0; try { $ic = [int64]$Result.InstallerErrorCode } catch { }
    if ($ic -in @(1618, 1638)) { return '' }
    if ("$($Item.Scope)" -eq 'User' -or -not [bool]$Item.ScopeKnown) { return '' }
    return ' - das Programm ist fuer alle Benutzer installiert; im Benutzerkonto brauchte der Installer vermutlich Adminrechte: am PC die Abfrage bestaetigen oder als Administrator aktualisieren'
}
# Ergebnis von Update-WinGetPackage lesbar machen
function Format-HMAuResult([string]$Status, $InstallerCode, $ExtendedCode, [bool]$Reboot) {
    $t = switch ($Status) {
        'Ok' { 'aktualisiert' }
        'NoApplicableUpgrade' { 'kein passendes Update (schon aktuell oder andere Variante installiert)' }
        'NoApplicableInstallers' { 'kein passender Installer (Architektur/Bereich)' }
        'BlockedByPolicy' { 'durch Richtlinie blockiert' }
        'DownloadError' { 'Download fehlgeschlagen (Netz/Proxy oder Hersteller blockiert WinGet)' }
        'InstallError' { 'Installer meldet Fehler' }
        'ManifestError' { 'Paketbeschreibung fehlerhaft' }
        'CatalogError' { 'Quelle nicht erreichbar' }
        'PackageAgreementsNotAccepted' { 'Lizenzvereinbarung nicht angenommen' }
        'InvalidOptions' { 'ungueltige Optionen' }
        'InternalError' { 'interner WinGet-Fehler - bei einer Store-App (MSIX) ueber den Microsoft Store aktualisieren; HUMig versucht es am Ziel-PC einmal als SYSTEM erneut' }
        default { "$Status" }
    }
    $code = 0; try { $code = [int64]$InstallerCode } catch { }
    $wgc = $false; try { $wgc = ('{0:X8}' -f [uint32](($code + 4294967296) % 4294967296)) -like '8A15*' } catch { }
    if ($code -and $Status -ne 'Ok' -and $wgc) {
        # WinGet-Fehlercode (HRESULT) statt Installer-Code -> Klartext wie bei winget.exe
        $t += " - $((Format-HMAuCliResult $code '').Text)"
    } elseif ($code -and $Status -ne 'Ok') {
        $c = switch ($code) { 1602 { ' - vom Benutzer abgebrochen' } 1603 { ' - schwerer Fehler beim Installieren (oft: Programm laeuft noch)' } 1618 { ' - andere Installation laeuft gerade' } 1638 { ' - andere Version bereits installiert' } default { '' } }
        $t += " (Code $code$c)"
    }
    if ($Reboot) { $t += ' - Neustart noetig' }
    return $t
}
# Ausgabe-Code von winget.exe (als SYSTEM) -> Status/Text. Rueckgabe: @{ Ok; Reboot; Text }
function Format-HMAuCliResult([int64]$Code, [string]$Out) {
    if ($Code -eq 0) { return @{ Ok = $true; Reboot = $false; Text = 'aktualisiert' } }
    $u = if ($Code -lt 0) { [uint32]($Code + 4294967296) } else { [uint32]$Code }   # negativer Exitcode = HRESULT
    $hex = '0x{0:X8}' -f $u
    $t = switch ($hex) {
        '0x8A150109' { return @{ Ok = $true; Reboot = $true; Text = 'aktualisiert - Neustart noetig' } }
        '0x8A15002B' { 'kein passendes Update (schon aktuell oder andere Variante installiert)' }
        '0x8A15004F' { 'neue Version ist nicht neuer als die installierte' }
        '0x8A150014' { 'kein installiertes Paket gefunden (nur fuer einen Benutzer installiert?)' }
        '0x8A15010A' { 'Neustart noetig, dann erneut versuchen' }
        '0x8A150101' { 'Programm laeuft noch - schliessen und erneut versuchen' }
        '0x8A150102' { 'andere Installation laeuft gerade (HUMig hat bis zu 10 Minuten gewartet und mehrfach wiederholt) - spaeter erneut versuchen' }
        '0x8A150104' { 'Abhaengigkeit fehlt' }
        '0x8A150106' { 'zu wenig Speicher' }
        '0x8A150008' { 'Download fehlgeschlagen (Netz/Proxy oder Hersteller blockiert WinGet)' }
        '0x8A15003A' { 'durch Gruppenrichtlinie blockiert' }
        '0x8A150019' { 'braucht Administratorrechte' }
        '0x8A150115' { 'Installer meldet Fehler' }
        '0x8A150006' { 'Installer meldet Fehler (Programm offen, Neustart ausstehend oder Installer defekt)' }
        '0x8A150030' { 'Deinstallation der alten Version fehlgeschlagen (Installer will zuerst entfernen - am PC: alte Version per Apps und Features entfernen, dann erneut. Lief das Update als SYSTEM und ist das Programm nur fuer einen Benutzer installiert: mit diesem Benutzer angemeldet neu suchen, dann laeuft es in seinem Konto)' }
        '0x8A150049' { 'MSI-Installation fehlgeschlagen (Windows Installer meldet Fehler - oft alte Version blockiert oder Neustart ausstehend)' }
        '0x8A150010' { 'kein passender Installer, auch ohne Festlegung auf alle Benutzer nicht (Hersteller bietet vermutlich nur eine Installation pro Benutzer) - bitte im Benutzerkonto von Hand installieren' }
        '0x8A150061' { 'schon installiert' }
        '0x8A15010D' { 'andere Version ist schon installiert' }
        '0x8A15010B' { 'PC startet neu, um die Installation abzuschliessen' }
        '0x8A15010C' { 'Installation abgebrochen - meist lief das Programm noch; evtl. unvollstaendig: Programm beenden und erneut aktualisieren (fehlt es danach in der Liste, neu installieren)' }
        '0x8A15010E' { 'hoehere Version ist schon installiert' }
        '0x8A150105' { 'Datentraeger voll' }
        '0x8A150107' { 'Installer braucht eine Internetverbindung' }
        '0x8A150108' { 'Installer meldet Fehler (Hersteller kontaktieren)' }
        '0x8A15005C' { 'Archiv des Installers konnte nicht entpackt werden (HUMig versucht es als SYSTEM zusaetzlich mit dem Windows-Entpacker tar; scheitert auch das: Download beschaedigt oder Paket fehlerhaft) - spaeter erneut versuchen' }
        '0x8A15005B' { 'Installer im Archiv nicht gefunden (Paketbeschreibung fehlerhaft)' }
        '0x8A15005E' { 'Zertifikat des Download-Servers passt nicht (Proxy/Filter dazwischen?)' }
        '0x8A150003' { 'Befehl fehlgeschlagen (oft: Datei oder Programm in Benutzung - Programm schliessen und erneut versuchen)' }
        '0x8A150103' { 'Datei in Benutzung - Programm schliessen und erneut versuchen' }
        '0xC0000135' { 'winget.exe startet als SYSTEM nicht (DLL fehlt - Visual C++-Laufzeit). Abhilfe: VC++ Redistributable x64 am PC installieren (Microsoft.VCRedist.2015+.x64)' }
        '0x8A150011' { 'Pruefsumme des Installers passt nicht (Hersteller hat die Datei getauscht, Paketliste noch nicht nachgezogen) - aus Sicherheitsgruenden nicht installiert, in einigen Tagen erneut versuchen' }
        default { 'Fehler' }
    }
    return @{ Ok = $false; Reboot = $false; Text = "$t ($hex)$(if ("$Out".Trim() -and $t -eq 'Fehler') { ": $Out" })" }
}
# Fehlertext aus dem Modul/winget (englisch) verstaendlich machen - unbekannte Texte bleiben, wie sie sind
function Format-HMAuExceptionText([string]$Text) {
    $t = "$Text".Trim()
    if ($t -match '(?i)No packages? (were )?(matched|found)|No installed package found') { return 'kein installiertes Paket gefunden - evtl. nur noch Dateireste (Installation abgebrochen?): Programm neu installieren' }
    if ($t -match '(?i)error occurred while connecting to the catalog|Failed when searching source') { return "Quelle nicht erreichbar ($t)" }
    return $t
}
# Neuinstallation: "kein passendes Update" bzw. "schon installiert" heisst, das Programm ist schon da (z. B. andere Variante,
# zweiter Lauf nach Abbruch) - kein Fehler. Gilt nur fuer Install, nicht fuer Update.
function Convert-HMAuInstallResult($Result, [bool]$Install) {
    if ($Install -and $Result -and -not $Result.Ok -and "$($Result.Text)" -match '0x8A15002B|0x8A150061|kein passendes Update|schon installiert') {
        return @{ Ok = $true; Reboot = [bool]$Result.Reboot; Text = 'bereits installiert' }
    }
    return $Result
}
# Windows-Version fuer WinGet: Win10 1809+ / Win11 (Client), Windows Server 2025 (mitgeliefert) und 2022 (nicht mitgeliefert,
# 'WinGet einrichten' installiert es mit Repair-WinGetPackageManager -AllUsers - von Microsoft nur eingeschraenkt unterstuetzt).
# Windows Server 2019 (Build 17763, gleiche Basis wie Windows 10 1809): von Microsoft NICHT unterstuetzt - experimentell zugelassen
function Test-HMAuOsSupported {
    $b = [Environment]::OSVersion.Version.Build
    $isServer = $false
    try { $isServer = ([int](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).ProductType -ne 1) } catch { }
    return ($b -ge 17763)
}
# Windows Server 2019 (experimentell)?
function Test-HMAuOsExperimental {
    $b = [Environment]::OSVersion.Version.Build
    $isServer = $false
    try { $isServer = ([int](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).ProductType -ne 1) } catch { }
    return ($isServer -and $b -lt 20348)
}

# ----------------------------------------------------------------------------
# WinGet-Modul in eigenem Prozess
# ----------------------------------------------------------------------------
# Das Modul Microsoft.WinGet.Client nutzt den WinGet-Dienst ueber COM. Wo das nicht unterstuetzt ist (z.B. Windows Server
# 2019), kann es den ganzen Prozess zum Absturz bringen - darum nie im HUMig-Prozess laden, sondern in einem eigenen
# powershell.exe. Das Skript schreibt Zeilen "L|<Level>|<Text>" (Ausgabe, Funktion L), "R|<Text>" (Ergebnis); ein Fehler
# wird als "E|<Text>" gemeldet. Windows-Fehlerdialoge des Unterprozesses sind abgeschaltet (Fehlermodus wird vererbt).
# Rueckgabe: @{ Ok; Result; Error; ExitCode; Crashed; TimedOut; Cancelled }
function Invoke-HMAuIsolated([string]$Script, [int]$TimeoutSec = 120, [scriptblock]$OnLine = $null, $Job = $null, [string]$Exe = '') {
    $pre = @'
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }
function L([string]$Lvl, [string]$Msg) { [Console]::Out.WriteLine('L|' + $Lvl + '|' + ($Msg -replace '[\r\n]+', ' ')); [Console]::Out.Flush() }
try {
'@
    $post = @'

} catch { [Console]::Out.WriteLine('E|' + ($_.Exception.Message -replace '[\r\n]+', ' ')); [Console]::Out.Flush(); exit 1 }
exit 0
'@
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($pre + "`n" + $Script + $post))
    $r = @{ Ok = $false; Result = ''; Error = ''; ExitCode = $null; Crashed = $false; TimedOut = $false; Cancelled = $false }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = if ($Exe) { $Exe } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $enc"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding $false
    # keine Absturz-/Debugger-Dialoge im Unterprozess (SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX | SEM_NOOPENFILEERRORBOX)
    $oldMode = $null
    try {
        if (-not ('HMAu.ErrMode' -as [type])) { Add-Type -Namespace 'HMAu' -Name 'ErrMode' -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetErrorMode(uint mode);' }
        $oldMode = [HMAu.ErrMode]::SetErrorMode(0x8003)
    } catch { }
    try { $p = [System.Diagnostics.Process]::Start($psi) }
    finally { if ($null -ne $oldMode) { try { [void][HMAu.ErrMode]::SetErrorMode($oldMode) } catch { } } }
    $errTask = $p.StandardError.ReadToEndAsync()
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $task = $null
    while ($true) {
        if (-not $task) { $task = $p.StandardOutput.ReadLineAsync() }
        if ($task.Wait(500)) {
            $line = $task.Result; $task = $null
            if ($null -eq $line) { break }
            if ($line.StartsWith('L|')) {
                $x = $line.Substring(2); $i = $x.IndexOf('|')
                if ($i -gt 0 -and $OnLine) { try { & $OnLine $x.Substring($i + 1) $x.Substring(0, $i) } catch { } }
            }
            elseif ($line.StartsWith('R|')) { $r.Result = $line.Substring(2) }
            elseif ($line.StartsWith('E|')) { $r.Error = $line.Substring(2) }
            continue
        }
        if ($Job -and $Job.Cancel) { $r.Cancelled = $true; try { $p.Kill() } catch { }; break }
        if ((Get-Date) -gt $deadline) { $r.TimedOut = $true; try { $p.Kill() } catch { }; break }
    }
    [void]$p.WaitForExit(15000)
    try { $r.ExitCode = $p.ExitCode } catch { }
    if (-not $r.Error -and $r.ExitCode -eq 1) { try { if ($errTask.Wait(2000)) { $r.Error = ("$($errTask.Result)" -replace '\s+', ' ').Trim() } } catch { } }
    $r.Crashed = (-not $r.TimedOut -and -not $r.Cancelled -and $null -ne $r.ExitCode -and $r.ExitCode -ne 0 -and $r.ExitCode -ne 1)
    $r.Ok = ($r.ExitCode -eq 0 -and -not $r.TimedOut -and -not $r.Cancelled)
    try { $p.Dispose() } catch { }
    return $r
}
# Text fuer einen Absturz des Unterprozesses
function Format-HMAuCrash($Iso) {
    $c = if ($null -ne $Iso.ExitCode) { '0x{0:X8}' -f [int]$Iso.ExitCode } else { '?' }
    $t = "WinGet-Modul ist abgestuerzt (Code $c) - HUMig laeuft weiter"
    if (Test-HMAuOsExperimental) { $t += '. Windows Server 2019 wird von Microsoft fuer WinGet nicht unterstuetzt - App-Updates sind auf diesem Server nicht moeglich' }
    else { $t += ". Meist ist WinGet (App Installer) nicht vollstaendig eingerichtet - 'WinGet einrichten'" }
    return $t
}

# ----------------------------------------------------------------------------
# Status / Einrichten
# ----------------------------------------------------------------------------
function Get-HMAuState {
    Reset-HMAuModuleCheck
    # Note: Hinweis zum Modul (Signatur nicht pruefbar, andere Version wird verwendet) - aendert Ready und Problem nicht
    $s = [ordered]@{ OsOk = (Test-HMAuOsSupported); Experimental = (Test-HMAuOsExperimental); Module = ''; ModuleAllUsers = $false; AppInstaller = ''; WinGet = ''; Ready = $false; Problem = ''; Crashed = $false; Note = '' }
    try { $m = @(Get-Module -ListAvailable -Name $script:HMAuModule | Sort-Object Version -Descending)[0]; if ($m) { $s.Module = "$($m.Version)" } } catch { }
    # SYSTEM und andere Benutzer finden das Modul nur, wenn es fuer alle Benutzer installiert ist (Programme\WindowsPowerShell\Modules)
    $s.ModuleAllUsers = (Test-Path -LiteralPath (Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"))
    try { $a = @(Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop)[0]; if ($a) { $s.AppInstaller = "$($a.Version)" } } catch { }
    if (-not $s.OsOk) { $s.Problem = 'WinGet wird auf dieser Windows-Version nicht unterstuetzt (Windows 10 1809+/11, Windows Server 2019 (experimentell)/2022/2025).' }
    elseif (-not $s.Module) { $s.Problem = "PowerShell-Modul $($script:HMAuModule) fehlt - 'WinGet einrichten'." }
    elseif (-not $s.ModuleAllUsers) { $s.Problem = "PowerShell-Modul $($script:HMAuModule) ist nur fuer einzelne Benutzer installiert - SYSTEM und andere Benutzer finden es nicht. 'WinGet einrichten' installiert es fuer alle Benutzer." }
    elseif (($ld = Get-HMAuModuleLoad).Blocked) { $s.Problem = "$($ld.Note), eine andere Version ist nicht vorhanden. Modulordner pruefen (Programme\WindowsPowerShell\Modules\$($script:HMAuModule))." }
    else {
        $s.Note = "$($ld.Note)"
        # nur fehlend (nicht ungueltig): Suchen und Aktualisieren richten sie am Ziel-PC zuerst ein, der Hinweis sagt das statt "fehlt"
        if ($ld.Missing) { $s.Note = "WinGet-Modul: feste Version $((Get-HMAuTools).WinGet.Version) wird beim Suchen oder Aktualisieren eingerichtet, bis dahin gilt die vorhandene Version $($ld.Other)" }
        # Modul nur im eigenen Prozess laden (Absturz auf nicht unterstuetzten Systemen beendet sonst HUMig)
        $iso = Invoke-HMAuIsolated "Import-Module $(Get-HMAuImportArg $ld); [Console]::Out.WriteLine('R|' + (Get-WinGetVersion))" 60
        if ($iso.Ok -and "$($iso.Result)".Trim()) { $s.WinGet = "$($iso.Result)".Trim(); $s.Ready = $true }
        elseif ($iso.Crashed) { $s.Crashed = $true; $s.Problem = "$(Format-HMAuCrash $iso)." }
        elseif ($iso.TimedOut) { $s.Problem = "WinGet antwortet nicht (Zeitlimit) - 'WinGet einrichten'." }
        else { $s.Problem = "WinGet nicht bereit ($($iso.Error)) - 'WinGet einrichten'." }
    }
    return [pscustomobject]$s
}
# Modul aus der PowerShell Gallery (alle Benutzer) + WinGet fuer dieses Konto registrieren/reparieren
function Install-HMAuWinGet($Job) {
    Reset-HMAuModuleCheck
    $log = { param($m, $l) if ($Job -and $Job.Log) { $Job.Log.Enqueue(@{ Msg = $m; Lvl = $l }) } }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $ok = $true
    # 1. App Installer fuer dieses Konto registrieren (neues Konto / Store gesperrt)
    try {
        if (-not @(Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction SilentlyContinue).Count) {
            & $log 'App Installer (WinGet) fuer dieses Konto registrieren ...' 'Info'
            Add-AppxPackage -RegisterByFamilyName -MainPackage $script:HMAuAppInstaller -ErrorAction Stop
        }
    } catch {
        # 0x80073CF1: App Installer ist auf diesem PC gar nicht vorhanden (z.B. Windows Server 2022) - Schritt 3 laedt ihn
        if ("$($_.Exception.Message)" -match '80073CF1') { & $log 'App Installer ist auf diesem PC nicht vorhanden - wird unten von GitHub geladen.' 'Info' }
        else { & $log "App Installer nicht registrierbar: $($_.Exception.Message)" 'Warning' }
    }
    # 2. Modul (alle Benutzer) nur in der festen Version aus Config\tools.json: neben einer vorhandenen anderen Version installiert,
    #    nie eine neuere aus der Galerie. Ist die feste schon da, kein erneutes Install-Module (dieselbe Version mit -Force
    #    scheitert an der Katalog-Signaturpruefung); ist sie eindeutig ungueltig, wird sie ersetzt (Repair-HMAuModuleFixed:
    #    laden, pruefen, tauschen). Scheitert die Installation, wird ein vorhandenes Modul verwendet.
    $fx = (Get-HMAuTools).WinGet
    $repair = $false; $rp = $null; $repErr = ''
    try {
        # vorhandene andere Version (die feste selbst zaehlt nicht: ist sie ungueltig, hilft sie nicht weiter)
        $have = Get-HMAuModuleOther $fx
        $root = Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)"
        if (-not $fx) {
            if (-not $have) { throw 'keine gueltige feste Version (Config\tools.json)' }
            & $log "Keine gueltige feste Version fuer das Modul (Config\tools.json) - vorhandenes Modul $($have.Name) wird verwendet" 'Warning'
        } elseif ((Test-Path -LiteralPath (Join-Path $root "$($fx.Version)\$($script:HMAuModule).psd1")) -and (Get-HMAuModuleSigState $fx).State -ne 'Ungueltig') {
            & $log "Modul $($script:HMAuModule) $($fx.Version) ist installiert (feste Version, fuer alle Benutzer)" 'Info'
        } else {
            $sg = Get-HMAuModuleSigState $fx
            $repair = ($sg.State -eq 'Ungueltig')
            if ($repair) { & $log "Modul $($fx.Version): Signatur ungueltig ($($sg.Reason)) - wird ersetzt (in einen Nachbarordner laden, pruefen, tauschen) ..." 'Warning' }
            try {
                $nu = @(Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })
                if (-not $nu.Count) {
                    & $log 'NuGet-Anbieter installieren (PowerShell Gallery) ...' 'Info'
                    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers -ErrorAction Stop | Out-Null
                }
                if ($repair) {
                    $rp = Repair-HMAuModuleFixed $fx
                    if ($rp.Error) { throw $rp.Error }
                    & $log "Modul $($fx.Version) ersetzt, die bisherige Fassung liegt unveraendert in $($rp.Alt)" 'Info'
                } else {
                    & $log "Modul $($script:HMAuModule) $($fx.Version) installieren (feste Version, fuer alle Benutzer) ..." 'Info'
                    Install-Module -Name $script:HMAuModule -RequiredVersion $fx.Version -Repository PSGallery -Scope AllUsers -Force -AllowClobber -ErrorAction Stop
                }
                Reset-HMAuModuleCheck
            } catch {
                Reset-HMAuModuleCheck
                # Ersetzen gescheitert: kein Hinweis auf Internet/Proxy, Schritt 3 waehlt eine andere Version oder meldet
                # die Abhilfe mit dem Ordner
                if ($repair) { $repErr = "$($_.Exception.Message)"; & $log "Modul $($fx.Version): Ersetzen ohne Erfolg ($repErr)" 'Warning' }
                elseif (-not $have) { throw }
                else { & $log "Modul $($fx.Version) nicht installierbar ($($_.Exception.Message)) - vorhandenes Modul $($have.Name) wird verwendet" 'Warning' }
            }
        }
    } catch {
        $ok = $false
        & $log "Modul nicht installierbar: $($_.Exception.Message)" 'Error'
        & $log 'Moegliche Ursachen: kein Internet / Proxy, Firewall mit SSL-Pruefung (www.powershellgallery.com, psg-prod-eastus.azureedge.net), PowerShell nicht als Administrator.' 'Warning'
    }
    # 3. Modul laden, WinGet pruefen, sonst reparieren (laedt den App Installer von GitHub) - im eigenen Prozess,
    #    damit ein Absturz des Moduls (z.B. Windows Server 2019) HUMig nicht mitreisst
    if ($ok) {
        $isAdm = $false; try { $isAdm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { }
        $ld = Get-HMAuModuleLoad $fx
        if ($ld.Note) { & $log $ld.Note 'Warning' }
    }
    # feste Version beim Tausch verloren (Einsetzen und Zurueckbenennen gescheitert) und keine andere: nie nach Namen laden
    if ($ok -and $rp -and $rp.Lost -and -not (Get-HMAuModuleOther $fx)) {
        $ok = $false
        & $log "WinGet-Modul nicht nutzbar: $($rp.Error) - WinGet nicht eingerichtet" 'Error'
        & $log "Abhilfe: die bisherige Fassung nicht zurueckholen (sie ist veraendert), 'WinGet einrichten' erneut starten - HUMig installiert die feste Version dann neu." 'Warning'
    }
    if ($ok -and $ld.Blocked) {
        $ok = $false
        # was das Ersetzen in diesem Lauf ergab: "Neuinstallation" nur, wenn wirklich frisch geholt wurde
        $why = if (-not $repair) { 'ungueltig' }
        elseif (-not $rp -or -not $rp.Fetched) { "ungueltig, eine frische Fassung liess sich nicht holen ($repErr)" }
        elseif ($rp.StagedInvalid) { 'auch nach einer Neuinstallation ungueltig (frisch geladene Fassung ebenfalls ungueltig)' }
        else { "ungueltig, Ersetzen gescheitert ($repErr)" }
        & $log "WinGet-Modul nicht nutzbar: $why und keine andere Version vorhanden - WinGet nicht eingerichtet" 'Error'
        & $log "Abhilfe: den Ordner $(Join-Path $env:ProgramFiles "WindowsPowerShell\Modules\$($script:HMAuModule)\$($fx.Version)") als Administrator loeschen und 'WinGet einrichten' erneut starten." 'Warning'
    }
    if ($ok) {
        $imp = Get-HMAuImportArg $ld
        # Ausnahme von den festen Versionen: Repair-WinGetPackageManager -Latest laedt den App Installer (WinGet) in der neuesten
        # Fassung von Microsoft. Der App Installer ist ein Windows-Bestandteil, den Microsoft selbst aktuell haelt; eine feste aeltere
        # Fassung passt oft nicht zum Windows-Stand. Laeuft nur, wenn WinGet fehlt oder nicht funktioniert.
        $scr = @"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Import-Module $imp -Force
L 'Success' ('Modul $($script:HMAuModule) ' + (@(Get-Module '$($script:HMAuModule)')[0].Version) + ' bereit')
`$ready = `$false
try { Assert-WinGetPackageManager; `$ready = `$true } catch { L 'Warning' ('WinGet nicht bereit: ' + `$_.Exception.Message + ' - wird repariert ...') }
if (-not `$ready) {
    if (`$$isAdm) { L 'Info' 'WinGet fuer alle Benutzer einrichten (Repair-WinGetPackageManager -AllUsers, Download von GitHub) ...'; Repair-WinGetPackageManager -AllUsers -Latest -Force }
    else { Repair-WinGetPackageManager -Latest -Force }
    Assert-WinGetPackageManager
    L 'Success' 'WinGet repariert'
}
try { L 'Success' ('WinGet ' + (Get-WinGetVersion) + ' bereit') } catch { }
[Console]::Out.WriteLine('R|OK')
"@
        $iso = Invoke-HMAuIsolated $scr 1200 { param($m, $l) & $log $m $l } $Job
        # Absturz beim Pruefen (WinGet unvollstaendig): noch einmal direkt reparieren, ohne vorher zu pruefen
        if ($iso.Crashed -and -not (Test-HMAuOsExperimental)) {
            & $log "$(Format-HMAuCrash $iso) - direkte Reparatur ..." 'Warning'
            $rep = if ($isAdm) { 'Repair-WinGetPackageManager -AllUsers -Latest -Force' } else { 'Repair-WinGetPackageManager -Latest -Force' }
            $scr2 = "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12`nImport-Module $imp -Force`nL 'Info' 'WinGet reparieren ($rep, Download von GitHub) ...'`n$rep | Out-Null`nL 'Success' 'WinGet repariert'`n[Console]::Out.WriteLine('R|OK')"
            $iso = Invoke-HMAuIsolated $scr2 1200 { param($m, $l) & $log $m $l } $Job
        }
        if (-not $iso.Ok) {
            $ok = $false
            if ($iso.Crashed) { & $log (Format-HMAuCrash $iso) 'Error' }
            elseif ($iso.Cancelled) { & $log 'WinGet einrichten abgebrochen' 'Warning' }
            elseif ($iso.TimedOut) { & $log 'WinGet einrichten: Zeitlimit (20 Minuten) ueberschritten' 'Error' }
            else { & $log "WinGet-Reparatur fehlgeschlagen: $($iso.Error)" 'Error' }
        }
    }
    if ($Job) { $Job.Result = [pscustomobject]@{ Status = $(if ($ok) { 'OK' } else { 'Error' }) } }
    return $ok
}

# ----------------------------------------------------------------------------
# Quellen
# ----------------------------------------------------------------------------
# Quellen aendern als SYSTEM (Administratorrechte) - die Liste der Quellen kommt mit der Suche (Benutzerkonto)
# Rueckgabe: Hinweise (Notes, z. B. Signatur nicht pruefbar, andere Modulversion) als Textliste; Fehler werfen
function Add-HMAuSource([string]$Name, [string]$Argument, [string]$Type) {
    $r = Invoke-HMAuTaskRun 'SYSTEM' '' @{ Mode = 'SourceAdd'; Name = $Name; Argument = $Argument; Type = $Type } 300
    if (@($r.Errors | Where-Object { $_ }).Count) { throw (@($r.Errors) -join ' | ') }
    return @(@($(if ($r.PSObject.Properties['Notes']) { $r.Notes })) | Where-Object { "$_" } | ForEach-Object { "$_" })
}
function Remove-HMAuSource([string]$Name) {
    $r = Invoke-HMAuTaskRun 'SYSTEM' '' @{ Mode = 'SourceRemove'; Name = $Name } 300
    if (@($r.Errors | Where-Object { $_ }).Count) { throw (@($r.Errors) -join ' | ') }
    return @(@($(if ($r.PSObject.Properties['Notes']) { $r.Notes })) | Where-Object { "$_" } | ForEach-Object { "$_" })
}

# ----------------------------------------------------------------------------
# WinGet als angemeldeter Benutzer / als SYSTEM (einmalige geplante Aufgabe, Austausch-Ordner in ProgramData)
# ----------------------------------------------------------------------------
$script:HMAuWorker = Join-Path $PSScriptRoot 'AppUpdates-Worker.ps1'
# Schutz von %ProgramData%\HUMig (Functions\Core-Protect.ps1) - lokal geladen und als Text fuer die Ziel-PCs
$script:HMAuProtectText = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Core-Protect.ps1')) -replace '(?m)^#Requires.*$', ''
. ([scriptblock]::Create($script:HMAuProtectText))

# Ist der Benutzer (SID) gerade angemeldet? (Besitzer eines explorer.exe-Prozesses)
function Test-HMAuUserLoggedOn([string]$Sid) {
    if (-not $Sid) { return $false }
    foreach ($p in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue)) {
        try { if ("$((Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction Stop).Sid)" -eq $Sid) { return $true } } catch { }
    }
    return $false
}
# Aufgabe anlegen und starten. $Account = 'SYSTEM' oder Benutzer (DOMAENE\Name) mit $Sid
function Start-HMAuTask([string]$Account, [string]$Sid, $Request) {
    [void](Protect-HMDataDir)
    $id = [guid]::NewGuid().ToString('N')
    $dir = Join-Path $env:ProgramData "HUMig\AppUpdates\run_$id"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -LiteralPath $script:HMAuWorker -Destination (Join-Path $dir 'worker.ps1') -Force
    # Modul in der festen Version laden (Pfad), sonst wie bisher nach Namen
    $note = ''
    if ($Request -is [hashtable] -and -not $Request.ContainsKey('ModulePath')) { $ld = Get-HMAuModuleLoad; $note = "$($ld.Note)"; $Request = $Request.Clone(); $Request.ModulePath = "$($ld.Path)"; $Request.ModuleBlocked = [bool]$ld.Blocked }
    $Request | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $dir 'request.json') -Encoding UTF8
    $sys = ($Account -eq 'SYSTEM')
    if (-not $sys) {
        if (-not $Sid) { $Sid = (New-Object System.Security.Principal.NTAccount($Account)).Translate([System.Security.Principal.SecurityIdentifier]).Value }
        & icacls.exe "$dir" /grant "*${Sid}:(OI)(CI)M" | Out-Null
    }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\worker.ps1`" -Dir `"$dir`""
    if ($sys) { $a = New-ScheduledTaskAction -Execute $ps -Argument $psArgs }   # SYSTEM: Sitzung 0, kein Fenster
    else {
        # im Benutzerkonto ohne sichtbares Fenster (Windows 11 oeffnet sonst trotz -WindowStyle Hidden ein leeres Terminal):
        # conhost --headless; aeltere Windows-Versionen ueber ein WSH-Startskript (Fenster 0 = versteckt)
        if ([Environment]::OSVersion.Version.Build -ge 19041) {
            $a = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\conhost.exe') -Argument "--headless `"$ps`" $psArgs"
        } else {
            $vbs = Join-Path $dir 'start.vbs'
            ('CreateObject("WScript.Shell").Run """' + $ps + '"" ' + ($psArgs -replace '"', '""') + '", 0, True') | Set-Content -LiteralPath $vbs -Encoding ASCII
            $a = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\wscript.exe') -Argument "//B //NoLogo `"$vbs`""
        }
    }
    $s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew
    $name = "HUMig_AppUpdates_$id"
    $ok = $false; $err = ''
    $uids = if ($sys) { @('NT AUTHORITY\SYSTEM') } else { @($Account, $Sid) | Where-Object { $_ } }
    foreach ($uid in $uids) {
        try {
            $pr = if ($sys) { New-ScheduledTaskPrincipal -UserId $uid -LogonType ServiceAccount -RunLevel Highest } else { New-ScheduledTaskPrincipal -UserId $uid -LogonType Interactive -RunLevel Limited }
            Register-ScheduledTask -TaskName $name -TaskPath '\' -Action $a -Principal $pr -Settings $s -Force -ErrorAction Stop | Out-Null
            $ok = $true; break
        } catch { $err = $_.Exception.Message }
    }
    if (-not $ok) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue; throw "Aufgabe fuer $Account nicht anlegbar: $err" }
    Start-ScheduledTask -TaskPath '\' -TaskName $name
    return [pscustomobject]@{ Dir = $dir; TaskName = $name; Account = $Account; Note = $note }
}
# Auf das Ergebnis warten. $OnLine: param($line) fuer jede neue Zeile aus log.txt. Raeumt Aufgabe und Ordner immer auf.
function Wait-HMAuTask($Handle, [int]$TimeoutSec, $Job = $null, [scriptblock]$OnLine = $null) {
    $t0 = Get-Date; $seen = 0; $cancelSent = $false; $doneAt = $null
    $rf = Join-Path $Handle.Dir 'result.json'; $lf = Join-Path $Handle.Dir 'log.txt'
    try {
        while ($true) {
            if (Test-Path -LiteralPath $lf) {
                $lines = @(Get-Content -LiteralPath $lf -Encoding UTF8 -ErrorAction SilentlyContinue)
                for ($i = $seen; $i -lt $lines.Count; $i++) { if ($OnLine) { & $OnLine $lines[$i] } }
                # nur weiterzaehlen: ist die Datei gerade gesperrt (Lesen liefert nichts/weniger), nicht von vorne anfangen
                if ($lines.Count -gt $seen) { $seen = $lines.Count }
            }
            if (Test-Path -LiteralPath $rf) {
                $res = Get-Content -LiteralPath $rf -Raw -Encoding UTF8 | ConvertFrom-Json
                $nn = @(@("$($Handle.Note)") + @($(if ($res.PSObject.Properties['Notes']) { $res.Notes })) | Where-Object { "$_" })
                if ($res.PSObject.Properties['Notes']) { $res.Notes = $nn } else { $res | Add-Member -NotePropertyName Notes -NotePropertyValue $nn }
                return $res
            }
            if ($Job -and $Job.Cancel -and -not $cancelSent) { try { New-Item -ItemType File -Path (Join-Path $Handle.Dir 'cancel') -Force | Out-Null } catch { }; $cancelSent = $true }
            $st = ''; try { $st = "$((Get-ScheduledTask -TaskPath '\' -TaskName $Handle.TaskName -ErrorAction Stop).State)" } catch { }
            if ($st -and $st -ne 'Running' -and $st -ne 'Queued') {
                if (-not $doneAt) { $doneAt = Get-Date } elseif (((Get-Date) - $doneAt).TotalSeconds -gt 10) {
                    $lr = ''; try { $lr = "$((Get-ScheduledTaskInfo -TaskPath '\' -TaskName $Handle.TaskName).LastTaskResult)" } catch { }
                    return [pscustomobject]@{ Account = $Handle.Account; Items = @(); Results = @(); Errors = @("Aufgabe als $($Handle.Account) ohne Ergebnis beendet (Rueckgabe $lr) - ist der Benutzer angemeldet?") }
                }
            }
            if (((Get-Date) - $t0).TotalSeconds -gt $TimeoutSec) {
                try { Stop-ScheduledTask -TaskPath '\' -TaskName $Handle.TaskName -ErrorAction SilentlyContinue } catch { }
                return [pscustomobject]@{ Account = $Handle.Account; Items = @(); Results = @(); Errors = @("Zeitueberschreitung nach $TimeoutSec s (als $($Handle.Account))") }
            }
            Start-Sleep -Milliseconds 1500
        }
    } finally {
        try { Unregister-ScheduledTask -TaskPath '\' -TaskName $Handle.TaskName -Confirm:$false -ErrorAction SilentlyContinue } catch { }
        Remove-Item -LiteralPath $Handle.Dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
function Invoke-HMAuTaskRun([string]$Account, [string]$Sid, $Request, [int]$TimeoutSec, $Job = $null, [scriptblock]$OnLine = $null) {
    Reset-HMAuModuleCheck
    try { $h = Start-HMAuTask $Account $Sid $Request } catch { return [pscustomobject]@{ Account = $Account; Items = @(); Results = @(); Errors = @("$($_.Exception.Message)") } }
    return (Wait-HMAuTask $h $TimeoutSec $Job $OnLine)
}
# ----------------------------------------------------------------------------
# Ziel-PCs: AppUpdates-Target.ps1 lokal (&) oder per Invoke-Command (mehrere PCs parallel)
#   Rueckgabe: Hashtable PC-Schluessel (Name wie angegeben, gross) -> Ergebnisobjekt (immer mit Errors)
#   $OnLine: param($pc, $line) je Protokollzeile (Zeilen der Hilfsaufgabe beginnen mit '#'), $OnResult: param($pc, $v)
# ----------------------------------------------------------------------------
$script:HMAuTargetFile = Join-Path $PSScriptRoot 'AppUpdates-Target.ps1'
$script:HMAuAutoFile = Join-Path $PSScriptRoot 'AppUpdates-Auto.ps1'
function Get-HMAuPcKey([string]$Computer) {
    if (Test-HMAuLocal $Computer) { return "$env:COMPUTERNAME".ToUpper() }
    return "$Computer".Trim().ToUpper()
}
function Test-HMAuLocal([string]$Computer) {
    if (Get-Command Test-HMIsLocal -ErrorAction SilentlyContinue) { return [bool](Test-HMIsLocal $Computer) }
    $c = "$Computer".Trim().ToUpper()
    return (-not $c -or $c -in @('.', 'LOCALHOST', '127.0.0.1', "$env:COMPUTERNAME".ToUpper()) -or $c -like "$("$env:COMPUTERNAME".ToUpper()).*")
}
function Invoke-HMAuTarget([string[]]$Computers, [string]$Op, [hashtable]$Payload, $Credential = $null, [scriptblock]$OnLine = $null, $Job = $null, [scriptblock]$OnResult = $null, [int]$Throttle = 16) {
    $txt = [System.IO.File]::ReadAllText($script:HMAuTargetFile) -replace '(?m)^#Requires.*$', ''
    # Schutz-Funktion direkt nach dem param()-Block einfuegen (param muss am Anfang stehen)
    $pi = $txt.IndexOf('param([string]$Op')
    if ($pi -lt 0) { throw 'AppUpdates-Target.ps1: param-Block nicht gefunden' }
    $pe = $txt.IndexOf("`n", $pi)
    $txt = $txt.Substring(0, $pe + 1) + $script:HMAuProtectText + "`r`n" + $txt.Substring($pe + 1)
    $sb = [scriptblock]::Create($txt)
    # feste Versionen fremder Werkzeuge mitgeben (der Ziel-PC hat kein Config\tools.json); Kopie, der Auftrag des Aufrufers bleibt
    $Payload = $(if ($Payload) { $Payload.Clone() } else { @{} })
    if (-not $Payload.ContainsKey('Tools')) { $Payload.Tools = Get-HMAuTools }
    $wt = [System.IO.File]::ReadAllText($script:HMAuWorker)
    $at = [System.IO.File]::ReadAllText($script:HMAuAutoFile)
    $out = @{}
    $all = @($Computers | ForEach-Object { "$_".Trim() } | Where-Object { $_ } | Select-Object -Unique)
    $loc = @($all | Where-Object { Test-HMAuLocal $_ } | Select-Object -First 1)
    $rem = @($all | Where-Object { -not (Test-HMAuLocal $_) })
    $handle = {
        param($o, [string]$Key)
        if (-not $o -or -not $o.PSObject.Properties['HMAu']) { return }
        if ("$($o.HMAu)" -eq 'R') {
            $v = $null
            try { $v = "$($o.J)" | ConvertFrom-Json } catch { $v = [pscustomobject]@{ Errors = @("Ergebnis nicht lesbar: $($_.Exception.Message)") } }
            if (-not $v.PSObject.Properties['Errors']) { $v | Add-Member -NotePropertyName Errors -NotePropertyValue @() }
            $out[$Key] = $v
            if ($OnResult) { & $OnResult $Key $v }
        }
        elseif ($OnLine) { & $OnLine $Key "$($o.V)" }
    }
    # entfernte PCs als Hintergrundauftrag starten, waehrenddessen den eigenen PC bearbeiten
    $rj = $null
    if ($rem.Count) {
        $p = @{ ComputerName = $rem; ScriptBlock = $sb; ArgumentList = @($Op, $Payload, $wt, $at); ThrottleLimit = $Throttle; AsJob = $true; ErrorAction = 'Stop' }
        if ($Credential) { $p.Credential = $Credential }
        try { $rj = Invoke-Command @p } catch { foreach ($c in $rem) { $out[$c.ToUpper()] = [pscustomobject]@{ Errors = @("nicht erreichbar: $($_.Exception.Message)") } } }
    }
    if ($loc.Count) {
        $lk = "$env:COMPUTERNAME".ToUpper()
        $lp = $Payload.Clone(); $lp.Job = $Job   # Abbruch lokal ueber $Job.Cancel
        try { & $sb $Op $lp $wt $at | ForEach-Object { & $handle $_ $lk } }
        catch { if (-not $out.ContainsKey($lk)) { $out[$lk] = [pscustomobject]@{ Errors = @("Fehler: $($_.Exception.Message)") } } }
    }
    if ($rj) {
        $stopped = $false
        while ($true) {
            $fin = ("$($rj.State)" -notin @('Running', 'NotStarted'))
            foreach ($o in @(Receive-Job -Job $rj -ErrorAction SilentlyContinue)) { & $handle $o "$($o.PSComputerName)".ToUpper() }
            if ($fin) { break }
            if (-not $stopped -and $Job -and $Job.Cancel) { Stop-Job -Job $rj -ErrorAction SilentlyContinue; $stopped = $true }
            Start-Sleep -Milliseconds 700
        }
        foreach ($cj in @($rj.ChildJobs)) {
            $k = "$($cj.Location)".ToUpper()
            if ($out.ContainsKey($k)) { continue }
            $why = ''
            try { $why = "$($cj.JobStateInfo.Reason.Message)" } catch { }
            if (-not $why) { try { $why = "$(@($cj.Error)[0])" } catch { } }
            $txt2 = if ($stopped) { 'abgebrochen' } elseif ($why) { "nicht erreichbar: $($why.Trim())" } else { "Verbindung endete ohne Ergebnis (Zustand $($cj.State)) - eine am PC gestartete Aufgabe laeuft dort weiter (ggf. UAC-Abfrage beim Benutzer); Ergebnisse spaeter mit 'Updates suchen' pruefen" }
            $out[$k] = [pscustomobject]@{ Errors = @($txt2) }
        }
        Remove-Job -Job $rj -Force -ErrorAction SilentlyContinue
    }
    foreach ($c in $all) { $k = Get-HMAuPcKey $c; if (-not $out.ContainsKey($k)) { $out[$k] = [pscustomobject]@{ Errors = @($(if ($Job -and $Job.Cancel) { 'abgebrochen' } else { 'kein Ergebnis' })) } } }
    return $out
}

# ----------------------------------------------------------------------------
# Suchen (Start-LongJob): $Ctx.Computers, Sources, IncludeUnknown, UserSid + SidPc (gewaehlter Benutzer am oberen PC), Credential
#   $Job.Result.ByPc: PC -> Items, Sources, Errors, ReadAs, UserSid, UserAccount
# ----------------------------------------------------------------------------
function Start-HMAuSearchJob([hashtable]$Ctx, $Job) {
    $pcs = @($Ctx.Computers | Where-Object { "$_".Trim() })
    Write-HMLog $Job "App-Updates: Updates suchen auf $($pcs.Count) PC(s)$(if ($pcs.Count -le 5) { ': ' + ($pcs -join ', ') })" 'Header'
    $byPc = @{}
    foreach ($c in $pcs) {
        $k = Get-HMAuPcKey $c
        $byPc[$k] = @{ Sources = @($Ctx.Sources); IncludeUnknown = [bool]$Ctx.IncludeUnknown; UserSid = $(if ($Ctx.SidPc -and $k -eq (Get-HMAuPcKey "$($Ctx.SidPc)")) { "$($Ctx.UserSid)" } else { '' }); InstallPwsh = $true }
    }
    $st = @{ Job = $Job; Done = 0; Total = [Math]::Max(1, $pcs.Count) }
    $on = { param($pc, $ln) if (-not "$ln".StartsWith('#')) { Write-HMLog $st.Job "  [$pc] $ln" 'Info' } }
    $onR = {
        param($pc, $v)
        $st.Done++
        $st.Job.Progress = [int]($st.Done * 100 / $st.Total)
        $st.Job.Status = "$($st.Done)/$($st.Total) PCs"
        foreach ($e in @($v.Errors | Where-Object { $_ })) { Write-HMLog $st.Job "  [$pc] $e" 'Warning' }
        if ($v.PSObject.Properties['Items'] -and "$($v.ReadAs)") { Write-HMLog $st.Job "  [$pc] $(@($v.Items | Where-Object { $_ }).Count) Update(s) (gelesen als $($v.ReadAs))" 'Success' }
        elseif ($v.PSObject.Properties['Items']) { Write-HMLog $st.Job "  [$pc] NICHT gelesen" 'Error' }
    }
    $r = Invoke-HMAuTarget $pcs 'Search' @{ ByPc = $byPc } $Ctx.Credential $on $Job $onR
    foreach ($k in @($r.Keys)) { if (-not $r[$k].PSObject.Properties['Items']) { foreach ($e in @($r[$k].Errors)) { Write-HMLog $Job "  [$k] $e" 'Error' } } }
    $Job.Progress = 100
    $Job.Result = [pscustomobject]@{ Status = $(if ($Job.Cancel) { 'Cancelled' } else { 'OK' }); ByPc = $r }
}

# Taugt ein Ordner als Programmordner fuer die Suche nach laufenden Prozessen? Nie der Windows-Ordner (samt Unterordnern -
# DisplayIcon zeigt manchmal auf System32\msiexec.exe), nie Sammelordner (Programme, Common Files, ProgramData, Laufwerk,
# Benutzer-, Profil- und AppData-Wurzeln) - sonst gaelten svchost, ctfmon usw. als "laeuft" (B50)
function Test-HMAuAppDir([string]$Dir) {
    $d = "$Dir".Trim().Trim('"').TrimEnd('\')
    if ($d.Length -le 3 -or $d -notmatch '^[A-Za-z]:\\') { return $false }
    $l = $d.ToLower()
    $win = "$(if ("$env:SystemRoot") { $env:SystemRoot } else { $env:windir })".TrimEnd('\').ToLower()
    if ($win -and ($l -eq $win -or $l.StartsWith($win + '\'))) { return $false }
    $roots = @("$env:ProgramFiles", "${env:ProgramFiles(x86)}", "$env:ProgramW6432", "$env:ProgramData", "$env:SystemDrive\", "$env:CommonProgramFiles", "${env:CommonProgramFiles(x86)}", "$env:CommonProgramW6432", "$env:PUBLIC") |
        Where-Object { $_ } | ForEach-Object { "$_".TrimEnd('\').ToLower() }
    if ($roots -contains $l) { return $false }
    # Store-Apps (WindowsApps samt Unterordnern) und Benutzerordner wie Downloads/Desktop/Dokumente: nie als Programmordner (B54)
    if ($l -match '\\windowsapps(\\|$)') { return $false }
    if ($l -match '^[a-z]:\\(users|documents and settings)\\[^\\]+\\(downloads|desktop|documents|dokumente|pictures|bilder|videos|music|musik|onedrive[^\\]*)(\\|$)') { return $false }
    if ($l -match '^[a-z]:\\(users|documents and settings)(\\[^\\]+(\\appdata(\\(local|roaming|locallow)(\\(programs|temp|microsoft|packages))?)?)?)?$') { return $false }
    return $true
}
# Prozess-/Dienstpfad im Windows-Ordner? Dort beendet bzw. stoppt HUMig nie etwas (Absicherung zusaetzlich zu Test-HMAuAppDir)
function Test-HMAuWinPath([string]$Path) {
    $win = "$(if ("$env:SystemRoot") { $env:SystemRoot } else { $env:windir })".TrimEnd('\').ToLower()
    return [bool]($win -and "$Path".ToLower().StartsWith($win + '\'))
}
# Laufende Programme zu Paketen finden: Installationsordner aus der Registry (Deinstallations-Eintraege), Prozesse darin.
# Heuristik - findet nicht jedes Programm (fehlender Installationsordner, abweichender Name).
function Get-HMAuRunning($Items) {
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
    $reg = @(foreach ($k in $keys) { Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } })
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path })
    # Art je Prozess: Dienst (Win32_Service), Fenster, Hintergrund (ohne Fenster, z.B. Infobereich). Fenster sind nur in der eigenen
    # Sitzung erkennbar - Prozesse anderer Sitzungen gelten als 'Fenster' (hoeflich schliessen, wie bisher).
    $svc = @{}
    foreach ($x in @(Get-CimInstance -ClassName Win32_Service -Filter "State='Running'" -ErrorAction SilentlyContinue)) { if ([int]$x.ProcessId -gt 0) { $svc[[int]$x.ProcessId] = @($svc[[int]$x.ProcessId]) + @("$($x.Name)") | Where-Object { $_ } } }
    $mySess = -1; try { $mySess = (Get-Process -Id $PID).SessionId } catch { }
    $kindOf = {
        param($pr)
        if ($svc.ContainsKey([int]$pr.Id)) { return 'Service' }
        # Sitzung 0 hat keine Benutzerfenster: Unterprozess eines Dienstes (z.B. Windows Admin Center) - endet mit dem Dienst
        if ([int]$pr.SessionId -eq 0) { return 'ServiceChild' }
        if ([int]$pr.SessionId -ne $mySess) { return 'Window' }
        if ([int64]$pr.MainWindowHandle -ne 0) { return 'Window' }
        return 'Background'
    }
    $ownerOf = {
        param($id)
        try { $w = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$id" -ErrorAction Stop; $o = Invoke-CimMethod -InputObject $w -MethodName GetOwner -ErrorAction Stop; if ($o.User) { return "$($o.Domain)\$($o.User)" } } catch { }
        return ''
    }
    foreach ($it in @($Items)) {
        $n = "$($it.Name)".Trim()
        if (-not $n) { continue }
        $cand = @(foreach ($r in @($reg | Where-Object { "$($_.DisplayName)" -eq $n -or "$($_.DisplayName)".StartsWith("$n ", [StringComparison]::OrdinalIgnoreCase) })) {
                $d = "$($r.InstallLocation)".Trim().Trim('"')
                if (-not $d -and "$($r.DisplayIcon)") { try { $d = Split-Path ("$($r.DisplayIcon)" -replace ',\s*-?\d+$', '').Trim('"') -Parent } catch { $d = '' } }
                if ($d) { $d.TrimEnd('\') }
            })
        $dirs = @($cand | Where-Object { $_ -and (Test-HMAuAppDir $_) } | Select-Object -Unique)
        if (-not $dirs.Count) { continue }
        $run = @($procs | Where-Object { $pp = "$($_.Path)".ToLower(); -not (Test-HMAuWinPath $pp) -and @($dirs | Where-Object { $pp.StartsWith($_.ToLower() + '\') }).Count })
        if ($run.Count) {
            $pl = @($run | ForEach-Object {
                    $k = & $kindOf $_
                    [pscustomobject]@{ Name = "$($_.ProcessName)"; Id = [int]$_.Id; SessionId = [int]$_.SessionId; Kind = $k; Path = "$($_.Path)"
                        Services = @($(if ($k -eq 'Service') { $svc[[int]$_.Id] })); Owner = $(if ($k -eq 'Background') { & $ownerOf ([int]$_.Id) } else { '' }) }
                })
            $kt = @{ Service = 'Dienst'; Window = 'Fenster'; Background = 'Hintergrund'; ServiceChild = 'Dienst-Unterprozess' }
            [pscustomobject]@{
                Id = "$($it.Id)"; Name = $n; Running = (@($pl | ForEach-Object { "$($_.Name) ($($_.Id), $($kt[$_.Kind])$(if ($_.Kind -eq 'Service') { ': ' + (@($_.Services) -join ',') }))" }) -join ', ')
                Procs = $pl
            }
        }
    }
}

# Laufendes Programm vor dem Update beenden - je nach Art (nur am eigenen PC):
#   Fenster: hoeflich schliessen (wie der Benutzer, ungespeicherte Arbeit fragt das Programm), notfalls beenden nur bei CloseForce
#   Hintergrund (kein Fenster, z.B. Infobereich): direkt beenden - nichts zu speichern; nach dem Update im Konto des Besitzers neu starten
#   Dienst: Dienst stoppen; nach dem Update wieder starten, falls der Installer das nicht selbst getan hat
# Rueckgabe: Ids, die noch laufen
function Stop-HMAuRunning([hashtable]$Pc, $Job, $Item, [object[]]$Procs, [bool]$Force, [hashtable]$Restart) {
    $Procs = @($Procs | Where-Object { $_ -and -not (Test-HMAuWinPath "$($_.Path)") })   # nie etwas aus dem Windows-Ordner (B50)
    $win = @($Procs | Where-Object { "$($_.Kind)" -notin @('Service', 'Background', 'ServiceChild') })
    $bg = @($Procs | Where-Object { "$($_.Kind)" -eq 'Background' })
    $sv = @($Procs | Where-Object { "$($_.Kind)" -eq 'Service' })
    $sc = @($Procs | Where-Object { "$($_.Kind)" -eq 'ServiceChild' })
    $left = @()
    foreach ($n in @($sv | ForEach-Object { @($_.Services) } | Where-Object { $_ } | Select-Object -Unique)) {
        try {
            $dep = @(@((Get-Service -Name $n -ErrorAction Stop).DependentServices) | Where-Object { "$($_.Status)" -eq 'Running' } | ForEach-Object { "$($_.Name)" })
            Stop-Service -Name $n -Force -ErrorAction Stop
            Write-HMLog $Job "      Dienst $n gestoppt$(if ($dep.Count) { " (mit abhaengigen: $($dep -join ', '))" }) - wird nach dem Update wieder gestartet" 'Info'
            if (-not $Restart.Services.Contains($n)) { $Restart.Services.Add($n) }
            foreach ($dn in $dep) { if (-not $Restart.Services.Contains($dn)) { $Restart.Services.Add($dn) } }
        } catch { Write-HMLog $Job "      Dienst $n nicht stoppbar: $($_.Exception.Message)" 'Warning' }
    }
    foreach ($p in $bg) {
        try {
            Stop-Process -Id ([int]$p.Id) -Force -ErrorAction Stop
            Write-HMLog $Job "      $($p.Name) ($($p.Id)) beendet - Hintergrundprogramm ohne Fenster" 'Info'
            if ($p.Path -and $p.Owner -and -not @($Restart.Apps | Where-Object { $_.Path -eq $p.Path -and $_.Owner -eq $p.Owner }).Count) { $Restart.Apps.Add([pscustomobject]@{ Path = "$($p.Path)"; Owner = "$($p.Owner)"; Name = "$($p.Name)" }) }
        } catch { }
    }
    if ($win.Count) { $left += @(Close-HMProcs $Pc $Job $win $Force 20) }
    if ($bg.Count -or $sv.Count -or $sc.Count) {
        # Dienstprozesse und ihre Unterprozesse brauchen nach dem Stoppen etwas, bis sie wirklich beendet sind - bis 20 s warten
        $ids = @(@($bg + $sv + $sc) | ForEach-Object { [int]$_.Id })
        $t0 = Get-Date
        do {
            Start-Sleep -Seconds 1
            $alive = @($ids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        } while ($alive.Count -and ((Get-Date) - $t0).TotalSeconds -lt 20)
        # was dann noch laeuft und zu einem gestoppten Dienst gehoert (Unterprozess oder haengender Dienstprozess): beenden
        foreach ($i in $alive) {
            if (@($sc + $sv | Where-Object { [int]$_.Id -eq $i }).Count) {
                try { Stop-Process -Id $i -Force -ErrorAction Stop; Write-HMLog $Job "      Prozess $i (zum gestoppten Dienst) beendet" 'Info' } catch { }
            }
        }
        Start-Sleep -Seconds 1
        $left += @($ids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
    }
    return @($left | Select-Object -Unique)
}
# Nach dem Update: gestoppte Dienste und beendete Hintergrundprogramme wieder starten (nur, wenn sie nicht schon laufen)
function Restart-HMAuStopped($Job, [hashtable]$Restart) {
    foreach ($n in @($Restart.Services)) {
        try {
            $s = Get-Service -Name $n -ErrorAction Stop
            if ("$($s.Status)" -ne 'Running') { Start-Service -Name $n -ErrorAction Stop; Write-HMLog $Job "  Dienst $n wieder gestartet" 'Success' }
        } catch { Write-HMLog $Job "  Dienst $n nicht startbar: $($_.Exception.Message)" 'Warning' }
    }
    foreach ($a in @($Restart.Apps)) {
        if (@(Get-Process -ErrorAction SilentlyContinue | Where-Object { "$($_.Path)" -ieq $a.Path }).Count) { continue }   # Installer hat es schon gestartet
        if (-not (Test-Path -LiteralPath $a.Path)) { Write-HMLog $Job "  $($a.Name) nicht neu gestartet: $($a.Path) gibt es nach dem Update nicht mehr" 'Warning'; continue }
        $n = 'HUMig_Restart_' + [guid]::NewGuid().ToString('N')
        try {
            $act = New-ScheduledTaskAction -Execute $a.Path -WorkingDirectory (Split-Path $a.Path -Parent)
            $pr = New-ScheduledTaskPrincipal -UserId $a.Owner -LogonType Interactive -RunLevel Limited
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
            Register-ScheduledTask -TaskName $n -TaskPath '\' -Action $act -Principal $pr -Settings $set -Force -ErrorAction Stop | Out-Null
            Start-ScheduledTask -TaskPath '\' -TaskName $n
            Start-Sleep -Seconds 3
            Write-HMLog $Job "  $($a.Name) fuer $($a.Owner) wieder gestartet" 'Success'
        } catch { Write-HMLog $Job "  $($a.Name) nicht neu gestartet: $($_.Exception.Message)" 'Warning' }
        finally { Unregister-ScheduledTask -TaskPath '\' -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue }
    }
}

# ----------------------------------------------------------------------------
# Aktualisieren / Installieren (Start-LongJob): $Ctx.Op = Update | Install, $Ctx.ByPc: PC -> @{ Items; UserSid; UserAccount }
#   Items: Id, Name, Source, Installed, Available, Unknown, Scope (Machine/User). $Ctx.Credential
#   Am eigenen PC: $Ctx.Running (Get-HMAuRunning), $Ctx.ProcDecisions (Id -> Close/CloseForce/Skip/Run)
#   Andere PCs: $Ctx.ProcDecisions ("PC|Id" -> Stop/Skip/Run) - Stop beendet das Programm am Ziel-PC (AppUpdates-Target.ps1)
#   Am Ziel-PC: Machine -> als SYSTEM (winget.exe), User -> als angemeldeter Benutzer
# ----------------------------------------------------------------------------
function Start-HMAppUpdate([hashtable]$Ctx, $Job) {
    $op = if ("$($Ctx.Op)" -eq 'Install') { 'Install' } else { 'Update' }
    $verb = if ($op -eq 'Install') { 'installiert' } else { 'aktualisiert' }
    $lk = "$env:COMPUTERNAME".ToUpper()
    $pcs = @($Ctx.ByPc.Keys)
    $n = 0; foreach ($k in $pcs) { $n += @($Ctx.ByPc[$k].Items).Count }
    Write-HMLog $Job "App-Updates: $n Programm(e) $(if ($op -eq 'Install') { 'installieren' } else { 'aktualisieren' }) an $($pcs.Count) PC(s)$(if ($pcs.Count -le 5) { ': ' + ($pcs -join ', ') })" 'Header'
    $res = @()
    $new = { param($pc, $it) [ordered]@{ Date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Computer = $pc; Id = "$($it.Id)"; Name = "$($it.Name)"; From = "$($it.Installed)"; To = "$($it.Available)"; Source = "$($it.Source)"; Scope = "$($it.Scope)"; Status = ''; Text = ''; Reboot = $false } }
    $byPc = @{}; $names = @{}; $procMap = @{}
    $restart = @{ Services = [System.Collections.Generic.List[string]]::new(); Apps = [System.Collections.Generic.List[object]]::new() }   # nach dem Update wieder starten
    foreach ($k in $pcs) {
        $todo = @()
        foreach ($it in @($Ctx.ByPc[$k].Items | Where-Object { $_ })) {
            # laufende Programme (nur am eigenen PC geprueft)
            if ($k -eq $lk) {
                $dec = if ($Ctx.ProcDecisions) { "$($Ctx.ProcDecisions["$($it.Id)"])" } else { '' }
                $run = @(@($Ctx.Running) | Where-Object { "$($_.Id)" -eq "$($it.Id)" })[0]
                if ($run -and $dec -eq 'Skip') {
                    $e = & $new $k $it; $e.Status = 'Skipped'; $e.Text = "uebersprungen - laeuft ($($run.Running))"
                    Write-HMLog $Job "  $($it.Name): $($e.Text)" 'Warning'; $res += [pscustomobject]$e; continue
                }
                if ($run -and $dec -match '^Close') {
                    Write-HMLog $Job "  $($it.Name): Programm schliessen ($($run.Running)) ..." 'Info'
                    $pc = @{ Computer = $env:COMPUTERNAME; IsRemote = $false; Credential = $null; Account = "$($Ctx.ByPc[$k].UserAccount)" }
                    $left = @(Stop-HMAuRunning $pc $Job $it @($run.Procs) ($dec -eq 'CloseForce') $restart)
                    if ($left.Count) {
                        $e = & $new $k $it; $e.Status = 'Skipped'; $e.Text = 'uebersprungen - Programm liess sich nicht schliessen'
                        Write-HMLog $Job "  $($it.Name): $($e.Text)" 'Warning'; $res += [pscustomobject]$e; continue
                    }
                }
            }
            $proc = ''
            if ($k -ne $lk -and $Ctx.ProcDecisions) {
                $rd = "$($Ctx.ProcDecisions["$k|$($it.Id)"])"
                if ($rd -eq 'Skip') {
                    $e = & $new $k $it; $e.Status = 'Skipped'; $e.Text = 'uebersprungen - laeuft am PC (vorher gemeldet)'
                    Write-HMLog $Job "  $(if ($pcs.Count -gt 1) { "[$k] " })$($it.Name): $($e.Text)" 'Warning'; $res += [pscustomobject]$e; continue
                }
                if ($rd -eq 'Stop') { $proc = 'Stop' }
            }
            $procMap["$k|$($it.Id)"] = $proc
            $todo += $it
            $names["$k|$($it.Id)"] = $it
        }
        if ($todo.Count) {
            # Name + Ausnahmen: am Ziel-PC werden die Ausnahmen vor dem Update noch einmal geprueft
            $byPc[$k] = @{ UserSid = "$($Ctx.ByPc[$k].UserSid)"; Items = @($todo | ForEach-Object { @{ Id = "$($_.Id)"; Name = "$($_.Name)"; Source = "$($_.Source)"; Unknown = [bool]$_.Unknown; Scope = "$($_.Scope)"; ScopeKnown = [bool]$_.ScopeKnown; Proc = "$($procMap["$k|$($_.Id)"])" } })
                Exclude = @(@($Ctx.ByPc[$k].Exclude) | Where-Object { $_ } | ForEach-Object { @{ Pattern = "$($_.Pattern)"; Reason = "$($_.Reason)" } }) }
        }
    }
    $st = @{ Job = $Job; Names = $names; Done = 0; Total = [Math]::Max(1, $names.Count); Logged = @{}; Live = @{}; Multi = ($pcs.Count -gt 1); Verb = $verb; Install = ($op -eq 'Install') }
    $on = {
        param($pc, $ln)
        $pre = if ($st.Multi) { "[$pc] " } else { '' }
        if (-not "$ln".StartsWith('#')) { Write-HMLog $st.Job "$pre$ln" 'Info'; return }
        $p = "$ln".Substring(1).Split('|')
        $x = $st.Names["$pc|$($p[1])"]
        if (-not $x) { return }
        if ($p[0] -eq 'START') {
            # zweiter Versuch desselben Programms (z.B. im Benutzerkonto nach SYSTEM): Ergebnis wieder anzeigen
            if ($st.Logged.ContainsKey("$pc|$($p[1])")) { $st.Logged.Remove("$pc|$($p[1])"); if ($st.Done -gt 0) { $st.Done-- } }
            if ($st.Live.ContainsKey("$pc|$($p[1])")) { $st.Live.Remove("$pc|$($p[1])") }   # altes Live-Ergebnis verwerfen, sonst zeigte ein Verbindungsabbruch den ueberholten Fehler
            $st.Job.Status = "$($st.Done + 1)/$($st.Total): $($x.Name)$(if ($st.Multi) { " ($pc)" })"
            $st.Job.Progress = [int]($st.Done * 100 / $st.Total)
            Write-HMLog $st.Job "  $pre$($x.Name) ($($x.Id))$(if ($x.Installed -or $x.Available) { ": $($x.Installed) -> $($x.Available)" }) ..." 'Info'
        } elseif ($p[0] -eq 'DONE') {
            if ($st.Logged.ContainsKey("$pc|$($p[1])")) { return }   # Zeile schon verarbeitet
            $st.Done++
            $st.Job.Progress = [Math]::Min(100, [int]($st.Done * 100 / $st.Total))
            # Ergebnis sofort zeigen (DONE|Id|Status|Code|InstallerCode|ExtendedCode|Reboot)
            $c = $null
            if ($p.Count -ge 7) {
                if ($p[2] -in @('Excluded', 'Skipped')) {
                    # Ausnahme bzw. uebersprungen (Grund stand gerade als Zeile vom Ziel-PC, z. B. "liess sich nicht beenden" oder App Installer)
                    if ($p[2] -eq 'Excluded') { Write-HMLog $st.Job "  $pre$($x.Name): Ausnahme - nicht aktualisiert" 'Warning' }
                    $st.Logged["$pc|$($p[1])"] = $true
                    $st.Live["$pc|$($p[1])"] = @{ Status = 'Skipped'; Text = $(if ($p[2] -eq 'Excluded') { 'Ausnahme - nicht aktualisiert' } else { 'uebersprungen' }); Reboot = $false }
                    return
                }
                if ($p[2] -eq 'Cli') { $c = Format-HMAuCliResult ([int64]$p[3]) '' }
                elseif ($p[2] -ne 'Exception') { $t = Format-HMAuResult $p[2] $p[4] $p[5] ($p[6] -eq 'True'); $c = @{ Ok = ($p[2] -eq 'Ok'); Text = $t } }
                $c = Convert-HMAuInstallResult $c $st.Install
            }
            if ($c) {
                $txt = if ($c.Ok -and $c.Text -eq 'aktualisiert') { $st.Verb } else { $c.Text }
                Write-HMLog $st.Job "  $pre$($x.Name): $txt" $(if ($c.Ok) { 'Success' } else { 'Error' })
                $st.Logged["$pc|$($p[1])"] = $true
                # Live-Ergebnis merken: bricht die Verbindung zum PC spaeter ab, gilt es trotzdem (sonst zaehlte alles als Fehler)
                $st.Live["$pc|$($p[1])"] = @{ Status = $(if ($c.Ok) { 'OK' } else { 'Error' }); Text = $txt; Reboot = [bool]$c.Reboot }
            }
        }
    }
    $r = @{}
    if ($byPc.Count -and -not (Test-HMCancel $Job)) { $r = Invoke-HMAuTarget @($byPc.Keys) $op @{ ByPc = $byPc } $Ctx.Credential $on $Job }
    foreach ($k in @($byPc.Keys)) {
        $v = $r[$k]
        foreach ($er in @($v.Errors | Where-Object { $_ })) { Write-HMLog $Job "  $(if ($st.Multi) { "[$k] " })$er" 'Error' }
        foreach ($it in @($Ctx.ByPc[$k].Items | Where-Object { $_ -and $names.ContainsKey("$k|$($_.Id)") })) {
            $e = & $new $k $it
            $x = $null; if ($v -and $v.PSObject.Properties['Results']) { $x = @(@($v.Results) | Where-Object { "$($_.Id)" -eq "$($it.Id)" })[0] }
            if (-not $x -and $st.Live.ContainsKey("$k|$($it.Id)")) {
                # Endergebnis des PCs fehlt (Verbindung endete), das Programm war aber schon fertig gemeldet
                $lv = $st.Live["$k|$($it.Id)"]; $e.Status = "$($lv.Status)"; $e.Text = "$($lv.Text)"; $e.Reboot = [bool]$lv.Reboot
            } elseif (-not $x) {
                $cn = [bool](Test-HMCancel $Job)
                $e.Status = $(if ($cn) { 'Skipped' } else { 'Error' })
                $e.Text = $(if ($cn) { 'abgebrochen' } elseif (@($v.Errors).Count) { "nicht ausgefuehrt: $(@($v.Errors)[0])" } else { 'kein Ergebnis' })
            } elseif ("$($x.Status)" -in @('Excluded', 'Skipped')) { $e.Status = 'Skipped'; $e.Text = $(if ("$($x.Text)") { "$($x.Text)" } else { 'Ausnahme - nicht aktualisiert' }) }
            elseif ("$($x.Status)" -eq 'Exception') { $e.Status = 'Error'; $e.Text = Format-HMAuExceptionText "$($x.Text)" }
            elseif ("$($x.Status)" -eq 'Cli') {
                $c = Convert-HMAuInstallResult (Format-HMAuCliResult ([int64]$x.Code) "$($x.Text)") ($op -eq 'Install')
                $e.Status = $(if ($c.Ok) { 'OK' } else { 'Error' }); $e.Reboot = [bool]$c.Reboot
                $e.Text = $(if ($c.Ok -and $c.Text -eq 'aktualisiert') { $verb } else { $c.Text })
            } else {
                $e.Status = $(if ("$($x.Status)" -eq 'Ok') { 'OK' } else { 'Error' })
                $e.Reboot = [bool]$x.Reboot
                $e.Text = Format-HMAuResult "$($x.Status)" $x.InstallerErrorCode $x.ExtendedErrorCode ([bool]$x.Reboot)
                $c = Convert-HMAuInstallResult @{ Ok = ($e.Status -eq 'OK'); Reboot = $e.Reboot; Text = $e.Text } ($op -eq 'Install')
                if ($c.Ok -and $e.Status -ne 'OK') { $e.Status = 'OK'; $e.Text = $c.Text }
            }
            # Programm mit Eintrag fuer alle Benutzer, das als SYSTEM nicht gefunden wurde und im Benutzerkonto gescheitert ist
            # (Ergebnis kommt von Update-WinGetPackage, nicht von winget.exe als SYSTEM): dort fehlten vermutlich Adminrechte
            $amHint = [bool](Get-HMAuAdminHint $e.Status $x $it)
            if ($amHint) { $e.Text += (Get-HMAuAdminHint $e.Status $x $it) }
            # noch nicht gemeldet - oder der Ziel-PC hat den Grund nachtraeglich praezisiert (z. B. Store-App statt "nicht gefunden")
            $lk2 = "$k|$($it.Id)"
            $refined = $amHint -or ($x -and "$($x.Status)" -eq 'Exception' -and $st.Live.ContainsKey($lk2) -and "$($st.Live[$lk2].Text)" -ne "$($e.Text)")
            if (-not $st.Logged.ContainsKey($lk2) -or $refined) {
                Write-HMLog $Job "  $(if ($st.Multi) { "[$k] " })$($it.Name): $($e.Text)" $(if ($e.Status -eq 'OK') { 'Success' } elseif ($e.Status -eq 'Skipped') { 'Warning' } else { 'Error' })
            }
            $res += [pscustomobject]$e
        }
    }
    Restart-HMAuStopped $Job $restart
    $Job.Progress = 100
    $ok = @($res | Where-Object { $_.Status -eq 'OK' }).Count
    $err = @($res | Where-Object { $_.Status -eq 'Error' }).Count
    $skip = @($res | Where-Object { $_.Status -eq 'Skipped' }).Count
    $reb = @($res | Where-Object { $_.Reboot }).Count
    Write-HMLog $Job "App-Updates fertig: $ok $verb, $err Fehler, $skip uebersprungen$(if ($reb) { ", $reb brauchen einen Neustart" })" $(if ($err) { 'Warning' } else { 'Success' })
    $Job.Result = [pscustomobject]@{ Status = $(if ($Job.Cancel) { 'Cancelled' } elseif ($err) { 'Warning' } else { 'OK' }); Items = $res; Reboot = ($reb -gt 0) }
}

# ----------------------------------------------------------------------------
# Zeitplan (Start-LongJob): $Ctx.Op = ScheduleSet | ScheduleGet | ScheduleRemove, $Ctx.Computers, $Ctx.Payload, $Ctx.Credential
#   $Job.Result.ByPc: PC -> Ergebnis
# ----------------------------------------------------------------------------
function Start-HMAuScheduleJob([hashtable]$Ctx, $Job) {
    $pcs = @($Ctx.Computers | Where-Object { "$_".Trim() })
    $what = switch ("$($Ctx.Op)") { 'ScheduleSet' { 'anlegen' } 'ScheduleRemove' { 'entfernen' } default { 'lesen' } }
    Write-HMLog $Job "App-Updates: Zeitplan $what an $($pcs.Count) PC(s)$(if ($pcs.Count -le 5) { ': ' + ($pcs -join ', ') })" 'Header'
    $st = @{ Job = $Job; Done = 0; Total = [Math]::Max(1, $pcs.Count); Op = "$($Ctx.Op)" }
    $on = { param($pc, $ln) if (-not "$ln".StartsWith('#')) { Write-HMLog $st.Job "  [$pc] $ln" 'Info' } }
    $onR = {
        param($pc, $v)
        $st.Done++; $st.Job.Progress = [int]($st.Done * 100 / $st.Total); $st.Job.Status = "$($st.Done)/$($st.Total) PCs"
        foreach ($e in @($v.Errors | Where-Object { $_ })) { Write-HMLog $st.Job "  [$pc] $e" 'Warning' }
        if ($st.Op -eq 'ScheduleGet') { Write-HMLog $st.Job "  [$pc] $(if ($v.Exists) { "Zeitplan $($v.When), naechster Lauf $($v.Next)" } else { 'kein Zeitplan' })" 'Info' }
    }
    $p = @{}; if ($Ctx.Payload) { $p = $Ctx.Payload.Clone() }
    $r = Invoke-HMAuTarget $pcs "$($Ctx.Op)" $p $Ctx.Credential $on $Job $onR
    foreach ($k in @($r.Keys)) { if (-not $r[$k].PSObject.Properties['Ok'] -and -not $r[$k].PSObject.Properties['Exists']) { foreach ($e in @($r[$k].Errors)) { Write-HMLog $Job "  [$k] $e" 'Error' } } }
    $bad = @($r.Keys | Where-Object { @($r[$_].Errors | Where-Object { $_ }).Count -and -not ($r[$_].PSObject.Properties['Ok'] -and $r[$_].Ok) -and -not $r[$_].PSObject.Properties['Exists'] }).Count
    $Job.Progress = 100
    Write-HMLog $Job "Zeitplan $what fertig: $($pcs.Count - $bad) ok$(if ($bad) { ", $bad Fehler" })" $(if ($bad) { 'Warning' } else { 'Success' })
    $Job.Result = [pscustomobject]@{ Status = $(if ($Job.Cancel) { 'Cancelled' } elseif ($bad) { 'Warning' } else { 'OK' }); ByPc = $r }
}
