#Requires -Version 5.1
# Pester-Tests (Pester 5): Kopie einer Laufwerkswurzel im Backup (Zielordner bleibt sichtbar) und Groesse eines ergaenzten Backups
# (zaehlt, was wirklich im Backup-Ordner liegt, nicht die absichtlich ausgelassenen Dateien).
# Die ECHTEN Funktionen kommen aus Migration-Engine.ps1, kopiert wird mit dem echten Robocopy. Ohne feste Laufwerke ($TestDrive), ohne Netz.

BeforeAll {
    $script:Root = $(if ($env:HMWK_ROOT) { $env:HMWK_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    function New-WkDir([string]$Name) { $d = Join-Path $TestDrive ($Name + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
    function New-WkJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
    function New-WkCtx([string]$Bk) { @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = $Bk; ListOnly = $false; Threads = 2; Settings = @{} } }
    function Set-WkFile([string]$Path, [int]$Size, [switch]$Hidden) {
        [System.IO.File]::WriteAllBytes($Path, (New-Object byte[] $Size))
        if ($Hidden) { [System.IO.File]::SetAttributes($Path, ([System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) }
    }
    function Test-WkHidden([string]$Dir) {
        $a = [int][System.IO.File]::GetAttributes($Dir)
        return (($a -band ([int][System.IO.FileAttributes]::Hidden -bor [int][System.IO.FileAttributes]::System)) -ne 0)
    }
    $script:WkMod = [pscustomobject]@{ Id = 'DataC'; Name = 'Daten auf Systemlaufwerk' }
}

Describe 'Wurzel-Kopie: Zielordner bleibt sichtbar' {
    It 'Test-HMRootPath erkennt Laufwerks- und Freigabewurzeln, sonst nichts' {
        Test-HMRootPath 'C:\' | Should -BeTrue
        Test-HMRootPath 'd:' | Should -BeTrue
        Test-HMRootPath '\\pc\C$' | Should -BeTrue
        Test-HMRootPath '\\pc\C$\' | Should -BeTrue
        Test-HMRootPath 'C:\Daten' | Should -BeFalse
        Test-HMRootPath '\\pc\C$\Daten' | Should -BeFalse
        Test-HMRootPath '\\pc' | Should -BeFalse
        Test-HMRootPath '' | Should -BeFalse
    }
    It 'Reset-HMRootCopyAttributes nimmt Versteckt und System nur am Ordner weg, andere Attribute und der Inhalt bleiben' {
        $d = New-WkDir 'attr'
        $f = Join-Path $d 'innen.sys'; Set-WkFile $f 10 -Hidden
        [System.IO.File]::SetAttributes($d, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System -bor [System.IO.FileAttributes]::NotContentIndexed))
        Test-WkHidden $d | Should -BeTrue
        Reset-HMRootCopyAttributes $d | Should -BeTrue
        Test-WkHidden $d | Should -BeFalse
        (([int][System.IO.File]::GetAttributes($d)) -band [int][System.IO.FileAttributes]::NotContentIndexed) | Should -Not -Be 0
        Test-WkHidden $f | Should -BeTrue
        # zweiter Aufruf: nichts mehr zu tun
        Reset-HMRootCopyAttributes $d | Should -BeFalse
    }
    It 'Reset-HMRootCopyAttributes: fehlender Ordner wirft nicht und meldet keine Aenderung' {
        Reset-HMRootCopyAttributes (Join-Path $TestDrive 'gibt-es-nicht') | Should -BeFalse
    }
    # Robocopy uebertraegt die Attribute des Quellordners auf den Zielordner. Eine Laufwerkswurzel ist versteckt und Systemordner -
    # nachgestellt mit einem Quellordner, der diese Attribute traegt (eine echte Wurzel gibt es im Test nicht).
    It 'Backup einer Wurzel: Robocopy versteckt den Zielordner, nach dem Lauf ist er wieder sichtbar (neues Backup)' {
        $src = New-WkDir 'wsrc0'; Set-WkFile (Join-Path $src 'a.txt') 100
        [System.IO.File]::SetAttributes($src, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        $bk = New-WkDir 'wbk0'
        $it = [pscustomobject]@{ Name = 'DATA_C'; Type = 'Folder'; Path = $src }
        $dst = Get-HMItemTargetPath $bk $script:WkMod $it
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        Mock Test-HMRootPath { $true }
        $r = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r.Status | Should -Be 'OK'
        Test-WkHidden $dst | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $dst 'a.txt') | Should -BeTrue
    }
    It 'Backup einer Wurzel: ein versteckter Zielordner (auch aus einem aelteren Backup) ist nach dem Lauf sichtbar' {
        $src = New-WkDir 'wsrc'; Set-WkFile (Join-Path $src 'a.txt') 100
        [System.IO.File]::SetAttributes($src, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        $bk = New-WkDir 'wbk'
        $it = [pscustomobject]@{ Name = 'DATA_C'; Type = 'Folder'; Path = $src }
        $dst = Get-HMItemTargetPath $bk $script:WkMod $it
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        [System.IO.File]::SetAttributes($dst, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        Mock Test-HMRootPath { $true }
        $r = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r.Status | Should -Be 'OK'
        Test-WkHidden $dst | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $dst 'a.txt') | Should -BeTrue
    }
    It 'Quelle ist keine Wurzel: ein bewusst versteckter Quellordner bleibt auch im Backup versteckt (kein Eingriff)' {
        $src = New-WkDir 'nsrc'; Set-WkFile (Join-Path $src 'a.txt') 100
        [System.IO.File]::SetAttributes($src, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        $bk = New-WkDir 'nbk'
        $it = [pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }
        $dst = Get-HMItemTargetPath $bk $script:WkMod $it
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        $null = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        Test-WkHidden $dst | Should -BeTrue
    }

    It 'Nur messen (ListOnly): am Zielordner wird nichts geaendert' {
        $src = New-WkDir 'lsrc'; Set-WkFile (Join-Path $src 'a.txt') 100
        $bk = New-WkDir 'lbk'
        $it = [pscustomobject]@{ Name = 'DATA_C'; Type = 'Folder'; Path = $src }
        $dst = Get-HMItemTargetPath $bk $script:WkMod $it
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        [System.IO.File]::SetAttributes($dst, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        Mock Test-HMRootPath { $true }
        $ctx = New-WkCtx $bk; $ctx.ListOnly = $true
        $null = Backup-HMFolderItem $ctx (New-WkJob) $script:WkMod $it @{}
        Test-WkHidden $dst | Should -BeTrue
    }
}

Describe 'Restore auf eine Wurzel: Attribute des Laufwerks bleiben' {
    It 'Get-HMRootTargetAttributes: nur bei einer Wurzel, sonst $null' {
        Get-HMRootTargetAttributes (New-WkDir 'keinewurzel') | Should -BeNullOrEmpty
        $sys = "$env:SystemDrive\"
        Get-HMRootTargetAttributes $sys | Should -Be ([int][System.IO.File]::GetAttributes($sys))
    }
    It 'Restore-HMRootTargetAttributes: ohne gemerkten Stand wird nichts angefasst' {
        $d = New-WkDir 'ohne'
        Restore-HMRootTargetAttributes $d $null | Should -BeFalse
    }
    It 'Robocopy nimmt dem Ziel Versteckt/System, danach sind sie wieder da (und umgekehrt)' {
        # Ziel wie eine Laufwerkswurzel: versteckt und Systemordner; Quelle (Backup-Ordner) normal
        $src = New-WkDir 'rsrc'; Set-WkFile (Join-Path $src 'a.txt') 100
        $dst = New-WkDir 'rdst'
        [System.IO.File]::SetAttributes($dst, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        Mock Test-HMRootPath { $true }
        $before = Get-HMRootTargetAttributes $dst
        $null = Invoke-HMRobocopy -Job (New-WkJob) -Source $src -Dest $dst -Threads 2
        Test-WkHidden $dst | Should -BeFalse          # das ist der Eingriff von Robocopy
        Restore-HMRootTargetAttributes $dst $before | Should -BeTrue
        Test-WkHidden $dst | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $dst 'a.txt') | Should -BeTrue
        Restore-HMRootTargetAttributes $dst $before | Should -BeFalse
        # umgekehrt: versteckte Quelle (altes Backup), sichtbares Ziel bleibt sichtbar
        $src2 = New-WkDir 'rsrc2'; Set-WkFile (Join-Path $src2 'b.txt') 100
        [System.IO.File]::SetAttributes($src2, ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System))
        $dst2 = New-WkDir 'rdst2'
        $before2 = Get-HMRootTargetAttributes $dst2
        $null = Invoke-HMRobocopy -Job (New-WkJob) -Source $src2 -Dest $dst2 -Threads 2
        Test-WkHidden $dst2 | Should -BeTrue
        Restore-HMRootTargetAttributes $dst2 $before2 | Should -BeTrue
        Test-WkHidden $dst2 | Should -BeFalse
    }
    It 'der Restore-Aufruf von Robocopy ist von Merken und Zuruecksetzen umschlossen' {
        $txt = [System.IO.File]::ReadAllText((Join-Path $script:Root 'Functions\Migration-Engine.ps1'))
        $txt | Should -Match '(?s)\$rootAttr = Get-HMRootTargetAttributes \$dst[^\r\n]*\r?\n\s*\$rc = Invoke-HMRobocopy -Job \$Job -Source \$src -Dest \$dst -Files \$files[^\r\n]*\r?\n\s*if \(Restore-HMRootTargetAttributes \$dst \$rootAttr\)'
    }
}

Describe 'Groesse eines ergaenzten Backups' {
    It 'nach Abbrechen wird nicht mehr gezaehlt, die Meldung hat trotzdem keinen Platzhalter' {
        $src = New-WkDir 'csrc'; Set-WkFile (Join-Path $src 'a.txt') 1000
        $bk = New-WkDir 'cbk'
        $it = [pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        $null = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        Mock Get-HMBackupDirContent { throw 'darf nicht laufen' }
        Mock Invoke-HMRobocopyBackup { [pscustomobject]@{ ExitCode = 0; Level = 'Cancel'; FilesTotal = 1; FilesCopied = 0; FilesSkipped = 1; FilesFailed = 0; BytesTotal = 1000; BytesCopied = 0; BytesSkipped = 1000; FilesExtra = 0; DirsExtra = 0; HaveDirs = $true; Args = ''; FailedFiles = @(); ErrorCodes = @(); FailDetail = @() } }
        $r = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r.Status | Should -Be 'Cancel'
        $r.Msg | Should -Match '^1 Dateien, '
        $r.Msg | Should -Not -Match 'HMGROESSE'
    }
    It 'Get-HMBackupDirContent zaehlt Dateien und Bytes, laesst SkipDirs aus und kennt NoRecurse' {
        $d = New-WkDir 'cnt'
        Set-WkFile (Join-Path $d 'a.bin') 1000
        New-Item -ItemType Directory -Path (Join-Path $d 'u\v') -Force | Out-Null
        Set-WkFile (Join-Path $d 'u\b.bin') 200 -Hidden
        Set-WkFile (Join-Path $d 'u\v\c.bin') 30
        New-Item -ItemType Directory -Path (Join-Path $d 'cloud') -Force | Out-Null
        Set-WkFile (Join-Path $d 'cloud\d.bin') 5000
        $r = Get-HMBackupDirContent -Path $d
        $r.Ok | Should -BeTrue; $r.Files | Should -Be 4; $r.Bytes | Should -Be 6230
        $r = Get-HMBackupDirContent -Path $d -SkipDirs @((Join-Path $d 'cloud'))
        $r.Files | Should -Be 3; $r.Bytes | Should -Be 1230
        $r = Get-HMBackupDirContent -Path $d -NoRecurse
        $r.Files | Should -Be 1; $r.Bytes | Should -Be 1000
    }
    It 'Get-HMBackupDirContent: fehlender Ordner ist nicht belastbar (Ok = false)' {
        (Get-HMBackupDirContent -Path (Join-Path $TestDrive 'fehlt')).Ok | Should -BeFalse
    }
    It 'Get-HMBackupDirContent zaehlt auch unter sehr langen Pfaden' {
        $d = New-WkDir 'lang'
        $deep = '\\?\' + $d
        foreach ($i in 1..6) { $deep = $deep + '\' + ('x' * 50) }
        [void][System.IO.Directory]::CreateDirectory($deep)
        [System.IO.File]::WriteAllBytes(($deep + '\tief.bin'), (New-Object byte[] 77))
        $r = Get-HMBackupDirContent -Path $d
        # selbst wegraeumen: das Aufraeumen von Pester kommt unter Windows PowerShell 5.1 mit so langen Pfaden nicht zurecht
        [System.IO.Directory]::Delete(('\\?\' + $d), $true)
        $r.Ok | Should -BeTrue; $r.Files | Should -Be 1; $r.Bytes | Should -Be 77
    }
    It 'erster und zweiter Lauf melden dieselbe Groesse: ausgelassene versteckte Dateien zaehlen nie mit' {
        $src = New-WkDir 'gsrc'
        Set-WkFile (Join-Path $src 'a.txt') 1000
        Set-WkFile (Join-Path $src 'b.txt') 500
        Set-WkFile (Join-Path $src 'pagefile.sys') 900000 -Hidden
        $bk = New-WkDir 'gbk'
        $it = [pscustomobject]@{ Name = 'DATA_C'; Type = 'Folder'; Path = $src; NoHidden = $true }
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        $r1 = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r1.Status | Should -Be 'OK'
        $r1.Bytes | Should -Be 1500
        $r1.Msg | Should -Match '^2 Dateien, '
        # zweiter Lauf auf dasselbe Backup (ergaenzen), eine Datei geaendert
        Set-WkFile (Join-Path $src 'b.txt') 700
        $r2 = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r2.Status | Should -Be 'OK'
        $r2.Bytes | Should -Be 1700
        $r2.Msg | Should -Match '^2 Dateien, '
        $r2.Msg | Should -Match 'neu/geaendert kopiert'
        $r2.Msg | Should -Not -Match 'HMGROESSE'
        $r2.Msg | Should -Not -Match ([string][char]1)
    }
    It 'laesst sich der Backup-Ordner nicht zaehlen, bleibt die bisherige Angabe und kein Platzhalter in der Meldung' {
        $src = New-WkDir 'fsrc'; Set-WkFile (Join-Path $src 'a.txt') 1000
        $bk = New-WkDir 'fbk'
        $it = [pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        $null = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        Mock Get-HMBackupDirContent { [pscustomobject]@{ Ok = $false; Files = 0; Bytes = [long]0 } }
        $r = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        $r.Bytes | Should -Be 1000
        $r.Msg | Should -Match '^1 Dateien, '
        $r.Msg | Should -Not -Match 'HMGROESSE'
    }
    It 'Dateien, die beim Ergaenzen beiseitegelegt werden, zaehlen nicht mehr zur Groesse' {
        $src = New-WkDir 'dsrc'
        Set-WkFile (Join-Path $src 'bleibt.txt') 1000
        Set-WkFile (Join-Path $src 'weg.txt') 400
        $bk = New-WkDir 'dbk'
        $it = [pscustomobject]@{ Name = 'D1'; Type = 'Folder'; Path = $src }
        Mock Invoke-HMTarget { [pscustomobject]@{ Dirs = @(); Timeout = $false } }
        $null = Backup-HMFolderItem (New-WkCtx $bk) (New-WkJob) $script:WkMod $it @{}
        Remove-Item -LiteralPath (Join-Path $src 'weg.txt') -Force
        $ctx = New-WkCtx $bk; $ctx.DeletedDir = Join-Path $bk '_GELOESCHT\2026-01-01_0000'
        $r = Backup-HMFolderItem $ctx (New-WkJob) $script:WkMod $it @{}
        $r.Msg | Should -Match 'beiseitegelegt'
        $r.Bytes | Should -Be 1000
        $r.Msg | Should -Match '^1 Dateien, '
    }
}
