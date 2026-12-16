#Requires -Version 5.1
# Pester-Tests (Pester 5): Schutz vor Massenloeschung im fortlaufenden Backup - ersetzte Versionsordner eines Programms
# (z.B. Browser-Erweiterung nach einem Update) zaehlen nicht als Massenloeschung, aber nur bei Eintraegen mit Kennzeichen
# (Chromium-Profil oder "VersionDirs") und nur, wenn die neue Version an der Quelle sicher gelesen wurde.
# Die ECHTEN Funktionen kommen aus Migration-Engine.ps1, verglichen wird mit dem echten Robocopy. Ohne feste Laufwerke ($TestDrive), ohne Netz.

BeforeAll {
    $script:Root = $(if ($env:HMWK_ROOT) { $env:HMWK_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    function New-VdDir([string]$Name) { $d = Join-Path $TestDrive ($Name + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
    function New-VdFile([string]$Path) {
        $d = Split-Path $Path -Parent; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        [System.IO.File]::WriteAllText($Path, 'x')
    }
    # Quelle und Backup wie ein Browser-Profil nach einem Erweiterungs-Update: an der Quelle 10 Dateien (neue Version),
    # im Backup zusaetzlich die alte Version mit $Old Dateien
    function New-VdCase([string]$OldName = '1.0_0', [string]$NewName = '1.1_0', [int]$Old = 100, [int]$Keep = 10) {
        $src = New-VdDir 'Quelle'; $bk = New-VdDir 'BACKUPS'; $dst = Join-Path $bk 'Chrome\CHROME'
        1..$Keep | ForEach-Object { New-VdFile "$src\User Data\Default\Extensions\abc\$NewName\f$_.js"; New-VdFile "$dst\User Data\Default\Extensions\abc\$NewName\f$_.js" }
        1..$Old | ForEach-Object { New-VdFile "$dst\User Data\Default\Extensions\abc\$OldName\sub\f$_.js" }
        return [pscustomobject]@{ Src = $src; Bk = $bk; Dst = $dst; Total = $Keep }
    }
}

Describe 'Kennzeichen am Eintrag' {
    It 'Chromium-Profile und VersionDirs ja, alles andere nein' {
        Test-HMVersionDirsItem ([pscustomobject]@{ Name = 'CHROME'; Path = '{LOCALAPPDATA}\Google\Chrome'; Chromium = 'User Data' }) | Should -BeTrue
        Test-HMVersionDirsItem @{ Name = 'EDGE'; Chromium = 'User Data' } | Should -BeTrue
        Test-HMVersionDirsItem ([pscustomobject]@{ Name = 'APP'; VersionDirs = $true }) | Should -BeTrue
        Test-HMVersionDirsItem @{ Name = 'APP'; VersionDirs = $true } | Should -BeTrue
        Test-HMVersionDirsItem ([pscustomobject]@{ Name = 'APP'; VersionDirs = $false }) | Should -BeFalse
        Test-HMVersionDirsItem ([pscustomobject]@{ Name = 'USER'; Path = '{USERPROFILE}' }) | Should -BeFalse
        Test-HMVersionDirsItem @{ Name = 'DATA_C' } | Should -BeFalse
        Test-HMVersionDirsItem $null | Should -BeFalse
    }
    It 'Katalog: Chrome- und Edge-Profil haben das Kennzeichen, Benutzerprofil und Systemlaufwerk nicht' {
        $j = Get-Content -LiteralPath (Join-Path $script:Root 'Config\modules.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $items = @{}
        foreach ($m in @($j.Modules)) { foreach ($i in @($m.Items)) { $items["$($m.Id)|$($i.Name)"] = $i } }
        Test-HMVersionDirsItem $items['Chrome|CHROME'] | Should -BeTrue
        @($items.Keys | Where-Object { $_ -like 'Edge|*' } | Where-Object { Test-HMVersionDirsItem $items[$_] }).Count | Should -BeGreaterThan 0
        $keys = @($items.Keys | Where-Object { $_ -like 'Profile|*' -or $_ -like 'DataC|*' -or $_ -like 'ExtraFolders|*' })
        $keys.Count | Should -BeGreaterThan 1
        foreach ($k in $keys) { Test-HMVersionDirsItem $items[$k] | Should -BeFalse }
    }
    It 'Programm-Katalog: Brave und Vivaldi haben das Kennzeichen' {
        $j = Get-Content -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($id in 'App_Brave', 'App_Vivaldi') {
            $a = @($j.Apps | Where-Object { $_.Id -eq $id })[0]
            $a | Should -Not -BeNullOrEmpty
            @($a.Items | Where-Object { Test-HMVersionDirsItem $_ }).Count | Should -BeGreaterThan 0
        }
    }
    It 'Versionsnamen' {
        foreach ($n in '6.11.19_0', '10988', '145.0.7584.0', '1.20260810.11', '5.6.3.12_0') { $n | Should -Match $script:HMVersionDirRx }
        foreach ($n in 'Unindexed Rules', 'ProjektA', '2026-12-14', 'v1.2', '1.2-beta', '', '_0', ([string][char]0x0661 + '.' + [string][char]0x0662)) { $n | Should -Not -Match $script:HMVersionDirRx }
    }
}

Describe 'Ersetzte Versionsordner und Massenloeschung' {
    It 'mit Kennzeichen: alte Version kein Alarm, wird beiseitegelegt und gezaehlt' {
        $c = New-VdCase
        $ctx = @{ BackupPath = $c.Bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles $c.Total -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Error | Should -BeNullOrEmpty
        $r.Mass | Should -BeFalse
        $r.Replaced | Should -Be 100
        $r.Moved | Should -Be 100
        $r.MovedReplaced | Should -Be 100
        Test-Path -LiteralPath "$($c.Dst)\User Data\Default\Extensions\abc\1.0_0" | Should -BeFalse
        Test-Path -LiteralPath "$($ctx.DeletedDir)\Chrome\CHROME\User Data\Default\Extensions\abc\1.0_0\sub\f1.js" | Should -BeTrue
        @(Get-ChildItem -LiteralPath "$($c.Dst)\User Data\Default\Extensions\abc\1.1_0" -File).Count | Should -Be 10
    }
    It 'ohne Kennzeichen: Alarm wie bisher, nichts verschoben' {
        $c = New-VdCase
        $ctx = @{ BackupPath = $c.Bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles $c.Total -MassPercent 20 -MassMin 50
        $r.Mass | Should -BeTrue
        $r.Replaced | Should -Be 0
        $r.Moved | Should -Be 0
        Test-Path -LiteralPath (Join-Path $c.Bk '_GELOESCHT') | Should -BeFalse
    }
    It 'kein Versionsname (Projektordner): Alarm' {
        $c = New-VdCase -OldName 'ProjektA' -NewName 'ProjektB'
        $r = Move-HMDeletedFromBackup -Ctx @{ BackupPath = $c.Bk } -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles $c.Total -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Mass | Should -BeTrue
        $r.Replaced | Should -Be 0
        $r.Moved | Should -Be 0
    }
    It 'Jahresordner unter einem Ordner ohne zweiten Versionsordner an der Quelle: Alarm' {
        # an der Quelle gibt es neben der fehlenden Version nur einen Ordner ohne Versionsnamen
        $c = New-VdCase -OldName '2024' -NewName 'Urlaub'
        $r = Move-HMDeletedFromBackup -Ctx @{ BackupPath = $c.Bk } -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles $c.Total -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Mass | Should -BeTrue
        $r.Moved | Should -Be 0
    }
    It 'beide Versionen an der Quelle weg (Erweiterung entfernt): Alarm' {
        $c = New-VdCase
        Remove-Item -LiteralPath "$($c.Src)\User Data\Default\Extensions\abc" -Recurse -Force
        New-VdFile "$($c.Src)\User Data\Default\Preferences"
        $r = Move-HMDeletedFromBackup -Ctx @{ BackupPath = $c.Bk } -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles 1 -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Mass | Should -BeTrue
        $r.Replaced | Should -Be 0
        $r.Moved | Should -Be 0
    }
    It 'Versionsordner plus echte Massenloeschung daneben: Alarm, nichts verschoben, Ersetzte nicht mitgezaehlt' {
        $c = New-VdCase
        1..30 | ForEach-Object { New-VdFile "$($c.Src)\User Data\Default\Dokument$_.txt"; New-VdFile "$($c.Dst)\User Data\Default\Dokument$_.txt" }
        1..80 | ForEach-Object { New-VdFile "$($c.Dst)\User Data\Default\Weg$_.txt" }
        $ctx = @{ BackupPath = $c.Bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles 40 -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Mass | Should -BeTrue
        $r.Count | Should -Be 80
        $r.Replaced | Should -Be 100
        $r.Moved | Should -Be 0
        Test-Path -LiteralPath (Join-Path $c.Bk '_GELOESCHT') | Should -BeFalse
        Test-Path -LiteralPath "$($c.Dst)\User Data\Default\Extensions\abc\1.0_0\sub\f1.js" | Should -BeTrue
    }
    It 'unter der Schwelle: nur die ersetzten Dateien werden als ersetzt gezaehlt, der Rest normal beiseitegelegt' {
        $c = New-VdCase
        1..3 | ForEach-Object { New-VdFile "$($c.Dst)\User Data\Default\Weg$_.txt" }
        $r = Move-HMDeletedFromBackup -Ctx @{ BackupPath = $c.Bk } -Job $null -Src $c.Src -Dst $c.Dst -TotalFiles $c.Total -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Mass | Should -BeFalse
        $r.Moved | Should -Be 103
        $r.MovedReplaced | Should -Be 100
    }
    It 'Quelle nicht erreichbar: keine Ausnahme, nichts verschoben' {
        $c = New-VdCase
        $r = Move-HMDeletedFromBackup -Ctx @{ BackupPath = $c.Bk } -Job $null -Src (Join-Path $TestDrive 'gibtsnicht') -Dst $c.Dst -TotalFiles 0 -MassPercent 20 -MassMin 50 -VersionDirs
        $r.Moved | Should -Be 0
        $r.Replaced | Should -Be 0
        Test-Path -LiteralPath "$($c.Dst)\User Data\Default\Extensions\abc\1.0_0\sub\f1.js" | Should -BeTrue
    }
    It 'SubDirs: null bei nicht lesbarem Ordner, sonst nur die Unterordner' {
        Initialize-HMFsMove
        [HMFs.Mover]::SubDirs((Join-Path $TestDrive 'gibtsnicht')) | Should -BeNullOrEmpty
        $d = New-VdDir 'Sub'; New-Item -ItemType Directory -Path "$d\1.0_0", "$d\2.0_0" -Force | Out-Null; New-VdFile "$d\datei.txt"
        @([HMFs.Mover]::SubDirs($d) | Sort-Object) -join ',' | Should -Be '1.0_0,2.0_0'
    }
    It 'Get-HMReplacedVersionPaths: nur Pfade unter dem Backup-Ordner, Versionsordner tiefer als der oberste fehlende zaehlt nicht' {
        $src = New-VdDir 'Q'; $dst = New-VdDir 'B'
        New-VdFile "$src\Ext\abc\2.0_0\a.js"
        New-VdFile "$dst\Ext\abc\1.0_0\a.js"                 # ersetzt
        New-VdFile "$dst\Weg\3.0\a.js"                       # oberster fehlender Ordner "Weg" hat keinen Versionsnamen
        $set = Get-HMReplacedVersionPaths -Src $src -Dst $dst -Paths @("$dst\Ext\abc\1.0_0\a.js", "$dst\Weg\3.0\a.js", "C:\woanders\x.js")
        $set.Count | Should -Be 1
        $set.Contains("$dst\Ext\abc\1.0_0\a.js") | Should -BeTrue
    }
}

Describe 'Fortlaufendes Backup ueber Backup-HMFolderItem (echtes Robocopy)' {
    BeforeAll {
        function New-VdJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
        function New-VdCtx([string]$Bk) { @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = $Bk; ListOnly = $false; Threads = 2; Settings = @{} } }
        # erster Lauf mit alter Version, dann an der Quelle Update auf die neue Version, zweiter (fortlaufender) Lauf
        function Invoke-VdTwoRuns($Mod, $Item, [string]$Src, [string]$Bk) {
            1..10 | ForEach-Object { New-VdFile "$Src\Default\Preferences$_" }
            1..100 | ForEach-Object { New-VdFile "$Src\Default\Extensions\abc\1.0_0\f$_.js" }
            $r1 = Backup-HMFolderItem (New-VdCtx $Bk) (New-VdJob) $Mod $Item @{}
            $r1.Status | Should -Be 'OK'
            Remove-Item -LiteralPath "$Src\Default\Extensions\abc\1.0_0" -Recurse -Force
            1..10 | ForEach-Object { New-VdFile "$Src\Default\Extensions\abc\1.1_0\f$_.js" }
            $ctx = New-VdCtx $Bk
            $r2 = Backup-HMFolderItem $ctx (New-VdJob) $Mod $Item @{}
            return [pscustomobject]@{ R = $r2; Ctx = $ctx }
        }
    }
    BeforeEach { Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } } }
    It 'Chromium-Eintrag: Erweiterungs-Update ist keine Massenloeschung, Meldung nennt die alten Versionsordner' {
        $src = New-VdDir 'chq'; $bk = New-VdDir 'chbk'
        $mod = [pscustomobject]@{ Id = 'Chrome'; Name = 'Chrome-Profil' }
        $it = [pscustomobject]@{ Name = 'CHROME'; Type = 'Folder'; Path = $src; Chromium = 'User Data' }
        $x = Invoke-VdTwoRuns $mod $it $src $bk
        $x.R.Status | Should -Be 'OK'
        $x.R.Msg | Should -Not -MatchExactly 'ACHTUNG MASSENLOESCHUNG'
        $x.R.Msg | Should -Match '100 an der Quelle geloeschte Datei\(en\) beiseitegelegt'
        $x.R.Msg | Should -Match 'davon 100 aus alten Versionsordnern'
        @($x.Ctx.MassAlerts | Where-Object { $_ }).Count | Should -Be 0
        $dst = Get-HMItemTargetPath $bk $mod $it
        Test-Path -LiteralPath "$dst\Default\Extensions\abc\1.0_0" | Should -BeFalse
        @(Get-ChildItem -LiteralPath "$dst\Default\Extensions\abc\1.1_0" -File).Count | Should -Be 10
    }
    It 'Eintrag ohne Kennzeichen (Benutzerdateien): gleicher Fall bleibt Massenloeschung' {
        $src = New-VdDir 'usq'; $bk = New-VdDir 'usbk'
        $mod = [pscustomobject]@{ Id = 'Profile'; Name = 'Benutzerprofil' }
        $it = [pscustomobject]@{ Name = 'USER'; Type = 'Folder'; Path = $src }
        $x = Invoke-VdTwoRuns $mod $it $src $bk
        $x.R.Status | Should -Be 'Warning'
        $x.R.Msg | Should -MatchExactly 'ACHTUNG MASSENLOESCHUNG'
        $x.R.Msg | Should -Not -Match 'Versionsordner'
        @($x.Ctx.MassAlerts | Where-Object { $_ }).Count | Should -Be 1
        $dst = Get-HMItemTargetPath $bk $mod $it
        @(Get-ChildItem -LiteralPath "$dst\Default\Extensions\abc\1.0_0" -File).Count | Should -Be 100
    }
}
