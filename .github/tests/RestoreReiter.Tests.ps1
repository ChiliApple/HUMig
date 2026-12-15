#Requires -Version 5.1
# Pester-Tests (Pester 5): Reiter Restore - Trenner zwischen Backup-Liste und Modulen, Trenner merken (alle Trenner der App),
# Knoepfe Alle und Keine. Echte Dateien und Funktionen per AST (keine Nachbauten), ohne Fenster, ohne Adminrechte, ohne feste Laufwerke.
# WPF-Teile laufen nur in einem STA-Thread (Windows PowerShell 5.1 ist es immer), sonst werden sie uebersprungen.

BeforeDiscovery {
    $script:StaD = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
}

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:NsX = 'http://schemas.microsoft.com/winfx/2006/xaml'
    $script:Sta = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')
    function Get-UiName($Node) { return $Node.GetAttribute('Name', $script:NsX) }
    $script:MainXml = New-Object System.Xml.XmlDocument
    $script:MainXml.Load((Join-Path $script:Root 'XAML\MainWindow.xaml'))
    function Get-ByName([string]$Name) { return @($script:MainXml.SelectNodes('//*') | Where-Object { (Get-UiName $_) -eq $Name })[0] }
    $script:Files = @(Get-Item (Join-Path $script:Root 'HUMig.ps1')) + @(Get-ChildItem (Join-Path $script:Root 'Functions') -Filter *.ps1)
    $script:Code = ($script:Files | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8 }) -join "`n"
    if ($script:Sta) {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
        function Get-FnText([string]$File, [string]$Name) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $File), [ref]$null, [ref]$null)
            $fn = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $Name }, $true))[0]
            if (-not $fn) { throw "Funktion fehlt: $Name in $File" }
            return $fn.Extent.Text
        }
        foreach ($n in 'Register-HMSplitter', 'Get-HMDefSize', 'Test-HMSplitterValue', 'Get-HMSplitterCurrent', 'Get-HMSplitterSaved', 'Get-HMSplitterSnapshot', 'Save-HMSplitterState', 'Restore-HMSplitters',
            'Restore-HMSplitterEntry', 'Register-HMWindowSplitter', 'Close-HMWindowSplitters', 'Get-HMSplitterXaml') {
            . ([scriptblock]::Create((Get-FnText 'Functions\UI-Shell.ps1' $n)))
        }
        $script:HMWindowSplitters = @{}
        foreach ($n in 'Set-HMModuleChecks', 'Update-HMRestoreSelButtons') { . ([scriptblock]::Create((Get-FnText 'Functions\UI-Quality.ps1' $n))) }
        foreach ($n in 'Read-JsonFile', 'Write-JsonFile') { . ([scriptblock]::Create((Get-FnText 'HUMig.ps1' $n))) }
        $script:HMSplitters = [ordered]@{}
        $script:ConfigErrors = @()
        # Raster wie im Fenster, aber ohne Fenster: Messen und Anordnen gibt den Zeilen ihre ActualHeight
        function New-TestGrid([string[]]$Heights) {
            $g = New-Object System.Windows.Controls.Grid
            foreach ($h in $Heights) {
                $r = New-Object System.Windows.Controls.RowDefinition
                if ($h -eq '*') { $r.Height = New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star) } else { $r.Height = New-Object System.Windows.GridLength ([double]$h) }
                [void]$g.RowDefinitions.Add($r)
            }
            return $g
        }
        function Update-TestGrid($g) {
            $g.Measure((New-Object System.Windows.Size 400, 600)); $g.Arrange((New-Object System.Windows.Rect 0, 0, 400, 600)); $g.UpdateLayout()
        }
    }
}

Describe 'RestoreReiter: Trenner im XAML' {
    It 'der Trenner splRestore ist ein GridSplitter mit Name, Stil, Tooltip und liegt zwischen Backup-Liste und Modulen' {
        $s = Get-ByName 'splRestore'
        $s | Should -Not -BeNullOrEmpty
        $s.LocalName | Should -Be 'GridSplitter'
        $s.GetAttribute('Style') | Should -Match 'HMSplitter'
        $s.GetAttribute('ToolTip') | Should -Not -BeNullOrEmpty
        $s.GetAttribute('Grid.Row') | Should -Be '1'
        # Backup-Liste in Zeile 0, Modulbereich in Zeile 2, beide mit Mindesthoehe
        (Get-ByName 'dgBackups').ParentNode.GetAttribute('Grid.Row') | Should -Be '0'
        (Get-ByName 'pnlRestoreModules').ParentNode.ParentNode.GetAttribute('Grid.Row') | Should -Be '2'
        foreach ($n in 'rowRestoreList', 'rowRestoreModules') {
            $r = Get-ByName $n
            $r | Should -Not -BeNullOrEmpty
            $r.LocalName | Should -Be 'RowDefinition'
            [double]$r.GetAttribute('MinHeight') | Should -BeGreaterOrEqual 60
        }
        (Get-ByName 'rowRestoreList').ParentNode.ChildNodes[1].GetAttribute('Height') | Should -Be '6'
    }
    It 'der Stil HMSplitter ist einmal im Theme definiert, mit sichtbarem Griff, Mauszeiger und Mausueber-Farbe aus den vorhandenen Farben' {
        $st = @($script:MainXml.SelectNodes("//*[local-name()='Style']") | Where-Object { $_.GetAttribute('Key', $script:NsX) -eq 'HMSplitter' })
        $st.Count | Should -Be 1
        $st[0].InnerXml | Should -Match 'SizeNS'
        $st[0].InnerXml | Should -Match 'x:Name="Grip"'
        $st[0].InnerXml | Should -Match 'IsMouseOver'
        # nur vorhandene Farben, keine neuen Farbwerte im Stil
        $st[0].InnerXml | Should -Not -Match '#[0-9A-Fa-f]{6,8}'
    }
    It 'WAECHTER: jeder GridSplitter in XAML\*.xaml hat einen Namen, den Stil HMSplitter und ist mit Register-HMSplitter angemeldet (gemerkt)' {
        $alle = @()
        foreach ($f in Get-ChildItem (Join-Path $script:Root 'XAML') -Filter *.xaml) {
            $d = New-Object System.Xml.XmlDocument; $d.Load($f.FullName)
            foreach ($n in @($d.SelectNodes("//*[local-name()='GridSplitter']"))) { $alle += [pscustomobject]@{ Datei = $f.Name; Name = $n.GetAttribute('Name', $script:NsX); Style = $n.GetAttribute('Style') } }
        }
        $alle.Count | Should -BeGreaterOrEqual 2
        $ohneName = @($alle | Where-Object { -not $_.Name } | ForEach-Object { $_.Datei })
        $ohneName | Should -BeNullOrEmpty
        @($alle | Where-Object { $_.Style -notmatch 'HMSplitter' } | ForEach-Object { "$($_.Datei) $($_.Name)" }) | Should -BeNullOrEmpty
        $nichtGemerkt = @($alle | Where-Object { $script:Code -notmatch ("Register-HMSplitter\s+-Name\s+'" + [regex]::Escape($_.Name) + "'") } | ForEach-Object { "$($_.Datei) $($_.Name)" })
        $nichtGemerkt | Should -BeNullOrEmpty
    }
    It 'WAECHTER: Trenner in Unterfenstern entstehen nur ueber Get-HMSplitterXaml und sind mit Register-HMWindowSplitter angemeldet (gemerkt)' {
        # ausser in Get-HMSplitterXaml selbst kein <GridSplitter im Skripttext, keiner per New-Object
        $ohneHelfer = $script:Code -replace '(?s)function Get-HMSplitterXaml.*?\n\}', ''
        $ohneHelfer | Should -Not -Match '<GridSplitter'
        $script:Code | Should -Not -Match 'Controls\.GridSplitter'
        $namen = @([regex]::Matches($script:Code, "Get-HMSplitterXaml -Name '([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        $namen.Count | Should -BeGreaterOrEqual 4
        $nichtGemerkt = @($namen | Where-Object { $script:Code -notmatch ("Register-HMWindowSplitter -Window \`$w -Name '[^']+' -Splitter \`$w\.FindName\('" + [regex]::Escape($_) + "'\)") })
        $nichtGemerkt | Should -BeNullOrEmpty
    }
    It 'WAECHTER: jeder Bereich im Hauptfenster mit Listen, der sich Platz teilt (zwei Stern-Spalten/-Zeilen oder Stern und feste Breite ab 100), hat einen Trenner in derselben Richtung' {
        $fehlt = @()
        foreach ($g in @($script:MainXml.SelectNodes("//*[local-name()='Grid']"))) {
            foreach ($kind in 'Row', 'Column') {
                $attr = $(if ($kind -eq 'Row') { 'Height' } else { 'Width' })
                $defs = @($g.SelectNodes("./*[local-name()='Grid.$($kind)Definitions']/*"))
                $stars = @($defs | Where-Object { $_.GetAttribute($attr) -match '\*$' -or $_.GetAttribute($attr) -eq '' }).Count
                $fixed = @($defs | Where-Object { $_.GetAttribute($attr) -match '^\d{3,}$' }).Count
                if ($stars -lt 2 -and -not ($stars -ge 1 -and $fixed)) { continue }
                if (-not @($g.SelectNodes(".//*[local-name()='DataGrid' or local-name()='ListBox' or local-name()='ListView' or local-name()='ScrollViewer']")).Count) { continue }
                $stil = $(if ($kind -eq 'Row') { '^\{StaticResource HMSplitter\}$' } else { '^\{StaticResource HMSplitterV\}$' })
                $spl = @($g.SelectNodes("./*[local-name()='GridSplitter']") | Where-Object { $_.GetAttribute('Style') -match $stil })
                if (-not $spl.Count) { $fehlt += "$kind-Raster mit $(@($g.SelectNodes('.//*[@*[local-name()=''Name'']]') | Select-Object -First 1 | ForEach-Object { $_.GetAttribute('Name', $script:NsX) }))" }
            }
        }
        $fehlt | Should -BeNullOrEmpty
    }
    It 'WAECHTER: jedes Fenster im Skripttext, das sich in der Groesse aendern laesst, hat den Anfasser (CanResizeWithGrip)' {
        $ohne = @()
        foreach ($f in $script:Files) {
            $t = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
            foreach ($m in [regex]::Matches($t, '<Window\s[^>]*>')) {
                $rm = [regex]::Match($m.Value, 'ResizeMode="([^"]+)"').Groups[1].Value
                if ($rm -ne 'NoResize' -and $rm -ne 'CanResizeWithGrip') { $ohne += "$($f.Name): $([regex]::Match($m.Value, 'Title="([^"]*)"').Groups[1].Value)" }
            }
        }
        $ohne | Should -BeNullOrEmpty
    }
    It 'die neuen Trenner im Hauptfenster sind angemeldet: App-Updates (Zeilen und Spalten), Server-Backup, rechte Spalte von Backup und Restore in Pixeln' {
        $script:Code | Should -Match "Register-HMSplitter -Name 'splAuHistory' -Splitter \`$ui\.splAuHistory -First \`$ui\.rowAuList -Second \`$ui\.rowAuHistory"
        $script:Code | Should -Match "Register-HMSplitter -Name 'splAuSide' -Splitter \`$ui\.splAuSide -First \`$ui\.colAuList -Second \`$ui\.colAuSide"
        $script:Code | Should -Match "Register-HMSplitter -Name 'splSbSide' -Splitter \`$ui\.splSbSide -First \`$ui\.colSbVms -Second \`$ui\.colSbHistory"
        $script:Code | Should -Match "Register-HMSplitter -Name 'splBackupSide' -Splitter \`$ui\.splBackupSide -First \`$ui\.colBackupSide -Min 220"
        $script:Code | Should -Match "Register-HMSplitter -Name 'splRestoreSide' -Splitter \`$ui\.splRestoreSide -First \`$ui\.colRestoreSide -Min 220"
        # Ueberschrift VERLAUF liegt im unteren Bereich, nicht in einer eigenen Zeile zwischen Liste und Trenner
        (Get-ByName 'dgAuHistory').ParentNode.LocalName | Should -Be 'DockPanel'
        (Get-ByName 'splAuHistory').GetAttribute('Grid.Row') | Should -Be '2'
    }
    It 'Mehrere-PCs-Fenster im Auswahl-Modus: Trenner aus, Spalte auf 0, kein Merken (der Wert wuerde die Spalte wieder zeigen)' {
        $t = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\Tools-Multi.ps1') -Raw -Encoding UTF8
        $t | Should -Match "FindName\('splMultiAct'\)\.Visibility = 'Collapsed'"
        $t | Should -Match "(?s)\} else \{\s*Register-HMWindowSplitter -Window \`$w -Name 'MultiDialog\.splMultiAct'"
    }
    It 'die beiden Trenner sind registriert: Konsole in Pixeln mit Mindesthoehe und altem Schluessel, Restore als Anteil mit beiden Zeilen' {
        $script:Code | Should -Match "Register-HMSplitter -Name 'splConsole' -Splitter \`$ui\.splConsole -First \`$ui\.rowConsole -Min 90 -LegacyKey 'ConsoleHeight'"
        $script:Code | Should -Match "Register-HMSplitter -Name 'splRestore' -Splitter \`$ui\.splRestore -First \`$ui\.rowRestoreList -Second \`$ui\.rowRestoreModules"
        # Anmeldung vor dem Wiederherstellen beim Start
        $script:Code.IndexOf("Register-HMSplitter -Name 'splRestore'") | Should -BeLessThan $script:Code.IndexOf("`nRestore-HMWindowState")
    }
    It 'beim Beenden und beim Start werden die Trenner mitgespeichert und -gelesen' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\UI-Shell.ps1'), [ref]$null, [ref]$null)
        $txt = @{}
        foreach ($n in 'Save-HMWindowState', 'Restore-HMWindowState') { $txt[$n] = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0].Extent.Text }
        $txt['Save-HMWindowState'] | Should -Match 'Get-HMSplitterSnapshot'
        $txt['Restore-HMWindowState'] | Should -Match 'Restore-HMSplitters'
    }
    It 'das XAML laedt unter dieser PowerShell-Version (XamlReader), Trenner und Zeilen sind da' -Skip:(-not $script:StaD) {
        $w = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $script:MainXml))
        try {
            foreach ($n in 'splConsole', 'splRestore') {
                $s = $w.FindName($n)
                $s | Should -BeOfType [System.Windows.Controls.GridSplitter]
                $s.Cursor | Should -Be ([System.Windows.Input.Cursors]::SizeNS)
                "$($s.ToolTip)" | Should -Not -BeNullOrEmpty
                $s.Height | Should -BeGreaterOrEqual 6
            }
            $w.FindName('rowRestoreList').MinHeight | Should -BeGreaterOrEqual 60
            $w.FindName('rowRestoreModules').MinHeight | Should -BeGreaterOrEqual 60
            $w.FindName('rowConsole').MinHeight | Should -BeGreaterOrEqual 60
        } finally { $w = $null }
    }
}

Describe 'RestoreReiter: Trenner merken' {
    BeforeEach {
        if ($script:Sta) {
            $script:HMSplitters = [ordered]@{}
            $script:ConfigDir = Join-Path $TestDrive ('cfg' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            $script:StateFile = Join-Path $script:ConfigDir 'WindowState.json'
        }
    }
    It 'Gueltigkeit: Anteil nur 0,1 bis 0,9, Pixel zwischen Min und Max, Text und Unsinn werden verworfen' -Skip:(-not $script:StaD) {
        Test-HMSplitterValue 'Ratio' 0.5 0 0 | Should -Be 0.5
        Test-HMSplitterValue 'Ratio' '0,25' 0 0 | Should -Be 0.25
        foreach ($v in 0, 0.05, 0.95, 1, -3, 7, 'abc', '', $null, [double]::NaN, [double]::PositiveInfinity) { Test-HMSplitterValue 'Ratio' $v 0 0 | Should -BeNullOrEmpty }
        Test-HMSplitterValue 'Pixel' 200 90 2000 | Should -Be 200
        foreach ($v in 0, 89.9, 2000.1, -5, 'x', $null) { Test-HMSplitterValue 'Pixel' $v 90 2000 | Should -BeNullOrEmpty }
    }
    It 'Anteil: speichern, Datei hat Splitters.<Name>, danach in neuem Raster wiederherstellen (Sterngewichte, wachsen mit dem Fenster)' -Skip:(-not $script:StaD) {
        $g = New-TestGrid @('*', '6', '*'); $spl = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splT' -Splitter $spl -First $g.RowDefinitions[0] -Second $g.RowDefinitions[2]
        $g.RowDefinitions[0].Height = New-Object System.Windows.GridLength 3, ([System.Windows.GridUnitType]::Star)   # Anwender zieht: 3 : 1
        Update-TestGrid $g
        Save-HMSplitterState
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [double]$j.Splitters.splT | Should -BeGreaterThan 0.74
        [double]$j.Splitters.splT | Should -BeLessThan 0.76
        # neues Raster, gleiche Anmeldung: Start stellt wieder her
        $script:HMSplitters = [ordered]@{}
        $g2 = New-TestGrid @('*', '6', '*'); $spl2 = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splT' -Splitter $spl2 -First $g2.RowDefinitions[0] -Second $g2.RowDefinitions[2]
        Restore-HMSplitters (Read-JsonFile $script:StateFile)
        $g2.RowDefinitions[0].Height.IsStar | Should -BeTrue
        $g2.RowDefinitions[2].Height.IsStar | Should -BeTrue
        ($g2.RowDefinitions[0].Height.Value / ($g2.RowDefinitions[0].Height.Value + $g2.RowDefinitions[2].Height.Value)) | Should -BeGreaterThan 0.74
        Update-TestGrid $g2
        [Math]::Round($g2.RowDefinitions[0].ActualHeight / $g2.RowDefinitions[2].ActualHeight, 1) | Should -Be 3
    }
    It 'Pixel (Konsole): speichern mit altem Schluessel ConsoleHeight, wiederherstellen als feste Hoehe' -Skip:(-not $script:StaD) {
        $g = New-TestGrid @('*', '6', '200'); $spl = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splK' -Splitter $spl -First $g.RowDefinitions[2] -Min 90 -LegacyKey 'ConsoleHeight'
        $g.RowDefinitions[2].Height = New-Object System.Windows.GridLength 260
        Update-TestGrid $g
        Save-HMSplitterState
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [double]$j.Splitters.splK | Should -Be 260
        [double]$j.ConsoleHeight | Should -Be 260
        $script:HMSplitters = [ordered]@{}
        $g2 = New-TestGrid @('*', '6', '200'); $spl2 = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splK' -Splitter $spl2 -First $g2.RowDefinitions[2] -Min 90 -LegacyKey 'ConsoleHeight'
        Restore-HMSplitters (Read-JsonFile $script:StateFile)
        $g2.RowDefinitions[2].Height.IsAbsolute | Should -BeTrue
        $g2.RowDefinitions[2].Height.Value | Should -Be 260
    }
    It 'Datei einer aelteren Version (nur ConsoleHeight) wird gelesen' -Skip:(-not $script:StaD) {
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        '{ "Left": 10, "Top": 10, "Width": 1200, "Height": 800, "Maximized": false, "ConsoleHeight": 310 }' | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
        $g = New-TestGrid @('*', '6', '200'); $spl = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splK' -Splitter $spl -First $g.RowDefinitions[2] -Min 90 -LegacyKey 'ConsoleHeight'
        Restore-HMSplitters (Read-JsonFile $script:StateFile)
        $g.RowDefinitions[2].Height.Value | Should -Be 310
    }
    It 'unsinnige gemerkte Werte werden verworfen, der Standard aus dem XAML bleibt' -Skip:(-not $script:StaD) {
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        '{ "Splitters": { "splT": 7, "splK": 50000 }, "ConsoleHeight": 3 }' | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
        $g = New-TestGrid @('*', '6', '*', '6', '200')
        Register-HMSplitter -Name 'splT' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.RowDefinitions[0] -Second $g.RowDefinitions[2]
        Register-HMSplitter -Name 'splK' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.RowDefinitions[4] -Min 90 -LegacyKey 'ConsoleHeight'
        Restore-HMSplitters (Read-JsonFile $script:StateFile)
        $g.RowDefinitions[0].Height.Value | Should -Be 1
        $g.RowDefinitions[2].Height.Value | Should -Be 1
        $g.RowDefinitions[4].Height.Value | Should -Be 200
        # auch kaputtes JSON und fehlende Datei werfen nichts
        { Restore-HMSplitters $null } | Should -Not -Throw
        'kein json' | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
        { Restore-HMSplitters (Read-JsonFile $script:StateFile) } | Should -Not -Throw
    }
    It 'ein nicht sichtbarer Reiter (Hoehe 0) ueberschreibt den gemerkten Wert nicht, andere Schluessel der Datei bleiben' -Skip:(-not $script:StaD) {
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        '{ "Width": 1111, "Splitters": { "splT": 0.3 } }' | Set-Content -LiteralPath $script:StateFile -Encoding UTF8
        $g = New-TestGrid @('*', '6', '*')   # nie angeordnet: ActualHeight 0
        Register-HMSplitter -Name 'splT' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.RowDefinitions[0] -Second $g.RowDefinitions[2]
        Save-HMSplitterState
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [double]$j.Splitters.splT | Should -Be 0.3
        [double]$j.Width | Should -Be 1111
    }
    It 'Loslassen des Trenners (DragCompleted) speichert' -Skip:(-not $script:StaD) {
        $g = New-TestGrid @('*', '6', '*'); $spl = New-Object System.Windows.Controls.GridSplitter
        Register-HMSplitter -Name 'splT' -Splitter $spl -First $g.RowDefinitions[0] -Second $g.RowDefinitions[2]
        Update-TestGrid $g
        Test-Path -LiteralPath $script:StateFile | Should -BeFalse
        $spl.RaiseEvent((New-Object System.Windows.Controls.Primitives.DragCompletedEventArgs 0, 0, $false))
        Test-Path -LiteralPath $script:StateFile | Should -BeTrue
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [Math]::Round([double]$j.Splitters.splT, 2) | Should -Be 0.5
    }
    It 'Anteil auch fuer Spalten (senkrechter Trenner): Breite wird gemerkt und wiederhergestellt' -Skip:(-not $script:StaD) {
        $g = New-Object System.Windows.Controls.Grid
        foreach ($wd in 1, 6, 1) { $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = $(if ($wd -eq 6) { New-Object System.Windows.GridLength 6 } else { New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star) }); [void]$g.ColumnDefinitions.Add($c) }
        Register-HMSplitter -Name 'splC' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.ColumnDefinitions[0] -Second $g.ColumnDefinitions[2]
        $g.ColumnDefinitions[0].Width = New-Object System.Windows.GridLength 3, ([System.Windows.GridUnitType]::Star)
        $g.Measure((New-Object System.Windows.Size 406, 100)); $g.Arrange((New-Object System.Windows.Rect 0, 0, 406, 100)); $g.UpdateLayout()
        Save-HMSplitterState
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [double]$j.Splitters.splC | Should -BeGreaterThan 0.74
        $script:HMSplitters = [ordered]@{}
        $g2 = New-Object System.Windows.Controls.Grid
        foreach ($wd in 1, 6, 1) { $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star); [void]$g2.ColumnDefinitions.Add($c) }
        Register-HMSplitter -Name 'splC' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g2.ColumnDefinitions[0] -Second $g2.ColumnDefinitions[2]
        Restore-HMSplitters (Read-JsonFile $script:StateFile)
        $g2.ColumnDefinitions[0].Width.Value | Should -BeGreaterThan 0.74
        $g2.ColumnDefinitions[2].Width.Value | Should -BeLessThan 0.26
    }
    It 'ein dritter Trenner braucht nur die Anmeldung (zwei Trenner nebeneinander in einer Datei)' -Skip:(-not $script:StaD) {
        $g = New-TestGrid @('*', '6', '*', '6', '120')
        Register-HMSplitter -Name 'a' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.RowDefinitions[0] -Second $g.RowDefinitions[2]
        Register-HMSplitter -Name 'b' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.RowDefinitions[4] -Min 60
        Update-TestGrid $g
        Save-HMSplitterState
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        @($j.Splitters.PSObject.Properties.Name | Sort-Object) | Should -Be @('a', 'b')
    }
    It 'Unterfenster: gemerkter Wert wird beim Anmelden gesetzt, beim Schliessen gespeichert und der Eintrag entfernt (Fenster wird nicht gezeigt)' -Skip:(-not $script:StaD) {
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        [IO.File]::WriteAllText($script:StateFile, '{"Width":900,"Splitters":{"Fenster.splL":260,"Fenster.splA":0.7}}')
        $win = New-Object System.Windows.Window
        $g = New-Object System.Windows.Controls.Grid
        foreach ($wd in 330, 10, 0) { $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = $(if ($wd) { New-Object System.Windows.GridLength $wd } else { New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star) }); [void]$g.ColumnDefinitions.Add($c) }
        $g2 = New-TestGrid @('*', '6', '*')
        Register-HMWindowSplitter -Window $win -Name 'Fenster.splL' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.ColumnDefinitions[0] -Min 200
        Register-HMWindowSplitter -Window $win -Name 'Fenster.splA' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g2.RowDefinitions[0] -Second $g2.RowDefinitions[2]
        $g.ColumnDefinitions[0].Width.Value | Should -Be 260
        $g2.RowDefinitions[0].Height.Value | Should -Be 0.7
        $g2.RowDefinitions[0].Height.IsStar | Should -BeTrue
        @($script:HMSplitters.Keys) | Should -Contain 'Fenster.splL'
        Close-HMWindowSplitters $win
        @($script:HMSplitters.Keys) | Should -Not -Contain 'Fenster.splL'
        @($script:HMSplitters.Keys) | Should -Not -Contain 'Fenster.splA'
        $script:HMWindowSplitters.Count | Should -Be 0
        # nicht angeordnet (Fenster nie gezeigt): der gemerkte Wert bleibt in der Datei, andere Angaben bleiben
        $j = Get-Content -LiteralPath $script:StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        [double]$j.Splitters.'Fenster.splL' | Should -Be 260
        [double]$j.Width | Should -Be 900
    }
    It 'Unterfenster: ungueltiger gemerkter Wert (ausserhalb Min) wird verworfen, der Standard aus dem XAML bleibt' -Skip:(-not $script:StaD) {
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        [IO.File]::WriteAllText($script:StateFile, '{"Splitters":{"Fenster.splL":50}}')
        $win = New-Object System.Windows.Window
        $g = New-Object System.Windows.Controls.Grid
        $c = New-Object System.Windows.Controls.ColumnDefinition; $c.Width = New-Object System.Windows.GridLength 330; [void]$g.ColumnDefinitions.Add($c)
        Register-HMWindowSplitter -Window $win -Name 'Fenster.splL' -Splitter (New-Object System.Windows.Controls.GridSplitter) -First $g.ColumnDefinitions[0] -Min 200
        $g.ColumnDefinitions[0].Width.Value | Should -Be 330
        Close-HMWindowSplitters $win
    }
    It 'Get-HMSplitterXaml: laedt als GridSplitter, senkrecht oder waagerecht, mit Name, Spalte und Griff' -Skip:(-not $script:StaD) {
        foreach ($v in $true, $false) {
            $x = '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">' + $(if ($v) { Get-HMSplitterXaml -Name 'sX' -Column 1 -Vertical } else { Get-HMSplitterXaml -Name 'sX' -Row 1 }) + '</Grid>'
            $g = [System.Windows.Markup.XamlReader]::Parse($x)
            $s = $g.FindName('sX')
            $s | Should -BeOfType [System.Windows.Controls.GridSplitter]
            "$($s.ToolTip)" | Should -Not -BeNullOrEmpty
            if ($v) { $s.ResizeDirection | Should -Be 'Columns'; [System.Windows.Controls.Grid]::GetColumn($s) | Should -Be 1; $s.Cursor | Should -Be ([System.Windows.Input.Cursors]::SizeWE) }
            else { $s.ResizeDirection | Should -Be 'Rows'; [System.Windows.Controls.Grid]::GetRow($s) | Should -Be 1; $s.Cursor | Should -Be ([System.Windows.Input.Cursors]::SizeNS) }
        }
    }
}

Describe 'RestoreReiter: Alle und Keine' {
    It 'die Knoepfe stehen in der Kopfzeile des Modulbereichs, haben Tooltip und Stil, sind anfangs gesperrt und einzeln beschriftet' {
        foreach ($n in 'btnRestoreAllOn', 'btnRestoreAllOff') {
            $b = Get-ByName $n
            $b | Should -Not -BeNullOrEmpty
            $b.LocalName | Should -Be 'Button'
            $b.GetAttribute('ToolTip') | Should -Not -BeNullOrEmpty
            $b.GetAttribute('Style') | Should -Match 'BtnDefault'
            $b.GetAttribute('IsEnabled') | Should -Be 'False'
            # Kopfzeile des Modulbereichs: Leiste oben im DockPanel in Zeile 2
            $b.ParentNode.GetAttribute('DockPanel.Dock') | Should -Be 'Top'
            $b.ParentNode.ParentNode.GetAttribute('Grid.Row') | Should -Be '2'
        }
        (Get-ByName 'btnRestoreAllOn').GetAttribute('Content') | Should -Be 'Alle'
        (Get-ByName 'btnRestoreAllOff').GetAttribute('Content') | Should -Be 'Keine'
        (Get-ByName 'btnRestoreAllOn').GetAttribute('ToolTip') | Should -Not -Be (Get-ByName 'btnRestoreAllOff').GetAttribute('ToolTip')
    }
    It 'beide Knoepfe haben einen Handler, der nur die Module des Restore schaltet (nicht die Optionen)' {
        $script:Code | Should -Match '\$ui\.btnRestoreAllOn\.Add_Click\(\{ \[void\]\(Set-HMModuleChecks \$script:RestoreChecks \$true\) \}\)'
        $script:Code | Should -Match '\$ui\.btnRestoreAllOff\.Add_Click\(\{ \[void\]\(Set-HMModuleChecks \$script:RestoreChecks \$false\) \}\)'
        # Optionen (Neuere behalten, Nacharbeiten) sind eigene Haken, nicht in RestoreChecks
        $script:Code | Should -Not -Match 'RestoreChecks\[''chk'
    }
    It 'Set-HMModuleChecks schaltet nur waehlbare Module: gesperrte und ausgeblendete bleiben, "mit Fehlern gesichert" wird mitgeschaltet; Aktualisierung genau einmal' -Skip:(-not $script:StaD) {
        $store = @{}
        for ($i = 1; $i -le 40; $i++) {
            $row = New-Object System.Windows.Controls.Grid
            $cb = New-Object System.Windows.Controls.CheckBox; $cb.IsChecked = $false
            [void]$row.Children.Add($cb); $store["M$i"] = $cb
        }
        $store['M2'].IsEnabled = $false                 # im Backup nicht vorhanden: gesperrt
        $store['M3'].Parent.Visibility = 'Collapsed'    # ausgeblendete Zeile
        $store['M4'].Content = 'Modul (mit Fehlern gesichert)'   # mit Fehlern gesichert, aber waehlbar
        $script:Refresh = 0
        $n = Set-HMModuleChecks $store $true { $script:Refresh++ }
        $script:Refresh | Should -Be 1
        $n | Should -Be 38
        $store['M1'].IsChecked | Should -BeTrue
        $store['M2'].IsChecked | Should -BeFalse
        $store['M3'].IsChecked | Should -BeFalse
        $store['M4'].IsChecked | Should -BeTrue
        $script:Refresh = 0
        $n = Set-HMModuleChecks $store $false { $script:Refresh++ }
        $script:Refresh | Should -Be 1
        $n | Should -Be 38
        @($store.Keys | Where-Object { $store[$_].IsChecked }) | Should -BeNullOrEmpty
        # ohne Aenderung: nichts geaendert, Aktualisierung trotzdem einmal (Aufrufer entscheidet)
        $script:Refresh = 0
        (Set-HMModuleChecks $store $false { $script:Refresh++ }) | Should -Be 0
        $script:Refresh | Should -Be 1
    }
    It 'mit den echten Funktionen: nach Alle sind genau die Module des Backups angehakt, nach Keine keines (Fehler-Module bleiben waehlbar)' -Skip:(-not $script:StaD) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'HUMig.ps1'), [ref]$null, [ref]$null)
        function Get-ConsoleBrush { param($c) New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($c)) }
        foreach ($n in 'Build-ModulePanel', 'Set-HMRestoreModulesForBackup', 'Set-HMRestoreCheckMark', 'Get-CheckedModules', 'New-Brush') { . ([scriptblock]::Create(@($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0].Extent.Text)) }
        function Get-HMModuleErrorHint { param($m) 'Hinweis' }
        $script:UserMode = $false
        $script:Groups = @('Profil', 'Browser')
        $script:Modules = @(
            [pscustomobject]@{ Id = 'Profile'; Name = 'Benutzerprofil'; Group = 'Profil'; Show = $true; Default = $true },
            [pscustomobject]@{ Id = 'Info'; Name = 'Info'; Group = 'Profil'; Show = $true; Default = $true },
            [pscustomobject]@{ Id = 'Edge'; Name = 'Edge'; Group = 'Browser'; Show = $true; Default = $true },
            [pscustomobject]@{ Id = 'Chrome'; Name = 'Chrome'; Group = 'Browser'; Show = $true; Default = $true })
        $script:RestoreChecks = @{}
        $ui = @{ pnlRestoreModules = New-Object System.Windows.Controls.StackPanel }
        Build-ModulePanel $ui.pnlRestoreModules $script:RestoreChecks -Restore
        $bk = [pscustomobject]@{ Modules = @('Profile', 'Info', 'Chrome'); ErrorModules = @('Chrome'); Manifest = [pscustomobject]@{ Modules = @([pscustomobject]@{ Id = 'Chrome' }) } }
        [void](Set-HMRestoreModulesForBackup $bk)
        [void](Set-HMModuleChecks $script:RestoreChecks $false)
        @(Get-CheckedModules $script:RestoreChecks) | Should -BeNullOrEmpty
        [void](Set-HMModuleChecks $script:RestoreChecks $true)
        @(Get-CheckedModules $script:RestoreChecks | ForEach-Object { $_.Id } | Sort-Object) | Should -Be @('Chrome', 'Info', 'Profile')
        $script:RestoreChecks['Edge'].IsChecked | Should -BeFalse   # nicht im Backup
    }
    It 'Update-HMRestoreSelButtons: nur bei genau einem markierten Backup bedienbar' -Skip:(-not $script:StaD) {
        $ui = @{
            btnRestoreAllOn = New-Object System.Windows.Controls.Button; btnRestoreAllOff = New-Object System.Windows.Controls.Button
            dgBackups = [pscustomobject]@{ SelectedItems = @() }
        }
        Update-HMRestoreSelButtons
        $ui.btnRestoreAllOn.IsEnabled | Should -BeFalse
        $ui.dgBackups.SelectedItems = @('a')
        Update-HMRestoreSelButtons
        $ui.btnRestoreAllOn.IsEnabled | Should -BeTrue
        $ui.btnRestoreAllOff.IsEnabled | Should -BeTrue
        $ui.dgBackups.SelectedItems = @('a', 'b')
        Update-HMRestoreSelButtons
        $ui.btnRestoreAllOff.IsEnabled | Should -BeFalse
    }
    It 'die Auswahl-Aenderung im Restore ruft Update-HMRestoreSelButtons auf' {
        $script:Code | Should -Match '(?s)\$ui\.dgBackups\.Add_SelectionChanged\(\{\s+Update-HMBackupMultiUi\s+Update-HMRestoreSelButtons'
    }
}
