#Requires -Version 5.1
# Pester-Tests (Pester 5): Block 2b "Installation" - Reaktionstabelle des App-Update-Workers (0x8A15005C, 0x8A150010, 0x8A150102),
# Zusammenfuehren der winget-Einstellungsdatei (nur SYSTEM), zweiter Robocopy-Durchlauf mit /B im Backup und Meldungstexte.
# Die ECHTEN Funktionen kommen aus AppUpdates-Worker.ps1 (Block zwischen der Reaktionstabelle und dem Ergebnisobjekt) und Migration-Engine.ps1.
# Ohne feste Laufwerke ($TestDrive), ohne Netz, ohne Fenster. Ein Test mit echtem robocopy /B laeuft nur angehoben, sonst wird er uebersprungen.
# HMIN_ROOT = anderer Quellstand (Gegenprobe gegen den alten Code), sonst dieses Repo.

BeforeAll {
    $script:Root = $(if ($env:HMIN_ROOT) { $env:HMIN_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    # Worker-Teil (Tabelle, Wiederholung, Einstellung) laden; im alten Stand fehlen Funktionen, dann scheitern die Tests an den Pruefungen, nicht beim Laden
    $wtxt = [System.IO.File]::ReadAllText((Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1'))
    $wm = [regex]::Match($wtxt, '(?s)(# Reaktion je winget-Rueckgabecode.*?)(?=\$res = \[ordered\])')
    if ($wm.Success) { . ([scriptblock]::Create($wm.Groups[1].Value)) }
    function New-InDir([string]$Name) { $d = Join-Path $TestDrive ($Name + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
    function New-InJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
    # Lauf nach Tabelle mit nachgebauten Exitcodes; merkt Argumente je Lauf, Pausen, Wartemeldungen, Log- und Notizzeilen
    function Invoke-InRetry([int[]]$Codes, $Ctx, [int[]]$Delays = @(30, 60, 120, 180, 210), [int]$Attempts = 6, [scriptblock]$MsiBusy = $null, [scriptblock]$Cancelled = { $false }) {
        $script:InCodes = $Codes; $script:InI = 0; $script:InArgs = @(); $script:InWaits = @(); $script:InLog = @(); $script:InNotes = @(); $script:InSlept = 0
        $run = { param($c) $script:InArgs += , @($c.Args); $cd = $script:InCodes[[Math]::Min($script:InI, $script:InCodes.Count - 1)]; $script:InI++; [pscustomobject]@{ Code = $cd; Out = @() } }
        $onA = { param($rule, $r0) $x = Invoke-WAction $rule $Ctx; if ($x.Log) { $script:InLog += $x.Log }; if ($x.Note) { $script:InNotes += $x.Note }; [bool]$x.Retry }
        return (Invoke-WRetry -Run $run -Ctx $Ctx -Delays $Delays -Attempts $Attempts -Cancelled $Cancelled -OnWait { param($k, $m, $d) $script:InWaits += "$k von $m ($d s)" } -Sleep { param($s) $script:InSlept += $s } -OnAction $onA -MsiBusy $MsiBusy)
    }
    $script:C5C = -1978335140    # 0x8A15005C
    $script:C10 = -1978335216    # 0x8A150010
    $script:C102 = -1978334974   # 0x8A150102
    $script:InstallArgs = @('install', '--id', 'Beispiel.Paket', '--exact', '--source', 'winget', '--scope', 'machine', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    $script:UpdateArgs = @('upgrade', '--id', 'Beispiel.Paket', '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
}

Describe 'G: Reaktionstabelle des Workers' {
    It 'die Tabelle kennt die drei Codes mit ihrer Reaktion' {
        $WRetryTable['0x8A150102'].Action | Should -Be 'Wait'
        $WRetryTable['0x8A15005C'].Action | Should -Be 'Settings'
        $WRetryTable['0x8A150010'].Action | Should -Be 'NoScope'
        (Get-WRetryRule $script:C5C).Action | Should -Be 'Settings'
        (Get-WRetryRule 0) | Should -BeNullOrEmpty
    }
    It 'Wartezeit: bis zu 6 Laeufe, Pausen 30 60 120 180 210 = 10 Minuten' {
        $WWaitAttempts | Should -Be 6
        (@($WWaitDelays) | Measure-Object -Sum).Sum | Should -Be 600
        @($WWaitDelays).Count | Should -Be ($WWaitAttempts - 1)
    }
    It '0x8A15005C: Einstellung gesetzt, genau eine Wiederholung, Erfolg im zweiten Lauf' {
        $tar = Join-Path (New-InDir 'tar') 'tar.exe'; Set-Content -LiteralPath $tar -Value 'x'
        $sf = Join-Path (New-InDir 'set') 'defaultState\settings.json'
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x'; TarExe = $tar; Targets = @(@{ Path = $sf; Create = $true }) }
        $r = Invoke-InRetry @($script:C5C, 0) $ctx
        $r.Attempts | Should -Be 2
        $r.Result.Code | Should -Be 0
        (Test-Path -LiteralPath $sf) | Should -BeTrue
        (Get-Content -LiteralPath $sf -Raw | ConvertFrom-Json).installBehavior.archiveExtractionMethod | Should -Be 'tar'
        ($script:InLog -join '|') | Should -Be 'RETRYX|Beispiel.Paket|Archive'
    }
    It '0x8A15005C: scheitert auch der zweite Lauf, gibt es keinen dritten' {
        $tar = Join-Path (New-InDir 'tar') 'tar.exe'; Set-Content -LiteralPath $tar -Value 'x'
        $sf = Join-Path (New-InDir 'set') 'settings.json'
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x'; TarExe = $tar; Targets = @(@{ Path = $sf; Create = $true }) }
        $r = Invoke-InRetry @($script:C5C) $ctx
        $r.Attempts | Should -Be 2
        (ConvertTo-WHex $r.Result.Code) | Should -Be '0x8A15005C'
    }
    It '0x8A15005C: ohne tar.exe oder nicht als SYSTEM keine Wiederholung und keine Datei' {
        $sf = Join-Path (New-InDir 'set') 'settings.json'
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x'; TarExe = (Join-Path $TestDrive 'gibtsnicht.exe'); Targets = @(@{ Path = $sf; Create = $true }) }
        $r = Invoke-InRetry @($script:C5C, 0) $ctx
        $r.Attempts | Should -Be 1
        ($script:InNotes -join ' ') | Should -Match 'tar\.exe fehlt'
        $tar = Join-Path (New-InDir 'tar') 'tar.exe'; Set-Content -LiteralPath $tar -Value 'x'
        $ctx2 = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $false; Wg = 'x'; TarExe = $tar; Targets = @(@{ Path = $sf; Create = $true }) }
        (Invoke-InRetry @($script:C5C, 0) $ctx2).Attempts | Should -Be 1
        (Test-Path -LiteralPath $sf) | Should -BeFalse
    }
    It '0x8A15005C: unlesbare Einstellungsdatei bleibt unberuehrt, keine Wiederholung' {
        $tar = Join-Path (New-InDir 'tar') 'tar.exe'; Set-Content -LiteralPath $tar -Value 'x'
        $sf = Join-Path (New-InDir 'set') 'settings.json'; [IO.File]::WriteAllText($sf, '{ "a": // Kommentar' + "`n" + '1 }')
        $before = [IO.File]::ReadAllBytes($sf)
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x'; TarExe = $tar; Targets = @(@{ Path = $sf; Create = $true }) }
        (Invoke-InRetry @($script:C5C, 0) $ctx).Attempts | Should -Be 1
        [IO.File]::ReadAllBytes($sf).Length | Should -Be $before.Length
        (Test-Path -LiteralPath "$sf.HUMig-vorher") | Should -BeFalse
    }
    It '0x8A150010 bei Installation: Wiederholung ohne --scope, sonst gleiche Argumente' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C10, 0) $ctx
        $r.Attempts | Should -Be 2
        $r.Result.Code | Should -Be 0
        ($script:InArgs[0] -join ' ') | Should -Match '--scope machine'
        ($script:InArgs[1] -join ' ') | Should -Not -Match '--scope'
        ($script:InArgs[1] -join ' ') | Should -Be ((@($script:InstallArgs | ForEach-Object { $_ }) -join ' ') -replace ' --scope machine', '')
        ($script:InLog -join '|') | Should -Be 'RETRYX|Beispiel.Paket|NoScope'
    }
    It '0x8A150010: scheitert auch der zweite Lauf, gibt es keinen dritten; Update setzt kein --scope, dort keine Wiederholung' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        (Invoke-InRetry @($script:C10) $ctx).Attempts | Should -Be 2
        $cu = @{ Id = 'Beispiel.Paket'; Mode = 'Update'; Args = $script:UpdateArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C10, 0) $cu
        $r.Attempts | Should -Be 1
        (ConvertTo-WHex $r.Result.Code) | Should -Be '0x8A150010'
    }
    It '0x8A150102: wartet, MSI-Sperre bei Beginn belegt und dann frei: sofort weiter, deutlich vor Ablauf der Pause' {
        $script:InBusyCalls = 0
        $busy = { $script:InBusyCalls++; $script:InBusyCalls -le 3 }   # 1. Aufruf bei Beginn der Pause (belegt), dann alle 5 s
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C102, 0) $ctx @(30, 60, 120, 180, 210) 6 $busy
        $r.Attempts | Should -Be 2
        $r.Result.Code | Should -Be 0
        $script:InSlept | Should -BeLessThan 30
        $script:InSlept | Should -BeGreaterThan 0
        ($script:InWaits -join '|') | Should -Be '2 von 6 (30 s)'
    }
    It '0x8A150102: war die MSI-Sperre bei Beginn nicht belegt, wird die ganze Pause abgewartet (andere Ursache)' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C102, 0) $ctx @(30, 60, 120, 180, 210) 6 { $false }
        $r.Attempts | Should -Be 2
        $script:InSlept | Should -Be 30
    }
    It '0x8A150102: dauerhaft belegt = 6 Laeufe mit insgesamt 600 s Pause, dann Fehler' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C102) $ctx @(30, 60, 120, 180, 210) 6 { $true }
        $r.Attempts | Should -Be 6
        $script:InSlept | Should -BeLessThan 601
        $script:InWaits.Count | Should -Be 5
        (ConvertTo-WHex $r.Result.Code) | Should -Be '0x8A150102'
    }
    It '0x8A150102: Abbruch waehrend der Pause wirkt sofort' {
        $script:InTicks = 0
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C102, 0) $ctx @(30, 60, 120, 180, 210) 6 { $true } { $script:InTicks++; $script:InTicks -gt 4 }
        $r.Cancelled | Should -BeTrue
        $r.Attempts | Should -Be 1
        $script:InSlept | Should -BeLessThan 30
    }
    It 'Worker und Aufgabe: Wiederholung mit Tabelle, MSI-Sperre und Wartemeldungen eingebaut' {
        $w = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw
        $w | Should -Match '-OnAction \{'
        $w | Should -Match '-MsiBusy \{ Test-WMsiBusy \}'
        $t = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $t | Should -Match 'Archiv nicht entpackbar - zweiter Versuch mit anderem Entpacker'
        $t | Should -Match 'kein Installer fuer alle Benutzer - zweiter Versuch ohne Festlegung'
    }
}

Describe 'G1: Einstellungsdatei von winget zusammenfuehren' {
    It 'fehlende Datei: wird neu angelegt, nur mit Schema und dem einen Schluessel' {
        $f = Join-Path (New-InDir 'neu') 'Settings\defaultState\settings.json'
        $s = Set-WArchiveTarInFile $f $true
        $s.Status | Should -Be 'Created'
        $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        $j.installBehavior.archiveExtractionMethod | Should -Be 'tar'
        $j.'$schema' | Should -Be 'https://aka.ms/winget-settings.schema.json'
        @($j.PSObject.Properties).Count | Should -Be 2
    }
    It 'Datei ohne Create (Paketpfad): fehlt sie, wird nichts angelegt' {
        $f = Join-Path (New-InDir 'nc') 'settings.json'
        (Set-WArchiveTarInFile $f $false).Status | Should -Be 'Unreadable'
        (Test-Path -LiteralPath $f) | Should -BeFalse
    }
    It 'vorhandene Datei: alle anderen Schluessel bleiben, Sicherung daneben, zweite Aenderung ueberschreibt die Sicherung nicht' {
        $f = Join-Path (New-InDir 'alt') 'settings.json'
        $orig = '{ "$schema": "https://aka.ms/winget-settings.schema.json", "visual": { "progressBar": "rainbow" }, "source": { "autoUpdateIntervalInMinutes": 3 }, "tags": ["a"], "installBehavior": { "preferences": { "scope": "machine" } } }'
        [IO.File]::WriteAllText($f, $orig)
        $s = Set-WArchiveTarInFile $f $true
        $s.Status | Should -Be 'Written'
        $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
        $j.installBehavior.archiveExtractionMethod | Should -Be 'tar'
        $j.installBehavior.preferences.scope | Should -Be 'machine'
        $j.visual.progressBar | Should -Be 'rainbow'
        $j.source.autoUpdateIntervalInMinutes | Should -Be 3
        @($j.tags) | Should -Be @('a')
        [IO.File]::ReadAllText("$f.HUMig-vorher") | Should -Be $orig
        (Set-WArchiveTarInFile $f $true).Status | Should -Be 'AlreadySet'
        # anderer Wert: wieder ersetzt, die erste Sicherung bleibt
        [IO.File]::WriteAllText($f, '{ "installBehavior": { "archiveExtractionMethod": "shellApi" }, "x": 1 }')
        (Set-WArchiveTarInFile $f $true).Status | Should -Be 'Written'
        (Get-Content -LiteralPath $f -Raw | ConvertFrom-Json).installBehavior.archiveExtractionMethod | Should -Be 'tar'
        [IO.File]::ReadAllText("$f.HUMig-vorher") | Should -Be $orig
    }
    It 'unlesbar bleibt unberuehrt: Kommentare (JSONC), kaputtes JSON, falscher Aufbau, kein Objekt bei installBehavior' {
        foreach ($c in @('{ // Kommentar' + "`n" + ' "a": 1 }', '{ "a": 1 /* x */ }', '{ "a": ', '[1,2]', '{ "installBehavior": 5 }')) {
            $f = Join-Path (New-InDir 'bad') 'settings.json'
            [IO.File]::WriteAllText($f, $c)
            (Set-WArchiveTarInFile $f $true).Status | Should -Be 'Unreadable'
            [IO.File]::ReadAllText($f) | Should -Be $c
            (Test-Path -LiteralPath "$f.HUMig-vorher") | Should -BeFalse
        }
    }
    It 'Kommentarzeichen innerhalb einer Zeichenkette zaehlen nicht als Kommentar' {
        (Test-WJsonComment '{ "u": "https://beispiel.invalid/a//b" }') | Should -BeFalse
        (Test-WJsonComment '{ "u": "x" } // Ende') | Should -BeTrue
        (Test-WJsonComment '{ "u": "a\" // noch Text" }') | Should -BeFalse
    }
    It 'Pfade: userSettingsFile aus "settings export" im eigenen Profil, fremder Pfad ergibt den Standardpfad, Paketpfad nur wenn vorhanden' {
        $la = New-InDir 'la'
        $old = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = $la
            $mine = Join-Path $la 'Microsoft\WinGet\Settings\defaultState\settings.json'
            $fake = Join-Path (New-InDir 'fk') 'winget.ps1'
            $json = '{"userSettingsFile":"' + ($mine -replace '\\', '\\') + '"}'
            Set-Content -LiteralPath $fake -Value ("Write-Output '" + $json + "'")
            $t = @(Get-WSettingsTargets $fake)
            $t.Count | Should -Be 1
            $t[0].Path | Should -Be $mine
            # Paketpfad existiert: kommt als zweite Datei dazu (ohne Anlegen)
            $pk = Join-Path $la 'Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\settings.json'
            New-Item -ItemType Directory -Path (Split-Path $pk -Parent) -Force | Out-Null; Set-Content -LiteralPath $pk -Value '{}'
            $t2 = @(Get-WSettingsTargets $fake)
            $t2.Count | Should -Be 2
            $t2[1].Create | Should -BeFalse
            # Pfad ausserhalb des eigenen Profils (fremdes Konto) wird nicht uebernommen
            $other = Join-Path (New-InDir 'fremd') 'settings.json'
            Set-Content -LiteralPath $fake -Value ("Write-Output '" + ('{"userSettingsFile":"' + ($other -replace '\\', '\\') + '"}') + "'")
            @(Get-WSettingsTargets $fake)[0].Path | Should -Be $mine
        } finally { $env:LOCALAPPDATA = $old }
    }
}

Describe 'C2: Backup, zweiter Durchlauf mit /B' {
    BeforeAll {
        function New-InRc([int]$Exit, [int]$Total, [int]$Copied, [int]$Skipped, [int]$Failed, $Detail = @()) {
            [pscustomobject]@{ ExitCode = $Exit; Level = $(if ($Exit -ge 8) { 'Error' } elseif ($Exit -ge 4) { 'Warning' } else { 'OK' }); FilesTotal = $Total; FilesCopied = $Copied
                FilesSkipped = $Skipped; FilesFailed = $Failed; BytesTotal = [long]($Total * 100); BytesCopied = [long]($Copied * 100); BytesSkipped = [long]($Skipped * 100); FilesExtra = 0; DirsExtra = 0
                HaveDirs = $true; Args = 'x'; FailedFiles = @($Detail | ForEach-Object { $_.Path }); ErrorCodes = @($Detail | ForEach-Object { [int64]$_.Code } | Select-Object -Unique); FailDetail = @($Detail) }
        }
        function New-InFail([string]$Path, [int]$Code) { [pscustomobject]@{ Path = $Path; Code = [int64]$Code } }
    }
    It 'Zusammenfuehren: Gesamt/uebersprungen vom ersten Lauf, kopiert als Summe, Fehler und Exitcode vom zweiten (Endstand)' {
        $r1 = New-InRc 9 10 6 1 3 @((New-InFail 'Q:\a\1' 5), (New-InFail 'Q:\a\2' 5), (New-InFail 'Q:\a\3' 5))
        $r2 = New-InRc 9 10 2 7 1 @((New-InFail 'Q:\a\3' 5))
        $m = Merge-HMRobocopyResult $r1 $r2
        $m.FilesTotal | Should -Be 10
        $m.FilesSkipped | Should -Be 1
        $m.FilesCopied | Should -Be 8
        $m.BytesCopied | Should -Be 800
        $m.FilesFailed | Should -Be 1
        @($m.FailDetail).Count | Should -Be 1
        $m.ExitCode | Should -Be 9
        $m.Level | Should -Be 'Error'
        # alles nachgeholt: kein Fehlerbit mehr, kopiert bleibt gesetzt
        $m2 = Merge-HMRobocopyResult $r1 (New-InRc 1 10 3 7 0)
        $m2.ExitCode | Should -Be 1
        $m2.Level | Should -Be 'OK'
        $m2.FilesFailed | Should -Be 0
        $m2.FilesCopied | Should -Be 9
    }
    It 'zweiter Durchlauf nur bei Code 5, angehoben, nicht Benutzer-Modus: gleicher Aufruf plus /B, Meldungsdaten stimmen' {
        Mock Test-HMElevated { $true }
        Mock Invoke-HMRobocopy { New-InRc 9 10 6 1 3 @((New-InFail 'Q:\a\1' 5), (New-InFail 'Q:\a\2' 5), (New-InFail 'Q:\a\3' 5)) } -ParameterFilter { -not $BackupMode }
        Mock Invoke-HMRobocopy { New-InRc 9 10 2 7 1 @((New-InFail 'Q:\a\3' 5)) } -ParameterFilter { $BackupMode }
        $p = @{ Job = (New-InJob); Source = 'Q:\a'; Dest = 'Z:\b'; XD = @('x'); XF = @('*.tmp'); ListOnly = $false; Threads = 2 }
        $r = Invoke-HMRobocopyBackup -Params $p -Ctx @{ UserMode = $false; IsRemote = $false } -Job (New-InJob)
        Should -Invoke Invoke-HMRobocopy -Times 2 -Exactly
        Should -Invoke Invoke-HMRobocopy -Times 1 -Exactly -ParameterFilter { $BackupMode -and $Source -eq 'Q:\a' -and $Dest -eq 'Z:\b' -and "$XF" -eq '*.tmp' }
        $r.BackupRetry.Tried | Should -BeTrue
        $r.BackupRetry.Initial | Should -Be 3
        $r.BackupRetry.Fixed | Should -Be 2
        $r.BackupRetry.Remaining | Should -Be 1
        $r.FilesFailed | Should -Be 1
        $r.FilesCopied | Should -Be 8
    }
    It 'kein zweiter Durchlauf: Benutzer-Modus, nicht angehoben, Quelle ueber das Netz (dort nur Hinweis), nur andere Fehlercodes, ListOnly, kein Fehler' {
        $f5 = @((New-InFail 'Q:\a\1' 5))
        $p = @{ Job = (New-InJob); Source = 'Q:\a'; Dest = 'Z:\b'; ListOnly = $false }
        $run = { param($rcFactory, $ctx, $elev, $params) $script:InRcCalls = 0; $script:InRcF = $rcFactory; $script:InElev = $elev
            Mock Test-HMElevated { $script:InElev }
            Mock Invoke-HMRobocopy { $script:InRcCalls++; & $script:InRcF }
            $r = Invoke-HMRobocopyBackup -Params $params -Ctx $ctx -Job (New-InJob); return $r }
        $r = & $run { New-InRc 9 5 4 0 1 $f5 } @{ UserMode = $true; IsRemote = $false } $true $p
        $script:InRcCalls | Should -Be 1
        $r = & $run { New-InRc 9 5 4 0 1 $f5 } @{ UserMode = $false; IsRemote = $true } $true $p
        $script:InRcCalls | Should -Be 1
        $r.BackupRetry.Skipped | Should -Match 'ueber das Netz nicht versucht'
        $r.BackupRetry.Tried | Should -BeFalse
        $null = & $run { New-InRc 9 5 4 0 1 $f5 } @{ UserMode = $false; IsRemote = $false } $false $p
        $script:InRcCalls | Should -Be 1
        $null = & $run { New-InRc 9 5 4 0 1 @((New-InFail 'Q:\a\1' 32)) } @{ UserMode = $false; IsRemote = $false } $true $p
        $script:InRcCalls | Should -Be 1
        $null = & $run { New-InRc 1 5 5 0 0 } @{ UserMode = $false; IsRemote = $false } $true $p
        $script:InRcCalls | Should -Be 1
        $pl = $p.Clone(); $pl.ListOnly = $true
        $null = & $run { New-InRc 9 5 4 0 1 $f5 } @{ UserMode = $false; IsRemote = $false } $true $pl
        $script:InRcCalls | Should -Be 1
        # Gegenprobe: angehoben, lokal, Code 5 = zweiter Durchlauf
        $null = & $run { New-InRc 9 5 4 0 1 $f5 } @{ UserMode = $false; IsRemote = $false } $true $p
        $script:InRcCalls | Should -Be 2
    }
    It 'laesst sich /B nicht nutzen (Robocopy-Code 16 ohne Zaehlung), bleibt der erste Lauf der Endstand' {
        Mock Test-HMElevated { $true }
        Mock Invoke-HMRobocopy { New-InRc 9 10 6 1 1 @((New-InFail 'Q:\a\1' 5)) } -ParameterFilter { -not $BackupMode }
        Mock Invoke-HMRobocopy { New-InRc 16 0 0 0 0 } -ParameterFilter { $BackupMode }
        $r = Invoke-HMRobocopyBackup -Params @{ Job = (New-InJob); Source = 'Q:\a'; Dest = 'Z:\b'; ListOnly = $false } -Ctx @{ UserMode = $false; IsRemote = $false } -Job (New-InJob)
        $r.FilesFailed | Should -Be 1
        $r.FilesCopied | Should -Be 6
        $r.BackupRetry.Error | Should -Match 'Robocopy-Code 16'
    }
    It 'Meldung im Backup-Ergebnis: "n Dateien waren fuer das Backup-Konto gesperrt (Zugriff verweigert) - mit Backup-Recht nachgeholt: m"' {
        $src = New-InDir 'msgsrc'; Set-Content -LiteralPath (Join-Path $src 'a.txt') -Value 'x'
        $bk = New-InDir 'msgbk'
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        Mock Invoke-HMRobocopyBackup {
            $r = New-InRc 9 10 8 1 1 @((New-InFail 'Q:\a\3' 5))
            $r | Add-Member -NotePropertyName BackupRetry -NotePropertyValue ([pscustomobject]@{ Tried = $true; Skipped = ''; Initial = 3; Fixed = 2; Remaining = 1; Efs = 0; Error = '' }) -PassThru
        }
        $ctx = @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = $bk; ListOnly = $false; Threads = 2; Settings = @{} }
        $it = [pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }
        $r = Backup-HMFolderItem $ctx (New-InJob) ([pscustomobject]@{ Id = 'M'; Name = 'Modul' }) $it @{}
        $r.Msg | Should -Match ([regex]::Escape('3 Dateien waren fuer das Backup-Konto gesperrt (Zugriff verweigert) - mit Backup-Recht nachgeholt: 2'))
        $r.Msg | Should -Match 'FEHLGESCHLAGEN'
        $r.Status | Should -Be 'Error'
    }
    It 'Meldung: alles nachgeholt = kein Fehler, nur die Zeile mit der Zahl' {
        $src = New-InDir 'msgsrc2'; Set-Content -LiteralPath (Join-Path $src 'a.txt') -Value 'x'
        $bk = New-InDir 'msgbk2'
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        Mock Invoke-HMRobocopyBackup {
            $r = New-InRc 1 10 10 0 0
            $r | Add-Member -NotePropertyName BackupRetry -NotePropertyValue ([pscustomobject]@{ Tried = $true; Skipped = ''; Initial = 1; Fixed = 1; Remaining = 0; Efs = 0; Error = '' }) -PassThru
        }
        $ctx = @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = $bk; ListOnly = $false; Threads = 2; Settings = @{} }
        $r = Backup-HMFolderItem $ctx (New-InJob) ([pscustomobject]@{ Id = 'M'; Name = 'Modul' }) ([pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }) @{}
        $r.Msg | Should -Match ([regex]::Escape('1 Datei war fuer das Backup-Konto gesperrt (Zugriff verweigert) - mit Backup-Recht nachgeholt: 1'))
        $r.Status | Should -Be 'OK'
    }
    It 'Text bei uebrigen Code-5-Dateien: alle EFS-verschluesselt, gemischt, ohne EFS-Angabe der bisherige Text' {
        $det = @((New-InFail 'Q:\Daten\a' 5), (New-InFail 'Q:\Daten\b' 5))
        $rc = [pscustomobject]@{ FilesFailed = 2; FailDetail = $det; BackupRetry = [pscustomobject]@{ Tried = $true; Initial = 2; Fixed = 0; Remaining = 2; Efs = 2; Skipped = ''; Error = '' } }
        $t = Get-HMCopyFailText $rc
        $t | Should -Match ([regex]::Escape('verschluesselt (EFS) - nur der Besitzer kann sie sichern: als dieser Benutzer anmelden und sichern'))
        $t | Should -Match ([regex]::Escape('2 Dateien in Q:\Daten'))
        $t | Should -Not -Match 'Zugriff verweigert'
        $rc.BackupRetry.Efs = 1
        $t2 = Get-HMCopyFailText $rc
        $t2 | Should -Match 'Zugriff verweigert'
        $t2 | Should -Match '1 davon verschluesselt \(EFS\)'
        $rc0 = [pscustomobject]@{ FilesFailed = 2; FailDetail = $det }
        (Get-HMCopyFailText $rc0) | Should -Match 'Zugriff verweigert \(das Backup-Konto darf die Dateien nicht lesen'
    }
    It 'Aufruf in Backup-HMFolderItem nutzt den Backup-Weg, /B kommt nur ueber -BackupMode (nie im Restore)' {
        $e = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1') -Raw
        $e | Should -Match 'Invoke-HMRobocopyBackup -Params \$rp'
        ([regex]::Matches($e, "Add\('/B'\)")).Count | Should -Be 1
        ([regex]::Matches($e, 'BackupMode')).Count | Should -BeGreaterThan 2
        $e | Should -Not -Match 'Invoke-HMRobocopy[^\r\n]*-BackupMode'
    }
    It 'echter robocopy /B: Datei nur fuer SYSTEM lesbar, erster Lauf Code 5, zweiter mit Backup-Recht kopiert sie (nur angehoben)' -Skip:(-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $s = New-InDir 'rs'; $d = New-InDir 'rd'
        $f = Join-Path $s 'nur-system.txt'; Set-Content -LiteralPath $f -Value 'geheim'
        $null = & icacls.exe $f /inheritance:r /grant '*S-1-5-18:F'
        # Laeuft der Prozess selbst als SYSTEM (z. B. Dienstkonto eines CI-Runners) oder darf er die Datei sonst lesen, gibt es keinen Code 5 (CI 04.12.2026: Lauf in 53 ms, nichts fehlgeschlagen).
        # Dann dem eigenen Konto das Lesen ausdruecklich verweigern (Backup-Recht umgeht auch Verweigerungen). Bleibt sie lesbar, wird der Test uebersprungen statt rot.
        $canRead = { try { $fs = [System.IO.File]::OpenRead($f); $fs.Dispose(); $true } catch { $false } }
        if (& $canRead) { $null = & icacls.exe $f /deny ('*' + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value + ':(R)') }
        if (& $canRead) { Set-ItResult -Skipped -Because 'Datei trotz Rechteaufbau fuer dieses Konto lesbar (kein Code 5 moeglich)'; return }
        Set-Content -LiteralPath (Join-Path $s 'normal.txt') -Value 'x'
        $r = Invoke-HMRobocopyBackup -Params @{ Job = (New-InJob); Source = $s; Dest = $d; ListOnly = $false; Threads = 1 } -Ctx @{ UserMode = $false; IsRemote = $false } -Job (New-InJob)
        if (-not $r.BackupRetry) {
            $dd = (@($r.FailDetail) | ForEach-Object { "$($_.Code)=$($_.Path)" }) -join '; '
            Write-Host ("DIAG robocopy /B: Konto={0} Exit={1} Failed={2} Detail={3} Level={4}" -f [Security.Principal.WindowsIdentity]::GetCurrent().Name, $r.ExitCode, $r.FilesFailed, $dd, $r.Level)
        }
        $r.BackupRetry.Tried | Should -BeTrue
        $r.BackupRetry.Fixed | Should -Be 1
        $r.FilesFailed | Should -Be 0
        (Test-Path -LiteralPath (Join-Path $d 'nur-system.txt')) | Should -BeTrue
    }
}

Describe 'G2: andere Installation laeuft - nach ausgeschoepfter Wartezeit warten die folgenden Pakete nicht mehr (je Lauf)' {
    BeforeAll {
        # ein Paket nach Tabelle; $NoWait wie der Worker (Zustand je Lauf)
        function Invoke-InPkg([int[]]$Codes, [bool]$NoWait, [int]$Attempts = 6, [int[]]$Delays = @(30, 60, 120, 180, 210)) {
            $script:InPI = 0; $script:InPCodes = $Codes; $script:InPWaits = @(); $script:InPSlept = 0
            $run = { param($c) $cd = $script:InPCodes[[Math]::Min($script:InPI, $script:InPCodes.Count - 1)]; $script:InPI++; [pscustomobject]@{ Code = $cd; Out = @() } }
            return (Invoke-WRetry -Run $run -Delays $Delays -Attempts $Attempts -NoWait $NoWait -Cancelled { $false } -OnWait { param($k, $m, $d) $script:InPWaits += "$k von $m ($d s)" } -Sleep { param($s) $script:InPSlept += $s })
        }
        # Lauf wie in der Schleife des Workers: waitSpent merken, nach dem Paket auswerten
        function Invoke-InRun([object[]]$PerPackageCodes) {
            $waitSpent = $false; $out = @()
            foreach ($codes in $PerPackageCodes) {
                $rt = Invoke-InPkg -Codes $codes -NoWait $waitSpent
                if ($rt.Exhausted) { $waitSpent = $true }
                $out += [pscustomobject]@{ Attempts = $rt.Attempts; Exhausted = $rt.Exhausted; Skipped = $rt.WaitSkipped; Slept = $script:InPSlept; Code = $rt.Result.Code }
            }
            return $out
        }
    }
    It 'Paket 1 schoepft die volle Wartezeit aus und scheitert: Exhausted, 6 Versuche; Paket 2 und 3 derselben Laufs nur ein Versuch ohne Pause, mit WaitSkipped' {
        $o = Invoke-InRun @(@($script:C102), @($script:C102), @($script:C102))
        $o[0].Attempts | Should -Be 6; $o[0].Exhausted | Should -BeTrue; $o[0].Skipped | Should -BeFalse
        $o[1].Attempts | Should -Be 1; $o[1].Exhausted | Should -BeFalse; $o[1].Skipped | Should -BeTrue; $o[1].Slept | Should -Be 0
        $o[2].Attempts | Should -Be 1; $o[2].Skipped | Should -BeTrue
        (ConvertTo-WHex $o[1].Code) | Should -Be '0x8A150102'
    }
    It 'Paket 1 wartet und hat danach Erfolg: nicht ausgeschoepft, das naechste Paket wartet wieder voll' {
        $o = Invoke-InRun @(@($script:C102, 0), @($script:C102))
        $o[0].Attempts | Should -Be 2; $o[0].Exhausted | Should -BeFalse
        $o[1].Attempts | Should -Be 6; $o[1].Exhausted | Should -BeTrue
    }
    It 'Zustand gilt nur fuer den Lauf: ein neuer Lauf (waitSpent zurueckgesetzt) wartet wieder voll' {
        $o1 = Invoke-InRun @(@($script:C102), @($script:C102))
        $o1[1].Attempts | Should -Be 1
        $o2 = Invoke-InRun @(@($script:C102))
        $o2[0].Attempts | Should -Be 6
    }
    It 'NoWait: Pakete ohne diesen Code laufen normal, auch andere Reaktionen (Archiv: genau eine Wiederholung) bleiben' {
        $r = Invoke-InPkg -Codes @(0) -NoWait $true
        $r.Attempts | Should -Be 1; $r.WaitSkipped | Should -BeFalse; $r.Exhausted | Should -BeFalse
        $tar = Join-Path (New-InDir 'tar') 'tar.exe'; Set-Content -LiteralPath $tar -Value 'x'
        $sf = Join-Path (New-InDir 'set') 'settings.json'
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x'; TarExe = $tar; Targets = @(@{ Path = $sf; Create = $true }) }
        $script:InPI = 0; $codes = @($script:C5C, 0)
        $run = { param($c) $cd = $codes[[Math]::Min($script:InPI, $codes.Count - 1)]; $script:InPI++; [pscustomobject]@{ Code = $cd; Out = @() } }
        $r2 = Invoke-WRetry -Run $run -Ctx $ctx -Delays @(30) -Attempts 2 -NoWait $true -Cancelled { $false } -OnWait { } -Sleep { } -OnAction { param($rule, $r0) [bool](Invoke-WAction $rule $ctx).Retry }
        $r2.Attempts | Should -Be 2; $r2.Result.Code | Should -Be 0
    }
    It 'ohne Wartezeit (nur ein Versuch erlaubt) gilt das nicht als ausgeschoepft' {
        $r = Invoke-InPkg -Codes @($script:C102) -NoWait $false -Attempts 1 -Delays @()
        $r.Attempts | Should -Be 1; $r.Exhausted | Should -BeFalse; $r.WaitSkipped | Should -BeFalse
    }
    It 'Worker-Datei: NoWait wird je Lauf gefuehrt und der Grund als Hinweis gemeldet' {
        $w = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw
        $w | Should -Match '-NoWait \$waitSpent'
        $w | Should -Match 'if \(\$rt\.Exhausted\) \{ \$waitSpent = \$true'
    }
}

Describe 'G3: Installation ohne --scope als SYSTEM ist ein Erfolg mit Hinweis' {
    It 'zweiter Versuch ohne --scope gelingt als SYSTEM: Hinweistext mit Paket und Aufforderung zur Pruefung am Ziel' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r = Invoke-InRetry @($script:C10, 0) $ctx
        $r.Result.Code | Should -Be 0
        $n = Get-WNoScopeNote $ctx $r.Result.Code
        $n | Should -Match '^Hinweis Beispiel\.Paket'
        $n | Should -Match 'ohne Festlegung auf alle Benutzer installiert'
        $n | Should -Match 'am Ziel pruefen, ob das Programm fuer den Benutzer vorhanden ist'
    }
    It 'Erfolg mit Neustart (0x8A150109) bekommt den Hinweis ebenfalls' {
        $ctx = @{ Id = 'Beispiel.Paket'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        [void](Invoke-InRetry @($script:C10, -1978334967) $ctx)
        (Get-WNoScopeNote $ctx -1978334967) | Should -Match 'ohne Festlegung'
    }
    It 'kein Hinweis: normale Installation mit --scope, Fehlschlag auch des zweiten Versuchs, nicht als SYSTEM, Update' {
        $c1 = @{ Id = 'A'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        [void](Invoke-InRetry @(0) $c1)
        (Get-WNoScopeNote $c1 0) | Should -Be ''
        $c2 = @{ Id = 'A'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $true; Wg = 'x' }
        $r2 = Invoke-InRetry @($script:C10) $c2
        $r2.Attempts | Should -Be 2
        (Get-WNoScopeNote $c2 $r2.Result.Code) | Should -Be ''
        $c3 = @{ Id = 'A'; Mode = 'Install'; Args = $script:InstallArgs; IsSystem = $false; Wg = 'x' }
        [void](Invoke-InRetry @($script:C10, 0) $c3)
        (Get-WNoScopeNote $c3 0) | Should -Be ''
        $c4 = @{ Id = 'A'; Mode = 'Update'; Args = $script:UpdateArgs; IsSystem = $true; Wg = 'x' }
        [void](Invoke-InRetry @($script:C10, 0) $c4)
        (Get-WNoScopeNote $c4 0) | Should -Be ''
        (Get-WNoScopeNote $null 0) | Should -Be ''
    }
    It 'Worker-Datei: der Hinweis geht in $res.Notes (vorhandener Weg bis zur Anzeige im Protokoll)' {
        $w = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw
        $w | Should -Match 'Get-WNoScopeNote \$wctx \$code; if \(\$nsn\) \{ \$res\.Notes \+= \$nsn \}'
        $t = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $t | Should -Match 'foreach \(\$n in @\(\$script:TRes\.Notes'
    }
}
