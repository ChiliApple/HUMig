#Requires -Version 5.1
# Pester-Tests (Pester 5): App-eigene Pfade - relativ speichern, kopierte Installation, fehlendes Laufwerk.
# Die ECHTEN Funktionen kommen aus Migration-Engine.ps1 (Bereich HMPaths), HUMig.ps1 und Backup-Task.ps1 (Syntaxbaum), kein Nachbau.
# Ohne feste Laufwerksbuchstaben ($TestDrive und ein zur Laufzeit ermittelter NICHT vorhandener Buchstabe), ohne Adminrechte, ohne Fenster.
# HMPFADE_ROOT = anderer Quellstand (Gegenprobe gegen den alten Code), sonst dieses Repo.

BeforeAll {
    $script:Root = $(if ($env:HMPFADE_ROOT) { $env:HMPFADE_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    $script:MainFile = Join-Path $script:Root 'HUMig.ps1'
    $script:TaskFile = Join-Path $script:Root 'Functions\Backup-Task.ps1'
    $script:MainAst = [System.Management.Automation.Language.Parser]::ParseFile($script:MainFile, [ref]$null, [ref]$null)
    $script:TaskAst = [System.Management.Automation.Language.Parser]::ParseFile($script:TaskFile, [ref]$null, [ref]$null)
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    # Laufwerk, das es auf diesem PC nicht gibt
    $used = @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name)".ToUpperInvariant() })
    $script:ND = (@('Q', 'R', 'S', 'T', 'U', 'V', 'W', 'K', 'L', 'N', 'O', 'P') | Where-Object { $used -notcontains $_ } | Select-Object -First 1)
    # Funktionstexte aus dem Syntaxbaum; Dot-Sourcen muss hier im BeforeAll-Bereich passieren (in einer Hilfsfunktion waeren sie danach weg)
    function Get-PfFnText($Ast, [string[]]$Names, [switch]$Optional) {
        $o = New-Object System.Text.StringBuilder
        foreach ($n in $Names) {
            $f = @($Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0]
            if (-not $f) { if ($Optional) { continue } else { throw "Funktion $n fehlt" } }
            [void]$o.AppendLine($f.Extent.Text)
        }
        return $o.ToString()
    }
    . ([scriptblock]::Create((Get-PfFnText $script:MainAst @('Get-BackupRoot', 'Merge-Config', 'Read-JsonFile', 'Write-JsonFile', 'Test-HMJsonBroken', 'Write-HMConfigWarning', 'Import-AppConfig', 'Save-LocalSetting',
        'Get-HMAppBackupRoot'))))
    # gibt es erst im neuen Stand (der alte Stand soll fuer die Gegenprobe trotzdem laden)
    . ([scriptblock]::Create((Get-PfFnText $script:MainAst @('Get-HMBackupRootBlock', 'Test-HMSettingsWritable', 'Set-HMStoredPathValue', 'Invoke-HMPathCopyCheck', 'Set-BackupRootSetting', 'Set-SiteSetting') -Optional)))
    . ([scriptblock]::Create((Get-PfFnText ([System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\UI-Quality.ps1'), [ref]$null, [ref]$null)) @('Remove-HMBackupFolders') -Optional)))
    . ([scriptblock]::Create((Get-PfFnText $script:MainAst @('Get-HMAppEffectiveBackupRoot') -Optional)))
    . ([scriptblock]::Create((Get-PfFnText $script:TaskAst @('Import-TaskConfig'))))
    function Get-PfHandler([string]$Name) {
        $m = @($script:MainAst.FindAll({ param($x) $x -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and "$($x.Member)" -eq 'Add_Click' -and $x.Expression.Extent.Text -eq "`$ui.$Name" }, $true))[0]
        return [scriptblock]::Create($m.Arguments[0].ScriptBlock.EndBlock.Extent.Text)
    }
    # Hilfen, die der Test selbst liefert (keine zu pruefenden Funktionen)
    function Get-HMUpdateConfig($d) { [pscustomobject]@{ Owner = 'o'; Repo = 'r'; Branch = 'b' } }
    function Import-HMAppCatalog($mods) { }
    function Out-Console([string]$Msg, [string]$Lvl = 'Info') { $script:Con.Add("$Lvl|$Msg") }
    function Write-TaskLog([string]$Msg, [string]$Lvl = 'Info') { $script:Con.Add("TASK-$Lvl|$Msg") }
    function Update-BackupRootInfo { }
    function Update-BackupList { }
    # Programmordner anlegen: <TestDrive>\<Name> mit HUMig.ps1 (macht ihn zu einem HUMig-Ordner) und Config
    function New-PfInst([string]$Name, $Settings = $null) {
        $d = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path (Join-Path $d 'Config') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $d 'HUMig.ps1') -Value '# test' -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $d 'Config\settings.default.json') -Value '{ "BackupRoot": "", "Threads": 32 }' -Encoding UTF8
        if ($null -ne $Settings) { $Settings | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $d 'Config\settings.json') -Encoding UTF8 }
        return $d
    }
    function Use-PfInst([string]$Dir) {
        $script:AppRoot = $Dir; $script:ConfigDir = Join-Path $Dir 'Config'
        $script:ConfigErrors = @(); $script:Con = New-Object System.Collections.Generic.List[string]
        $script:PathOverrides = @{}; $script:PathKeptSession = ''; $script:Settings = $null; $script:SettingsBase = $null
        $script:PathRescan = $true; $script:PathFindings = @(); $script:ActiveSchool = $null
        Import-AppConfig
    }
    # Stand der Antwort fuer die Rueckfrage (HU-Dialog mit Ja/Nein/Abbrechen): $script:Ans = 'Yes' | 'No' | 'Cancel'
    function Show-HMDialogBox { param($Owner, $Text, $Title, $Mode, $Icon, $Default, $Labels) $script:Dlg = @{ Text = $Text; Mode = $Mode; Default = $Default; Labels = $Labels; Title = $Title }; return $script:Ans }
    function Get-PfSettings($Dir) { return (Get-Content -LiteralPath (Join-Path $Dir 'Config\settings.json') -Raw | ConvertFrom-Json) }
}

Describe 'Pfade: relativ speichern und lesen' {
    BeforeEach { $script:AppRoot = Join-Path $TestDrive 'App' }
    It 'im Programmordner: relativ speichern, aufloesen gibt denselben Pfad zurueck (hin und zurueck)' {
        $full = Join-Path $script:AppRoot 'BACKUPS'
        $st = ConvertTo-HMStoredPath $full $script:AppRoot
        $st | Should -Be 'BACKUPS'
        Resolve-HMAppPath $st $script:AppRoot | Should -Be $full
        ConvertTo-HMStoredPath (Resolve-HMAppPath $st $script:AppRoot) $script:AppRoot | Should -Be 'BACKUPS'
        ConvertTo-HMStoredPath (Join-Path $script:AppRoot 'a\b') $script:AppRoot | Should -Be 'a\b'
        ConvertTo-HMStoredPath $script:AppRoot $script:AppRoot | Should -Be '.'
        Resolve-HMAppPath '.' $script:AppRoot | Should -Be $script:AppRoot
        Resolve-HMAppPath '.\BIN\USMT' $script:AppRoot | Should -Be (Join-Path $script:AppRoot 'BIN\USMT')
    }
    It 'leer bleibt leer (= Standard im Programmordner)' {
        ConvertTo-HMStoredPath '' $script:AppRoot | Should -Be ''
        ConvertTo-HMStoredPath '   ' $script:AppRoot | Should -Be ''
        Resolve-HMAppPath '' $script:AppRoot | Should -Be ''
    }
    It 'externes absolutes Ziel (anderes Laufwerk, UNC) bleibt absolut und wird nicht veraendert' {
        $ext = "$($script:ND):\Backups\Extern"
        ConvertTo-HMStoredPath $ext $script:AppRoot | Should -Be $ext
        Resolve-HMAppPath $ext $script:AppRoot | Should -Be $ext
        ConvertTo-HMStoredPath '\\server\freigabe\Backups' $script:AppRoot | Should -Be '\\server\freigabe\Backups'
        Resolve-HMAppPath '\\server\freigabe\Backups' $script:AppRoot | Should -Be '\\server\freigabe\Backups'
        # anderer Ordner mit gleichem Namensanfang liegt NICHT im Programmordner
        ConvertTo-HMStoredPath ($script:AppRoot + '2\BACKUPS') $script:AppRoot | Should -Be ($script:AppRoot + '2\BACKUPS')
    }
    It 'Gross-/Kleinschreibung und abschliessender Backslash beim Vergleich "liegt im Programmordner"' {
        $up = $script:AppRoot.ToUpperInvariant() + '\'
        ConvertTo-HMStoredPath ($up + 'BACKUPS\') $script:AppRoot | Should -Be 'BACKUPS'
        ConvertTo-HMStoredPath (Join-Path $script:AppRoot 'x') ($script:AppRoot + '\') | Should -Be 'x'
        Test-HMPathInside ($script:AppRoot + '\') $script:AppRoot.ToLowerInvariant() | Should -BeTrue
    }
    It 'relativer Wert mit .. wird aufgeloest; Pfad mit Leerzeichen und Umlauten' {
        Resolve-HMAppPath '..\Gemeinsam' $script:AppRoot | Should -Be (Join-Path (Split-Path $script:AppRoot -Parent) 'Gemeinsam')
        $dir = Join-Path $script:AppRoot ("Meine Sicherung $([char]0xFC)$([char]0xE4)")
        $st = ConvertTo-HMStoredPath $dir $script:AppRoot
        $st | Should -Be ("Meine Sicherung $([char]0xFC)$([char]0xE4)")
        Resolve-HMAppPath $st $script:AppRoot | Should -Be $dir
    }
    It 'Programmordner in der Laufwerkswurzel und als UNC-Pfad' {
        $dr = "$($script:ND):\"
        ConvertTo-HMStoredPath "$($script:ND):\BACKUPS" $dr | Should -Be 'BACKUPS'
        Resolve-HMAppPath 'BACKUPS' $dr | Should -Be "$($script:ND):\BACKUPS"
        Test-HMPathInside "$($script:ND):\BACKUPS" $dr | Should -BeTrue
        Test-HMPathInside "$($script:ND):\" $dr | Should -BeTrue
        $unc = '\\server\freigabe\HUMig'
        ConvertTo-HMStoredPath ($unc + '\BACKUPS') $unc | Should -Be 'BACKUPS'
        Resolve-HMAppPath 'BACKUPS' $unc | Should -Be ($unc + '\BACKUPS')
    }
    It 'Einstellungsfenster: Anzeige = voller Pfad, gespeichert wird relativ (Hin und Zurueck ohne Aenderung)' {
        foreach ($stored in @('BACKUPS', 'BIN\USMT', ("$($script:ND):\Extern"), '')) {
            $shown = Resolve-HMAppPath $stored $script:AppRoot
            ConvertTo-HMStoredPath $shown $script:AppRoot | Should -Be $stored
        }
    }
}

Describe 'Pfade: kopierte Installation erkennen' {
    BeforeEach {
        $script:A = New-PfInst 'A'; $script:B = New-PfInst 'B'
        New-Item -ItemType Directory -Path (Join-Path $script:A 'BACKUPS') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:A 'BIN\USMT\amd64') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BIN\USMT\amd64') -Force | Out-Null
    }
    It 'Wert zeigt in einen anderen HUMig-Ordner: Befund mit Vorschlag relativ' {
        $f = Get-HMPathCopyFinding (Join-Path $script:A 'BACKUPS') $script:B
        $f | Should -Not -BeNullOrEmpty
        $f.Kind | Should -Be 'Folder'; $f.Suggest | Should -Be 'BACKUPS'; $f.Resolved | Should -Be (Join-Path $script:B 'BACKUPS')
        (Get-HMPathCopyFinding (Join-Path $script:A 'BIN\USMT') $script:B).Suggest | Should -Be 'BIN\USMT'
    }
    It 'kein Befund: eigener Ordner, relativ, leer, externer Ordner ohne HUMig' {
        Get-HMPathCopyFinding (Join-Path $script:B 'BACKUPS') $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding 'BACKUPS' $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding '' $script:B | Should -BeNullOrEmpty
        $ext = Join-Path $TestDrive 'Extern\Backups'; New-Item -ItemType Directory -Path $ext -Force | Out-Null
        Get-HMPathCopyFinding $ext $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding '\\server\freigabe\Backups' $script:B | Should -BeNullOrEmpty
    }
    It 'Laufwerk fehlt, Pfad enthaelt den Namen des Programmordners und der Rest dahinter existiert hier: Befund mit altem Programmordner (OldRoot)' {
        $leaf = Split-Path $script:B -Leaf
        $f = Get-HMPathCopyFinding "$($script:ND):\$leaf\BIN\USMT" $script:B
        $f.Kind | Should -Be 'Drive'; $f.Suggest | Should -Be 'BIN\USMT'; $f.Persist | Should -BeTrue
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        $g = Get-HMPathCopyFinding "$($script:ND):\$leaf\BACKUPS" $script:B
        $g.Kind | Should -Be 'Drive'; $g.Suggest | Should -Be 'BACKUPS'; $g.Persist | Should -BeTrue
        $g.OldRoot | Should -Be "$($script:ND):\$leaf"
        $f.OldRoot | Should -Be "$($script:ND):\$leaf"
        $h = Get-HMPathCopyFinding (Join-Path $script:A 'BACKUPS') $script:B
        $h.Persist | Should -BeTrue
        $h.OldRoot | Should -Be (Get-HMNormPath $script:A)
    }
    It 'Resolve-HMSettingPaths: Befund "Laufwerk fehlt" ist nur beim Backup-Ordner dauerhaft speicherbar, "anderer HUMig-Ordner" bei allen Schluesseln' {
        $leaf = Split-Path $script:B -Leaf
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        $r = Resolve-HMSettingPaths ([pscustomobject]@{ BackupRoot = "$($script:ND):\$leaf\BACKUPS"; UsmtPath = "$($script:ND):\$leaf\BIN"; SoftwareFolder = (Join-Path $script:A 'BIN') }) $script:B -AutoRebase
        $fb = @($r.Findings | Where-Object { $_.Key -eq 'BackupRoot' })[0]
        $fu = @($r.Findings | Where-Object { $_.Key -eq 'UsmtPath' })[0]
        $fs = @($r.Findings | Where-Object { $_.Key -eq 'SoftwareFolder' })[0]
        $fb.Persist | Should -BeTrue; $fb.Ask | Should -BeTrue
        $fu.Kind | Should -Be 'Drive'; $fu.Persist | Should -BeFalse; $fu.Applied | Should -BeTrue
        $fu.OldRoot | Should -Be $fb.OldRoot
        $r.Settings.UsmtPath | Should -Be (Join-Path $script:B 'BIN')
        $fs.Kind | Should -Be 'Folder'; $fs.Persist | Should -BeTrue
    }
    It 'Fehltreffer: normales externes Ziel mit fehlendem Laufwerk ist KEIN Befund, auch wenn der Endteil im Programmordner existiert' {
        New-Item -ItemType Directory -Path (Join-Path $script:B 'Softwareverteilung') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        Get-HMPathCopyFinding "$($script:ND):\Softwareverteilung" $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding "$($script:ND):\BACKUPS" $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding "$($script:ND):\Irgendwas\Backups" $script:B | Should -BeNullOrEmpty
        # Programmordner-Name nur als Endstueck, der Rest dahinter fehlt hier
        $leaf = Split-Path $script:B -Leaf
        Get-HMPathCopyFinding "$($script:ND):\$leaf\GibtEsNicht" $script:B | Should -BeNullOrEmpty
    }
    # Laufwerk vorhanden ($TestDrive), gespeicherter Pfad fehlt: Regel (b) gilt auch hier
    It 'Laufwerk vorhanden, Pfad fehlt, Pfadteil heisst wie der Programmordner, Rest existiert hier: Befund Missing mit altem Programmordner' {
        $leaf = Split-Path $script:B -Leaf
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        $alt = Join-Path $TestDrive "AltOrt\$leaf"
        $f = Get-HMPathCopyFinding (Join-Path $alt 'BIN\USMT') $script:B
        $f | Should -Not -BeNullOrEmpty
        $f.Kind | Should -Be 'Missing'; $f.Suggest | Should -Be 'BIN\USMT'; $f.Persist | Should -BeTrue
        $f.OldRoot | Should -Be (Get-HMNormPath $alt); $f.Resolved | Should -Be (Join-Path $script:B 'BIN\USMT')
        $g = Get-HMPathCopyFinding (Join-Path $alt 'BACKUPS') $script:B
        $g.Kind | Should -Be 'Missing'; $g.Suggest | Should -Be 'BACKUPS'; $g.OldRoot | Should -Be (Get-HMNormPath $alt)
        # der Programmordner selbst als gespeicherter alter Ort
        (Get-HMPathCopyFinding $alt $script:B).Suggest | Should -Be '.'
    }
    It 'Gegenfaelle ohne Befund bei vorhandenem Laufwerk: Programm liegt im gespeicherten Ort (auch wenn BACKUPS fehlt), Pfad existiert, kein Programmordner-Name, Rest fehlt hier' {
        $leaf = Split-Path $script:B -Leaf
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        # Standardfall: Programm liegt selbst im gespeicherten Ort, BACKUPS gibt es noch nicht
        Remove-Item -LiteralPath (Join-Path $script:B 'BACKUPS') -Force
        Get-HMPathCopyFinding (Join-Path $script:B 'BACKUPS') $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding (Join-Path $script:B 'BIN\USMT') $script:B | Should -BeNullOrEmpty
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        # gespeicherter Pfad existiert (anderer Ort mit gleichem Namen, ohne HUMig.ps1)
        $ex = Join-Path $TestDrive "Vorhanden\$leaf\BACKUPS"; New-Item -ItemType Directory -Path $ex -Force | Out-Null
        Get-HMPathCopyFinding $ex $script:B | Should -BeNullOrEmpty
        # eigenes externes Ziel, das gerade fehlt, ohne den Programmordner-Namen
        Get-HMPathCopyFinding (Join-Path $TestDrive 'Sicherung') $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding (Join-Path $TestDrive 'Extern\Backups') $script:B | Should -BeNullOrEmpty
        # Name da, aber der Rest dahinter fehlt im Programmordner
        Get-HMPathCopyFinding (Join-Path $TestDrive "AltOrt\$leaf\GibtEsNicht") $script:B | Should -BeNullOrEmpty
    }
    It 'Resolve-HMSettingPaths: Befund Missing wie Laufwerk fehlt, nur der Backup-Ordner ist dauerhaft speicherbar und fragt (Ask), gleicher OldRoot' {
        $leaf = Split-Path $script:B -Leaf
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BACKUPS') -Force | Out-Null
        $alt = Join-Path $TestDrive "AltOrt2\$leaf"
        $r = Resolve-HMSettingPaths ([pscustomobject]@{ BackupRoot = (Join-Path $alt 'BACKUPS'); UsmtPath = (Join-Path $alt 'BIN') }) $script:B -AutoRebase
        $fb = @($r.Findings | Where-Object { $_.Key -eq 'BackupRoot' })[0]
        $fu = @($r.Findings | Where-Object { $_.Key -eq 'UsmtPath' })[0]
        $fb.Kind | Should -Be 'Missing'; $fb.Ask | Should -BeTrue; $fb.Persist | Should -BeTrue; $fb.Applied | Should -BeFalse
        $fu.Kind | Should -Be 'Missing'; $fu.Persist | Should -BeFalse; $fu.Applied | Should -BeTrue; $fu.OldRoot | Should -Be $fb.OldRoot
        $r.Settings.UsmtPath | Should -Be (Join-Path $script:B 'BIN')
        $r.Settings.BackupRoot | Should -Be (Join-Path $alt 'BACKUPS')
    }
    It 'Standardordner BACKUPS fehlt im kopierten Programmordner: Befund Missing und Drive nur mit Schalter, sonst keiner' {
        $leaf = Split-Path $script:B -Leaf
        $alt = Join-Path $TestDrive "AltOrt3\$leaf"
        Remove-Item -LiteralPath (Join-Path $script:B 'BACKUPS') -Recurse -Force -ErrorAction SilentlyContinue
        (Test-Path -LiteralPath (Join-Path $script:B 'BACKUPS')) | Should -BeFalse
        $f = Get-HMPathCopyFinding (Join-Path $alt 'BACKUPS') $script:B -AllowDefaultBackup
        $f | Should -Not -BeNullOrEmpty
        $f.Kind | Should -Be 'Missing'; $f.Suggest | Should -Be 'BACKUPS'; $f.Persist | Should -BeTrue
        $f.OldRoot | Should -Be (Get-HMNormPath $alt); $f.Resolved | Should -Be (Join-Path $script:B 'BACKUPS')
        $d = Get-HMPathCopyFinding "$($script:ND):\$leaf\backups" $script:B -AllowDefaultBackup
        $d.Kind | Should -Be 'Drive'; $d.Suggest | Should -Be 'backups'
        Get-HMPathCopyFinding (Join-Path $alt 'BACKUPS') $script:B | Should -BeNullOrEmpty
        Get-HMPathCopyFinding "$($script:ND):\$leaf\BACKUPS" $script:B | Should -BeNullOrEmpty
        # anderer Rest ohne vorhandenen Ordner: auch mit Schalter kein Befund
        Get-HMPathCopyFinding (Join-Path $alt 'Sicherung') $script:B -AllowDefaultBackup | Should -BeNullOrEmpty
        Get-HMPathCopyFinding (Join-Path $alt 'BACKUPS\Unter') $script:B -AllowDefaultBackup | Should -BeNullOrEmpty
        # gespeicherter Pfad existiert: kein Befund
        $ex = Join-Path $TestDrive "Vorhanden3\$leaf\BACKUPS"; New-Item -ItemType Directory -Path $ex -Force | Out-Null
        Get-HMPathCopyFinding $ex $script:B -AllowDefaultBackup | Should -BeNullOrEmpty
        # Programm liegt selbst im gespeicherten Ort: kein Befund
        Get-HMPathCopyFinding (Join-Path $script:B 'BACKUPS') $script:B -AllowDefaultBackup | Should -BeNullOrEmpty
    }
    It 'Resolve-HMSettingPaths: der Schalter gilt nur beim Backup-Ordner (UsmtPath und SoftwareFolder mit Rest BACKUPS bleiben ohne Befund)' {
        $leaf = Split-Path $script:B -Leaf
        $alt = Join-Path $TestDrive "AltOrt4\$leaf"
        Remove-Item -LiteralPath (Join-Path $script:B 'BACKUPS') -Recurse -Force -ErrorAction SilentlyContinue
        $r = Resolve-HMSettingPaths ([pscustomobject]@{ BackupRoot = (Join-Path $alt 'BACKUPS'); UsmtPath = (Join-Path $alt 'BACKUPS'); SoftwareFolder = (Join-Path $alt 'BACKUPS') }) $script:B -AutoRebase
        @($r.Findings).Count | Should -Be 1
        $r.Findings[0].Key | Should -Be 'BackupRoot'; $r.Findings[0].Ask | Should -BeTrue; $r.Findings[0].Applied | Should -BeFalse
        $r.Settings.BackupRoot | Should -Be (Join-Path $alt 'BACKUPS')
    }
}

Describe 'Pfade: Ordner fehlt bei vorhandenem Laufwerk (HUMig auf neuem Ort, settings.json mit altem Programmordner)' {
    BeforeEach {
        $script:Ans = 'Yes'; $script:Dlg = $null
        $script:alt = Join-Path $TestDrive 'AltOrt\HUMig'
        $script:ui = [pscustomobject]@{ txtBackupRoot = [pscustomobject]@{ Text = '' }; lblFree = [pscustomobject]@{ Text = ''; Foreground = $null; ToolTip = $null }; lblSizeTotal = $null }
        function Get-ConsoleBrush($c) { return $c }
        function Update-BackupDriveSecurity { }
        function Update-SizeTotal { }
    }
    It 'Frage mit den drei Knoepfen, Sperre bis zur Antwort, der alte Ordner wird NICHT angelegt (auch nicht von Update-BackupRootInfo)' {
        $x = New-PfInst 'Neu1\HUMig' @{ BackupRoot = "$($script:alt)\BACKUPS"; UsmtPath = "$($script:alt)\BIN" }
        foreach ($n in 'BACKUPS', 'BIN') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        Get-BackupRoot | Should -Be "$($script:alt)\BACKUPS"
        Get-HMBackupRootBlock -Create | Should -Match 'noch nicht entschieden'
        . ([scriptblock]::Create((Get-PfFnText $script:MainAst @('Update-BackupRootInfo'))))
        Update-BackupRootInfo
        (Test-Path -LiteralPath "$($script:alt)\BACKUPS") | Should -BeFalse
        (Test-Path -LiteralPath $script:alt) | Should -BeFalse
        $script:ui.lblFree.Text | Should -Match 'wartet auf Entscheidung'
        $script:Ans = 'Cancel'
        Invoke-HMPathCopyCheck
        $script:Dlg.Mode | Should -Be 'YesNoCancel'
        $script:Dlg.Labels.Yes | Should -Be 'Im Programmordner speichern'; $script:Dlg.Labels.No | Should -Be 'Alten Ordner behalten'; $script:Dlg.Labels.Cancel | Should -Be 'Spaeter entscheiden'
        $script:Dlg.Text | Should -Match 'gibt es an diesem PC nicht'
        $script:HMBackupRootPending | Should -BeTrue
        (Test-Path -LiteralPath $script:alt) | Should -BeFalse
        (Get-PfSettings $x).BackupRoot | Should -Be "$($script:alt)\BACKUPS"
    }
    It 'Ja: Backup-Ordner und Werte mit gleichem altem Anfang dauerhaft relativ gespeichert, nichts im alten Ordner angelegt' {
        $x = New-PfInst 'Neu2\HUMig' @{ BackupRoot = "$($script:alt)\BACKUPS"; UsmtPath = "$($script:alt)\BIN"; SoftwareFolder = "$($script:alt)\Software" }
        foreach ($n in 'BACKUPS', 'BIN', 'Software') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        Use-PfInst $x
        $script:Settings.UsmtPath | Should -Be (Join-Path $x 'BIN')
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        $j = Get-PfSettings $x
        $j.BackupRoot | Should -Be ''; $j.UsmtPath | Should -Be 'BIN'; $j.SoftwareFolder | Should -Be 'Software'
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $x 'BACKUPS')
        (Test-Path -LiteralPath $script:alt) | Should -BeFalse
    }
    It 'Standardordner BACKUPS fehlt im kopierten HUMig: Frage und Sperre, nichts angelegt (weder alter noch neuer Ordner); nach Ja leer gespeichert und Ordner im Programmordner angelegt' {
        $x = New-PfInst 'Neu6\HUMig' @{ BackupRoot = "$($script:alt)\BACKUPS" }
        (Test-Path -LiteralPath (Join-Path $x 'BACKUPS')) | Should -BeFalse
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        $script:PathFindings.Count | Should -Be 1
        Get-BackupRoot | Should -Be "$($script:alt)\BACKUPS"
        Get-HMBackupRootBlock -Create | Should -Match 'noch nicht entschieden'
        . ([scriptblock]::Create((Get-PfFnText $script:MainAst @('Update-BackupRootInfo'))))
        Update-BackupRootInfo
        $script:ui.lblFree.Text | Should -Match 'wartet auf Entscheidung'
        $script:Ans = 'Cancel'
        Invoke-HMPathCopyCheck
        $script:Dlg.Mode | Should -Be 'YesNoCancel'
        $script:HMBackupRootPending | Should -BeTrue
        (Test-Path -LiteralPath $script:alt) | Should -BeFalse
        (Test-Path -LiteralPath (Join-Path $x 'BACKUPS')) | Should -BeFalse
        (Get-PfSettings $x).BackupRoot | Should -Be "$($script:alt)\BACKUPS"
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        (Get-PfSettings $x).BackupRoot | Should -Be ''
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $x 'BACKUPS')
        (Test-Path -LiteralPath (Join-Path $x 'BACKUPS')) | Should -BeTrue
        (Test-Path -LiteralPath $script:alt) | Should -BeFalse
    }
    It 'Werte ohne Ja: UsmtPath gilt nur fuer die Sitzung, settings.json bleibt unveraendert (Nein und Spaeter)' {
        foreach ($ans in 'No', 'Cancel') {
            $x = New-PfInst "Neu3$ans\HUMig" @{ BackupRoot = "$($script:alt)\BACKUPS"; UsmtPath = "$($script:alt)\BIN" }
            foreach ($n in 'BACKUPS', 'BIN') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
            Use-PfInst $x
            $script:Ans = $ans
            Invoke-HMPathCopyCheck
            (Get-PfSettings $x).UsmtPath | Should -Be "$($script:alt)\BIN"
            $script:Settings.UsmtPath | Should -Be (Join-Path $x 'BIN')
        }
    }
    It 'Alten Ordner behalten: Merker gesetzt, beim naechsten Start keine Frage mehr, kein Befund-Sperre' {
        $x = New-PfInst 'Neu4\HUMig' @{ BackupRoot = "$($script:alt)\BACKUPS" }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        $script:Ans = 'No'
        Invoke-HMPathCopyCheck
        $script:HMBackupRootPending | Should -BeFalse
        (Get-PfSettings $x).BackupRootKeptFor | Should -Be (Get-HMNormPath $x)
        $script:Dlg = $null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        Get-BackupRoot | Should -Be "$($script:alt)\BACKUPS"
    }
    It 'Gegenfall Standard: Programm liegt selbst im gespeicherten Ort, BACKUPS fehlt noch: keine Frage, wird still angelegt wie bisher' {
        $x = New-PfInst 'Std\HUMig' @{ BackupRoot = (Join-Path (Join-Path $TestDrive 'Std\HUMig') 'BACKUPS'); UsmtPath = (Join-Path (Join-Path $TestDrive 'Std\HUMig') 'BIN') }
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        $script:PathFindings.Count | Should -Be 0
        (Test-Path -LiteralPath (Join-Path $x 'BACKUPS')) | Should -BeFalse
        Get-HMBackupRootBlock -Create | Should -Be ''
        (Test-Path -LiteralPath (Join-Path $x 'BACKUPS')) | Should -BeTrue
    }
    It 'Gegenfall: gespeicherter Pfad existiert (Ordner mit dem Programmordner-Namen woanders): keine Frage' {
        $ex = Join-Path $TestDrive 'Vorhanden\HUMig\BACKUPS'; New-Item -ItemType Directory -Path $ex -Force | Out-Null
        $x = New-PfInst 'Neu5\HUMig' @{ BackupRoot = $ex }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        $script:PathFindings.Count | Should -Be 0
        Get-BackupRoot | Should -Be $ex
    }
    It 'Gegenfall: eigenes externes Ziel ohne den Programmordner-Namen, das gerade fehlt: Verhalten wie bisher (keine Frage)' {
        $ext = Join-Path $TestDrive 'Sicherung'
        $x = New-PfInst 'Neu6\HUMig' @{ BackupRoot = $ext }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        $script:PathFindings.Count | Should -Be 0
        Get-BackupRoot | Should -Be $ext
    }
    It 'geplanter Lauf (Backup-Task): nichts wird umgelenkt, nur gewarnt' {
        $x = New-PfInst 'Neu7\HUMig' @{ BackupRoot = "$($script:alt)\BACKUPS"; UsmtPath = "$($script:alt)\BIN" }
        foreach ($n in 'BACKUPS', 'BIN') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        $script:AppRoot = $x; $script:ConfigDir = Join-Path $x 'Config'; $script:Con = New-Object System.Collections.Generic.List[string]
        Import-TaskConfig
        $script:Settings.BackupRoot | Should -Be "$($script:alt)\BACKUPS"
        $script:Settings.UsmtPath | Should -Be "$($script:alt)\BIN"
        @($script:Con | Where-Object { $_ -like 'TASK-Warning|Kopierte Installation?*nicht umgelenkt*' }).Count | Should -BeGreaterOrEqual 2
    }
}

Describe 'Pfade: heutiger Fall - settings.json mit absoluten Werten in A, Start aus der Kopie B' {
    BeforeEach {
        $script:A = New-PfInst 'A'
        New-Item -ItemType Directory -Path (Join-Path $script:A 'BACKUPS') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:A 'BIN\USMT\amd64') -Force | Out-Null
        $script:B = New-PfInst 'B' @{ BackupRoot = (Join-Path $script:A 'BACKUPS'); UsmtPath = (Join-Path $script:A 'BIN'); Threads = 8 }
        New-Item -ItemType Directory -Path (Join-Path $script:B 'BIN\USMT\amd64') -Force | Out-Null
        Use-PfInst $script:B
    }
    It 'Rueckfrage-Bedarf: Backup-Ordner zeigt noch in den anderen HUMig-Ordner, nichts wird umgelenkt' {
        $script:HMBackupRootPending | Should -BeTrue
        @($script:PathFindings | Where-Object { $_.Key -eq 'BackupRoot' -and $_.Ask }).Count | Should -Be 1
        Get-BackupRoot | Should -Be (Join-Path $script:A 'BACKUPS')
    }
    It 'kein Backup, kein Loeschen, nichts anlegen bis zur Antwort' {
        $b = Get-HMBackupRootBlock -Create
        $b | Should -Match 'noch nicht entschieden'
        $b | Should -Match 'nichts gesichert oder geloescht'
    }
    It 'UsmtPath wird ohne Frage auf den Programmordner umgestellt, wenn dort USMT liegt (Wirkung sofort)' {
        $script:Settings.UsmtPath | Should -Be (Join-Path $script:B 'BIN')
        $u = @($script:PathFindings | Where-Object { $_.Key -eq 'UsmtPath' })[0]
        $u.Applied | Should -BeTrue; $u.Ask | Should -BeFalse
    }
    It 'Ja: Standardordner wird LEER gespeichert (Pull.ps1), danach kein Rueckfrage-Bedarf mehr, Ziel liegt im Programmordner' {
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        $script:Q = $script:Dlg.Text
        $script:Dlg.Mode | Should -Be 'YesNoCancel'
        $script:Dlg.Default | Should -Be 'Yes'
        $script:Dlg.Labels.Yes | Should -Be 'Im Programmordner speichern'
        $script:Dlg.Labels.No | Should -Be 'Alten Ordner behalten'
        $script:Dlg.Labels.Cancel | Should -Be 'Spaeter entscheiden'
        $script:Q | Should -Match 'HUMig wurde kopiert'
        $script:Q | Should -Match ([regex]::Escape((Join-Path $script:A 'BACKUPS')))
        $script:Q | Should -Match ([regex]::Escape((Join-Path $script:B 'BACKUPS')))
        $j = Get-Content -LiteralPath (Join-Path $script:B 'Config\settings.json') -Raw | ConvertFrom-Json
        $j.BackupRoot | Should -Be ''
        $j.UsmtPath | Should -Be 'BIN'
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $script:B 'BACKUPS')
        Get-HMBackupRootBlock -Create | Should -Be ''
        Test-Path -LiteralPath (Join-Path $script:B 'BACKUPS') | Should -BeTrue
        @($script:Con | Where-Object { $_ -like 'Success|Backup-Ordner:*' }).Count | Should -Be 1
    }
    It 'Nein (ausdruecklicher Klick): alter Wert bleibt, Entscheidung wird gemerkt, die Frage kommt nicht noch einmal (aber bei erneutem Kopieren an einen dritten Ort)' {
        $script:Ans = 'No'
        Invoke-HMPathCopyCheck
        $j = Get-Content -LiteralPath (Join-Path $script:B 'Config\settings.json') -Raw | ConvertFrom-Json
        $j.BackupRoot | Should -Be (Join-Path $script:A 'BACKUPS')
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $script:A 'BACKUPS')
        # neuer Start aus derselben Kopie: keine Frage mehr
        Import-AppConfig
        $script:HMBackupRootPending | Should -BeFalse
        # Kopie an einen dritten Ort (settings.json samt Merker): Programmordner anders -> wieder fragen
        $c = New-PfInst 'C'; Copy-Item -LiteralPath (Join-Path $script:B 'Config\settings.json') -Destination (Join-Path $c 'Config\settings.json') -Force
        Use-PfInst $c
        $script:HMBackupRootPending | Should -BeTrue
    }
    It 'Nein mit nicht erreichbarem altem Ziel: kein Backup (klare Meldung), Standardordner nicht beruehrt' {
        # Kopie liegt in einem Ordner namens HUMig, das alte Laufwerk gibt es hier nicht
        $x = New-PfInst 'Z\HUMig' @{ BackupRoot = "$($script:ND):\HUMig\BACKUPS" }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        $script:Ans = 'No'
        Invoke-HMPathCopyCheck
        $script:HMBackupRootPending | Should -BeFalse
        $b = Get-HMBackupRootBlock -Create
        $b | Should -Match "Laufwerk $($script:ND): ist nicht vorhanden"
    }
    It 'Schliessen/Esc/"Spaeter entscheiden" (Cancel): nichts wird gemerkt, settings.json unveraendert, Sperre bleibt, Frage kommt beim naechsten Start wieder' {
        $script:Ans = 'Cancel'
        Invoke-HMPathCopyCheck
        $script:HMBackupRootPending | Should -BeTrue
        # der Backup-Ordner-Wert bleibt, kein Merker (der UsmtPath wurde schon vorher ohne Frage relativ gespeichert)
        (Get-PfSettings $script:B).BackupRoot | Should -Be (Join-Path $script:A 'BACKUPS')
        (Get-PfSettings $script:B).PSObject.Properties.Name | Should -Not -Contain 'BackupRootKeptFor'
        Get-HMBackupRootBlock -Create | Should -Match 'noch nicht entschieden'
        @($script:Con | Where-Object { $_ -like 'Warning|Backup-Ordner noch nicht entschieden*naechsten Start wieder*' }).Count | Should -Be 1
        # naechster Start: wieder Rueckfrage-Bedarf
        Use-PfInst $script:B
        $script:HMBackupRootPending | Should -BeTrue
    }
    It 'Vorfall am echten Handler: bei offener oder mit Cancel beantworteter Rueckfrage bleibt der alte Backup-Ordner samt Inhalt erhalten (Loeschen, Aufraeumen)' {
        $bk = Join-Path $script:A 'BACKUPS\PC1_u_2026-01-01'
        New-Item -ItemType Directory -Path $bk -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bk 'daten.txt') -Value 'x'
        $script:HMBackupRootPending | Should -BeTrue
        function Confirm-Action { throw 'unerwartete Rueckfrage' }
        function Test-HMBackupMulti { $false }
        $script:SelectedBackup = [pscustomobject]@{ Name = 'PC1_u_2026-01-01'; Path = $bk; Status = 'OK' }
        $ui = @{ dgBackups = [pscustomobject]@{ SelectedItem = $null; SelectedItems = @() } }
        & (Get-PfHandler 'btnDeleteBackup')
        Test-Path -LiteralPath (Join-Path $bk 'daten.txt') | Should -BeTrue
        @($script:Con | Where-Object { $_ -like 'Warning|Backup-Ordner noch nicht entschieden*' }).Count | Should -Be 1
        # echte Aufraeum-Funktion (Fenster "Alte loeschen")
        $script:Ans = 'Cancel'; $script:Dlg = $null
        function Get-HMRetentionCandidates { throw 'darf nicht erreicht werden' }
        Remove-HMBackupFolders $null (Join-Path $script:A 'BACKUPS') @('PC1_u_2026-01-01')
        Test-Path -LiteralPath (Join-Path $bk 'daten.txt') | Should -BeTrue
        $script:Dlg.Text | Should -Match 'nicht entschieden'
        # und nach der Antwort "Cancel" bleibt es gesperrt
        Invoke-HMPathCopyCheck
        & (Get-PfHandler 'btnDeleteBackup')
        Test-Path -LiteralPath (Join-Path $bk 'daten.txt') | Should -BeTrue
    }
    It 'wandernde USB-SSD: Ja bei fehlendem Laufwerk (Programmordner-Name im Pfad, Rest existiert) speichert DAUERHAFT, auf keinem weiteren PC mehr Frage' {
        $x = New-PfInst 'SSD1\HUMig' @{ BackupRoot = "$($script:ND):\HUMig\BACKUPS"; UsmtPath = "$($script:ND):\HUMig\BIN" }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $x 'BIN\USMT') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        $script:Dlg.Text | Should -Match 'Ja = ab jetzt im Programmordner speichern'
        $script:Dlg.Text | Should -Not -Match 'gilt bis zum Beenden'
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $x 'BACKUPS')
        $j = Get-PfSettings $x
        $j.BackupRoot | Should -Be ''
        $j.UsmtPath | Should -Be 'BIN'
        # SSD an einem anderen PC (anderer Buchstabe): settings.json mitgenommen, keine Frage, Sicherung in den Programmordner
        $y = New-PfInst 'SSD2\HUMig'; New-Item -ItemType Directory -Path (Join-Path $y 'BIN\USMT') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $x 'Config\settings.json') -Destination (Join-Path $y 'Config\settings.json') -Force
        $script:Dlg = $null
        Use-PfInst $y
        $script:HMBackupRootPending | Should -BeFalse
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        Get-BackupRoot | Should -Be (Join-Path $y 'BACKUPS')
        $script:Settings.UsmtPath | Should -Be (Join-Path $y 'BIN')
        Get-HMBackupRootBlock -Create | Should -Be ''
    }
    It 'Laufwerk fehlt ohne Befund beim Backup-Ordner: UsmtPath, Software, Treiber, Nach-Skript gelten nur fuer die Sitzung, settings.json bleibt unveraendert, Konsole nennt es' {
        $old = "$($script:ND):\HUMig"
        $x = New-PfInst 'Auto\HUMig' @{ BackupRoot = 'BACKUPS'; UsmtPath = "$old\BIN"; SoftwareFolder = "$old\Software"; DriverFolder = "$old\Treiber"; Restore = @{ PostScript = "$old\Tools\nach.ps1" } }
        foreach ($n in 'BIN', 'Software', 'Treiber', 'Tools') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        Set-Content -LiteralPath (Join-Path $x 'Tools\nach.ps1') -Value '#'
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        $script:Dlg = $null
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        $j = Get-PfSettings $x
        $j.UsmtPath | Should -Be "$old\BIN"; $j.SoftwareFolder | Should -Be "$old\Software"; $j.DriverFolder | Should -Be "$old\Treiber"; $j.Restore.PostScript | Should -Be "$old\Tools\nach.ps1"
        $script:Settings.UsmtPath | Should -Be (Join-Path $x 'BIN')
        $script:Settings.SoftwareFolder | Should -Be (Join-Path $x 'Software')
        $script:Settings.DriverFolder | Should -Be (Join-Path $x 'Treiber')
        $script:Settings.Restore.PostScript | Should -Be (Join-Path $x 'Tools\nach.ps1')
        @($script:Con | Where-Object { $_ -like 'Info|HUMig wurde kopiert: UsmtPath zeigte auf*gilt bis zum Beenden*' }).Count | Should -Be 1
    }
    It 'Laufwerk fehlt, Backup-Ordner hat denselben alten Anfang: Ja = alle vier Werte dauerhaft relativ gespeichert, Konsole nennt es' {
        $old = "$($script:ND):\HUMig"
        $x = New-PfInst 'Dauer\HUMig' @{ BackupRoot = "$old\BACKUPS"; UsmtPath = "$old\BIN"; SoftwareFolder = "$old\Software"; DriverFolder = "$old\Treiber"; Restore = @{ PostScript = "$old\Tools\nach.ps1" } }
        foreach ($n in 'BACKUPS', 'BIN', 'Software', 'Treiber', 'Tools') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        Set-Content -LiteralPath (Join-Path $x 'Tools\nach.ps1') -Value '#'
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        $j = Get-PfSettings $x
        $j.BackupRoot | Should -Be ''
        $j.UsmtPath | Should -Be 'BIN'; $j.SoftwareFolder | Should -Be 'Software'; $j.DriverFolder | Should -Be 'Treiber'; $j.Restore.PostScript | Should -Be 'Tools\nach.ps1'
        @($script:Con | Where-Object { $_ -like 'Info|HUMig wurde kopiert: UsmtPath zeigte auf*wird dauerhaft gespeichert, wenn*' }).Count | Should -Be 1
        @($script:Con | Where-Object { $_ -like 'Info|UsmtPath: jetzt dauerhaft*' }).Count | Should -Be 1
    }
    It 'Laufwerk fehlt, gleicher alter Anfang, aber Nein oder Spaeter entscheiden: nichts davon wird gespeichert (nur Sitzung)' {
        foreach ($ans in 'No', 'Cancel') {
            $old = "$($script:ND):\HUMig"
            $x = New-PfInst "Kein$ans\HUMig" @{ BackupRoot = "$old\BACKUPS"; UsmtPath = "$old\BIN"; SoftwareFolder = "$old\Software" }
            foreach ($n in 'BACKUPS', 'BIN', 'Software') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
            Use-PfInst $x
            $script:Ans = $ans
            Invoke-HMPathCopyCheck
            $j = Get-PfSettings $x
            $j.UsmtPath | Should -Be "$old\BIN"; $j.SoftwareFolder | Should -Be "$old\Software"
            $script:Settings.UsmtPath | Should -Be (Join-Path $x 'BIN')
        }
    }
    It 'Laufwerk fehlt, Ja beim Backup-Ordner, aber der Wert hatte einen ANDEREN alten Anfang: Backup-Ordner dauerhaft, der Wert nur fuer die Sitzung' {
        $old = "$($script:ND):\HUMig"
        $x = New-PfInst 'Anders\HUMig' @{ BackupRoot = "$old\BACKUPS"; UsmtPath = "$($script:ND):\Alt\HUMig\BIN"; SoftwareFolder = "$old\Software" }
        foreach ($n in 'BACKUPS', 'BIN', 'Software') { New-Item -ItemType Directory -Path (Join-Path $x $n) -Force | Out-Null }
        Use-PfInst $x
        $script:Ans = 'Yes'
        Invoke-HMPathCopyCheck
        $j = Get-PfSettings $x
        $j.BackupRoot | Should -Be ''
        $j.SoftwareFolder | Should -Be 'Software'
        $j.UsmtPath | Should -Be "$($script:ND):\Alt\HUMig\BIN"
        $script:Settings.UsmtPath | Should -Be (Join-Path $x 'BIN')
    }
    It 'anderer HUMig-Ordner (kopierte Installation, Ort bekannt): Werte werden wie gebaut ohne Frage dauerhaft relativ gespeichert' {
        $x = New-PfInst 'Kopie\HUMig' @{ BackupRoot = 'BACKUPS'; UsmtPath = (Join-Path $script:A 'BIN'); SoftwareFolder = (Join-Path $script:A 'Software') }
        New-Item -ItemType Directory -Path (Join-Path $x 'BIN'), (Join-Path $x 'Software'), (Join-Path $script:A 'Software') -Force | Out-Null
        Use-PfInst $x
        $script:Dlg = $null
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        $j = Get-PfSettings $x
        $j.UsmtPath | Should -Be 'BIN'; $j.SoftwareFolder | Should -Be 'Software'
    }
    It 'Gegenfall: bewusstes externes Ziel X:\HUMig\BACKUPS auf nicht angesteckter Platte, Programm in einem anderen Ordner HUMig: es wird gefragt (nicht still umgestellt), Alten Ordner behalten merkt dauerhaft' {
        $x = New-PfInst 'Tools\HUMig' @{ BackupRoot = "$($script:ND):\HUMig\BACKUPS" }
        New-Item -ItemType Directory -Path (Join-Path $x 'BACKUPS') -Force | Out-Null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeTrue
        Get-BackupRoot | Should -Be "$($script:ND):\HUMig\BACKUPS"
        Get-HMBackupRootBlock -Create | Should -Match 'noch nicht entschieden'
        $script:Ans = 'No'; $script:Dlg = $null
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -Not -BeNullOrEmpty
        $script:HMBackupRootPending | Should -BeFalse
        (Get-PfSettings $x).BackupRoot | Should -Be "$($script:ND):\HUMig\BACKUPS"
        Get-BackupRoot | Should -Be "$($script:ND):\HUMig\BACKUPS"
        # naechster Start: keine Frage mehr (Merker), das Ziel bleibt "nicht erreichbar"
        $script:Dlg = $null
        Use-PfInst $x
        $script:HMBackupRootPending | Should -BeFalse
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        Get-HMBackupRootBlock | Should -Match 'Backup-Ordner nicht erreichbar:.*Laufwerk'
    }
    It 'aktive Wahl des Anwenders (Knopf, Eintippen, Standort): Merker gesetzt, keine Frage, keine Sperre, auch in einem anderen HUMig-Ordner' {
        $other = New-PfInst 'Wahl\Fremd'; New-Item -ItemType Directory -Path (Join-Path $other 'Daten') -Force | Out-Null
        Set-BackupRootSetting (Join-Path $other 'Daten')
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $other 'Daten')
        Get-HMBackupRootBlock -Create | Should -Be ''
        (Get-PfSettings $script:B).BackupRootKeptFor | Should -Be (Get-HMNormPath $script:B)
        # neuer Start aus derselben Kopie: weiterhin keine Frage
        Use-PfInst $script:B
        $script:HMBackupRootPending | Should -BeFalse
        $script:Settings.BackupRoot | Should -Be (Join-Path $other 'Daten')
    }
    It 'aktive Wahl bei aktivem Standort-Profil: im Profil gespeichert, keine Sperre' {
        $pa = New-PfInst 'PW\A'
        $d = New-PfInst 'PW\B' @{ ActiveProfile = 'P1'; Profiles = @(@{ Name = 'P1'; BackupRoot = (Join-Path $pa 'BACKUPS') }) }
        Use-PfInst $d
        $script:HMBackupRootPending | Should -BeTrue
        $script:ActiveSchool | Should -Not -BeNullOrEmpty
        $neu = Join-Path $TestDrive 'ProfilWahl'; New-Item -ItemType Directory -Path $neu -Force | Out-Null
        Set-BackupRootSetting $neu
        $script:HMBackupRootPending | Should -BeFalse
        (Get-PfSettings $d).Profiles[0].BackupRoot | Should -Be $neu
        Get-BackupRoot | Should -Be $neu
    }
    It 'Befunde werden nur beim Start und beim Standortwechsel gesucht: Speichern einer Einstellung macht keine Dateizugriffe der Suche' {
        $script:HMBackupRootPending | Should -BeTrue
        function Get-HMPathCopyFinding { throw 'Suche darf hier nicht laufen' }
        { Save-LocalSetting 'Threads' 16 } | Should -Not -Throw
        $script:HMBackupRootPending | Should -BeTrue
        $script:Settings.UsmtPath | Should -Be (Join-Path $script:B 'BIN')
        $script:Settings.Threads | Should -Be 16
        # Standortwechsel setzt die Neusuche
        $script:PathRescan = $true
        { Import-AppConfig } | Should -Throw '*Suche darf hier nicht laufen*'
    }
    It 'nicht interaktiv (Zeitplan): nichts wird umgelenkt, nur deutlich gewarnt (Protokoll)' {
        $script:AppRoot = $script:B; $script:ConfigDir = Join-Path $script:B 'Config'; $script:Con = New-Object System.Collections.Generic.List[string]
        Import-TaskConfig
        $script:Settings.BackupRoot | Should -Be (Join-Path $script:A 'BACKUPS')
        $script:Settings.UsmtPath | Should -Be (Join-Path $script:A 'BIN')
        @($script:Con | Where-Object { $_ -like 'TASK-Warning|Kopierte Installation?*nicht umgelenkt*' }).Count | Should -BeGreaterOrEqual 2
        # und die Funktion selbst: ohne -AutoRebase kein Umstellen
        $r = Resolve-HMSettingPaths ([pscustomobject]@{ UsmtPath = (Join-Path $script:A 'BIN') }) $script:B
        $r.Settings.UsmtPath | Should -Be (Join-Path $script:A 'BIN'); $r.Findings[0].Applied | Should -BeFalse
    }
}

Describe 'Pfade: Einstellungen aufloesen (Standort-Profil, bestehender Wert auf den eigenen Ordner)' {
    It 'bestehende settings.json mit absolutem Wert auf den eigenen Programmordner: kein Befund, gleicher Pfad' {
        $d = New-PfInst 'Own'
        Use-PfInst $d
        $d3 = New-PfInst 'Own3'; Set-Content -LiteralPath (Join-Path $d3 'Config\settings.json') -Value (@{ BackupRoot = (Join-Path $d3 'BACKUPS') } | ConvertTo-Json) -Encoding UTF8
        Use-PfInst $d3
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $d3 'BACKUPS')
        $script:PathFindings.Count | Should -Be 0
    }
    It 'relativer Wert und Standort-Profil werden gegen den Programmordner aufgeloest, SettingsBase bleibt gespeichert' {
        $d = New-PfInst 'Prof' @{ BackupRoot = 'BACKUPS'; ActiveProfile = 'P1'; Profiles = @(@{ Name = 'P1'; BackupRoot = 'Sicherung\P1'; UsmtPath = ''; SoftwareFolder = 'Software' }) }
        Use-PfInst $d
        Get-BackupRoot | Should -Be (Join-Path $d 'Sicherung\P1')
        $script:Settings.SoftwareFolder | Should -Be (Join-Path $d 'Software')
        $script:SettingsBase.BackupRoot | Should -Be 'BACKUPS'
        $script:SettingsBase.Profiles[0].BackupRoot | Should -Be 'Sicherung\P1'
    }
    It 'Profil mit kopiertem absolutem Wert: Befund mit Bereich Profil' {
        $a = New-PfInst 'PA'
        $d = New-PfInst 'PB' @{ ActiveProfile = 'P1'; Profiles = @(@{ Name = 'P1'; BackupRoot = (Join-Path $a 'BACKUPS') }) }
        Use-PfInst $d
        $f = @($script:PathFindings | Where-Object { $_.Key -eq 'BackupRoot' })[0]
        $f.Scope | Should -Be 'Profile'
        $script:HMBackupRootPending | Should -BeTrue
    }
    It 'Nach-Skript (Restore.PostScript) relativ wird aufgeloest, die Eingabe bleibt unveraendert' {
        $in = [pscustomobject]@{ Restore = [pscustomobject]@{ PostScript = 'Tools\nach.ps1'; GpUpdate = $true } }
        $r = Resolve-HMSettingPaths $in (Join-Path $TestDrive 'App')
        $r.Settings.Restore.PostScript | Should -Be (Join-Path $TestDrive 'App\Tools\nach.ps1')
        $r.Settings.Restore.GpUpdate | Should -BeTrue
        $in.Restore.PostScript | Should -Be 'Tools\nach.ps1'
    }
    It 'Benutzer-Modus ohne Schreibrecht: Antwort gilt bis zum Beenden (Sitzungs-Merker), settings.json bleibt unveraendert' {
        $a = New-PfInst 'UA'
        $d = New-PfInst 'UB' @{ BackupRoot = (Join-Path $a 'BACKUPS') }
        Use-PfInst $d
        function Test-HMSettingsWritable { return $false }
        $script:Ans = 'Yes'
        $before = Get-Content -LiteralPath (Join-Path $d 'Config\settings.json') -Raw
        Invoke-HMPathCopyCheck
        $script:HMBackupRootPending | Should -BeFalse
        Get-BackupRoot | Should -Be (Join-Path $d 'BACKUPS')
        (Get-Content -LiteralPath (Join-Path $d 'Config\settings.json') -Raw) | Should -Be $before
        @($script:Con | Where-Object { $_ -like 'Warning|Hinweis: settings.json ist nicht beschreibbar*' }).Count | Should -Be 1
    }
}

Describe 'Pfade: fehlendes Laufwerk' {
    It 'Backup-Ziel pruefen: klarer Grund, nie leer' {
        $t = Test-HMBackupTarget "$($script:ND):\HUMig\BACKUPS" -Create
        $t.Ok | Should -BeFalse
        $t.Reason | Should -Be "Laufwerk $($script:ND): ist nicht vorhanden (oder nicht bereit)"
        (Test-HMBackupTarget '' ).Reason | Should -Match 'kein Backup-Ordner'
        $ok = Test-HMBackupTarget (Join-Path $TestDrive 'neu\BACKUPS') -Create
        $ok.Ok | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $TestDrive 'neu\BACKUPS') | Should -BeTrue
    }
    It 'Fehltreffer-Szenario am echten Start: fehlendes Laufwerk (USB-Platte), gleichnamiger Ordner im Programmordner - keine Frage, nichts umgestellt, nichts gespeichert' {
        $d = New-PfInst 'Usb' @{ BackupRoot = "$($script:ND):\BACKUPS"; SoftwareFolder = "$($script:ND):\Softwareverteilung" }
        New-Item -ItemType Directory -Path (Join-Path $d 'BACKUPS') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $d 'Softwareverteilung') -Force | Out-Null
        Use-PfInst $d
        $script:HMBackupRootPending | Should -BeFalse
        $script:PathFindings.Count | Should -Be 0
        Get-BackupRoot | Should -Be "$($script:ND):\BACKUPS"
        $script:Settings.SoftwareFolder | Should -Be "$($script:ND):\Softwareverteilung"
        $before = Get-Content -LiteralPath (Join-Path $d 'Config\settings.json') -Raw
        $script:Dlg = $null
        Invoke-HMPathCopyCheck
        $script:Dlg | Should -BeNullOrEmpty
        (Get-Content -LiteralPath (Join-Path $d 'Config\settings.json') -Raw) | Should -Be $before
        Get-HMBackupRootBlock | Should -Match 'Backup-Ordner nicht erreichbar:.*Laufwerk'
    }
    It 'Wurzel-Fall: Programmordner = Laufwerkswurzel, Wert = dieselbe Wurzel wird zu "." (nicht leer, nicht BACKUPS)' {
        $dr = "$($script:ND):\"
        ConvertTo-HMStoredPath $dr $dr | Should -Be '.'
        ConvertTo-HMStoredPath "$($script:ND):" $dr | Should -Be '.'
        Resolve-HMAppPath '.' $dr | Should -Be $dr
        ConvertTo-HMStoredPath (Resolve-HMAppPath '.' $dr) $dr | Should -Be '.'
        ConvertTo-HMStoredBackupRoot (Resolve-HMAppPath '.' $dr) $dr | Should -Be '.'
    }
    It 'Anfuehrungszeichen am Rand werden entfernt, ungueltige Zeichen geben eine verstaendliche Meldung statt Abbruch' {
        $script:AppRoot = Join-Path $TestDrive 'App'
        $ext = "$($script:ND):\Backups"
        ConvertTo-HMStoredPath "`"$ext`"" $script:AppRoot | Should -Be $ext
        Resolve-HMAppPath "`"$ext`"" $script:AppRoot | Should -Be $ext
        Resolve-HMAppPath ' "BACKUPS" ' $script:AppRoot | Should -Be (Join-Path $script:AppRoot 'BACKUPS')
        { Resolve-HMAppPath 'a<b|c' $script:AppRoot } | Should -Not -Throw
        (Test-HMBackupTarget "$($script:ND):\a|b").Reason | Should -Match 'kein gueltiger Pfad'
        $d = New-PfInst 'Bad' @{ BackupRoot = 'x<y"z' }
        { Use-PfInst $d } | Should -Not -Throw
        Get-HMBackupRootBlock | Should -Match 'kein gueltiger Pfad'
    }
    It 'Standardordner BACKUPS wird leer gespeichert, andere Ordner im Programmordner bleiben relativ, im Standort-Profil bleibt BACKUPS' {
        $a = Join-Path $TestDrive 'AppX'
        ConvertTo-HMStoredBackupRoot (Join-Path $a 'BACKUPS') $a | Should -Be ''
        ConvertTo-HMStoredBackupRoot (Join-Path $a 'backups\') $a | Should -Be ''
        ConvertTo-HMStoredBackupRoot 'BACKUPS' $a | Should -Be ''
        ConvertTo-HMStoredBackupRoot (Join-Path $a 'Sicherung\BACKUPS') $a | Should -Be 'Sicherung\BACKUPS'
        ConvertTo-HMStoredBackupRoot (Join-Path $TestDrive 'Extern') $a | Should -Be (Join-Path $TestDrive 'Extern')
        ConvertTo-HMStoredBackupRoot (Join-Path $a 'BACKUPS') $a -Profile | Should -Be 'BACKUPS'
        $d = New-PfInst 'Std' @{ BackupRoot = 'Sub\Alt' }
        Use-PfInst $d
        Set-BackupRootSetting (Join-Path $d 'BACKUPS')
        (Get-PfSettings $d).BackupRoot | Should -Be ''
        Get-BackupRoot | Should -Be (Join-Path $d 'BACKUPS')
    }
    It 'Meldung nennt Ordner, Grund und was zu tun ist' {
        $m = Get-HMBackupTargetText "$($script:ND):\HUMig\BACKUPS" "Laufwerk $($script:ND): ist nicht vorhanden"
        $m | Should -Match 'Backup-Ordner nicht erreichbar:'
        $m | Should -Match ([regex]::Escape("$($script:ND):\HUMig\BACKUPS"))
        $m | Should -Match 'Backup-Ordner waehlen'
    }
    It 'btnBackup: bricht mit klarer Meldung ab, es wird kein Backup mit leerem Ziel gestartet' {
        $d = New-PfInst 'Fehl' @{ BackupRoot = "$($script:ND):\HUMig\BACKUPS" }
        Use-PfInst $d
        $script:HMBackupRootPending = $false   # Fall "Nein" bereits beantwortet
        $script:Started = $null
        function Confirm-HMTarget($x) { $true }
        function Get-SelectedProfile { [pscustomobject]@{ SID = 'S-1'; Folder = 'u'; Loaded = $false; NoProfile = $false; Account = 'x\u'; LocalPath = 'C:\Users\u' } }
        function Get-BackupModules { @([pscustomobject]@{ Id = 'Docs'; Name = 'Dokumente' }) }
        function Write-ModuleDiag($x) { }
        function New-BaseCtx { @{ Computer = 'PC1'; BackupRoot = (Get-BackupRoot) } }
        function Test-BackupDriveUnencrypted { $false }
        function Find-PreviousBackup { $null }
        function Test-SizeCacheValid { $false }
        function Out-Separator { }
        function Invoke-HMProcCheck { param($Ctx, $Kind) $script:Started = $Ctx }
        $isAdmin = $true
        $ui = @{ lstExtra = [pscustomobject]@{ Items = @() }; chkIncremental = [pscustomobject]@{ IsChecked = $false }; chkSpaceCheck = [pscustomobject]@{ IsChecked = $true } }
        & (Get-PfHandler 'btnBackup')
        $script:Started | Should -BeNullOrEmpty
        @($script:Con | Where-Object { $_ -like 'Error|Backup-Ordner nicht erreichbar:*Laufwerk*nicht vorhanden*' }).Count | Should -Be 1
    }
    It 'btnBackup: erreichbares externes Ziel - kein zusaetzlicher Klick, Ziel unter dem eingestellten Ordner' {
        $ext = Join-Path $TestDrive 'Extern\Sicherung'
        $d = New-PfInst 'Gut' @{ BackupRoot = $ext }
        Use-PfInst $d
        $script:Started = $null
        function Confirm-HMTarget($x) { $true }
        function Get-SelectedProfile { [pscustomobject]@{ SID = 'S-1'; Folder = 'u'; Loaded = $false; NoProfile = $false; Account = 'x\u'; LocalPath = 'C:\Users\u' } }
        function Get-BackupModules { @([pscustomobject]@{ Id = 'Docs'; Name = 'Dokumente' }) }
        function Write-ModuleDiag($x) { }
        function New-BaseCtx { @{ Computer = 'PC1'; BackupRoot = (Get-BackupRoot) } }
        function Test-BackupDriveUnencrypted { $false }
        function Find-PreviousBackup { $null }
        function Test-SizeCacheValid { $false }
        function Out-Separator { }
        function Invoke-HMProcCheck { param($Ctx, $Kind) $script:Started = $Ctx }
        function Confirm-Action { throw 'unerwartete Rueckfrage' }
        $isAdmin = $true
        $ui = @{ lstExtra = [pscustomobject]@{ Items = @() }; chkIncremental = [pscustomobject]@{ IsChecked = $false }; chkSpaceCheck = [pscustomobject]@{ IsChecked = $true } }
        & (Get-PfHandler 'btnBackup')
        $script:Started | Should -Not -BeNullOrEmpty
        $script:Started.BackupPath | Should -BeLike "$ext\*"
    }
    It 'Start-HMBackup: leeres Ziel = sofortiger Abbruch mit verstaendlicher Meldung, bevor etwas anderes laeuft' {
        $ctx = @{ Computer = $env:COMPUTERNAME; BackupPath = ''; Options = @{}; Modules = @(); Settings = [pscustomobject]@{}; ToolRoot = $TestDrive }
        $j = [hashtable]::Synchronized(@{ Log = $null; Cancel = $false; Result = $null; LogFile = $null })
        { Start-HMBackup -Ctx $ctx -Job $j } | Should -Throw '*Backup-Ziel ist leer*'
        $j.Result | Should -BeNullOrEmpty
    }
}

Describe 'Pfade: Ordnerrechte-Pruefung nennt denselben Ordner wie Get-BackupRoot' {
    It 'relativ, eigener absoluter Wert, leer, Profil, externes Ziel, kopierter Wert: immer derselbe Ordner' -ForEach @(
        @{ N = 'relativ'; S = @{ BackupRoot = 'BACKUPS\Sub' } }
        @{ N = 'leer'; S = @{ BackupRoot = '' } }
        @{ N = 'extern'; S = @{ BackupRoot = 'EXT' } }
        @{ N = 'Profil'; S = @{ ActiveProfile = 'P1'; Profiles = @(@{ Name = 'P1'; BackupRoot = 'Daten\P1' }) } }
        @{ N = 'kopiert'; S = @{ BackupRoot = 'ALT' } }
    ) {
        $d = Join-Path $TestDrive "R$N"
        $s = $S.Clone()
        if ($N -eq 'extern') { $s.BackupRoot = Join-Path $TestDrive 'ExternRoot\B' }
        if ($N -eq 'kopiert') { $o = New-PfInst "RAlt$N"; $s.BackupRoot = Join-Path $o 'BACKUPS' }
        $d = New-PfInst "R$N" $s
        Use-PfInst $d
        Get-HMAppEffectiveBackupRoot $d | Should -Be (Get-BackupRoot)
    }
}
