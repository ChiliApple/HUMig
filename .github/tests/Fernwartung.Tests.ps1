#Requires -Version 5.1
# Pester-Tests (Pester 5): Fernwartung von PCs ohne AD-Domaene (2.1.39)
#  1. Fernwartung aktivieren: eigene Rueckfrage "lokale Admin-Konten freigeben" nur lokal und nur ohne AD-Domaene,
#     Skript setzt LocalAccountTokenFilterPolicy nur nach dieser Rueckfrage und prueft die Domaene am PC selbst
#  2. Fehlerhinweise: RPC-Server nicht verfuegbar, Zugriff verweigert (auch ohne WinRM-Stichwoerter), Name nicht aufloesbar
#  3. Admin-Freigabe C$ beim Verbinden mit den Remote-Anmeldedaten pruefen
#  4. App-Updates: Hinweis, wenn ein Programm fuer alle Benutzer im Benutzerkonto scheitert (Versuch dort bleibt)
#  5. Reiter Backup: Knopf Benutzer abmelden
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
        $r = Format-RemoteError 'Der RPC-Server ist nicht verfügbar.' -Remote
        $r | Should -Match 'WMI nicht erreichbar'
        $r | Should -Match 'Lokal waehlen'
    }
    It 'RPC als HRESULT' { Format-RemoteError 'Fehler 0x800706BA' | Should -Match 'WMI nicht erreichbar' }
    It 'RPC-Hinweis nennt auch einen ausgeschalteten PC' { Format-RemoteError 'Der RPC-Server ist nicht verfügbar.' -Remote | Should -Match 'PC aus bzw\. nicht im Netz' }
    It 'lokaler RPC-Fehler ohne -Remote bleibt unveraendert' { Format-RemoteError 'Der RPC-Server ist nicht verfügbar.' | Should -Be 'Der RPC-Server ist nicht verfügbar.' }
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
    It 'trennt nur eine selbst aufgebaute Verbindung (nicht bei 1219), nicht erzwungen' {
        $script:ShareFn | Should -Match 'finally \{ if \(\$rc -eq 0\) \{'
        $script:ShareFn | Should -Match 'WNetCancelConnection2\(\$unc, 0, \$false\)'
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
}

Describe 'App-Updates: Hinweis, wenn ein Programm fuer alle Benutzer im Benutzerkonto scheitert' {
    BeforeAll {
        $ast = Get-FwAst 'Functions\AppUpdates-Engine.ps1'
        . ([scriptblock]::Create((Get-FwFunction $ast 'Get-HMAuAdminHint')))
        $script:Gimp = [pscustomobject]@{ Id = 'X.Gimp'; Scope = 'Machine'; ScopeKnown = $true }
    }
    It 'Fehler im Benutzerkonto (Ergebnis von Update-WinGetPackage) bei bekanntem Programm fuer alle Benutzer: Hinweis' {
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError'; InstallerErrorCode = 1 }) $script:Gimp | Should -Match 'vermutlich Adminrechte'
    }
    It 'kein Hinweis bei anderen Fehlern als dem Installer und bei 1618/1638' {
        foreach ($st in @('DownloadError', 'CatalogError', 'NoApplicableUpgrade', 'NoApplicableInstallers', 'BlockedByPolicy')) {
            Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = $st }) $script:Gimp | Should -Be '' -Because $st
        }
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError'; InstallerErrorCode = 1618 }) $script:Gimp | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError'; InstallerErrorCode = 1638 }) $script:Gimp | Should -Be ''
    }
    It 'kein Hinweis: Erfolg, Ergebnis als SYSTEM (Cli), Exception, Benutzer-Programm, unbekanntes Programm, fehlendes Merkmal' {
        Get-HMAuAdminHint 'OK' ([pscustomobject]@{ Status = 'Ok' }) $script:Gimp | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'Cli' }) $script:Gimp | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'Exception' }) $script:Gimp | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError' }) ([pscustomobject]@{ Scope = 'User'; ScopeKnown = $true }) | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError' }) ([pscustomobject]@{ Scope = 'Machine'; ScopeKnown = $false }) | Should -Be ''
        Get-HMAuAdminHint 'Error' ([pscustomobject]@{ Status = 'InstallError' }) ([pscustomobject]@{ Scope = 'Machine' }) | Should -Be ''
        Get-HMAuAdminHint 'Error' $null $script:Gimp | Should -Be ''
    }
    It 'Ziel-PC bleibt unveraendert: Versuch im Benutzerkonto wie bisher' {
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw) | Should -Not -Match 'ScopeKnown'
    }
    It 'Auswertung haengt den Hinweis an und meldet die Zeile neu' {
        $t = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1') -Raw
        $t | Should -Match '\$amHint = \[bool\]\(Get-HMAuAdminHint \$e\.Status \$x \$it\)'
        $t | Should -Match '\$refined = \$amHint -or '
    }
    It 'Spalte ScopeKnown hat den Standardwert false (keine leere Zelle)' {
        $ast = Get-FwAst 'Functions\UI-AppUpdates.ps1'
        . ([scriptblock]::Create((Get-FwFunction $ast 'New-HMAuTable')))
        $dt = New-HMAuTable; $row = $dt.NewRow(); $dt.Rows.Add($row)
        $dt.Rows[0].ScopeKnown | Should -BeFalse
        $dt.Rows[0].ScopeKnown | Should -BeOfType ([bool])
    }
}

Describe 'Benutzer abmelden: Knopf neben der Benutzerauswahl' {
    BeforeAll {
        $script:Xaml = Get-Content (Join-Path $script:Root 'XAML\MainWindow.xaml') -Raw
        $script:Main = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
    }
    It 'Knopf steht in der Kopfzeile direkt nach cmbUser, ist zuerst ausgeblendet und hat einen Hilfetext' {
        $u = $script:Xaml.IndexOf('x:Name="cmbUser"'); $k = $script:Xaml.IndexOf('x:Name="btnUserLogoff"')
        ($k -gt $u -and ($k - $u) -lt 600) | Should -BeTrue
        $script:Xaml | Should -Match 'x:Name="btnUserLogoff"[^>]*Visibility="Collapsed"[^>]*ToolTip="Den gewaehlten Benutzer'
        $script:Xaml | Should -Not -Match 'btnBackupLogoff'
    }
    It 'Knopf wird geladen, fragt bei laufendem Vorgang, ist im Benutzer-Modus ausgeblendet' {
        $script:Main | Should -Match "'btnBackup', 'btnUserLogoff',"
        $script:Main | Should -Match "\`$ui\.btnUserLogoff\.Add_Click\(\{ if \(Test-HMToolStart @\{ Kind = 'User'; Busy = \`$true; Name = 'Benutzer abmelden' \}\) \{ Start-HMUserLogoff \(Get-SelectedProfile\) \} \}\)"
        $script:Main | Should -Match '\$ui\.btnPostScript, \$ui\.btnUserLogoff\)\) \{ & \$hide \$c \}'
        $script:Main | Should -Not -Match 'btnBackupLogoff'
    }
    It 'sichtbar nur bei angemeldetem bzw. aktivem Benutzer' {
        $f = Get-FwFunction (Get-FwAst 'HUMig.ps1') 'Update-SidLabel'
        $f | Should -Match ([regex]::Escape('$p.Interactive -or ($p.Loaded -and -not $p.ByConnection)'))
        $f | Should -Match '-not \$script:UserMode'
    }
    It 'Abmelden: Rueckfrage, gleiche Bedingung wie der Knopf, neu laden nur nach OK' {
        $f = Get-FwFunction $script:SysAst 'Start-HMUserLogoff'
        $f | Should -Match 'Confirm-Action'
        $f | Should -Match '\$Prof\.NoProfile'
        $f | Should -Match ([regex]::Escape('$Prof.Interactive -or ($Prof.Loaded -and -not $Prof.ByConnection)'))
        $f | Should -Match ([regex]::Escape('Where-Object { "$_" -match ''^OK '' }'))
        $f | Should -Match 'Connect-Target'
    }
    It 'Abmelde-Skript: nur Sitzungen der SID, nie die eigene, gleicher Name eines anderen Kontos bleibt' {
        $asg = $script:SysAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMUserLogoffScript' }, $true)
        $txt = $asg.Right.Extent.Text.Trim()
        $sb = [scriptblock]::Create($txt.Substring(1, $txt.Length - 2))
        $me = (Get-Process -Id $PID).SessionId
        $script:Procs = @(
            [pscustomobject]@{ SessionId = 7; Sid = 'S-1-5-21-1-1001' },
            [pscustomobject]@{ SessionId = 8; Sid = 'S-1-5-21-2-1001' },
            [pscustomobject]@{ SessionId = $me; Sid = 'S-1-5-21-1-1001' }
        )
        $script:Off = New-Object System.Collections.Generic.List[int]
        function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) $script:Procs }
        function Invoke-CimMethod { param($InputObject, $MethodName, $ErrorAction) [pscustomobject]@{ Sid = $InputObject.Sid } }
        function logoff.exe { param($i) $script:Off.Add([int]$i); $global:LASTEXITCODE = 0 }
        $r = @(& $sb 'S-1-5-21-1-1001' 'PC\Benutzer Eins')
        @($script:Off) | Should -Be @(7)
        ($r -join ' | ') | Should -Match ([regex]::Escape('OK PC\Benutzer Eins abgemeldet (Sitzung 7)'))
        ($r -join ' | ') | Should -Match "WARN Sitzung $me ist die Sitzung von HUMig"
        $script:Procs = @(); $script:Off.Clear()
        $r2 = @(& $sb 'S-1-5-21-9-1' 'PC\X')
        $script:Off.Count | Should -Be 0
        ($r2 -join ' ') | Should -Match '^WARN keine Sitzung'
    }
    It 'Satz der Rueckfrage' {
        $f = Get-FwFunction $script:SysAst 'Start-HMUserLogoff'
        $f | Should -Match '"\$acc an \$c abmelden\?'
    }
}

Describe 'Verbinden: bei Zugriff verweigert nach Anmeldedaten fragen' {
    BeforeAll {
        $script:MainAst = Get-FwAst 'HUMig.ps1'
        $fs = foreach ($n in 'Test-HMAskCredential', 'Get-HMCredUserHint', 'Read-HMCredUsers', 'Save-HMCredUser', 'Write-JsonFile') { Get-FwFunction $script:MainAst $n }
        . ([scriptblock]::Create(($fs -join "`n")))
        $script:ConfigDir = Join-Path $TestDrive 'Config'
        $script:MainText = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
    }
    BeforeEach { $script:HMCredAsk = @{}; $script:UserMode = $false; $script:RemoteCred = $null; Remove-Item (Join-Path $script:ConfigDir 'remote_users.json') -ErrorAction SilentlyContinue }
    It 'fragt nur bei Zugriff verweigert an einem anderen PC' {
        Test-HMAskCredential 'PC-X' 'Zugriff verweigert ' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'HRESULT 0x80070005' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'Der RPC-Server ist nicht verfügbar.' | Should -BeFalse
        Test-HMAskCredential $env:COMPUTERNAME 'Zugriff verweigert' | Should -BeFalse
        Test-HMAskCredential '' 'Zugriff verweigert' | Should -BeFalse
    }
    It 'fragt auch bei falschem Benutzer oder Kennwort und bei ungueltigem Benutzernamen' {
        Test-HMAskCredential 'PC-X' 'Der Wert für "UserName" weist nicht das richtige Format auf.' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'Der Benutzername oder das Kennwort ist falsch.' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'Benutzername oder Kennwort ist falsch.' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'The user name or password is incorrect.' | Should -BeTrue
        Test-HMAskCredential 'PC-X' 'HRESULT 0x8007052E' | Should -BeTrue
    }
    It 'Anmeldefenster laesst einen Benutzer ohne Kontonamen nicht durch' {
        . ([scriptblock]::Create((Get-FwFunction (Get-FwAst 'Functions\UI-Common.ps1') 'Test-HMCredUserName')))
        Test-HMCredUserName '' | Should -Not -BeNullOrEmpty
        Test-HMCredUserName 'PC-TEST\' | Should -Match 'Kontonamen'
        Test-HMCredUserName '\Konto' | Should -Not -BeNullOrEmpty
        Test-HMCredUserName 'konto@' | Should -Not -BeNullOrEmpty
        Test-HMCredUserName 'PC-TEST\Admin' | Should -Be ''
        Test-HMCredUserName 'konto@firma.at' | Should -Be ''
        Test-HMCredUserName 'Admin' | Should -Be ''
    }
    It 'Konsole deutet einen ungueltigen Benutzernamen als Anmeldefehler' {
        Format-RemoteError 'Der Wert für "UserName" weist nicht das richtige Format auf.' -Remote | Should -Match 'Anmeldung abgelehnt'
        Format-RemoteError 'Der Benutzername oder das Kennwort ist falsch.' -Remote | Should -Match 'Anmeldung abgelehnt'
    }
    It 'hoechstens 3 Mal hintereinander je PC, nie im Benutzer-Modus' {
        $script:HMCredAsk['PC-X'] = 3
        Test-HMAskCredential 'pc-x' 'Zugriff verweigert' | Should -BeFalse
        Test-HMAskCredential 'PC-Y' 'Zugriff verweigert' | Should -BeTrue
        $script:UserMode = $true
        Test-HMAskCredential 'PC-Y' 'Zugriff verweigert' | Should -BeFalse
    }
    It 'Vorschlag fuer den Benutzer: PC-Name ohne Domaene, bei IP leer, nie die Anmeldedaten eines anderen PCs' {
        Get-HMCredUserHint 'PC-TEST.lan' | Should -Be 'PC-TEST\'
        Get-HMCredUserHint '10.1.2.3' | Should -Be ''
        $script:RemoteCred = [pscustomobject]@{ UserName = 'ANDERER\Konto' }
        Get-HMCredUserHint 'PC-TEST.lan' | Should -Be 'PC-TEST\'
    }
    It 'gemerkter Benutzer je PC wird vorgeschlagen, ohne Kennwort gespeichert, Gross/Klein egal' {
        Save-HMCredUser 'pc-test.lan' 'PC-TEST\Admin'
        Save-HMCredUser '10.1.2.3' 'PC-TEST\Admin'
        Get-HMCredUserHint 'PC-TEST.LAN' | Should -Be 'PC-TEST\Admin'
        Get-HMCredUserHint '10.1.2.3' | Should -Be 'PC-TEST\Admin'
        Get-HMCredUserHint 'ANDERER-PC' | Should -Be 'ANDERER-PC\'
        $j = Get-Content (Join-Path $script:ConfigDir 'remote_users.json') -Raw
        $j | Should -Not -Match '(?i)password|kennwort'
    }
    It 'Liste der gemerkten Benutzer ist nicht im Repo' {
        (Get-Content (Join-Path $script:Root '.gitignore') -Raw) | Should -Match 'Config/remote_users\.json'
    }
    It 'eigener Klick auf Verbinden setzt den Zaehler zurueck, neu verbunden wird nur ohne laufenden Vorgang und beim selben Ziel' {
        $script:MainText | Should -Match 'if \(\$FromField -and \$script:HMCredAsk\) \{ \$script:HMCredAsk\.Remove\('
        $script:MainText | Should -Match 'if \(\$c -and \(Test-HMConnectCurrent \$st\.Seq \$script:ConnectSeq\) -and -not \(Test-HMBackupRestoreRunning\)\)'
        $script:MainText | Should -Match 'Save-HMCredUser \$comp'
    }
    It 'Neuverbinden nach der Abfrage ueberschreibt den gemerkten Benutzer nicht' {
        $script:MainText | Should -Match "verbinde neu \.\.\.`" 'Info'; Connect-Target -NoMemory"
        $script:MainText | Should -Match 'if \(-not \$FromField -and -not \$NoMemory\) \{ Save-HMUserMemory \}'
    }
    It 'nach gescheitertem Profil-Laden keine weiteren Anmeldeversuche (WinRM, C$)' {
        $a = $script:MainText.IndexOf('try { $out.Profiles = @(Get-HMUserProfiles')
        $e = $script:MainText.IndexOf('if ($out.Error -and -not @($out.Profiles).Count) { return [pscustomobject]$out }', $a)
        $w = $script:MainText.IndexOf('Test-HMAdminShare $comp $cred', $a)
        ($e -gt $a -and $w -gt $e) | Should -BeTrue
    }
    It 'Verbinden fragt nach dem Fehler, zaehlt mit, verbindet neu und setzt den Zaehler bei Erfolg zurueck' {
        $a = $script:MainText.IndexOf('if (Test-HMAskCredential $comp "$($r.Error)")')
        $a | Should -BeGreaterThan 0
        $blk = $script:MainText.Substring($a, 1600)
        $blk | Should -Match 'Request-HMRemoteCred \$comp'
        $blk | Should -Match 'Connect-Target'
        $script:MainText | Should -Match 'if \(\$script:HMCredAsk\) \{ \$script:HMCredAsk\.Remove\(\$comp\.ToUpper\(\)\) \}'
    }
    It 'Rechtsklick auf Verbinden verwendet dasselbe Fenster statt Get-Credential' {
        $i = $script:MainText.IndexOf('$ui.btnConnect.Add_MouseRightButtonUp(')
        $script:MainText.Substring($i, 300) | Should -Match 'Request-HMRemoteCred'
    }
    It 'Anmeldefenster: XAML laesst sich laden, Kennwort als SecureString, Rueckfall auf Get-Credential' {
        $fn = Get-FwFunction (Get-FwAst 'Functions\UI-Common.ps1') 'Show-HMCredentialBox'
        $x0 = $fn.IndexOf("@'") + 2; $x1 = $fn.IndexOf("'@", $x0)
        Add-Type -AssemblyName PresentationFramework
        $w = [System.Windows.Markup.XamlReader]::Parse($fn.Substring($x0, $x1 - $x0).Trim())
        foreach ($n in 'txt', 'txtUser', 'pwd', 'btnOk', 'btnCancel', 'txtErr') { $w.FindName($n) | Should -Not -BeNullOrEmpty -Because $n }
        $fn | Should -Match 'SecurePassword'
        $fn | Should -Match "if \(\`$PSVersionTable\.PSEdition -ne 'Desktop'\) \{ return \`$null \}"
        # Rueckfall auf Get-Credential nur beim Laden der XAML, nicht nach dem Anzeigen
        $fn.IndexOf('Get-Credential -Message') | Should -BeLessThan $fn.IndexOf('ShowDialog')
    }
}

Describe 'Backup: Spiele und Apps aus dem Store immer auslassen' {
    BeforeAll {
        $src = (Get-FwFunction $script:EngAst 'Get-HMExceptionLists')
        $asg = $script:EngAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMAlwaysSystemFolders' }, $true)
        . ([scriptblock]::Create($asg.Extent.Text + "`n" + $src))
    }
    It 'auch mit eigener Liste ohne den Eintrag und mit minimalen Ausnahmen' {
        $ctx = @{ Exceptions = [pscustomobject]@{ SystemFolders = @('Windows'); MinimalSystemFolders = @('Windows'); SystemFiles = @() }; Options = @{ MinimalSystemExceptions = $false } }
        (Get-HMExceptionLists $ctx 'System').XD | Should -Contain 'XboxGames'
        $ctx.Options.MinimalSystemExceptions = $true
        (Get-HMExceptionLists $ctx 'System').XD | Should -Contain 'XboxGames'
        (Get-HMExceptionLists $ctx 'System').XD | Should -Contain 'WpSystem'
    }
    It 'kein doppelter Eintrag, Profil-Ausnahmen unveraendert' {
        $ctx = @{ Exceptions = [pscustomobject]@{ SystemFolders = @('XboxGames'); ProfileFolders = @('AppData'); ProfileFiles = @() }; Options = @{} }
        @((Get-HMExceptionLists $ctx 'System').XD | Where-Object { $_ -eq 'XboxGames' }).Count | Should -Be 1
        (Get-HMExceptionLists $ctx 'Profile').XD | Should -Not -Contain 'XboxGames'
    }
}

Describe 'Abmelden: Benutzerliste wird danach neu geladen' {
    It 'nach erfolgreichem Abmelden am verbundenen PC und ohne laufenden Vorgang: Connect-Target' {
        $f = Get-FwFunction $script:SysAst 'Show-HMSessions'
        $f | Should -Match "Invoke-HMTool -Title 'Abmelden'[^\n]*-OnResult \{"
        $a = $f.IndexOf("-OnResult {", $f.IndexOf("Invoke-HMTool -Title 'Abmelden'"))
        $blk = $f.Substring($a)
        $blk | Should -Match 'Write-HMToolResult \$r'
        $blk | Should -Match 'Test-HMSameComputer \$comp \(Get-TargetComputer\)'
        $blk | Should -Match '-not \(Test-HMBackupRestoreRunning\)'
        $blk | Should -Match 'Connect-Target'
    }
}

Describe 'Fernbedienung: Ziel des laufenden Vorgangs am Handy' {
    BeforeAll {
        $ast = Get-FwAst 'Functions\Remote-Core.ps1'
        . ([scriptblock]::Create((Get-FwFunction $ast 'Get-HMRemoteJobTarget') + "`n" + (Get-FwFunction $ast 'ConvertTo-HMRemoteJobJson')))
        $script:Job = @{ Started = (Get-Date).AddMinutes(-2); Progress = 40; Status = 'Treiber (Export)'; Cancel = $false; PlanTotal = 0 }
    }
    It 'Backup/Restore: PC und Benutzer' {
        Get-HMRemoteJobTarget @{ Computer = 'PC-TEST.lan'; UserFolder = 'Benutzer1' } | Should -Be 'PC-TEST.lan \ Benutzer1'
        Get-HMRemoteJobTarget @{ Computer = 'PC-TEST.lan' } | Should -Be 'PC-TEST.lan'
    }
    It 'App-Updates: PCs, ab sechs gekuerzt' {
        Get-HMRemoteJobTarget @{ ByPc = @{ 'B' = 1; 'A' = 1 } } | Should -Be 'A, B'
        $m = @{}; foreach ($i in 1..7) { $m["PC$i"] = 1 }
        Get-HMRemoteJobTarget @{ ByPc = $m } | Should -Match ' und 2 weitere$'
    }
    It 'ohne Kontext leer' { Get-HMRemoteJobTarget $null | Should -Be '' }
    It 'JSON hat das Ziel nur, wenn es eines gibt' {
        (ConvertTo-HMRemoteJobJson $script:Job 'Backup' -Target 'PC-TEST.lan \ Benutzer1' | ConvertFrom-Json).target | Should -Be 'PC-TEST.lan \ Benutzer1'
        (ConvertTo-HMRemoteJobJson $script:Job 'Backup' | ConvertFrom-Json).PSObject.Properties.Name | Should -Not -Contain 'target'
    }
    It 'Webseite zeigt das Ziel unter dem Titel und blendet es ohne Vorgang aus' {
        $w = Get-Content (Join-Path $script:Root 'Functions\Remote-Web.ps1') -Raw
        $w | Should -Match 'id="jTarget"'
        $w | Should -Match "\`$\('jTarget'\)\.textContent = job\.target \|\| '';"
        $w | Should -Match "show\('jTarget', false\)"
        $u = Get-Content (Join-Path $script:Root 'Functions\UI-Remote.ps1') -Raw
        @([regex]::Matches($u, '-Target \(Get-HMRemoteJobTarget \$script:JobCtx\)')).Count | Should -Be 2
    }
}

Describe 'Fernbedienung: Push-Versand steht in der Konsole' {
    It 'Erfolg und fehlende Empfaenger werden gemeldet' {
        $u = Get-Content (Join-Path $script:Root 'Functions\UI-Remote.ps1') -Raw
        $u | Should -Match ([regex]::Escape("Push-Meldung an '`$(`$x.Name)' abgegeben (HTTP `$c"))
        $u | Should -Match 'keine Push-Meldung gesendet - kein Handy mit eingeschalteten Benachrichtigungen'
    }
}

Describe 'Profil der eigenen Verbindung: nicht vorwaehlen, nicht als aktiv zeigen' {
    BeforeAll {
        $ma = Get-FwAst 'HUMig.ps1'
        . ([scriptblock]::Create(((@('Set-HMConnectionProfile', 'Select-HMProfileIndex', 'Format-ProfileEntry') | ForEach-Object { Get-FwFunction $ma $_ }) + (Get-FwFunction $script:EngAst 'Test-HMIsLocal')) -join "`n"))
        function New-FwProf($Folder, $Account, $Loaded, $Inter) { [pscustomobject]@{ SID = "S-1-5-21-$Folder"; Folder = $Folder; Account = $Account; Loaded = $Loaded; Interactive = $Inter; LastUse = '2026-12-14 10:00'; LocalPath = "C:\Users\$Folder" } }
    }
    It 'Konto der Remote-Anmeldedaten mit geladener Registry ohne Anmeldung wird gekennzeichnet' {
        $l = @((New-FwProf 'Admin' 'PC-TEST\Admin' $true $false), (New-FwProf 'Benutzer1' 'PC-TEST\Benutzer1' $false $false))
        $cred = [pscustomobject]@{ UserName = 'PC-TEST\Admin' }
        Set-HMConnectionProfile $l 'PC-TEST.lan' $cred
        $l[0].ByConnection | Should -BeTrue
        $l[1].ByConnection | Should -BeFalse
    }
    It 'nur "Konto" ohne PC wird als lokales Konto des Ziel-PCs erkannt, angemeldete bleiben unberuehrt' {
        $l = @((New-FwProf 'Admin' 'PC-TEST\Admin' $true $false), (New-FwProf 'Admin2' 'PC-TEST\Admin2' $true $true))
        Set-HMConnectionProfile $l 'PC-TEST.lan' ([pscustomobject]@{ UserName = 'Admin' })
        $l[0].ByConnection | Should -BeTrue
        Set-HMConnectionProfile $l 'PC-TEST.lan' ([pscustomobject]@{ UserName = 'PC-TEST\Admin2' })
        $l[1].ByConnection | Should -BeFalse -Because 'angemeldet ist angemeldet'
    }
    It 'mit SID vom Ziel-PC: Treffer auch bei IP-Ziel und UPN, Name allein zaehlt dann nicht' {
        $l = @((New-FwProf 'Admin' 'PC-TEST\Admin' $true $false), (New-FwProf 'Benutzer1' 'PC-TEST\Benutzer1' $true $false))
        Set-HMConnectionProfile $l '10.1.2.3' ([pscustomobject]@{ UserName = 'admin@example.org' }) 'S-1-5-21-Admin'
        $l[0].ByConnection | Should -BeTrue
        $l[1].ByConnection | Should -BeFalse
    }
    It 'am eigenen PC wird nichts gekennzeichnet' {
        $l = @((New-FwProf 'Admin' "$env:COMPUTERNAME\Admin" $true $false))
        Set-HMConnectionProfile $l $env:COMPUTERNAME ([pscustomobject]@{ UserName = "$env:COMPUTERNAME\Admin" })
        $l[0].PSObject.Properties['ByConnection'] | Should -BeNullOrEmpty
    }
    It 'Vorauswahl nimmt nicht das Profil der eigenen Verbindung' {
        $l = @((New-FwProf 'Admin' 'PC-TEST\Admin' $true $false), (New-FwProf 'Benutzer1' 'PC-TEST\Benutzer1' $false $false))
        $l[0] | Add-Member -NotePropertyName ByConnection -NotePropertyValue $true -Force
        $l[0].LastUse = '2026-12-14 11:00'
        Select-HMProfileIndex $l $null $false $false '' | Should -Be 1
    }
    It 'kein "[aktiv]" fuer das Profil der eigenen Verbindung' {
        $p = New-FwProf 'Admin' 'PC-TEST\Admin' $true $false
        Format-ProfileEntry $p -NoSize | Should -Match '\[aktiv\]'
        $p | Add-Member -NotePropertyName ByConnection -NotePropertyValue $true -Force
        Format-ProfileEntry $p -NoSize | Should -Not -Match '\[aktiv\]'
    }
    It 'Verbinden kennzeichnet direkt nach dem Laden, Knopf und Abmelden beachten das Merkmal' {
        $m = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        $m | Should -Match ([regex]::Escape('$script:Profiles = @($r.Profiles)') + '\s+#[^\n]*\n\s+Set-HMConnectionProfile \$script:Profiles \$comp \$script:RemoteCred')
        $m | Should -Match ([regex]::Escape('($p.Interactive -or ($p.Loaded -and -not $p.ByConnection))'))
        (Get-FwFunction $script:SysAst 'Start-HMUserLogoff') | Should -Match ([regex]::Escape('($Prof.Loaded -and -not $Prof.ByConnection)'))
    }
}

Describe 'Gehaltene Verbindung und Uebergabe der Anmeldedaten an eigene Fenster' {
    BeforeAll {
        $script:EngText = Get-Content (Join-Path $script:Root 'Functions\Migration-Engine.ps1') -Raw
        $script:MainText2 = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        $tm = Get-FwAst 'Functions\Tools-Multi.ps1'
        . ([scriptblock]::Create((Get-FwFunction $tm 'New-HMCredHandoff') + "`n" + (Get-FwFunction $tm 'Remove-HMCredHandoff')))
        # SecureString ohne ConvertTo-SecureString -AsPlainText (Analyzer-Regel), nur fuer Testwerte
        function New-FwSecure([string]$t) { $ss = New-Object System.Security.SecureString; foreach ($ch in $t.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly(); return $ss }
        $script:HMCredHandoffFiles = New-Object System.Collections.Generic.List[string]
        . ([scriptblock]::Create((Get-FwFunction $script:EngAst 'Open-HMHeldShare') + "`n" + (Get-FwFunction $script:EngAst 'Close-HMHeldShare')))
    }
    It 'gehalten wird \\PC\IPC$, getrennt nur die eigene Verbindung (erzwungen, wegen offener Named Pipes)' {
        $f = Get-FwFunction $script:EngAst 'Open-HMHeldShare'
        $f | Should -Match ([regex]::Escape('\IPC$'))
        $f | Should -Match '\$rc -eq 0\) \{\s+\$script:HMHeldShare = @\{ Unc = \$unc'
        (Get-FwFunction $script:EngAst 'Close-HMHeldShare') | Should -Match ([regex]::Escape('WNetCancelConnection2("$($h.Unc)", 0, $true)'))
    }
    It 'ohne Anmeldedaten oder am eigenen PC wird nichts gehalten' {
        $script:HMHeldShare = $null
        Open-HMHeldShare 'PC-TEST' $null | Should -Be ''
        $script:HMHeldShare | Should -BeNullOrEmpty
        $c = New-Object System.Management.Automation.PSCredential('x', (New-FwSecure 'y'))
        Open-HMHeldShare $env:COMPUTERNAME $c | Should -Be ''
        $script:HMHeldShare | Should -BeNullOrEmpty
    }
    It 'Verbinden haelt nach Erfolg, Wechsel des PCs und Beenden trennen' {
        $script:MainText2 | Should -Match ([regex]::Escape('$hs = Open-HMHeldShare $comp $script:RemoteCred'))
        $script:MainText2 | Should -Match ([regex]::Escape('if (-not $same) { Close-HMHeldShare }'))
        $script:MainText2 | Should -Match ([regex]::Escape('$script:Window.Add_Closed({ try { Close-HMHeldShare } catch { }; try { Remove-HMCredHandoff } catch { }'))
    }
    It 'Uebergabedatei: verschluesselt lesbar fuer dieses Konto, wird entfernt' {
        $c = New-Object System.Management.Automation.PSCredential('PC-TEST\Admin', (New-FwSecure 'geheim-123'))
        $f = New-HMCredHandoff $c
        Test-Path -LiteralPath $f | Should -BeTrue
        (Get-Content -LiteralPath $f -Raw) | Should -Not -Match 'geheim-123'
        (Import-Clixml -LiteralPath $f).GetNetworkCredential().Password | Should -Be 'geheim-123'
        Remove-HMCredHandoff
        Test-Path -LiteralPath $f | Should -BeFalse
    }
    It 'Remote-PowerShell liest die Datei, loescht sie und verbindet ohne neue Abfrage' {
        $t = Get-FwFunction (Get-FwAst 'Functions\Tools-Multi.ps1') 'Start-HMRemoteShell'
        $i = $t.IndexOf('Import-Clixml'); $r = $t.IndexOf('Remove-Item', $i); $e = $t.IndexOf('Enter-PSSession -ComputerName', $r)
        ($i -gt 0 -and $r -gt $i -and $e -gt $r) | Should -BeTrue
        $t | Should -Match ([regex]::Escape('-Credential `$hmc'))
    }
}

Describe 'Explorer: Aufraeumen alter Eintraege aus 2.1.39-Teststaenden' {
    BeforeAll {
        $asg = $script:EngAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMCredMark' }, $true)
        $src = @($asg.Extent.Text) + @(foreach ($n in 'Initialize-HMCredApi', 'Get-HMCredComment', 'Get-HMCredListFile', 'Read-HMCredList', 'Write-HMCredList', 'Test-HMPidAlive', 'Remove-HMExplorerCred', 'Clear-HMExplorerCredLeftovers') { Get-FwFunction $script:EngAst $n })
        . ([scriptblock]::Create(($src -join "`n")))
        $script:HMExplorerCred = $null
        $script:OldLa = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive 'LA'
        $script:T = 'hmtest-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.invalid'
        # Eintrag wie ein alter Teststand anlegen (mit Kennzeichnung), ohne Kennwort im Klartext
        function New-FwMarkedCred([string]$t) {
            Initialize-HMCredApi
            $c = New-Object HMNet.Cred+CREDENTIAL
            $c.Type = 2; $c.TargetName = $t; $c.UserName = 'PC-TEST\Admin'; $c.Comment = $script:HMCredMark; $c.Persist = 2; $c.CredentialBlobSize = 0
            [HMNet.Cred]::CredWriteW([ref]$c, 0) | Should -BeTrue
        }
    }
    BeforeEach { Remove-Item (Get-HMCredListFile) -ErrorAction SilentlyContinue }
    AfterAll { try { [void][HMNet.Cred]::CredDeleteW($script:T, 2, 0) } catch { }; $env:LOCALAPPDATA = $script:OldLa }
    It 'Eintrag einer beendeten Instanz wird beim Start entfernt, Liste geloescht' {
        New-FwMarkedCred $script:T
        Write-HMCredList @(@{ T = $script:T; P = 999999 })
        Clear-HMExplorerCredLeftovers
        Get-HMCredComment $script:T | Should -BeNullOrEmpty
        Test-Path (Get-HMCredListFile) | Should -BeFalse
    }
    It 'Eintrag einer laufenden Instanz bleibt' {
        New-FwMarkedCred $script:T
        Write-HMCredList @(@{ T = $script:T; P = $PID })
        Clear-HMExplorerCredLeftovers
        Get-HMCredComment $script:T | Should -Be $script:HMCredMark
        Write-HMCredList @(); Remove-HMExplorerCred $script:T
        Get-HMCredComment $script:T | Should -BeNullOrEmpty
    }
    It 'ein fremder Eintrag ohne Kennzeichnung bleibt' {
        & cmdkey.exe "/add:$($script:T)" /user:fremd /pass:x | Out-Null
        Write-HMCredList @(@{ T = $script:T; P = 999999 })
        Clear-HMExplorerCredLeftovers
        Get-HMCredComment $script:T | Should -Be ''
        & cmdkey.exe "/delete:$($script:T)" | Out-Null
    }
    It 'nichts mehr wird angelegt (kein CredWrite im Produktcode ausser der Schnittstelle, keine Set-Funktion)' {
        $e = Get-Content (Join-Path $script:Root 'Functions\Migration-Engine.ps1') -Raw
        $e | Should -Not -Match 'function Set-HMExplorerCred'
        $e | Should -Not -Match 'CredWriteW\(\[ref\]'
        $e | Should -Not -Match 'cmdkey'
        (Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw) | Should -Match 'Clear-HMExplorerCredLeftovers'
    }
}

Describe 'Explorer: Anmeldekonsole unter dem Desktop-Benutzer' {
    BeforeAll {
        $tm = Get-FwAst 'Functions\Tools-Multi.ps1'
        $ma = Get-FwAst 'HUMig.ps1'
        . ([scriptblock]::Create(((@('Open-HMDrivePath', 'Start-HMUserExplorer', 'Get-HMExplorerSavedFile', 'Test-HMExplorerSaved', 'Add-HMExplorerSaved', 'Remove-HMUserExplorerFiles') | ForEach-Object { Get-FwFunction $tm $_ }) + (Get-FwFunction $ma 'Write-JsonFile')) -join "`n"))
        function Out-Console { param($t, $l) $script:Lines.Add("$t") }
        function Test-HMElevated { $script:Elev }
        function Get-HMDesktopUserName { 'PC-TEST\Benutzer' }
        function Get-HMUserExplorerDir { $d = Join-Path $TestDrive 'Start'; New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
        function Show-HMDialogBox { param($Owner, $Text, $Title, $Mode, $Icon, $Default, $Labels) $script:Asked.Add("$Text"); $script:AskLabels = $Labels; $script:Answer }
        function Start-Process { param($FilePath, $ArgumentList) $script:Started.Add("$FilePath|$ArgumentList") }
        $script:ConfigDir = Join-Path $TestDrive 'Config'
        $script:HMUserExplorerFiles = New-Object System.Collections.Generic.List[string]
        $ss = New-Object System.Security.SecureString; foreach ($ch in 'geheim-777'.ToCharArray()) { $ss.AppendChar($ch) }
        $script:RemoteCred = New-Object System.Management.Automation.PSCredential('PC-TEST\Admin', $ss)
        $script:Enc = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        function Get-FwCmd { $f = @(Get-ChildItem (Join-Path $TestDrive 'Start') -Filter 'hm-*.cmd' | Sort-Object LastWriteTime)[-1].FullName; @{ F = $f; T = [System.IO.File]::ReadAllText($f, $script:Enc) } }
    }
    BeforeEach {
        $script:Lines = New-Object System.Collections.Generic.List[string]; $script:Asked = New-Object System.Collections.Generic.List[string]; $script:Started = New-Object System.Collections.Generic.List[string]
        $script:HMUserExplorerDone = @{}; $script:Elev = $true; $script:Answer = 'No'
        Remove-Item (Join-Path $TestDrive 'Start'), $script:ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    It 'Nur bis Abmeldung: net use auf IPC$ mit Benutzer in Anfuehrungszeichen, danach Explorer, kein Kennwort, Konto im Dialog' {
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked.Count | Should -Be 1
        $script:Asked[0] | Should -Match ([regex]::Escape('deinem Windows-Konto PC-TEST\Benutzer'))
        $script:AskLabels.Yes | Should -Be 'Speichern'
        $c = Get-FwCmd
        $c.T | Should -Match ([regex]::Escape('net use "\\PC-TEST.lan\IPC$" /user:"PC-TEST\Admin" *'))
        $c.T | Should -Match ([regex]::Escape('start "" explorer.exe "\\PC-TEST.lan\C$"'))
        $c.T | Should -Not -Match 'geheim'
        @($script:Started) | Should -Be @("explorer.exe|`"$($c.F)`"")
        Test-HMExplorerSaved 'PC-TEST.LAN|PC-TEST\ADMIN' | Should -BeFalse
    }
    It 'Speichern: cmdkey, sofort mit C$ geprueft, bei Fehler geloescht, danach nicht mehr gefragt (auch nach Neustart)' {
        $script:Answer = 'Yes'
        Open-HMDrivePath '\\PC-TEST.lan\C$\Users\Benutzer1'
        $c = Get-FwCmd
        $c.T | Should -Match ([regex]::Escape('cmdkey /add:PC-TEST.lan /user:"PC-TEST\Admin" /pass'))
        $c.T | Should -Match ([regex]::Escape('dir "\\PC-TEST.lan\C$" >nul 2>&1'))
        $c.T | Should -Match ([regex]::Escape('cmdkey /delete:PC-TEST.lan'))
        $c.T | Should -Not -Match 'geheim'
        $script:HMUserExplorerDone = @{}   # wie nach einem Neustart von HUMig
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked.Count | Should -Be 1
        $script:Started[-1] | Should -Be 'explorer.exe|"\\PC-TEST.lan\C$"'
    }
    It 'Umlaute stehen in der Zeichentabelle der Konsole richtig in der Datei' {
        Open-HMDrivePath '\\PC-TEST.lan\C$\Users\Jürgen'
        (Get-FwCmd).T | Should -Match ([regex]::Escape('"\\PC-TEST.lan\C$\Users\Jürgen"'))
    }
    It 'einmal je PC und Sitzung, danach direkt der Explorer; neue Anmeldedaten fragen neu' {
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        Open-HMDrivePath '\\PC-TEST.lan\D$'
        $script:Asked.Count | Should -Be 1
        $script:Started[1] | Should -Be 'explorer.exe|"\\PC-TEST.lan\D$"'
        $m = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        @([regex]::Matches($m, [regex]::Escape('Close-HMHeldShare; $script:HMUserExplorerDone = @{}'))).Count | Should -Be 2
    }
    It 'Abbrechen oeffnet nichts' {
        $script:Answer = 'Cancel'
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Started.Count | Should -Be 0
    }
    It 'ohne Adminrechte, ohne Anmeldedaten oder lokal: direkt der Explorer, keine Frage' {
        $script:Elev = $false; Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Elev = $true; $rc = $script:RemoteCred; $script:RemoteCred = $null; Open-HMDrivePath '\\PC-TEST.lan\C$'; $script:RemoteCred = $rc
        Open-HMDrivePath 'C:\Users'
        $script:Asked.Count | Should -Be 0
        $script:Started.Count | Should -Be 3
    }
    It 'Sonderzeichen, die in der Konsole stoeren, fuehren zum normalen Explorer' {
        Open-HMDrivePath '\\PC-TEST.lan\C$\A&B'
        $script:Asked.Count | Should -Be 0
        $script:Started.Count | Should -Be 1
    }
    It 'Dateien werden beim Beenden entfernt, die Liste gemerkter PCs ist nicht im Repo' {
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $f = (Get-FwCmd).F
        Remove-HMUserExplorerFiles
        Test-Path -LiteralPath $f | Should -BeFalse
        (Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw) | Should -Match ([regex]::Escape('try { Remove-HMUserExplorerFiles } catch { }'))
        (Get-Content (Join-Path $script:Root '.gitignore') -Raw) | Should -Match 'Config/explorer_saved\.json'
    }
    It 'Profilordner-Knoepfe gehen ueber denselben Weg' {
        $m = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        @([regex]::Matches($m, "Get-SelectedProfilePath [^\n]*Open-HMDrivePath \`$x")).Count | Should -Be 3
    }
}
