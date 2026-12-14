#Requires -Version 5.1
# Pester-Tests (Pester 5): Fernwartung von PCs ohne AD-Domaene (2.1.39)
#  1. Fernwartung aktivieren: eigene Rueckfrage "lokale Admin-Konten freigeben" nur lokal und nur ohne AD-Domaene,
#     Skript setzt LocalAccountTokenFilterPolicy nur nach dieser Rueckfrage und prueft die Domaene am PC selbst
#  2. Fehlerhinweise: RPC-Server nicht verfuegbar, Zugriff verweigert (auch ohne WinRM-Stichwoerter), Name nicht aufloesbar
#  3. Admin-Freigabe C$ beim Verbinden mit den Remote-Anmeldedaten pruefen
#  4. App-Updates: Programm mit Eintrag fuer alle Benutzer, das winget als SYSTEM nicht findet, wandert nicht ins Benutzerkonto
# Die ECHTEN Funktionen kommen per AST aus den Programmdateien. Ohne Adminrechte, ohne Netz, ohne Aenderung am PC.

BeforeAll {
    $script:Root = $(if ($env:HMFW_ROOT) { $env:HMFW_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    function Get-FwAst([string]$Rel) {
        $tk = $null; $er = $null
        return [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $Rel), [ref]$tk, [ref]$er)
    }
    function Get-FwFunction($Ast, [string]$Name) {
        $fn = $Ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $Name }, $true)
        if (-not $fn) { throw "Funktion $Name fehlt" }
        return $fn.Extent.Text
    }
    $script:SysAst = Get-FwAst 'Functions\Tools-System.ps1'
    $script:EngAst = Get-FwAst 'Functions\Migration-Engine.ps1'
    $script:WrkAst = Get-FwAst 'Functions\AppUpdates-Worker.ps1'
    # Skripttext fuer den Ziel-PC (Zuweisung $script:HMEnableAllClientScript)
    $asg = $script:SysAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMEnableAllClientScript' }, $true)
    $script:ClientText = $asg.Right.Expression.Value
    $src = @()
    foreach ($n in @('Get-HMTokenFilterQuestion', 'Get-HMEnableClientText', 'Start-HMEnableRemote')) { $src += Get-FwFunction $script:SysAst $n }
    foreach ($n in @('Test-HMIsLocal', 'Get-HMNameError')) { $src += Get-FwFunction $script:EngAst $n }
    foreach ($n in @('ConvertTo-WKey', 'Get-WScopeInfo', 'Get-WScope')) { $src += Get-FwFunction $script:WrkAst $n }
    . ([scriptblock]::Create(($src -join "`n")))
    $script:HMEnableAllClientScript = $script:ClientText
    . (Join-Path $script:Root 'Functions\UI-Common.ps1')
}

Describe 'Fernwartung aktivieren: lokale Admin-Konten freigeben' {
    BeforeAll {
        function Get-TargetComputer { $script:Target }
        function Confirm-Action { param($Message, $Title) $script:Asked.Add("$Title|$Message"); if ($Title -eq 'Fernwartung aktivieren') { return $true }; return $script:Answer }
        function Out-Console { param($t, $l) $script:Lines.Add("$t") }
        function Invoke-AsyncCommand { param($ScriptBlock, $ArgumentList, $TimeoutSec, $State, $OnComplete) $script:Runs.Add($ArgumentList) }
        function Get-CimInstance { param($ClassName, $ErrorAction) if ($script:CimFails) { throw 'kein WMI' }; [pscustomobject]@{ PartOfDomain = $script:InDomain } }
    }
    BeforeEach {
        $script:Asked = New-Object System.Collections.Generic.List[string]
        $script:Lines = New-Object System.Collections.Generic.List[string]
        $script:Runs = New-Object System.Collections.Generic.List[object]
        $script:RemoteCred = $null; $script:CimFails = $false; $script:Answer = $true
    }
    It 'lokal ohne Domaene: eigene Rueckfrage, bei Ja geht der Schalter mit' {
        $script:Target = $env:COMPUTERNAME; $script:InDomain = $false
        Start-HMEnableRemote
        @($script:Asked | Where-Object { $_ -like 'Lokale Admin-Konten freigeben|*' }).Count | Should -Be 1
        $script:Runs.Count | Should -Be 1
        "$($script:Runs[0][1])" | Should -BeLike '$HMSetTokenFilter = $true*'
        ($script:Lines -join ' ') | Should -Match 'mit Freigabe lokaler Admin-Konten'
    }
    It 'lokal ohne Domaene: bei Nein laeuft die Fernwartung ohne den Schalter' {
        $script:Target = $env:COMPUTERNAME; $script:InDomain = $false; $script:Answer = $false
        Start-HMEnableRemote
        $script:Runs.Count | Should -Be 1
        "$($script:Runs[0][1])" | Should -Be $script:ClientText
    }
    It 'lokal in einer Domaene: keine Zusatzfrage, kein Schalter' {
        $script:Target = $env:COMPUTERNAME; $script:InDomain = $true
        Start-HMEnableRemote
        @($script:Asked | Where-Object { $_ -like 'Lokale Admin-Konten freigeben|*' }).Count | Should -Be 0
        "$($script:Runs[0][1])" | Should -Be $script:ClientText
    }
    It 'Domaene nicht lesbar: im Zweifel keine Zusatzfrage' {
        $script:Target = $env:COMPUTERNAME; $script:CimFails = $true
        Start-HMEnableRemote
        @($script:Asked | Where-Object { $_ -like 'Lokale Admin-Konten freigeben|*' }).Count | Should -Be 0
        "$($script:Runs[0][1])" | Should -Be $script:ClientText
    }
    It 'entfernter PC: keine Zusatzfrage, kein Schalter' {
        $script:Target = 'ANDERER-PC-XYZ'; $script:InDomain = $false
        Start-HMEnableRemote
        @($script:Asked | Where-Object { $_ -like 'Lokale Admin-Konten freigeben|*' }).Count | Should -Be 0
        "$($script:Runs[0][1])" | Should -Be $script:ClientText
        ($script:Lines -join ' ') | Should -Match '\(ueber WMI\)'
    }
    It 'Rueckfrage nennt Wert, Folge, Entra-Geraete und dass HUMig es nicht zuruecknimmt' {
        $q = Get-HMTokenFilterQuestion 'PC1'
        $q | Should -Match 'LocalAccountTokenFilterPolicy = 1'
        $q | Should -Match 'volle Adminrechte'
        $q | Should -Match 'Entra'
        $q | Should -Match 'nimmt das nicht zurueck'
    }
    It 'Skript setzt den Wert nur mit Schalter und nur ohne Domaene, mit altem Wert im Protokoll' {
        $t = $script:ClientText
        $t | Should -Match 'Get-Variable -Name HMSetTokenFilter'
        $i = $t.IndexOf('HMSetTokenFilter'); $d = $t.IndexOf('PartOfDomain'); $s = $t.IndexOf('New-ItemProperty -Path $tp -Name LocalAccountTokenFilterPolicy')
        ($i -ge 0 -and $d -gt $i -and $s -gt $d) | Should -BeTrue
        $t | Should -Match 'vorher: '
        @([regex]::Matches($t, 'LocalAccountTokenFilterPolicy -PropertyType')).Count | Should -Be 1
    }
    It 'Skript mit Schalter laesst sich fehlerfrei parsen' {
        $tk = $null; $er = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput((Get-HMEnableClientText $true), [ref]$tk, [ref]$er)
        @($er).Count | Should -Be 0
    }
    It 'Mehrfachauswahl setzt den Wert nie (kein Schalter im Aufruf)' {
        $m = Get-Content (Join-Path $script:Root 'Functions\Tools-Multi.ps1') -Raw
        $m | Should -Not -Match 'HMSetTokenFilter|Get-HMEnableClientText'
    }
}

Describe 'Fehlerhinweise bei der Fernwartung' {
    It 'RPC-Server nicht verfuegbar fuehrt auf die WMI-Firewall und den Weg ueber Lokal' {
        $r = Format-RemoteError 'Der RPC-Server ist nicht verfügbar.'
        $r | Should -Match 'WMI nicht erreichbar'
        $r | Should -Match 'Lokal waehlen'
    }
    It 'RPC als HRESULT' { Format-RemoteError 'Fehler 0x800706BA' | Should -Match 'WMI nicht erreichbar' }
    It 'RPC-Hinweis nennt auch einen ausgeschalteten PC' { Format-RemoteError 'Der RPC-Server ist nicht verfügbar.' | Should -Match 'PC aus bzw\. nicht im Netz' }
    It 'Werkzeuge und lokale Ziele deuten Zugriffsfehler nicht als Fernzugriff' {
        $t = Get-Content (Join-Path $script:Root 'Functions\Tools-System.ps1') -Raw
        $t | Should -Match "Out-Console \(Format-RemoteError `"\`$r`"\) 'Error'; return \}"
        $t | Should -Match '-Remote:\(-not \(Test-HMIsLocal \$comp\)\)'
        (Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw) | Should -Match '-Remote:\(-not \(Test-HMIsLocal \$comp\)\)'
    }
    It 'Zugriff verweigert von DCOM (ohne WinRM-Stichwort) wird mit -Remote gedeutet' {
        $r = Format-RemoteError 'Zugriff verweigert ' -Remote
        $r | Should -Match 'lokale Admin-Konten freigeben'
    }
    It 'ohne -Remote bleibt ein Zugriffsfehler ohne Fernbezug unveraendert' {
        Format-RemoteError 'Zugriff verweigert' | Should -Be 'Zugriff verweigert'
    }
    It 'Praefix FEHLER bleibt erhalten' {
        $r = Format-RemoteError 'FEHLER: WMI/DCOM (Port 135) nicht erreichbar oder kein Zugriff (Der RPC-Server ist nicht verfügbar. ).' -Remote
        $r | Should -BeLike 'FEHLER: WMI nicht erreichbar*'
    }
    It 'Text schon gedeutet: kein zweites Ersetzen' {
        $t = ($script:RemoteErrorMap | Where-Object { $_.T -like 'WMI nicht erreichbar*' }).T
        Format-RemoteError "FEHLER: $t" -Remote | Should -Be "FEHLER: $t"
    }
    It 'Name nicht aufloesbar: eigene Meldung, IP und eigener PC gehen durch' {
        Get-HMNameError 'gibt-es-nicht-hmtest.invalid' | Should -Match 'nicht aufloesbar \(DNS\)'
        Get-HMNameError '10.0.0.5' | Should -Be ''
        Get-HMNameError $env:COMPUTERNAME | Should -Be ''
        Get-HMNameError 'localhost' | Should -Be ''
        Get-HMNameError '' | Should -Be ''
    }
    It 'Meldung zum DNS wird nicht als Zugriffsfehler umgedeutet' {
        $t = Get-HMNameError 'gibt-es-nicht-hmtest.invalid'
        Format-RemoteError $t -Remote | Should -Be $t
    }
    It 'Verbinden prueft zuerst den Namen und deutet den Fehler' {
        $h = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        $h | Should -Match '\$dn = Get-HMNameError \$comp'
        $h | Should -Match 'nicht lesbar: \$\(Format-RemoteError "\$\(\$r\.Error\)" -Remote:'
    }
    It 'Fernwartung aktivieren prueft den Namen vor dem DCOM-Start' {
        $j = $script:SysAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:RS_EnableAllJob' }, $true).Extent.Text
        $j.IndexOf('nicht aufloesbar (DNS)') | Should -BeLessThan $j.IndexOf('New-CimSession')
        $j | Should -Not -Match 'Dann nur per GPO'
    }
}

Describe 'Admin-Freigabe C$ mit Anmeldedaten pruefen' {
    BeforeAll { $script:ShareFn = Get-FwFunction $script:EngAst 'Test-HMAdminShare' }
    It 'ohne Anmeldedaten wie bisher Test-Path' { $script:ShareFn | Should -Match 'if \(-not \$Credential\) \{ return \[bool\]\(Test-Path' }
    It 'mit Anmeldedaten keine Pruefung mit dem eigenen Konto vorab' {
        $a = $script:ShareFn.IndexOf('if (-not $Credential)'); $w = $script:ShareFn.IndexOf('WNetAddConnection2')
        ($script:ShareFn.Substring($a, $w - $a) -split "`n" | Select-Object -Skip 1 | Where-Object { $_ -match 'Test-Path' }).Count | Should -Be 0
    }
    It 'trennt nur eine selbst aufgebaute Verbindung (nicht bei 1219)' {
        $script:ShareFn | Should -Match 'finally \{ if \(\$rc -eq 0\) \{'
        $script:ShareFn | Should -Match '\$rc -ne 0 -and \$rc -ne 1219'
    }
    It 'Verbinden verwendet die neue Pruefung mit den Anmeldedaten' {
        (Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw) | Should -Match '\$out\.Smb = Test-HMAdminShare \$comp \$cred'
    }
    It 'ohne Anmeldedaten und ohne erreichbaren PC: false, kein Fehler' {
        . ([scriptblock]::Create((Get-FwFunction $script:EngAst 'Initialize-HMMpr') + "`n" + $script:ShareFn))
        Test-HMAdminShare 'gibt-es-nicht-hmtest.invalid' $null | Should -BeFalse
    }
}

Describe 'App-Updates: Bereich aus der Registry mit Herkunft' {
    BeforeAll { $script:Map = @{ Machine = @('GIMP 2.10.38', 'Adobe Acrobat'); User = @('Roblox Player for Test'); UserMsi = @('Blender') } }
    It 'genauer Eintrag fuer alle Benutzer: Machine, bekannt' {
        $i = Get-WScopeInfo $script:Map 'GIMP 2.10.38'
        $i.Scope | Should -Be 'Machine'; $i.Known | Should -BeTrue
    }
    It 'Teilname: Machine, aber nicht bekannt (Store-Apps behalten den Versuch im Benutzerkonto)' {
        $i = Get-WScopeInfo $script:Map 'Adobe Acrobat Reader'
        $i.Scope | Should -Be 'Machine'; $i.Known | Should -BeFalse
        $m2 = @{ Machine = @('Microsoft Teams Meeting Add-in for Microsoft Office'); User = @(); UserMsi = @() }
        (Get-WScopeInfo $m2 'Microsoft Teams').Known | Should -BeFalse
    }
    It 'Vergleichsschluessel (ohne Version/Architektur): bekannt' { (Get-WScopeInfo $script:Map 'GIMP 2.10.40 (x64)').Known | Should -BeTrue }
    It 'Tabelle der Suchergebnisse hat die Spalte ScopeKnown, Zeile laesst sich setzen und lesen' {
        $ast = Get-FwAst 'Functions\UI-AppUpdates.ps1'
        . ([scriptblock]::Create((Get-FwFunction $ast 'New-HMAuTable')))
        $dt = New-HMAuTable
        $row = $dt.NewRow(); $row.ScopeKnown = $true; $dt.Rows.Add($row)
        [bool]$dt.Rows[0].ScopeKnown | Should -BeTrue
        $dt.Columns['ScopeKnown'].DataType | Should -Be ([bool])
    }
    It 'kein Eintrag (z.B. MSIX wie Outlook): Machine, nicht bekannt' {
        $i = Get-WScopeInfo $script:Map 'Outlook for Windows'
        $i.Scope | Should -Be 'Machine'; $i.Known | Should -BeFalse
    }
    It 'Eintrag des Benutzers: User, bekannt' { (Get-WScopeInfo $script:Map 'Roblox Player for Test').Scope | Should -Be 'User' }
    It 'nur fuer den Benutzer registriertes MSI: User' { (Get-WScopeInfo $script:Map 'Blender').Scope | Should -Be 'User' }
    It 'leerer und sehr kurzer Name: User, nicht bekannt' {
        (Get-WScopeInfo $script:Map '').Known | Should -BeFalse
        (Get-WScopeInfo $script:Map 'ab').Scope | Should -Be 'User'
    }
    It 'Get-WScope liefert weiter nur den Bereich' { Get-WScope $script:Map 'GIMP 2.10.38' | Should -Be 'Machine' }
    It 'ScopeKnown geht von der Suche bis zum Ziel-PC mit' {
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw) | Should -Match 'ScopeKnown = \[bool\]\$sci\.Known'
        $ui = Get-Content (Join-Path $script:Root 'Functions\UI-AppUpdates.ps1') -Raw
        $ui | Should -Match '\$row\.ScopeKnown = \[bool\]\$it\.ScopeKnown'
        $ui | Should -Match 'ScopeKnown = \[bool\]\$r\.ScopeKnown'
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1') -Raw) | Should -Match 'ScopeKnown = \[bool\]\$_\.ScopeKnown'
    }
    It 'Ziel-PC: bekannte Programme fuer alle Benutzer werden vor dem Wechsel ins Benutzerkonto herausgenommen' {
        $t = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $k = $t.IndexOf('$known = @($all | Where-Object { "$($_.Scope)" -ne ''User'' -and [bool]$_.ScopeKnown }')
        $m = $t.IndexOf('neuer Versuch im Benutzerkonto')
        ($k -ge 0 -and $m -gt $k) | Should -BeTrue
        $t | Should -Match 'nicht im Benutzerkonto versucht'
    }
}

Describe 'App-Updates: Auswahl der Programme fuer das Benutzerkonto (nachgebaut aus AppUpdates-Target.ps1)' {
    It 'GIMP (bekannt) bleibt mit Hinweis, Outlook (unbekannt) wandert ins Benutzerkonto' {
        # Block aus dem Ziel-Skript ausfuehren: von "$nf = @($res" bis vor "if ($nf.Count) {"
        $t = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $a = $t.IndexOf('$nf = @($res | Where-Object')
        $b = $t.IndexOf('if ($nf.Count) {', $a)
        $block = $t.Substring($a, $b - $a)
        $all = @(
            [pscustomobject]@{ Id = 'GIMP.GIMP'; Scope = 'Machine'; ScopeKnown = $true },
            [pscustomobject]@{ Id = 'Microsoft.Outlook'; Scope = 'Machine'; ScopeKnown = $false },
            [pscustomobject]@{ Id = 'Alt.Paket'; Scope = 'Machine' }
        )
        $res = @(
            [pscustomobject]@{ Id = 'GIMP.GIMP'; Status = 'Cli'; Code = -1978335212; Text = '' },
            [pscustomobject]@{ Id = 'Microsoft.Outlook'; Status = 'Cli'; Code = -1978335212; Text = '' },
            [pscustomobject]@{ Id = 'Alt.Paket'; Status = 'Cli'; Code = -1978335212; Text = '' }
        )
        . ([scriptblock]::Create($block))
        @($nf | ForEach-Object { $_.Id }) | Should -Be @('Microsoft.Outlook', 'Alt.Paket')
        $g = @($res | Where-Object { $_.Id -eq 'GIMP.GIMP' })[0]
        $g.Status | Should -Be 'Exception'
        $g.Text | Should -Match 'nicht im Benutzerkonto versucht'
    }
}

Describe 'Reiter Backup: Benutzer abmelden' {
    BeforeAll {
        $script:Xaml = Get-Content (Join-Path $script:Root 'XAML\MainWindow.xaml') -Raw
        $script:Main = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
    }
    It 'Knopf steht im Reiter Backup, mit Hilfetext' {
        $b = $script:Xaml.IndexOf('<TabItem Header="Backup">'); $r = $script:Xaml.IndexOf('<TabItem', $b + 10); $k = $script:Xaml.IndexOf('x:Name="btnBackupLogoff"')
        ($k -gt $b -and $k -lt $r) | Should -BeTrue
        $script:Xaml | Should -Match 'x:Name="btnBackupLogoff"[^>]*ToolTip="Angemeldete Benutzer am Ziel-PC'
    }
    It 'Knopf wird geladen, oeffnet das Fenster aus Werkzeuge und ist im Benutzer-Modus ausgeblendet' {
        $script:Main | Should -Match "'btnBackup', 'btnBackupLogoff',"
        $script:Main | Should -Match '\$ui\.btnBackupLogoff\.Add_Click\(\{ Show-HMSessions \}\)'
        $script:Main | Should -Match '\$ui\.btnPostScript, \$ui\.btnBackupLogoff\)\) \{ & \$hide \$c \}'
    }
}
