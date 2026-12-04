#Requires -Version 5.1
# Pester-Tests (Pester 5): Block 2 "Restore und Installation" - USMT-Ordner und LoadState-Protokoll, Schnellzugriff (IgnoreKeepNewer),
# Desktop-Symbolpositionen (Rahmendaten, Anmelde-Aktion), Wiederholung bei "andere Installation laeuft", MSIX-Erkennung, Meldungstext beim Kopieren.
# Die ECHTEN Funktionen kommen aus Migration-Engine.ps1, Migration-Quality.ps1, UI-Apps.ps1 und AppUpdates-Worker.ps1 (kein Nachbau).
# Ohne feste Laufwerksbuchstaben ($TestDrive), ohne Adminrechte, ohne Fenster, ohne Netz.
# HMRM_ROOT = anderer Quellstand (Gegenprobe gegen den alten Code), sonst dieses Repo.

BeforeAll {
    $script:Root = $(if ($env:HMRM_ROOT) { $env:HMRM_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    . (Join-Path $script:Root 'Functions\Migration-Quality.ps1')
    . (Join-Path $script:Root 'Functions\UI-Apps.ps1')
    # Wiederholungs-Teil des Workers (Tabelle und Funktionen) aus der Datei holen und laden; fehlt er (alter Stand), bleiben die Funktionen unbekannt
    $wtxt = [System.IO.File]::ReadAllText((Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1'))
    $wm = [regex]::Match($wtxt, '(?s)(\$WBusyAttempts = .*?)(?=\$res = \[ordered\])')
    if ($wm.Success) { . ([scriptblock]::Create($wm.Groups[1].Value)) }
    function New-RmJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
    function Get-RmLog($j) { (@($j.Log.ToArray() | ForEach-Object { "$($_.Msg)" }) -join "`n") }
    function New-RmDir([string]$Name) { $d = Join-Path $TestDrive ($Name + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
    function New-RmUsmt([string]$Dir, [switch]$Incomplete) {
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        foreach ($f in 'scanstate.exe', 'loadstate.exe', 'migcore.dll') { Set-Content -LiteralPath (Join-Path $Dir $f) -Value 'x' }
        New-Item -ItemType Directory -Path (Join-Path $Dir 'ReplacementManifests') -Force | Out-Null
        if (-not $Incomplete) {
            Set-Content -LiteralPath (Join-Path $Dir 'SFCN.DAT') -Value 'x'; Set-Content -LiteralPath (Join-Path $Dir 'SFLISTW7.DAT') -Value 'x'
            Set-Content -LiteralPath (Join-Path $Dir 'ReplacementManifests\a-Replacement.man') -Value 'x'
        }
        return $Dir
    }
    # fertige Staende in HUMig-vorher (Zeitname, ohne .tmp), aelteste zuerst
    function Get-RmBeforeDirs([string]$Dst) {
        $b = Join-Path $Dst 'HUMig-vorher'
        if (-not (Test-Path -LiteralPath $b)) { return @() }
        return @(Get-ChildItem -LiteralPath $b -Directory -Force | Where-Object { $_.Name -match '^\d{8}-\d{6}(-\d+)?$' } | Sort-Object Name)
    }
    # lokaler Restore eines Eintrags (Benutzer-Modus, ohne Verknuepfungspruefung), Ergebnis wie Restore-HMFolderItem
    function Invoke-RmRestore($Item, [string]$Src, [string]$Dst, [bool]$Keep = $true) {
        $ctx = @{ UserMode = $true; IsRemote = $false; Options = @{ KeepNewer = $Keep; VerifyAfter = $false }; Threads = 2; ProfilePath = ''; Backup = [pscustomobject]@{ Manifest = $null }; RoboLog = $null }
        return (Restore-HMFolderItem -Ctx $ctx -Job (New-RmJob) -Module ([pscustomobject]@{ Id = 'M'; Name = 'M' }) -Item $Item -TEnv @{} -SourceOverride $Src -DestOverride $Dst)
    }
    # Funktion Get-HMUsmtLabel (Anzeige im Einstellungsfenster) aus der Datei, ohne das ganze Fenster zu laden
    $uiAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\UI-Settings.ps1'), [ref]$null, [ref]$null)
    $lf = @($uiAst.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Get-HMUsmtLabel' }, $true))[0]
    if ($lf) { . ([scriptblock]::Create($lf.Extent.Text)) }
}

Describe 'D: USMT-Ordner muss vollstaendig sein' {
    BeforeEach {
        $script:SavePf = ${env:ProgramFiles(x86)}
        ${env:ProgramFiles(x86)} = (New-RmDir 'pf86')   # kein ADK des Rechners
        $script:Tr = New-RmDir 'tool'
    }
    AfterEach { ${env:ProgramFiles(x86)} = $script:SavePf }
    It 'unvollstaendiger eingetragener Ordner wird uebersprungen, der vollstaendige Programmordner genommen, die Warnung nennt Ordner und fehlende Teile' {
        $inc = New-RmUsmt (Join-Path $TestDrive 'eingetragen\amd64') -Incomplete
        $good = New-RmUsmt (Join-Path $script:Tr 'BIN\USMT\amd64')
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $inc }; ToolRoot = $script:Tr }
        (Find-HMUsmt $ctx) | Should -Be $good
        @($ctx.UsmtSkipped).Count | Should -Be 1
        "$($ctx.UsmtSkipped[0])" | Should -Match ([regex]::Escape($inc))
        "$($ctx.UsmtSkipped[0])" | Should -Match 'SF\*\.DAT'
        "$($ctx.UsmtSkipped[0])" | Should -Match 'ReplacementManifests'
    }
    It 'ein vollstaendiger eingetragener Pfad hat Vorrang vor dem Programmordner' {
        $mine = New-RmUsmt (Join-Path $TestDrive 'eigener\amd64')
        $good = New-RmUsmt (Join-Path $script:Tr 'BIN\USMT\amd64')
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $mine }; ToolRoot = $script:Tr }
        (Find-HMUsmt $ctx) | Should -Be $mine
        @($ctx.UsmtSkipped).Count | Should -Be 0
    }
    It 'nur unvollstaendige Ordner: nichts gefunden, beide stehen in der Warnliste' {
        $inc = New-RmUsmt (Join-Path $TestDrive 'eingetragen2\amd64') -Incomplete
        New-RmUsmt (Join-Path $script:Tr 'BIN\USMT\amd64') -Incomplete | Out-Null
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $inc }; ToolRoot = $script:Tr }
        (Find-HMUsmt $ctx) | Should -BeNullOrEmpty
        @($ctx.UsmtSkipped).Count | Should -Be 2
    }
    It 'Get-HMUsmtMissing nennt fehlende Pflichtdateien' {
        $d = New-RmDir 'leer'
        Set-Content -LiteralPath (Join-Path $d 'scanstate.exe') -Value 'x'
        $m = @(Get-HMUsmtMissing $d)
        $m | Should -Contain 'loadstate.exe'
        $m | Should -Contain 'migcore.dll'
        $m | Should -Contain 'SF*.DAT'
        @($m | Where-Object { $_ -like 'ReplacementManifests*' }).Count | Should -Be 1
    }
}

Describe 'D: Erklaertexte zu LoadState-Codes (Microsoft "USMT return codes")' {
    It 'Code 26 nennt Initialisierung und den verwendeten Ordner' {
        $t = Get-HMUsmtCodeText 26 '' 'X:\USMT\amd64'
        $t | Should -Match 'Initialisierung fehlgeschlagen'
        $t | Should -Match ([regex]::Escape('X:\USMT\amd64'))
    }
    It 'Codes 27 28 29 36 38 61 71 72 haben einen Text, 36 behauptet keinen Rechtefehler' {
        foreach ($c in 27, 28, 29, 36, 38, 61, 71, 72) { (Get-HMUsmtCodeText $c '') | Should -Not -BeNullOrEmpty }
        (Get-HMUsmtCodeText 27 '') | Should -Match 'Ablageort'
        (Get-HMUsmtCodeText 36 '') | Should -Match 'temporaeres Profil'
        (Get-HMUsmtCodeText 36 '') | Should -Not -Match 'Zugriff'
        (Get-HMUsmtCodeText 72 '') | Should -Match 'Platz'
    }
    It 'Code 3 und 14 und unbekannte Codes bleiben wie bisher' {
        (Get-HMUsmtCodeText 3 '') | Should -Match 'mindestens ein Fehler wurde uebersprungen'
        (Get-HMUsmtCodeText 14 '') | Should -Match 'lokales Konto fehlt'
        (Get-HMUsmtCodeText 999 '') | Should -Be ''
    }
}

Describe 'D: LoadState-Protokoll (Pfad, Auszug, Kopie)' {
    It 'ConvertFrom-HMLoadStateCode nennt den voll aufgeloesten Pfad und die Kopie' {
        $r = ConvertFrom-HMLoadStateCode 26 -UsmtDir 'X:\U' -LogPath 'C:\Temp\HUMig_loadstate.log' -LogCopy 'B:\Restore_A_1_LoadState.log'
        $r.Status | Should -Be 'Error'
        $r.Msg | Should -Match ([regex]::Escape('C:\Temp\HUMig_loadstate.log'))
        $r.Msg | Should -Match ([regex]::Escape('B:\Restore_A_1_LoadState.log'))
        $r.Msg | Should -Match 'Initialisierung'
    }
    It 'Auszug: letzte 8 Zeilen mit Error/Fatal aus einem UTF-16-Protokoll, ohne Zeitstempel' {
        $p = Join-Path $TestDrive 'ls16.log'
        $lines = @(1..12 | ForEach-Object { "2026-12-04 10:00:{0:00}, Error [0x08081e] Beispielfehler $_" -f $_ }) + @('2026-12-04 10:01:00, Info keine Meldung')
        [System.IO.File]::WriteAllText($p, ($lines -join "`r`n"), [System.Text.Encoding]::Unicode)
        $x = @(Get-HMLoadStateLogExcerpt $p 26)
        $x.Count | Should -Be 8
        $x[-1] | Should -Match 'Beispielfehler 12'
        $x[0] | Should -Match 'Beispielfehler 5$'
        ($x -join ' ') | Should -Not -Match '2026-12-04'
        ($x -join ' ') | Should -Not -Match 'keine Meldung'
    }
    It 'Auszug bei Code 3: Warning und Error, ANSI-Datei, fehlende Datei ergibt leer' {
        $p = Join-Path $TestDrive 'lsansi.log'
        [System.IO.File]::WriteAllText($p, "2026-12-04 10:00:00, Warning Datei uebersprungen`r`n2026-12-04 10:00:01, Info ok`r`n2026-12-04 10:00:02, Error Zugriff", [System.Text.Encoding]::Default)
        $x = @(Get-HMLoadStateLogExcerpt $p 3)
        $x.Count | Should -Be 2
        @(Get-HMLoadStateLogExcerpt $p 26).Count | Should -Be 1
        @(Get-HMLoadStateLogExcerpt (Join-Path $TestDrive 'gibtsnicht.log') 26).Count | Should -Be 0
    }
    It 'Restore-HMUsmt: Meldung mit aufgeloestem Pfad, Fehlerzeilen im Log, Kopie neben dem Restore-Log, Warnung zum uebersprungenen Ordner' {
        $oldTemp = $env:TEMP
        try {
            $tmp = New-RmDir 'tmp'; $env:TEMP = $tmp
            $b = New-RmDir 'bk'; $st = Join-Path $b 'Usmt\STORE'; New-Item -ItemType Directory -Path $st -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $st 'USMT.MIG') -Value 'x'
            $logF = Join-Path $tmp 'HUMig_loadstate.log'
            [System.IO.File]::WriteAllText($logF, "2026-12-04 10:00:00, Fatal [0x000000] Initialisierung gescheitert`r`n2026-12-04 10:00:01, Info fertig", [System.Text.Encoding]::Unicode)
            $usmt = New-RmUsmt (Join-Path $TestDrive 'us\amd64')
            Mock Find-HMUsmt { $script:RmUsmt }
            $script:RmUsmt = $usmt
            Mock Invoke-HMTarget { 26 }
            $job = New-RmJob; $job.LogFile = Join-Path $b 'Restore_PCX_20261204_1200.log'
            $ctx = @{ Account = 'PC\anna'; ToolRoot = $TestDrive; Threads = 2; IsRemote = $false; Backup = @{ Path = $b; Legacy = $false; Account = 'PC\anna' }; UsmtSkipped = @('USMT-Ordner unvollstaendig, uebersprungen: Q:\kaputt - es fehlt: SF*.DAT') }
            $r = Restore-HMUsmt $ctx $job
            $r.Status | Should -Be 'Error'
            $r.Msg | Should -Match ([regex]::Escape([System.IO.Path]::GetFullPath($logF)))
            $r.Msg | Should -Match ([regex]::Escape($usmt))
            $r.Msg | Should -Not -Match '%TEMP%'
            (Test-Path -LiteralPath (Join-Path $b 'Restore_PCX_20261204_1200_LoadState.log')) | Should -BeTrue
            $lg = Get-RmLog $job
            $lg | Should -Match 'Initialisierung gescheitert'
            $lg | Should -Match 'uebersprungen: Q:\\kaputt'
            $lg | Should -Match ([regex]::Escape("USMT: $usmt"))
            @($r.LogExcerpt).Count | Should -Be 1
        } finally { $env:TEMP = $oldTemp }
    }
}

Describe 'E: IgnoreKeepNewer (Schnellzugriff, Taskleisten-Pins, Startmenue-Layout)' {
    BeforeAll {
        function Invoke-RmFolder($Item, [string]$Src, [string]$Dst, [bool]$Keep) {
            $ctx = @{ UserMode = $true; IsRemote = $false; Options = @{ KeepNewer = $Keep; VerifyAfter = $false }; Threads = 2; ProfilePath = ''; Backup = [pscustomobject]@{ Manifest = $null }; RoboLog = $null }
            return (Restore-HMFolderItem -Ctx $ctx -Job (New-RmJob) -Module ([pscustomobject]@{ Id = 'M'; Name = 'M' }) -Item $Item -TEnv @{} -SourceOverride $Src -DestOverride $Dst)
        }
        function New-RmPair([string]$Tag) {
            $s = New-RmDir "src$Tag"; $d = New-RmDir "dst$Tag"
            Set-Content -LiteralPath (Join-Path $s 'a.dat') -Value 'ALT-aus-Backup'
            (Get-Item -LiteralPath (Join-Path $s 'a.dat')).LastWriteTime = [datetime]'2020-01-01 10:00:00'
            Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'NEU-am-Ziel'
            return @($s, $d)
        }
    }
    It 'Eintrag mit IgnoreKeepNewer: neuere Zieldatei wird ersetzt, die alte vorher in HUMig-vorher gesichert, Meldung im Ergebnis und Log' {
        $p = New-RmPair 'a'
        $it = [pscustomobject]@{ Name = 'QUICKACCESS'; Type = 'Folder'; Path = $p[1]; IgnoreKeepNewer = $true }
        $r = Invoke-RmFolder $it $p[0] $p[1] $true
        (Get-Content -LiteralPath (Join-Path $p[1] 'a.dat') -Raw).Trim() | Should -Be 'ALT-aus-Backup'
        $sd = @(Get-RmBeforeDirs $p[1]); $sd.Count | Should -Be 1
        (Get-Content -LiteralPath (Join-Path $sd[0].FullName 'a.dat') -Raw).Trim() | Should -Be 'NEU-am-Ziel'
        $r.Msg | Should -Match 'am Ziel ersetzt, alte gesichert'
        $r.Msg | Should -Not -Match 'neuere/gleiche am Ziel behalten'
    }
    It 'zweiter Lauf: eigener Unterordner, die Sicherung des ersten Laufs bleibt unveraendert' {
        $p = New-RmPair 'b'
        $it = [pscustomobject]@{ Name = 'QUICKACCESS'; Type = 'Folder'; Path = $p[1]; IgnoreKeepNewer = $true }
        [void](Invoke-RmFolder $it $p[0] $p[1] $true)
        Set-Content -LiteralPath (Join-Path $p[1] 'a.dat') -Value 'NOCH-NEUER'
        $r2 = Invoke-RmFolder $it $p[0] $p[1] $true
        $sd = @(Get-RmBeforeDirs $p[1]); $sd.Count | Should -Be 2
        (Get-Content -LiteralPath (Join-Path $sd[0].FullName 'a.dat') -Raw).Trim() | Should -Be 'NEU-am-Ziel'
        (Get-Content -LiteralPath (Join-Path $sd[1].FullName 'a.dat') -Raw).Trim() | Should -Be 'NOCH-NEUER'
        (Get-Content -LiteralPath (Join-Path $p[1] 'a.dat') -Raw).Trim() | Should -Be 'ALT-aus-Backup'
        $r2.Msg | Should -Match 'alte gesichert'
    }
    It 'Eintrag ohne das Feld: /XO bleibt, neuere Zieldatei bleibt, keine Sicherung' {
        $p = New-RmPair 'c'
        $it = [pscustomobject]@{ Name = 'ANDERES'; Type = 'Folder'; Path = $p[1] }
        $r = Invoke-RmFolder $it $p[0] $p[1] $true
        (Get-Content -LiteralPath (Join-Path $p[1] 'a.dat') -Raw).Trim() | Should -Be 'NEU-am-Ziel'
        (Test-Path -LiteralPath (Join-Path $p[1] 'HUMig-vorher')) | Should -BeFalse
        $r.Msg | Should -Match 'neuere/gleiche am Ziel behalten'
    }
    It 'Eintrag vom Typ Files: nur passende Dateien werden gesichert' {
        $s = New-RmDir 'sf'; $d = New-RmDir 'df'
        Set-Content -LiteralPath (Join-Path $s 'start2.bin') -Value 'ALT'; (Get-Item -LiteralPath (Join-Path $s 'start2.bin')).LastWriteTime = [datetime]'2020-01-01'
        Set-Content -LiteralPath (Join-Path $d 'start2.bin') -Value 'NEU'; Set-Content -LiteralPath (Join-Path $d 'andere.txt') -Value 'bleibt'
        $it = [pscustomobject]@{ Name = 'STARTMENU_W11'; Type = 'Files'; Path = $d; Filter = @('start*.bin'); IgnoreKeepNewer = $true }
        [void](Invoke-RmFolder $it $s $d $true)
        (Get-Content -LiteralPath (Join-Path $d 'start2.bin') -Raw).Trim() | Should -Be 'ALT'
        $sd = @(Get-RmBeforeDirs $d); $sd.Count | Should -Be 1
        (Test-Path -LiteralPath (Join-Path $sd[0].FullName 'start2.bin')) | Should -BeTrue
        (Test-Path -LiteralPath (Join-Path $sd[0].FullName 'andere.txt')) | Should -BeFalse
    }
    It 'Daten: QUICKACCESS, TASKBAR_PINS und STARTMENU_W11 tragen das Feld, STICKYNOTES und STARTMENU_USER nicht' {
        $j = Get-Content -LiteralPath (Join-Path $script:Root 'Config\modules.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $items = @($j.Modules | ForEach-Object { $_.Items } | Where-Object { $_ })
        $with = @($items | Where-Object { $_.PSObject.Properties['IgnoreKeepNewer'] -and $_.IgnoreKeepNewer } | ForEach-Object { "$($_.Name)" } | Sort-Object)
        ($with -join ',') | Should -Be 'QUICKACCESS,STARTMENU_W11,TASKBAR_PINS'
    }
}

Describe 'F: Desktop-Symbolpositionen' {
    It 'Backup schreibt positions.meta.json neben positions.tsv, die Meldung nennt die Rahmendaten' {
        $b = New-RmDir 'bkp'
        $meta = '{"ScreenWidth":1920,"ScreenHeight":1080,"Monitors":2,"AppliedDPI":120,"IconSpacing":-1125,"IconVerticalSpacing":-1125,"DesktopPath":"X:\\Desktop","Time":"2026-12-04T10:00:00"}'
        Mock Read-HMDesktopIconPositions { @{ Status = 'OK'; Lines = @("A`t1`t2", "B`t3`t4"); Msg = 'OK 2'; Meta = $script:RmMeta } }
        $script:RmMeta = $meta
        $ctx = @{ BackupPath = $b }
        $r = Backup-HMBuiltin $ctx (New-RmJob) ([pscustomobject]@{ Id = 'DesktopIcons'; Name = 'D' }) ([pscustomobject]@{ Name = 'Positionen'; Type = 'Builtin'; Handler = 'DesktopIconPositions' }) @{}
        $r.Status | Should -Be 'OK'
        (Test-Path -LiteralPath (Join-Path $b 'DesktopIcons\positions.tsv')) | Should -BeTrue
        $m = Get-HMDesktopIconMeta (Join-Path $b 'DesktopIcons')
        $m.ScreenWidth | Should -Be 1920
        $m.Monitors | Should -Be 2
        $r.Msg | Should -Match '1920x1080'
    }
    It 'altes Backup ohne Rahmendaten: Positionen lesbar, Meta ist leer, keine Datei, Backup ohne Meta bleibt OK' {
        $b = New-RmDir 'bkp2'
        $script:RmMeta = ''
        Mock Read-HMDesktopIconPositions { @{ Status = 'OK'; Lines = @("A`t1`t2"); Msg = 'OK 1'; Meta = $script:RmMeta } }
        $r = Backup-HMBuiltin @{ BackupPath = $b } (New-RmJob) ([pscustomobject]@{ Id = 'DesktopIcons'; Name = 'D' }) ([pscustomobject]@{ Name = 'Positionen'; Type = 'Builtin'; Handler = 'DesktopIconPositions' }) @{}
        $r.Status | Should -Be 'OK'
        (Test-Path -LiteralPath (Join-Path $b 'DesktopIcons\positions.meta.json')) | Should -BeFalse
        @(Get-HMDesktopIconLines (Join-Path $b 'DesktopIcons')).Count | Should -Be 1
        (Get-HMDesktopIconMeta (Join-Path $b 'DesktopIcons')) | Should -BeNullOrEmpty
    }
    It 'Vergleich der Rahmendaten: gleich = leer, abweichend = ehrlicher Text ohne Umrechnung' {
        $a = [pscustomobject]@{ ScreenWidth = 1920; ScreenHeight = 1080; Monitors = 1; AppliedDPI = 96 }
        $same = [pscustomobject]@{ ScreenWidth = 1920; ScreenHeight = 1080; Monitors = 1; AppliedDPI = 96 }
        $other = [pscustomobject]@{ ScreenWidth = 2560; ScreenHeight = 1440; Monitors = 2; AppliedDPI = 144 }
        (Compare-HMDesktopMeta $a $same) | Should -Be ''
        (Compare-HMDesktopMeta $null $other) | Should -Be ''
        $t = Compare-HMDesktopMeta $a $other
        $t | Should -Match 'Positionen stammen von 1920x1080, 1 Bildschirm, 96 DPI, Ziel hat 2560x1440, 2 Bildschirme, 144 DPI, Anordnung kann abweichen'
    }
    It 'Restore: Rahmendaten aus dem Backup gehen in die Anmelde-Aktion und die Meldung nennt Quelle und Protokoll' {
        $d = New-RmDir 'rst'
        Set-Content -LiteralPath (Join-Path $d 'positions.tsv') -Value "A`t1`t2" -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $d 'positions.meta.json') -Value '{"ScreenWidth":1920,"ScreenHeight":1080,"Monitors":1,"AppliedDPI":96}' -Encoding UTF8
        Mock Get-HMRestoreSource { $script:RmDir }
        $script:RmDir = $d
        $ctx = @{ DesktopIconLines = @(); LogonDependents = @() }
        $r = Restore-HMBuiltin $ctx (New-RmJob) ([pscustomobject]@{ Id = 'DesktopIcons'; Name = 'D' }) ([pscustomobject]@{ Name = 'Positionen'; Type = 'Builtin'; Handler = 'DesktopIconPositions' }) @{}
        $r.Status | Should -Be 'OK'
        $r.Msg | Should -Match '1920x1080'
        $r.Msg | Should -Match 'HUMig_FirstLogon\.log'
        $ctx.DesktopIconMeta | Should -Match '1920'
    }
    It 'Anmelde-Aktion: Skript ist syntaktisch gueltig, setzt ueber SetEx, schreibt ins Erstanmelde-Protokoll und startet einen abgekoppelten Prozess' {
        $child = Get-HMDesktopIconsChildCode @("A`t1`t2") '{"ScreenWidth":1920}'
        $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($child, [ref]$null, [ref]$e)
        @($e).Count | Should -Be 0
        $child | Should -Match 'SetEx'
        $child | Should -Match 'HUMig_FirstLogon\.log'
        $child | Should -Match 'nicht gefunden: '
        $child | Should -Match '\$minPct = 80; \$retry = 60; \$maxMin = 30'
        $logon = Get-HMDesktopIconsLogonCode @("A`t1`t2") ''
        $e2 = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($logon, [ref]$null, [ref]$e2)
        @($e2).Count | Should -Be 0
        $logon | Should -Match 'Start-Process -FilePath powershell\.exe -WindowStyle Hidden'
        $logon | Should -Not -Match 'Register-ScheduledTask'
    }
    It 'Save-Skript fuer die Benutzersitzung schreibt auch meta.json und ist gueltig' {
        $save = Get-HMDesktopIconsCode 'Save' 'C:\x\pos.tsv' 'C:\x\r.txt'
        $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($save, [ref]$null, [ref]$e)
        @($e).Count | Should -Be 0
        $save | Should -Match 'meta\.json'
    }
    It 'echte C#-Methode SetEx: unbekannter Name wird als fehlend gemeldet, nichts gesetzt' -Skip:(-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
        if (-not ('HMDesk.Icons' -as [type])) { Add-Type -TypeDefinition $script:HMDesktopIconsCs }
        $miss = $null; $w = 0
        $n = $null
        try { $n = [HMDesk.Icons]::SetEx(@("Nicht_Vorhanden_xyz`t10`t10"), [ref]$miss, [ref]$w) } catch { Set-ItResult -Skipped -Because "kein Desktop-Fenster: $($_.Exception.Message)"; return }
        $n | Should -Be 0
        $w | Should -Be 1
        @($miss) | Should -Contain 'Nicht_Vorhanden_xyz'
    }
}

Describe 'G: Wiederholung bei 0x8A150102 (andere Installation laeuft)' {
    BeforeAll {
        function Invoke-RmRetry([int[]]$Codes, [int[]]$Delays = @(0, 0, 0), [scriptblock]$Cancelled = { $false }) {
            $script:RmI = 0; $script:RmCodes = $Codes; $script:RmWaits = @(); $script:RmSlept = 0
            $run = { $c = $script:RmCodes[[Math]::Min($script:RmI, $script:RmCodes.Count - 1)]; $script:RmI++; [pscustomobject]@{ Code = $c; Out = @("lauf $($script:RmI)") } }
            return (Invoke-WRetry -Run $run -Delays $Delays -Attempts $WBusyAttempts -Cancelled $Cancelled -OnWait { param($k, $m, $d) $script:RmWaits += "$k von $m ($d s)" } -Sleep { param($s) $script:RmSlept += $s })
        }
    }
    It 'die Funktionen und die Tabelle sind im Worker vorhanden' {
        (Get-Command Invoke-WRetry -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        $WRetryTable.ContainsKey('0x8A150102') | Should -BeTrue
        $WBusyAttempts | Should -Be 3
        ($WBusyDelays -join ',') | Should -Be '30,60,120'
    }
    It 'Code wird als Hex erkannt (vorzeichenbehaftet und ohne)' {
        (ConvertTo-WHex -1978334974) | Should -Be '0x8A150102'
        (ConvertTo-WHex 2316632322) | Should -Be '0x8A150102'
        (Get-WRetryRule -1978334974).Action | Should -Be 'Wait'
        (Get-WRetryRule 0) | Should -BeNullOrEmpty
    }
    It 'zweimal belegt, dann Erfolg: Erfolg beim 3. Versuch, Meldungen Versuch 2 von 3 und 3 von 3' {
        $r = Invoke-RmRetry @(-1978334974, -1978334974, 0)
        $r.Attempts | Should -Be 3
        $r.Result.Code | Should -Be 0
        $r.Cancelled | Should -BeFalse
        ($script:RmWaits -join '|') | Should -Be '2 von 3 (0 s)|3 von 3 (0 s)'
    }
    It 'dreimal belegt: Fehler nach 3 Versuchen, kein vierter' {
        $r = Invoke-RmRetry @(-1978334974)
        $r.Attempts | Should -Be 3
        (ConvertTo-WHex $r.Result.Code) | Should -Be '0x8A150102'
    }
    It 'anderer Code: keine Wiederholung' {
        $r = Invoke-RmRetry @(-1978335212)
        $r.Attempts | Should -Be 1
        @($script:RmWaits).Count | Should -Be 0
    }
    It 'Pausen werden in Sekundenschritten abgewartet, Werte 30 und 60 vor Versuch 2 und 3' {
        $r = Invoke-RmRetry @(-1978334974, -1978334974, 0) @(30, 60, 120)
        $script:RmSlept | Should -Be 90
        ($script:RmWaits -join '|') | Should -Be '2 von 3 (30 s)|3 von 3 (60 s)'
    }
    It 'Abbruch waehrend der Pause wirkt sofort' {
        $script:RmCancelAfter = 5; $script:RmTicks = 0
        $r = Invoke-RmRetry @(-1978334974, 0) @(30, 60, 120) { $script:RmTicks++; $script:RmTicks -gt $script:RmCancelAfter }
        $r.Cancelled | Should -BeTrue
        $r.Attempts | Should -Be 1
        $script:RmSlept | Should -BeLessThan 30
    }
    It 'Worker-Datei: Wiederholung im CLI-Weg eingebaut, Abbruch beendet den Lauf, Aufgabe zeigt die Wartemeldung' {
        $w = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw
        $w | Should -Match 'Invoke-WRetry -Run \$run'
        $w | Should -Match 'RETRY\|'
        $t = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $t | Should -Match 'wartet auf andere Installation \(Versuch'
    }
}

Describe 'G: Erkennung von Appx/MSIX-Paketen' {
    It 'Paketname trifft das Detect-Muster des Katalogs (Scope Appx), ohne das Paket nicht erkannt' {
        $cat = @([pscustomobject]@{ Id = 'App_Beispiel'; Name = 'Beispiel.App'; Detect = '^Beispiel$'; WingetId = 'Firma.Beispiel' })
        $sw = @([pscustomobject]@{ Name = 'Irgendwas'; Version = '1'; Scope = 'Computer' }, [pscustomobject]@{ Name = 'Beispiel'; Version = '2.0'; Scope = 'Appx' })
        @(Find-HMCatalogApps $sw $cat).Count | Should -Be 1
        @(Find-HMCatalogApps @($sw[0]) $cat).Count | Should -Be 0
    }
    It 'optionales Feld AppxName trifft nur Eintraege mit Scope Appx' {
        $cat = @([pscustomobject]@{ Id = 'App_B'; Name = 'B'; Detect = '^NieGefunden$'; AppxName = 'Firma.Beispiel*' })
        @(Find-HMCatalogApps @([pscustomobject]@{ Name = 'Firma.Beispiel.Desktop'; Version = '1'; Scope = 'Appx' }) $cat).Count | Should -Be 1
        @(Find-HMCatalogApps @([pscustomobject]@{ Name = 'Firma.Beispiel.Desktop'; Version = '1'; Scope = 'Computer' }) $cat).Count | Should -Be 0
    }
    It 'Get-HMRestoreAppGap: ein als MSIX installiertes Programm gilt als installiert' {
        $cat = @([pscustomobject]@{ Id = 'App_Beispiel'; Name = 'Beispiel.App'; Detect = '^Beispiel$' })
        $mods = @([pscustomobject]@{ Id = 'App_Beispiel'; Catalog = $true; AppId = 'App_Beispiel' })
        @(Get-HMRestoreAppGap -Modules $mods -Software @([pscustomobject]@{ Name = 'Beispiel'; Version = '1'; Scope = 'Appx' }) -Catalog $cat).Count | Should -Be 0
        @(Get-HMRestoreAppGap -Modules $mods -Software @() -Catalog $cat).Count | Should -Be 1
    }
    It 'Software-Skript: ohne Schalter nie Appx-Eintraege, mit Schalter ohne Fehler und nur Scope Appx fuer Pakete' {
        $plain = @(& $script:HMSoftwareScript '' $false)
        @($plain | Where-Object { $_.Scope -eq 'Appx' }).Count | Should -Be 0
        { $null = @(& $script:HMSoftwareScript '' $true) } | Should -Not -Throw
    }
    It 'kein echtes Detect-Muster des Katalogs trifft typische Windows-Bordpakete' {
        $j = Get-Content -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $inbox = 'Microsoft.WindowsStore', 'Microsoft.WindowsTerminal', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftEdge.Stable', 'Microsoft.Windows.Photos', 'Microsoft.WindowsCalculator',
            'Microsoft.WindowsNotepad', 'Microsoft.Paint', 'MSTeams', 'Microsoft.OutlookForWindows', 'Microsoft.Todos', 'Microsoft.Getstarted', 'Microsoft.ZuneMusic', 'Microsoft.GamingApp',
            'MicrosoftWindows.Client.WebExperience', 'Microsoft.YourPhone', 'Microsoft.BingWeather', 'Microsoft.PowerAutomateDesktop', 'Clipchamp.Clipchamp', 'Microsoft.WindowsAlarms',
            'Microsoft.MicrosoftStickyNotes', 'Microsoft.WindowsSoundRecorder', 'Microsoft.XboxIdentityProvider', 'Microsoft.Windows.DevHome', 'Microsoft.DesktopAppInstaller', 'Microsoft.Edge.GameAssist'
        $hits = New-Object System.Collections.Generic.List[string]
        foreach ($a in @($j.Apps)) {
            if (-not $a -or -not "$($a.Detect)") { continue }
            foreach ($n in $inbox) { try { if ($n -match "$($a.Detect)") { $hits.Add("$($a.Id) <- $n") } } catch { } }
        }
        ($hits -join '; ') | Should -Be ''
    }
}

Describe 'G: Meldung vor dem Restore - Fehler oder kein Paket im Katalog' {
    BeforeAll {
        $script:RmCat = @(
            [pscustomobject]@{ Id = 'App_Mit'; Name = 'Mit.Winget'; Detect = '^Mit$'; WingetId = 'Firma.Mit' }
            [pscustomobject]@{ Id = 'App_Ohne'; Name = 'Ohne.Paket'; Detect = '^Ohne$' }
            [pscustomobject]@{ Id = 'App_Nein'; Name = 'Nein.Gewaehlt'; Detect = '^Nein$'; WingetId = 'Firma.Nein' }
        )
        $script:RmMods = @('App_Mit', 'App_Ohne', 'App_Nein') | ForEach-Object { [pscustomobject]@{ Id = $_; Catalog = $true; AppId = $_ } }
    }
    It 'Get-HMRestoreAppGap liefert die Katalog-Id mit' {
        $g = @(Get-HMRestoreAppGap -Modules $script:RmMods -Software @() -Catalog $script:RmCat)
        $g.Count | Should -Be 3
        $g[0].AppId | Should -Be 'App_Mit'
    }
    It 'versucht und fehlt = Fehler, ohne WinGet-ID und Paket = kein Paket im Katalog, sonst nicht installiert' {
        $g = @(Get-HMRestoreAppGap -Modules $script:RmMods -Software @() -Catalog $script:RmCat)
        $w = Get-HMRestoreGapReasons -Gap $g -Catalog $script:RmCat -Packages @() -Attempted @('winget:Firma.Mit')
        ($w.Failed -join ',') | Should -Be 'Mit.Winget'
        ($w.NoPackage -join ',') | Should -Be 'Ohne.Paket'
        ($w.Other -join ',') | Should -Be 'Nein.Gewaehlt'
    }
    It 'ohne Installationsversuch landet ein Programm mit WinGet-ID nie unter Fehler' {
        $g = @(Get-HMRestoreAppGap -Modules $script:RmMods -Software @() -Catalog $script:RmCat)
        $w = Get-HMRestoreGapReasons -Gap $g -Catalog $script:RmCat -Packages @() -Attempted @()
        $w.Failed.Count | Should -Be 0
        $w.Other.Count | Should -Be 2
    }
    It 'die Wortlaute stehen in UI-Apps.ps1' {
        $u = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\UI-Apps.ps1') -Raw
        $u | Should -Match 'Programm konnte nicht installiert werden \(Fehler\)'
        $u | Should -Match 'Kein Paket im Katalog - bitte von Hand installieren'
    }
}

Describe 'C: Meldungstext bei gescheiterten Dateien beim Kopieren' {
    It 'Win32-Code und Pfad je Datei aus dem Robocopy-Protokoll (deutsch und englisch, je Datei nur einmal)' {
        $t = "2026/12/04 10:00:00 ERROR 5 (0x00000005) Copying File Q:\a\x1.db`r`n2026/12/04 10:00:02 FEHLER 5 (0x00000005) Datei wird kopiert Q:\a\x1.db`r`n2026/12/04 10:00:03 ERROR 32 (0x00000020) Copying File Q:\a\x2.db"
        $d = @(Get-HMRobocopyFailDetail $t)
        $d.Count | Should -Be 2
        ($d | Where-Object { $_.Path -eq 'Q:\a\x1.db' }).Code | Should -Be 5
        ($d | Where-Object { $_.Path -eq 'Q:\a\x2.db' }).Code | Should -Be 32
    }
    It 'Code 5, alle im selben Ordner: Zugriff verweigert mit Ordner und Zahl' {
        $rc = [pscustomobject]@{ FilesFailed = 29; FailDetail = @(1..29 | ForEach-Object { [pscustomobject]@{ Path = "Q:\Daten\Ordner\f$_.txt"; Code = 5 } }) }
        $t = Get-HMCopyFailText $rc
        $t | Should -Match 'Zugriff verweigert \(das Backup-Konto darf die Dateien nicht lesen - Rechte des Ordners pruefen oder als dieser Benutzer sichern\)'
        $t | Should -Match ([regex]::Escape('29 Dateien in Q:\Daten\Ordner'))
    }
    It 'Code 32 und 33: gesperrt (Programm schliessen); verschiedene Ordner: ohne Ordnernennung' {
        $rc = [pscustomobject]@{ FilesFailed = 2; FailDetail = @([pscustomobject]@{ Path = 'Q:\a\x.db'; Code = 32 }, [pscustomobject]@{ Path = 'Q:\b\y.db'; Code = 33 }) }
        (Get-HMCopyFailText $rc) | Should -Be 'gesperrt (Programm schliessen)'
    }
    It 'haeufigster Code entscheidet; unbekannter Code oder keine Details: der bisherige Text' {
        $rc = [pscustomobject]@{ FilesFailed = 3; FailDetail = @([pscustomobject]@{ Path = 'Q:\a\1'; Code = 5 }, [pscustomobject]@{ Path = 'Q:\b\2'; Code = 32 }, [pscustomobject]@{ Path = 'Q:\c\3'; Code = 32 }) }
        (Get-HMCopyFailText $rc) | Should -Be 'gesperrt (Programm schliessen)'
        (Get-HMCopyFailText ([pscustomobject]@{ FilesFailed = 1; FailDetail = @([pscustomobject]@{ Path = 'Q:\a\1'; Code = 123 }) })) | Should -Be 'gesperrt/keine Rechte'
        (Get-HMCopyFailText ([pscustomobject]@{ FilesFailed = 1; FailDetail = @() })) | Should -Be 'gesperrt/keine Rechte'
    }
    It 'echter Robocopy-Lauf mit exklusiv gehaltener Datei: Code 32 und Ordner im Ergebnis' {
        $s = New-RmDir 'rcs'; $d = New-RmDir 'rcd'
        $f = Join-Path $s 'gesperrt.db'; Set-Content -LiteralPath $f -Value 'x'
        $fs = [System.IO.File]::Open($f, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try { $rc = Invoke-HMRobocopy -Job (New-RmJob) -Source $s -Dest $d -Threads 1 } finally { $fs.Dispose() }
        $rc.FilesFailed | Should -BeGreaterThan 0
        @($rc.FailDetail).Count | Should -BeGreaterThan 0
        $t = Get-HMCopyFailText $rc
        $t | Should -Match 'gesperrt \(Programm schliessen\)'
        $t | Should -Match 'in '
    }
}

Describe 'H: HUMig-vorher gehoert nie zu Backup und Restore (Robocopy /XD bei jedem Lauf)' {
    It 'Invoke-HMRobocopy: HUMig-vorher wird auf jeder Ebene ausgelassen, eigene Ausschluesse bleiben wirksam, auch wenn HUMig-vorher schon in der Liste steht' {
        foreach ($xd in @(@(), @('HUMig-vorher\'), @('humig-VORHER'))) {
            $s = New-RmDir 'xs'; $d = New-RmDir 'xd'
            New-Item -ItemType Directory -Path (Join-Path $s 'HUMig-vorher'), (Join-Path $s 'sub\HUMig-vorher'), (Join-Path $s 'skip') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $s 'a.dat') -Value 'a'
            Set-Content -LiteralPath (Join-Path $s 'HUMig-vorher\alt.dat') -Value 'x'
            Set-Content -LiteralPath (Join-Path $s 'sub\HUMig-vorher\tief.dat') -Value 'x'
            Set-Content -LiteralPath (Join-Path $s 'sub\ok.dat') -Value 'ok'
            Set-Content -LiteralPath (Join-Path $s 'skip\s.dat') -Value 's'
            $rc = Invoke-HMRobocopy -Job (New-RmJob) -Source $s -Dest $d -XD (@($xd) + (Join-Path $s 'skip')) -Threads 1
            $rc.Level | Should -Not -Be 'Error'
            (Test-Path -LiteralPath (Join-Path $d 'a.dat')) | Should -BeTrue
            (Test-Path -LiteralPath (Join-Path $d 'sub\ok.dat')) | Should -BeTrue
            @(Get-ChildItem -LiteralPath $d -Recurse -Directory -Filter 'HUMig-vorher' -Force).Count | Should -Be 0
            (Test-Path -LiteralPath (Join-Path $d 'skip')) | Should -BeFalse
        }
    }
    It 'Restore eines Backups, das HUMig-vorher enthaelt (alter Stand): der Ordner wird nicht ueber die frische Sicherung kopiert' {
        $s = New-RmDir 'bk'; $d = New-RmDir 'zl'
        New-Item -ItemType Directory -Path (Join-Path $s 'HUMig-vorher') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $s 'a.dat') -Value 'ALT'; (Get-Item -LiteralPath (Join-Path $s 'a.dat')).LastWriteTime = [datetime]'2020-01-01 10:00:00'
        Set-Content -LiteralPath (Join-Path $s 'HUMig-vorher\a.dat') -Value 'ALTE-SICHERUNG-IM-BACKUP'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'NEU-am-Ziel'
        $it = [pscustomobject]@{ Name = 'QUICKACCESS'; Type = 'Folder'; Path = $d; IgnoreKeepNewer = $true }
        $r = Invoke-RmRestore $it $s $d $true
        $r.Status | Should -BeIn @('OK', 'Warning')
        $sd = @(Get-RmBeforeDirs $d); $sd.Count | Should -Be 1
        (Get-Content -LiteralPath (Join-Path $sd[0].FullName 'a.dat') -Raw).Trim() | Should -Be 'NEU-am-Ziel'
        (Test-Path -LiteralPath (Join-Path $d 'HUMig-vorher\a.dat')) | Should -BeFalse
        @(Get-ChildItem -LiteralPath $d -Recurse -File -Force | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match 'ALTE-SICHERUNG-IM-BACKUP' }).Count | Should -Be 0
    }
    It 'Find-HMDeletedInBackup: Dateien nur in HUMig-vorher des Backups gelten nicht als geloescht, echte Loeschungen weiterhin' {
        $b = New-RmDir 'fb'; $s = New-RmDir 'fs'
        New-Item -ItemType Directory -Path (Join-Path $b 'HUMig-vorher') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $b 'HUMig-vorher\x.dat') -Value 'x'
        Set-Content -LiteralPath (Join-Path $b 'a.dat') -Value 'a'; Set-Content -LiteralPath (Join-Path $s 'a.dat') -Value 'a'
        @((Find-HMDeletedInBackup -Backup $b -Source $s -Job $null).Paths).Count | Should -Be 0
        Set-Content -LiteralPath (Join-Path $b 'weg.dat') -Value 'w'
        $f = Find-HMDeletedInBackup -Backup $b -Source $s -Job $null
        @($f.Paths).Count | Should -Be 1
        "$(@($f.Paths)[0])" | Should -Match 'weg\.dat$'
    }
}

Describe 'H: Sicherung vor dem Ersetzen (Save-HMShellStateBefore): Unterordner je Lauf, atomar, die drei neuesten' {
    It 'ein Lauf: Unterordner mit Zeitnamen, Dateien darin, kein Hilfsordner (.tmp) und nichts flach in HUMig-vorher' {
        $d = New-RmDir 'sv'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'; Set-Content -LiteralPath (Join-Path $d 'b.dat') -Value 'B'
        $r = Save-HMShellStateBefore -Dst $d
        $r.Error | Should -Be ''; $r.Saved | Should -Be 2
        $r.Dir | Should -Match '\\HUMig-vorher\\\d{8}-\d{6}(-\d+)?$'
        (Get-Content -LiteralPath (Join-Path $r.Dir 'b.dat') -Raw).Trim() | Should -Be 'B'
        @(Get-ChildItem -LiteralPath (Join-Path $d 'HUMig-vorher') -Force | Where-Object { $_.Name -like '*.tmp' }).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath (Join-Path $d 'HUMig-vorher') -File -Force).Count | Should -Be 0
    }
    It 'Unterordner werden mitgesichert (Ordnerstruktur im Stand), HUMig-vorher auf keiner Ebene; Dateimuster beachtet' {
        $d = New-RmDir 'sn'
        New-Item -ItemType Directory -Path (Join-Path $d 'sub\tiefer'), (Join-Path $d 'HUMig-vorher\20200101-000000'), (Join-Path $d 'sub\HUMig-vorher') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'sub\tiefer\tief.dat') -Value 'x'; Set-Content -LiteralPath (Join-Path $d 'oben.dat') -Value 'o'
        Set-Content -LiteralPath (Join-Path $d 'HUMig-vorher\20200101-000000\alt.dat') -Value 'alt'
        Set-Content -LiteralPath (Join-Path $d 'sub\HUMig-vorher\x.dat') -Value 'nie'
        $r = Save-HMShellStateBefore -Dst $d
        $r.Error | Should -Be ''; $r.Saved | Should -Be 2
        (Get-Content -LiteralPath (Join-Path $r.Dir 'sub\tiefer\tief.dat') -Raw).Trim() | Should -Be 'x'
        (Get-Content -LiteralPath (Join-Path $r.Dir 'oben.dat') -Raw).Trim() | Should -Be 'o'
        @(Get-ChildItem -LiteralPath $r.Dir -Recurse -Force | Where-Object { $_.Name -in @('HUMig-vorher', 'alt.dat', 'x.dat') }).Count | Should -Be 0
        $d2 = New-RmDir 'sm'; Set-Content -LiteralPath (Join-Path $d2 'start2.bin') -Value 's'; Set-Content -LiteralPath (Join-Path $d2 'andere.txt') -Value 'a'
        $r2 = Save-HMShellStateBefore -Dst $d2 -Files @('start*.bin')
        @(Get-ChildItem -LiteralPath $r2.Dir -Force | ForEach-Object { $_.Name }) | Should -Be @('start2.bin')
    }
    It '-NoRecurse (Eintrag vom Typ Files): nur die Ebene des Ordners, keine Unterordner' {
        $d = New-RmDir 'sq'
        New-Item -ItemType Directory -Path (Join-Path $d 'sub') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'sub\tief.dat') -Value 'x'; Set-Content -LiteralPath (Join-Path $d 'oben.dat') -Value 'o'
        $r = Save-HMShellStateBefore -Dst $d -NoRecurse
        $r.Saved | Should -Be 1
        @(Get-ChildItem -LiteralPath $r.Dir -Force | ForEach-Object { $_.Name }) | Should -Be @('oben.dat')
    }
    It 'Junction im Unterordner wird weder betreten noch kopiert, das Ziel der Junction bleibt unberuehrt' {
        $d = New-RmDir 'sk'; $t = New-RmDir 'kt'
        Set-Content -LiteralPath (Join-Path $t 'fremd.dat') -Value 'FREMD'
        New-Item -ItemType Directory -Path (Join-Path $d 'sub') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'sub\a.dat') -Value 'A'
        $j = Join-Path $d 'sub\link'
        try { New-Item -ItemType Junction -Path $j -Target $t -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because "Junction nicht moeglich: $($_.Exception.Message)"; return }
        try {
            $r = Save-HMShellStateBefore -Dst $d
            $r.Error | Should -Be ''; $r.Saved | Should -Be 1
            (Test-Path -LiteralPath (Join-Path $r.Dir 'sub\a.dat')) | Should -BeTrue
            (Test-Path -LiteralPath (Join-Path $r.Dir 'sub\link')) | Should -BeFalse
            (Test-Path -LiteralPath (Join-Path $t 'fremd.dat')) | Should -BeTrue
        } finally { if (Test-Path -LiteralPath $j) { try { [System.IO.Directory]::Delete($j) } catch { } } }
    }
    It 'Aufraeumen entfernt auch Staende mit Unterordnern, nie durch eine Junction im Stand hindurch (ein solcher Stand bleibt liegen)' {
        $d = New-RmDir 'su'; $t = New-RmDir 'ut'
        Set-Content -LiteralPath (Join-Path $t 'fremd.dat') -Value 'FREMD'
        $bd = Join-Path $d 'HUMig-vorher'
        $alt1 = Join-Path $bd '20200101-000001'; $alt2 = Join-Path $bd '20200101-000002'
        New-Item -ItemType Directory -Path (Join-Path $alt1 'sub\tiefer'), (Join-Path $alt2 'sub') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $alt1 'sub\tiefer\x.dat') -Value 'x'; Set-Content -LiteralPath (Join-Path $alt1 'sub\y.dat') -Value 'y'
        (Get-Item -LiteralPath (Join-Path $alt1 'sub\y.dat')).IsReadOnly = $true
        Set-Content -LiteralPath (Join-Path $alt2 'sub\z.dat') -Value 'z'
        $j = Join-Path $alt2 'sub\link'
        try { New-Item -ItemType Junction -Path $j -Target $t -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because "Junction nicht moeglich: $($_.Exception.Message)"; return }
        try {
            Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'
            1..3 | ForEach-Object { $r = Save-HMShellStateBefore -Dst $d -Keep 1; $r.Error | Should -Be '' }
            (Test-Path -LiteralPath $alt1) | Should -BeFalse
            (Test-Path -LiteralPath (Join-Path $alt2 'sub\z.dat')) | Should -BeTrue
            (Test-Path -LiteralPath (Join-Path $t 'fremd.dat')) | Should -BeTrue
            (Remove-HMBeforeDir $alt2) | Should -BeFalse
            (Test-Path -LiteralPath (Join-Path $alt2 'sub\z.dat')) | Should -BeTrue
        } finally { if (Test-Path -LiteralPath $j) { try { [System.IO.Directory]::Delete($j) } catch { } } }
    }
    It 'HUMig-vorher ist eine Junction: Sicherung scheitert, es wird nichts entfernt (weder die Junction noch etwas dahinter)' {
        $d = New-RmDir 'sv2'; $t = New-RmDir 'vt'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'
        $bd = Join-Path $d 'HUMig-vorher'
        try { New-Item -ItemType Junction -Path $bd -Target $t -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because "Junction nicht moeglich: $($_.Exception.Message)"; return }
        try {
            $r = Save-HMShellStateBefore -Dst $d
            $r.Error | Should -Match 'Verknuepfung'; $r.Saved | Should -Be 0
            (Test-Path -LiteralPath $bd) | Should -BeTrue
            (Test-Path -LiteralPath $t) | Should -BeTrue
            @(Get-ChildItem -LiteralPath $t -Force).Count | Should -Be 0
        } finally { if (Test-Path -LiteralPath $bd) { try { [System.IO.Directory]::Delete($bd) } catch { } } }
    }
    It 'Verknuepfungen werden nicht gesichert und nie verfolgt (Junction im Ziel und als Staende-Name)' {
        $d = New-RmDir 'sj'; $t = New-RmDir 'jt'
        Set-Content -LiteralPath (Join-Path $t 'fremd.dat') -Value 'FREMD'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'
        $j1 = Join-Path $d 'link'
        try { New-Item -ItemType Junction -Path $j1 -Target $t -ErrorAction Stop | Out-Null } catch { Set-ItResult -Skipped -Because "Junction nicht moeglich: $($_.Exception.Message)"; return }
        $bd = Join-Path $d 'HUMig-vorher'; New-Item -ItemType Directory -Path $bd -Force | Out-Null
        $j2 = Join-Path $bd '20200101-000000'
        try {
            New-Item -ItemType Junction -Path $j2 -Target $t -ErrorAction Stop | Out-Null
            1..5 | ForEach-Object { $r = Save-HMShellStateBefore -Dst $d; $r.Error | Should -Be '' }
            @(Get-ChildItem -LiteralPath $r.Dir -Force | ForEach-Object { $_.Name }) | Should -Be @('a.dat')
            (Test-Path -LiteralPath (Join-Path $t 'fremd.dat')) | Should -BeTrue
        } finally {
            foreach ($j in @($j1, $j2)) { if (Test-Path -LiteralPath $j) { try { [System.IO.Directory]::Delete($j) } catch { } } }
        }
    }
    It 'nur die drei neuesten Staende bleiben, aeltere werden geloescht; fremde Ordner und ein alter flacher Stand bleiben liegen' {
        $d = New-RmDir 'sr'
        $bd = Join-Path $d 'HUMig-vorher'; New-Item -ItemType Directory -Path (Join-Path $bd 'Eigener Ordner') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bd 'a.dat') -Value 'FLACH-AUS-TESTSTAND'
        Set-Content -LiteralPath (Join-Path $bd 'Eigener Ordner\x.txt') -Value 'x'
        1..5 | ForEach-Object { Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value "LAUF$_"; $r = Save-HMShellStateBefore -Dst $d; $r.Error | Should -Be '' }
        $sd = @(Get-RmBeforeDirs $d); $sd.Count | Should -Be 3
        (@($sd | ForEach-Object { (Get-Content -LiteralPath (Join-Path $_.FullName 'a.dat') -Raw).Trim() }) -join ',') | Should -Be 'LAUF3,LAUF4,LAUF5'
        (Get-Content -LiteralPath (Join-Path $bd 'a.dat') -Raw).Trim() | Should -Be 'FLACH-AUS-TESTSTAND'
        (Test-Path -LiteralPath (Join-Path $bd 'Eigener Ordner\x.txt')) | Should -BeTrue
        $r.Removed | Should -Be 1
    }
    It 'Sicherung scheitert (Datei gesperrt): kein Hilfsordner, kein halber Stand, Fehler im Ergebnis' {
        $d = New-RmDir 'sf'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'; Set-Content -LiteralPath (Join-Path $d 'z.dat') -Value 'Z'
        $fs = [System.IO.File]::Open((Join-Path $d 'z.dat'), [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try { $r = Save-HMShellStateBefore -Dst $d } finally { $fs.Dispose() }
        $r.Error | Should -Not -BeNullOrEmpty
        $r.Saved | Should -Be 0
        (Test-Path -LiteralPath (Join-Path $d 'HUMig-vorher')) | Should -BeFalse
    }
    It 'bei gescheiterter Sicherung bleiben vorhandene Staende unberuehrt, ein liegengebliebener Hilfsordner wird beim naechsten Erfolg entfernt' {
        $d = New-RmDir 'sh'
        Set-Content -LiteralPath (Join-Path $d 'a.dat') -Value 'A'
        $r1 = Save-HMShellStateBefore -Dst $d
        $stale = Join-Path $d 'HUMig-vorher\20200101-000000.tmp'; New-Item -ItemType Directory -Path $stale -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $stale 'halb.dat') -Value 'h'
        Set-Content -LiteralPath (Join-Path $d 'z.dat') -Value 'Z'
        $fs = [System.IO.File]::Open((Join-Path $d 'z.dat'), [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try { $rf = Save-HMShellStateBefore -Dst $d } finally { $fs.Dispose() }
        $rf.Error | Should -Not -BeNullOrEmpty
        (Test-Path -LiteralPath $r1.Dir) | Should -BeTrue
        @(Get-RmBeforeDirs $d).Count | Should -Be 1
        $r3 = Save-HMShellStateBefore -Dst $d
        $r3.Error | Should -Be ''
        (Test-Path -LiteralPath $stale) | Should -BeFalse
        @(Get-RmBeforeDirs $d).Count | Should -Be 2
    }
    It 'Restore-HMFolderItem: scheitert die Sicherung, wird der Eintrag ganz ausgelassen (kein Robocopy-Lauf, auch nichts Neues kopiert), Warnung nennt das klar' {
        $s = New-RmDir 'rs'; $d = New-RmDir 'rd'
        foreach ($n in 'a.dat', 'z.dat') {
            Set-Content -LiteralPath (Join-Path $s $n) -Value "ALT-$n"; (Get-Item -LiteralPath (Join-Path $s $n)).LastWriteTime = [datetime]'2020-01-01 10:00:00'
            Set-Content -LiteralPath (Join-Path $d $n) -Value "NEU-$n"
        }
        $it = [pscustomobject]@{ Name = 'QUICKACCESS'; Type = 'Folder'; Path = $d; IgnoreKeepNewer = $true }
        $fs = [System.IO.File]::Open((Join-Path $d 'z.dat'), [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        Set-Content -LiteralPath (Join-Path $s 'nur-im-backup.dat') -Value 'N'
        try { $r = Invoke-RmRestore $it $s $d $false } finally { $fs.Dispose() }
        (Get-Content -LiteralPath (Join-Path $d 'a.dat') -Raw).Trim() | Should -Be 'NEU-a.dat'
        (Test-Path -LiteralPath (Join-Path $d 'nur-im-backup.dat')) | Should -BeFalse
        $r.Status | Should -Be 'Warning'
        $r.Msg | Should -Match 'nicht zurueckgespielt, weil die Sicherung der vorhandenen Dateien'
        $r.Msg | Should -Match 'nichts ueberschrieben'
        @(Get-RmBeforeDirs $d).Count | Should -Be 0
        # zweiter Lauf ohne Sperre: Sicherung gelingt, jetzt wird ersetzt
        $r2 = Invoke-RmRestore $it $s $d $false
        (Get-Content -LiteralPath (Join-Path $d 'a.dat') -Raw).Trim() | Should -Be 'ALT-a.dat'
        @(Get-RmBeforeDirs $d).Count | Should -Be 1
    }
    It 'Restore-HMFolderItem (Ordner mit Unterordner, Robocopy /E): die ersetzte Datei im Unterordner steht vorher im Stand' {
        $s = New-RmDir 'ru'; $d = New-RmDir 'rv'
        New-Item -ItemType Directory -Path (Join-Path $s 'sub'), (Join-Path $d 'sub') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $s 'sub\u.dat') -Value 'ALT-u'; (Get-Item -LiteralPath (Join-Path $s 'sub\u.dat')).LastWriteTime = [datetime]'2020-01-01 10:00:00'
        Set-Content -LiteralPath (Join-Path $d 'sub\u.dat') -Value 'NEU-u'
        $it = [pscustomobject]@{ Name = 'QUICKACCESS'; Type = 'Folder'; Path = $d; IgnoreKeepNewer = $true }
        $r = Invoke-RmRestore $it $s $d $true
        $r.Status | Should -BeIn @('OK', 'Warning')
        (Get-Content -LiteralPath (Join-Path $d 'sub\u.dat') -Raw).Trim() | Should -Be 'ALT-u'
        $sd = @(Get-RmBeforeDirs $d); $sd.Count | Should -Be 1
        (Get-Content -LiteralPath (Join-Path $sd[0].FullName 'sub\u.dat') -Raw).Trim() | Should -Be 'NEU-u'
    }
}

Describe 'H: Meldung "USMT nicht gefunden" nennt geprueften Ordner und was fehlt (Backup, Restore, Einstellungsfenster)' {
    BeforeEach {
        $script:SavePf = ${env:ProgramFiles(x86)}
        ${env:ProgramFiles(x86)} = (New-RmDir 'pf86')
        $script:Tr = New-RmDir 'tool'
    }
    AfterEach { ${env:ProgramFiles(x86)} = $script:SavePf }
    It 'Find-HMUsmt: ohne vollstaendigen Ordner steht in UsmtChecked jeder gepruefte Ort mit Grund, bei Erfolg ist die Liste leer' {
        $inc = New-RmUsmt (Join-Path $TestDrive 'pm\amd64') -Incomplete
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $inc }; ToolRoot = $script:Tr }
        (Find-HMUsmt $ctx) | Should -BeNullOrEmpty
        $ck = @($ctx.UsmtChecked)
        @($ck | Where-Object { $_ -like "$inc*unvollstaendig*SF*" }).Count | Should -Be 1
        @($ck | Where-Object { $_ -like '*BIN\USMT\amd64 (keine scanstate.exe)' }).Count | Should -Be 1
        $txt = Get-HMUsmtNotFoundText $ctx
        $txt | Should -Match '^Geprueft: '
        $txt | Should -Match ([regex]::Escape($inc))
        $good = New-RmUsmt (Join-Path $script:Tr 'BIN\USMT\amd64')
        $ctx2 = @{ Settings = [pscustomobject]@{ UsmtPath = '' }; ToolRoot = $script:Tr }
        (Find-HMUsmt $ctx2) | Should -Be $good
        @($ctx2.UsmtChecked).Count | Should -Be 0
        (Get-HMUsmtNotFoundText $ctx2) | Should -Be ''
        (Get-HMUsmtNotFoundText @{}) | Should -Be ''
    }
    It 'Backup-HMUsmt: Meldung nennt den unvollstaendigen Ordner und das Fehlende' {
        $inc = New-RmUsmt (Join-Path $TestDrive 'pb\amd64') -Incomplete
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $inc }; ToolRoot = $script:Tr }
        $r = Backup-HMUsmt $ctx (New-RmJob) ([pscustomobject]@{ Id = 'Usmt'; Name = 'Windows-Einstellungen' })
        $r.Status | Should -Be 'Error'
        $r.Msg | Should -Match '^USMT nicht gefunden'
        $r.Msg | Should -Match ([regex]::Escape($inc))
        $r.Msg | Should -Match 'SF\*\.DAT'
        $r.Msg | Should -Match 'ReplacementManifests'
    }
    It 'Restore-HMUsmt: Meldung nennt den unvollstaendigen Ordner und das Fehlende, ohne eingetragenen Pfad die Standardorte' {
        $inc = New-RmUsmt (Join-Path $TestDrive 'pr\amd64') -Incomplete
        $ctx = @{ Settings = [pscustomobject]@{ UsmtPath = $inc }; ToolRoot = $script:Tr; Backup = @{ Path = $TestDrive; Legacy = $false; Account = 'PC\anna' }; IsRemote = $false }
        $r = Restore-HMUsmt $ctx (New-RmJob)
        $r.Status | Should -Be 'Error'
        $r.Msg | Should -Match '^USMT nicht gefunden\. Geprueft: '
        $r.Msg | Should -Match ([regex]::Escape($inc))
        $r.Msg | Should -Match 'es fehlt: .*SF\*\.DAT'
        $ctx2 = @{ Settings = [pscustomobject]@{ UsmtPath = '' }; ToolRoot = $script:Tr; Backup = @{ Path = $TestDrive; Legacy = $false; Account = 'PC\anna' }; IsRemote = $false }
        (Restore-HMUsmt $ctx2 (New-RmJob)).Msg | Should -Match ([regex]::Escape((Join-Path $script:Tr 'BIN\USMT\amd64')))
    }
    It 'Einstellungsfenster: Get-HMUsmtLabel nennt geprueften Ordner und das Fehlende statt nur "nicht gefunden"' {
        $old = $script:AppRoot
        try {
            $script:AppRoot = $script:Tr
            New-RmUsmt (Join-Path $script:Tr 'BIN\USMT\amd64') -Incomplete | Out-Null
            $l = Get-HMUsmtLabel ''
            $l | Should -Match '^USMT nicht gefunden'
            $l | Should -Match 'Geprueft: '
            $l | Should -Match ([regex]::Escape((Join-Path $script:Tr 'BIN\USMT\amd64')))
            $l | Should -Match 'es fehlt: .*SF\*\.DAT'
            $inc = New-RmUsmt (Join-Path $TestDrive 'pl\amd64') -Incomplete
            $l2 = Get-HMUsmtLabel $inc
            $l2 | Should -Match '^ACHTUNG: USMT-Ordner unvollstaendig'
            $l2 | Should -Match 'Geprueft: '
            $l3 = Get-HMUsmtLabel (Join-Path $TestDrive 'gibtsnicht')
            $l3 | Should -Match 'existiert nicht'
            $l3 | Should -Match 'Geprueft: '
        } finally { $script:AppRoot = $old }
    }
}
