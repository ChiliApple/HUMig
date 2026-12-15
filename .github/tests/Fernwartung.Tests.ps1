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
    $script:MultiAst0 = Get-FwAst 'Functions\Tools-Multi.ps1'
    foreach ($n in @('Get-HMCredFor', 'Get-HMCredForAll')) { $src += Get-FwFunction $script:MultiAst0 $n }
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
    It 'Anmeldefenster: XAML laesst sich laden (mit und ohne Haken), Kennwort als SecureString, Rueckfall auf Get-Credential' {
        $ui = Get-FwAst 'Functions\UI-Common.ps1'
        . ([scriptblock]::Create((Get-FwFunction $ui 'Get-HMCredBoxXaml')))
        $fn = Get-FwFunction $ui 'Show-HMCredentialBox'
        Add-Type -AssemblyName PresentationFramework
        $w = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml))
        foreach ($n in 'txt', 'txtUser', 'pwd', 'btnOk', 'btnCancel', 'txtErr') { $w.FindName($n) | Should -Not -BeNullOrEmpty -Because $n }
        $w.FindName('chkSave') | Should -BeNullOrEmpty
        $w2 = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml 'In der Anmeldeinformationsverwaltung speichern'))
        $w2.FindName('chkSave') | Should -Not -BeNullOrEmpty
        $fn | Should -Match 'SecurePassword'
        $fn | Should -Match "if \(\`$PSVersionTable\.PSEdition -ne 'Desktop'\) \{ return \`$null \}"
        # Rueckfall auf Get-Credential nur beim Laden der XAML, nicht nach dem Anzeigen
        $fn.IndexOf('Get-Credential -') | Should -BeLessThan $fn.IndexOf('ShowDialog')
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
        $m | Should -Match ([regex]::Escape('$script:Profiles = @($r.Profiles)') + '\s+#[^\n]*\n\s+Set-HMConnectionProfile \$script:Profiles \$comp \(Get-HMCredFor \$comp\)')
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
        $script:MainText2 | Should -Match ([regex]::Escape('$hs = Open-HMHeldShare $comp (Get-HMCredFor $comp)'))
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
    It 'nichts mehr wird fuer den Explorer im HUMig-Konto angelegt (keine Set-Funktion), der Rest wird beim Start aufgeraeumt' {
        $e = Get-Content (Join-Path $script:Root 'Functions\Migration-Engine.ps1') -Raw
        $e | Should -Not -Match 'function Set-HMExplorerCred'
        (Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw) | Should -Match 'Clear-HMExplorerCredLeftovers'
    }
}

Describe 'Explorer: Anmeldekonsole unter dem Desktop-Benutzer' {
    BeforeAll {
        $tm = Get-FwAst 'Functions\Tools-Multi.ps1'
        $ma = Get-FwAst 'HUMig.ps1'
        . ([scriptblock]::Create(((@('Open-HMDrivePath', 'Request-HMExplorerAccess', 'Start-HMUserExplorer', 'Get-HMExplorerSavedFile', 'Get-HMExplorerKey', 'Get-HMExplorerKind', 'Test-HMExplorerSaved', 'Add-HMExplorerSaved', 'Get-HMExplorerContext', 'Test-HMAskExplorerAtConnect', 'Remove-HMUserExplorerFiles', 'Get-HMCredFor', 'Get-HMCredForAll', 'Test-HMExplorerAnsweredThisSession') | ForEach-Object { Get-FwFunction $tm $_ }) + (Get-FwFunction $ma 'Write-JsonFile')) -join "`n"))
        function Out-Console { param($t, $l) $script:Lines.Add("$t") }
        function Test-HMElevated { $script:Elev }
        function Get-HMDesktopUserSid { $script:DSid }
        function Get-HMDesktopUserName { 'PC-TEST\Benutzer' }
        function Test-HMDesktopIsOwnAccount { $script:OwnAcct }
        function Get-HMUserExplorerDir { $d = Join-Path $TestDrive 'Start'; New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
        function Show-HMDialogBox { param($Owner, $Text, $Title, $Mode, $Icon, $Default, $Labels) $script:Asked.Add("$Text"); $script:AskLabels = $Labels; $script:AskMode = $Mode; $script:Answer }
        function Start-Process { param($FilePath, $ArgumentList) $script:Started.Add("$FilePath|$ArgumentList") }
        function Save-HMExplorerCredDirect { param($Server, $Cred) $script:Direct.Add("$Server|$($Cred.UserName)"); $script:DirectErr }
        $script:ConfigDir = Join-Path $TestDrive 'Config'
        $script:HMUserExplorerFiles = New-Object System.Collections.Generic.List[string]
        $ss = New-Object System.Security.SecureString; foreach ($ch in 'geheim-777'.ToCharArray()) { $ss.AppendChar($ch) }
        $script:RemoteCred = New-Object System.Management.Automation.PSCredential('PC-TEST\Admin', $ss)
        $script:Enc = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
        function Get-FwCmd { $f = @(Get-ChildItem (Join-Path $TestDrive 'Start') -Filter 'hm-*.cmd' | Sort-Object LastWriteTime)[-1].FullName; @{ F = $f; T = [System.IO.File]::ReadAllText($f, $script:Enc) } }
        function Get-FwKey([string]$Server = 'PC-TEST.lan', [string]$Desk = 'PC-TEST\Benutzer') { ("$env:COMPUTERNAME|$Desk|$Server|PC-TEST\Admin").ToUpper() }
    }
    BeforeEach {
        $script:Lines = New-Object System.Collections.Generic.List[string]; $script:Asked = New-Object System.Collections.Generic.List[string]; $script:Started = New-Object System.Collections.Generic.List[string]
        $script:Direct = New-Object System.Collections.Generic.List[string]; $script:DirectErr = ''
        $script:HMExplorerContext = $null; $script:HMCredFromStore = ''; $script:HMUserExplorerDone = @{}; $script:Elev = $true; $script:Answer = 'No'; $script:DSid = 'S-1-5-21-9-9-9-1001'; $script:OwnAcct = $false
        Remove-Item (Join-Path $TestDrive 'Start'), $script:ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    It 'Nur bis Abmeldung: net use auf IPC$ mit Benutzer in Anfuehrungszeichen, danach Explorer, kein Kennwort, Konto im Dialog' {
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked.Count | Should -Be 1
        $script:Asked[0] | Should -Match ([regex]::Escape('deinem Windows-Konto PC-TEST\Benutzer'))
        $script:AskLabels.Yes | Should -Be 'Speichern'
        $script:AskLabels.No | Should -Be 'Nur bis Abmeldung'
        $script:AskLabels.Cancel | Should -Be 'Nicht noetig'
        $c = Get-FwCmd
        $c.T | Should -Match ([regex]::Escape('net use "\\PC-TEST.lan\IPC$" /user:"PC-TEST\Admin" *'))
        $c.T | Should -Match ([regex]::Escape('start "" explorer.exe "\\PC-TEST.lan\C$"'))
        $c.T | Should -Not -Match 'geheim'
        @($script:Started) | Should -Be @("explorer.exe|`"$($c.F)`"")
        Test-HMExplorerSaved (Get-FwKey) | Should -BeFalse
    }
    It 'Speichern: cmdkey, sofort mit C$ geprueft, bei Fehler geloescht, danach nicht mehr gefragt (auch nach Neustart)' {
        $script:Answer = 'Yes'
        Open-HMDrivePath '\\PC-TEST.lan\C$\Users\Benutzer1'
        $c = Get-FwCmd
        $c.T | Should -Match ([regex]::Escape('cmdkey /add:PC-TEST.lan /user:"PC-TEST\Admin" /pass'))
        $c.T | Should -Match ([regex]::Escape('dir "\\PC-TEST.lan\C$" >nul 2>&1'))
        $c.T | Should -Match ([regex]::Escape('cmdkey /delete:PC-TEST.lan'))
        # vorhandener Eintrag des Desktop-Kontos wird weder ueberschrieben noch geloescht: Pruefung steht vor cmdkey /add
        $c.T | Should -Match ([regex]::Escape('cmdkey /list:PC-TEST.lan | findstr /i /c:": PC-TEST.lan" >nul'))
        $c.T.IndexOf('cmdkey /list:PC-TEST.lan') | Should -BeLessThan $c.T.IndexOf('cmdkey /add:PC-TEST.lan')
        $c.T | Should -Match '(?m)^  goto :hmweiter\r?$'
        $c.T | Should -Match '(?m)^:hmweiter\r?$'
        $c.T | Should -Not -Match 'geheim'
        Get-HMExplorerKind (Get-FwKey) | Should -Be 'save'
        $script:HMUserExplorerDone = @{}   # wie nach einem Neustart von HUMig
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked.Count | Should -Be 1
        $script:Started[-1] | Should -Be 'explorer.exe|"\\PC-TEST.lan\C$"'
    }
    It 'Schluessel enthaelt diesen PC, das Desktop-Konto, den Server und den Benutzer; alte Eintraege mit zwei Teilen gelten nicht' {
        $k = Get-HMExplorerKey 'pc-test.lan' 'PC-TEST\Admin' 'PC-TEST\Benutzer'
        $k | Should -Be (Get-FwKey)
        $k.Split('|').Count | Should -Be 4
        $k | Should -Match ([regex]::Escape($env:COMPUTERNAME.ToUpper()))
        # alter Eintrag aus 2.1.39 (Server|Benutzer): wird ignoriert, es wird gefragt
        New-Item -ItemType Directory -Path $script:ConfigDir -Force | Out-Null
        [System.IO.File]::WriteAllText((Get-HMExplorerSavedFile), '{ "PC-TEST.LAN|PC-TEST\\ADMIN": "2026-12-14" }')
        Test-HMExplorerSaved (Get-FwKey) | Should -BeFalse
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked.Count | Should -Be 1
        # anderer PC (Computername) oder anderes Desktop-Konto: eigener Schluessel
        (Get-HMExplorerKey 'PC-TEST.lan' 'PC-TEST\Admin' 'ANDERER\Benutzer') | Should -Not -Be $k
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
    It 'Nicht noetig (Klick auf ein Laufwerk): Explorer oeffnet direkt, wird gemerkt, auch nach Neustart nicht mehr gefragt' {
        $script:Answer = 'Cancel'
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Started.Count | Should -Be 1
        $script:Started[0] | Should -Be 'explorer.exe|"\\PC-TEST.lan\C$"'
        @(Get-ChildItem (Join-Path $TestDrive 'Start') -Filter 'hm-*.cmd' -ErrorAction SilentlyContinue).Count | Should -Be 0
        Get-HMExplorerKind (Get-FwKey) | Should -Be 'skip'
        $script:HMUserExplorerDone = @{}
        Open-HMDrivePath '\\PC-TEST.lan\D$'
        $script:Asked.Count | Should -Be 1
        $script:Started[-1] | Should -Be 'explorer.exe|"\\PC-TEST.lan\D$"'
    }
    It 'Dialogtext: nennt Konto und PC und erklaert Nicht noetig als Satz' {
        Open-HMDrivePath '\\PC-TEST.lan\C$'
        $script:Asked[0] | Should -Match ([regex]::Escape("Der Explorer laeuft auf $env:COMPUTERNAME unter deinem Windows-Konto PC-TEST\Benutzer"))
        $script:Asked[0] | Should -Match ([regex]::Escape('Nicht noetig = HUMig fragt fuer diesen PC nicht mehr; der Explorer fragt dann selbst nach dem Kennwort'))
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
    It 'Klammern im Namen oder Benutzer gehen nicht in die Konsole, im Pfad schon (Program Files (x86))' {
        $fn = (Get-FwFunction (Get-FwAst 'Functions\Tools-Multi.ps1') 'Start-HMUserExplorer')
        $fn | Should -Match ([regex]::Escape('"$Server$user" -match ''[()]'''))
        $fn | Should -Not -Match ([regex]::Escape('"$Server$user$Path" -match ''[()]'''))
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
    Context 'Frage beim Verbinden' {
        It 'anderes Konto: Konsole ohne Explorer-Zeile (-NoExplorer), Fehlerpause bleibt, Konsole startet' {
            $script:Answer = 'No'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $c = Get-FwCmd
            $c.T | Should -Match ([regex]::Escape('net use "\\PC-TEST.lan\IPC$" /user:"PC-TEST\Admin" *'))
            $c.T | Should -Not -Match 'start ""'
            $c.T | Should -Not -Match 'explorer\.exe'
            $c.T | Should -Match 'pause'
            @($script:Started) | Should -Be @("explorer.exe|`"$($c.F)`"")
            $script:Asked[0] | Should -Not -Match 'Danach oeffnet sich der Explorer'
        }
        It 'anderes Konto, Speichern: cmdkey mit Pruefung, ebenfalls ohne Explorer-Zeile, wird gemerkt' {
            $script:Answer = 'Yes'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $c = Get-FwCmd
            $c.T | Should -Match ([regex]::Escape('cmdkey /add:PC-TEST.lan /user:"PC-TEST\Admin" /pass'))
            $c.T | Should -Not -Match 'start ""'
            Get-HMExplorerKind (Get-FwKey) | Should -Be 'save'
        }
        It 'anderes Konto, Nicht noetig: nichts gestartet, gemerkt (4-teiliger Schluessel), danach keine Frage mehr' {
            $script:Answer = 'Cancel'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Started.Count | Should -Be 0
            Get-HMExplorerKind (Get-FwKey) | Should -Be 'skip'
            $j = Get-Content (Get-HMExplorerSavedFile) -Raw
            $j | Should -Match ([regex]::Escape((Get-FwKey).Replace('\', '\\')))
            $script:HMUserExplorerDone = @{}
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Asked.Count | Should -Be 1
        }
        It 'nur einmal je PC und Sitzung, Nur bis Abmeldung wird nicht ueber den Neustart gemerkt' {
            $script:Answer = 'No'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Asked.Count | Should -Be 1
            Test-HMExplorerSaved (Get-FwKey) | Should -BeFalse
            $script:HMUserExplorerDone = @{}
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Asked.Count | Should -Be 2
        }
        It 'dasselbe Konto: Save-HMExplorerCredDirect statt Konsole, Dialog mit Speichern und Nicht noetig' {
            $script:DSid = ''; $script:OwnAcct = $true; $script:Answer = 'Yes'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            @($script:Direct) | Should -Be @('PC-TEST.lan|PC-TEST\Admin')
            $script:Started.Count | Should -Be 0
            @(Get-ChildItem (Join-Path $TestDrive 'Start') -Filter 'hm-*.cmd' -ErrorAction SilentlyContinue).Count | Should -Be 0
            $script:AskMode | Should -Be 'YesNo'
            $script:AskLabels.Yes | Should -Be 'Speichern'
            $script:AskLabels.No | Should -Be 'Nicht noetig'
            $script:Asked[0] | Should -Match 'demselben Windows-Konto'
            ($script:Lines -join "`n") | Should -Match 'gespeichert'
            $own = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            Get-HMExplorerKind (("$env:COMPUTERNAME|$own|PC-TEST.lan|PC-TEST\Admin").ToUpper()) | Should -Be 'save'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Asked.Count | Should -Be 1
            $script:Direct.Count | Should -Be 1
        }
        It 'dasselbe Konto, Nicht noetig: nichts geschrieben, gemerkt; Fehler beim Speichern: Warnung, nichts gemerkt' {
            $script:DSid = ''; $script:OwnAcct = $true; $script:Answer = 'Cancel'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Direct.Count | Should -Be 0
            $own = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            $k = ("$env:COMPUTERNAME|$own|PC-TEST.lan|PC-TEST\Admin").ToUpper()
            Get-HMExplorerKind $k | Should -Be 'skip'
            Remove-Item $script:ConfigDir -Recurse -Force; $script:HMUserExplorerDone = @{}
            $script:Answer = 'Yes'; $script:DirectErr = 'Speichern nicht moeglich (Fehler 5)'
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            Get-HMExplorerKind $k | Should -Be ''
            ($script:Lines -join "`n") | Should -Match 'Speichern der Anmeldedaten fuer PC-TEST.lan nicht moeglich'
        }
        It 'Desktop-Konto nicht lesbar: beim Verbinden nichts, beim Klick auf ein Laufwerk die bisherige Frage' {
            $script:DSid = ''; $script:OwnAcct = $false
            Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
            $script:Asked.Count | Should -Be 0
            $script:Started.Count | Should -Be 0
            Open-HMDrivePath '\\PC-TEST.lan\C$'
            $script:Asked.Count | Should -Be 1
            $script:Asked[0] | Should -Match 'Konto, das am Bildschirm angemeldet ist'
        }
        It 'Klick auf ein Laufwerk fragt nach einer Antwort beim Verbinden nicht noch einmal, sondern oeffnet direkt' {
            foreach ($a in 'Yes', 'No', 'Cancel') {
                $script:HMUserExplorerDone = @{}; $script:Asked.Clear(); $script:Started.Clear()
                Remove-Item $script:ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
                $script:Answer = $a
                Request-HMExplorerAccess 'PC-TEST.lan' | Out-Null
                $n = $script:Started.Count
                Open-HMDrivePath '\\PC-TEST.lan\C$'
                $script:Asked.Count | Should -Be 1 -Because $a
                $script:Started.Count | Should -Be ($n + 1) -Because $a
                $script:Started[-1] | Should -Be 'explorer.exe|"\\PC-TEST.lan\C$"' -Because $a
            }
        }
        It 'Frage nur nach eigenem Klick, mit Anmeldedaten, angehoben und nicht am eigenen PC' {
            Test-HMAskExplorerAtConnect $true 'PC-TEST.lan' | Should -BeTrue
            Test-HMAskExplorerAtConnect $false 'PC-TEST.lan' | Should -BeFalse
            $script:Elev = $false; Test-HMAskExplorerAtConnect $true 'PC-TEST.lan' | Should -BeFalse; $script:Elev = $true
            Test-HMAskExplorerAtConnect $true $env:COMPUTERNAME | Should -BeFalse
            Test-HMAskExplorerAtConnect $true '' | Should -BeFalse
            $rc = $script:RemoteCred; $script:RemoteCred = $null
            Test-HMAskExplorerAtConnect $true 'PC-TEST.lan' | Should -BeFalse
            $script:RemoteCred = $rc
        }
        It 'Verbinden: Frage erst nach erfolgreichem Lesen der Profile, nur bei eigenem Klick (State User), danach kein weiterer Zweig' {
            $m = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
            $m | Should -Match ([regex]::Escape('-State @{ Comp = $comp; Seq = $seq; User = [bool]($FromField -or $NoMemory) }'))
            $fail = $m.IndexOf('if ($script:HMCredAsk) { $script:HMCredAsk.Remove($comp.ToUpper()) }')
            $ask = $m.IndexOf('Test-HMAskExplorerAtConnect $st.User $comp')
            $fail | Should -BeGreaterThan 0
            $ask | Should -BeGreaterThan $fail
            $m | Should -Match 'Test-HMAskExplorerAtConnect \$st\.User \$comp\) \{ try \{ \[void\]\(Request-HMExplorerAccess \$comp\)'
        }
    }
}

Describe 'Verbinden: gespeicherte Anmeldedaten (Anmeldeinformationsverwaltung)' {
    BeforeAll {
        $ma = Get-FwAst 'HUMig.ps1'
        . ([scriptblock]::Create((('Request-HMRemoteCred', 'Get-HMCredPromptText', 'Use-HMSavedCredForConnect', 'Complete-HMCredSave', 'Get-HMCredUserHint', 'Read-HMCredUsers') | ForEach-Object { Get-FwFunction $ma $_ }) -join "`n"))
        # Ersatz fuer die Funktionen aus Migration-Engine.ps1 und UI-Common.ps1: ein Woerterbuch statt der echten Anmeldeinformationsverwaltung
        function Read-HMSavedCred([string]$Comp) { $script:ReadCalls.Add("$Comp"); $script:Store[$Comp.ToUpper()] }
        function Save-HMSavedCred([string]$Comp, $Cred) { $script:SaveCalls.Add("$Comp|$($Cred.UserName)"); if ($script:SaveErr) { return $script:SaveErr }; $script:Store[$Comp.ToUpper()] = $Cred; '' }
        function Remove-HMSavedCred([string]$Comp) { $script:RemoveCalls.Add("$Comp"); $script:Store.Remove($Comp.ToUpper()); $true }
        function Show-HMCredentialBox { param($Owner, $Title, $Text, $UserName, $SaveText, $SaveChecked) $script:Box = @{ Title = $Title; Text = $Text; SaveText = $SaveText; SaveChecked = $SaveChecked }; $script:BoxResult }
        function Out-Console { param($t, $l) $script:Lines.Add("$l|$t") }
        $script:ConfigDir = Join-Path $TestDrive 'Config'
        function New-FwCred([string]$User) { $ss = New-Object System.Security.SecureString; foreach ($ch in 'pw-1'.ToCharArray()) { $ss.AppendChar($ch) }; New-Object System.Management.Automation.PSCredential($User, $ss) }
        $script:MainText = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
    }
    BeforeEach {
        $script:Store = @{}; $script:ReadCalls = New-Object System.Collections.Generic.List[string]; $script:SaveCalls = New-Object System.Collections.Generic.List[string]
        $script:RemoveCalls = New-Object System.Collections.Generic.List[string]; $script:Lines = New-Object System.Collections.Generic.List[string]
        $script:SaveErr = ''; $script:Box = $null; $script:BoxResult = $null
        $script:RemoteCred = $null; $script:HMCredFromStore = ''; $script:HMCredSavePending = $null; $script:UserMode = $false; $script:Window = $null
    }
    It 'gespeicherte Anmeldedaten werden beim Verbinden verwendet, mit einer Konsolenzeile' {
        $script:Store['PC-A'] = New-FwCred 'PC-A\Admin'
        Use-HMSavedCredForConnect 'pc-a'
        $script:RemoteCred.UserName | Should -Be 'PC-A\Admin'
        $script:HMCredFromStore | Should -Be 'PC-A'
        ($script:Lines -join "`n") | Should -Match ([regex]::Escape('Anmeldedaten fuer PC-A aus der Anmeldeinformationsverwaltung (Konto PC-A\Admin)'))
    }
    It 'nie am eigenen PC, nie im Benutzer-Modus, eingetippte Anmeldedaten bleiben, ohne Eintrag bleibt alles leer' {
        $script:Store[$env:COMPUTERNAME.ToUpper()] = New-FwCred 'X\Y'; $script:Store['PC-A'] = New-FwCred 'PC-A\Admin'
        Use-HMSavedCredForConnect $env:COMPUTERNAME
        $script:RemoteCred | Should -BeNullOrEmpty
        $script:UserMode = $true; Use-HMSavedCredForConnect 'PC-A'
        $script:RemoteCred | Should -BeNullOrEmpty
        $script:UserMode = $false; Use-HMSavedCredForConnect 'PC-OHNE'
        $script:RemoteCred | Should -BeNullOrEmpty
        $typed = New-FwCred 'PC-A\Eingetippt'; $script:RemoteCred = $typed
        Use-HMSavedCredForConnect 'PC-A'
        $script:RemoteCred.UserName | Should -Be 'PC-A\Eingetippt'
        $script:ReadCalls.Count | Should -Be 1   # nur der Versuch fuer PC-A ohne Anmeldedaten: nur eine Abfrage je Verbinden, keine Schleife
    }
    It 'Anmeldedaten aus dem Speicher von PC A werden bei PC B nicht verwendet, eingetippte schon' {
        $script:Store['PC-A'] = New-FwCred 'PC-A\Admin'
        Use-HMSavedCredForConnect 'PC-A'
        Use-HMSavedCredForConnect 'PC-B'
        $script:RemoteCred | Should -BeNullOrEmpty
        $script:HMCredFromStore | Should -Be ''
        $script:Store['PC-B'] = New-FwCred 'PC-B\Admin'
        Use-HMSavedCredForConnect 'PC-A'; Use-HMSavedCredForConnect 'PC-B'
        $script:RemoteCred.UserName | Should -Be 'PC-B\Admin'
        # eingetippt: bleibt wie bisher auch bei einem anderen PC
        $script:RemoteCred = New-FwCred 'DOM\Admin'; $script:HMCredFromStore = ''
        Use-HMSavedCredForConnect 'PC-C'
        $script:RemoteCred.UserName | Should -Be 'DOM\Admin'
    }
    It 'nur ein Versuch mit den gespeicherten Daten: bei erneutem Verbinden mit gesetzten Daten kein weiteres Lesen' {
        $script:Store['PC-A'] = New-FwCred 'PC-A\Admin'
        Use-HMSavedCredForConnect 'PC-A'
        $n = $script:ReadCalls.Count
        Use-HMSavedCredForConnect 'PC-A'
        $script:ReadCalls.Count | Should -Be $n
    }
    It 'Abfrage: Haken ist vorbelegt, wenn schon etwas gespeichert ist; Text nennt eigenes Konto und PC' {
        $script:BoxResult = [pscustomobject]@{ Credential = (New-FwCred 'PC-A\Neu'); Save = $true }
        Request-HMRemoteCred 'pc-a' 'Text' | Out-Null
        $script:Box.SaveChecked | Should -BeFalse
        $script:Store['PC-A'] = New-FwCred 'PC-A\Alt'
        Request-HMRemoteCred 'pc-a' 'Text' | Out-Null
        $script:Box.SaveChecked | Should -BeTrue
        $own = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        $script:Box.SaveText | Should -Be "In der Anmeldeinformationsverwaltung von $own fuer pc-a speichern - HUMig fragt dann nicht mehr"
    }
    It 'Speichern erst nach erfolgreichem Verbinden: die Abfrage schreibt nichts, Complete-HMCredSave speichert und leert die Merkung' {
        $cred = New-FwCred 'PC-A\Neu'
        $script:BoxResult = [pscustomobject]@{ Credential = $cred; Save = $true }
        $c = Request-HMRemoteCred 'PC-A' 'Text'
        $c.UserName | Should -Be 'PC-A\Neu'
        $script:SaveCalls.Count | Should -Be 0
        $script:HMCredSavePending.Comp | Should -Be 'PC-A'
        $script:HMCredSavePending.Save | Should -BeTrue
        $script:RemoteCred = $c
        Complete-HMCredSave 'PC-B'      # anderer PC: nichts, Merkung bleibt
        $script:SaveCalls.Count | Should -Be 0
        $script:HMCredSavePending | Should -Not -BeNullOrEmpty
        Complete-HMCredSave 'pc-a'
        @($script:SaveCalls) | Should -Be @('PC-A|PC-A\Neu')
        $script:HMCredSavePending | Should -BeNullOrEmpty
        ($script:Lines -join "`n") | Should -Match 'gespeichert'
        Complete-HMCredSave 'PC-A'
        $script:SaveCalls.Count | Should -Be 1
    }
    It 'Speichern nie nach einem Fehlschlag: im Programm steht Complete-HMCredSave erst hinter dem Abbruch bei nicht lesbaren Profilen' {
        $a = $script:MainText.IndexOf('if ($script:HMCredAsk) { $script:HMCredAsk.Remove($comp.ToUpper()) }')
        $b = $script:MainText.IndexOf('Complete-HMCredSave $comp')
        $a | Should -BeGreaterThan 0
        $b | Should -BeGreaterThan $a
        @([regex]::Matches($script:MainText, [regex]::Escape('Complete-HMCredSave $comp'))).Count | Should -Be 1
    }
    It 'Fehler beim Speichern: Warnung mit Text, kein Erfolg gemeldet' {
        $script:BoxResult = [pscustomobject]@{ Credential = (New-FwCred 'PC-A\Neu'); Save = $true }
        $script:RemoteCred = Request-HMRemoteCred 'PC-A' 'Text'
        $script:SaveErr = 'Es gibt schon einen fremden Eintrag'
        Complete-HMCredSave 'PC-A'
        ($script:Lines -join "`n") | Should -Match 'Warning\|Anmeldedaten fuer PC-A konnten nicht gespeichert werden: Es gibt schon einen fremden Eintrag'
        ($script:Lines -join "`n") | Should -Not -Match 'Success'
    }
    It 'Haken entfernt: der gespeicherte Eintrag wird nach dem erfolgreichen Verbinden geloescht, ohne Eintrag passiert nichts' {
        $script:Store['PC-A'] = New-FwCred 'PC-A\Alt'
        $script:BoxResult = [pscustomobject]@{ Credential = (New-FwCred 'PC-A\Neu'); Save = $false }
        $script:RemoteCred = Request-HMRemoteCred 'PC-A' 'Text'
        $script:RemoveCalls.Count | Should -Be 0
        Complete-HMCredSave 'PC-A'
        @($script:RemoveCalls) | Should -Be @('PC-A')
        $script:Store.ContainsKey('PC-A') | Should -BeFalse
        ($script:Lines -join "`n") | Should -Match 'entfernt'
        $script:SaveCalls.Count | Should -Be 0
        $script:BoxResult = [pscustomobject]@{ Credential = (New-FwCred 'PC-B\Neu'); Save = $false }
        $script:RemoteCred = Request-HMRemoteCred 'PC-B' 'Text'
        Complete-HMCredSave 'PC-B'
        $script:RemoveCalls.Count | Should -Be 1
    }
    It 'Abbrechen der Abfrage: keine Anmeldedaten, Merkung unveraendert' {
        $script:BoxResult = $null
        Request-HMRemoteCred 'PC-A' 'Text' | Should -BeNullOrEmpty
        $script:HMCredSavePending | Should -BeNullOrEmpty
    }
    It 'veraltete gespeicherte Anmeldedaten: Abfrage sagt es, Haken ist vorbelegt, neues Kennwort ersetzt den Eintrag' {
        $script:Store['PC-A'] = New-FwCred 'PC-A\Admin'
        Use-HMSavedCredForConnect 'PC-A'
        $t = Get-HMCredPromptText 'PC-A' 'Zugriff verweigert'
        $t | Should -Match ([regex]::Escape('Die gespeicherten Anmeldedaten fuer PC-A (Konto PC-A\Admin) haben nicht funktioniert'))
        $t | Should -Match ([regex]::Escape('Mit gesetztem Haken ersetzen sie die gespeicherten'))
        $t | Should -Match '^Zugriff auf PC-A verweigert'
        # eine Abfrage (der Haken ist vorbelegt), danach wie im Programm: Daten aus der Abfrage, nicht mehr aus dem Speicher
        $script:BoxResult = [pscustomobject]@{ Credential = (New-FwCred 'PC-A\Admin'); Save = $true }
        $c = Request-HMRemoteCred 'PC-A' $t
        $script:Box.SaveChecked | Should -BeTrue
        $script:RemoteCred = $c; $script:HMCredFromStore = ''
        $reads = $script:ReadCalls.Count
        Use-HMSavedCredForConnect 'PC-A'      # das Neuverbinden nach der Abfrage liest den Speicher nicht noch einmal
        $script:ReadCalls.Count | Should -Be $reads
        Complete-HMCredSave 'PC-A'
        @($script:SaveCalls) | Should -Be @('PC-A|PC-A\Admin')
        $script:MainText | Should -Match ([regex]::Escape('$script:RemoteCred = $c; $script:HMCredFromStore = '''''))
    }
    It 'Abfragetext ohne gespeicherte Daten bleibt wie bisher' {
        Get-HMCredPromptText 'PC-A' 'Zugriff verweigert' | Should -Match '^Zugriff auf PC-A verweigert \(mit deinem eigenen Konto\)\.'
        $script:RemoteCred = New-FwCred 'PC-A\X'
        Get-HMCredPromptText 'PC-A' 'Benutzername oder Kennwort ist falsch' | Should -Match '^Anmeldung auf PC-A abgelehnt \(Benutzer oder Kennwort\) \(Konto PC-A\\X\)\.'
        Get-HMCredPromptText 'PC-A' 'Zugriff verweigert' | Should -Not -Match 'gespeicherten'
    }
    It 'Verdrahtung: Connect-Target liest den Speicher vor dem Verbinden; Lokal und Rechtsklick-Abbrechen lassen den Speicher unberuehrt' {
        $i = $script:MainText.IndexOf('function Connect-Target')
        $a = $script:MainText.IndexOf('Use-HMSavedCredForConnect $comp', $i)
        $b = $script:MainText.IndexOf('Set-ConnectStatus "Verbinde mit $comp', $i)
        $a | Should -BeGreaterThan $i
        $b | Should -BeGreaterThan $a
        $l = $script:MainText.Substring($script:MainText.IndexOf('$ui.btnLocal.Add_Click('), 220)
        $l | Should -Not -Match 'SavedCred'
        $l | Should -Match ([regex]::Escape('$script:RemoteCred = $null'))
        $r = $script:MainText.Substring($script:MainText.IndexOf('$ui.btnConnect.Add_MouseRightButtonUp('), 1000)
        $r | Should -Not -Match 'Remove-HMSavedCred|Save-HMSavedCred'
    }
}

Describe 'Gespeicherte Anmeldedaten anzeigen und loeschen: Eintraege von HUMig' {
    BeforeAll {
        $sa = Get-FwAst 'Functions\Tools-System.ps1'
        . ([scriptblock]::Create((('Get-HMCredRow', 'Remove-HMCredEntry') | ForEach-Object { Get-FwFunction $sa $_ }) -join "`n"))
        function Remove-HMSavedCred([string]$Comp) { $script:RemoveCalls.Add("$Comp"); $script:RemoveOk }
        $script:SysText = Get-Content (Join-Path $script:Root 'Functions\Tools-System.ps1') -Raw
    }
    BeforeEach { $script:RemoveCalls = New-Object System.Collections.Generic.List[string]; $script:RemoveOk = $true; $script:HMCredFromStore = '' }
    It 'LegacyGeneric:target=HUMig:PC wird lesbar gezeigt: Ziel, Typ und Benutzer' {
        $r = @(Get-HMCredRow ([pscustomobject]@{ Target = 'LegacyGeneric:target=HUMig:PC-A'; Type = 'Generic'; User = 'PC-A\Admin' }))
        $r | Should -Be @('HUMig: PC-A', 'HUMig (Anmeldedaten fuer PC-A)', 'PC-A\Admin')
    }
    It 'andere Eintraege bleiben unveraendert' {
        $r = @(Get-HMCredRow ([pscustomobject]@{ Target = 'Domain:target=server01'; Type = 'Domain Password'; User = 'DOM\x' }))
        $r | Should -Be @('Domain:target=server01', 'Domain Password', 'DOM\x')
        $r2 = @(Get-HMCredRow ([pscustomobject]@{ Target = 'LegacyGeneric:target=HUMigXY'; Type = 'Generic'; User = 'u' }))
        $r2[0] | Should -Be 'LegacyGeneric:target=HUMigXY'
    }
    It 'Loeschen eines HUMig-Eintrags geht ueber Remove-HMSavedCred mit dem PC-Namen' {
        $o = Remove-HMCredEntry 'HUMig: PC-A'
        @($script:RemoveCalls) | Should -Be @('PC-A')
        $o.Ok | Should -BeTrue
        $o.Name | Should -Be 'HUMig: PC-A'
        $script:RemoveOk = $false
        (Remove-HMCredEntry 'HUMig: PC-B').Ok | Should -BeFalse
    }
    It 'stammen die laufenden Anmeldedaten aus diesem Eintrag, bleiben sie fuer die Sitzung und die Meldung sagt es' {
        $script:HMCredFromStore = 'PC-A'
        (Remove-HMCredEntry 'HUMig: PC-A').Text | Should -Match 'laufende Verbindung von HUMig nutzt sie bis zum Beenden weiter'
        (Remove-HMCredEntry 'HUMig: PC-B').Text | Should -Be 'entfernt'
        $script:SysText | Should -Not -Match '\$script:RemoteCred\s*=\s*\$null[^\r\n]*Remove-HMCredEntry'
    }
    It 'Tabelle: Anzahl nennt die HUMig-Eintraege, Loeschen laeuft ueber Remove-HMCredEntry' {
        $i = $script:SysText.IndexOf('function Show-HMCredentials')
        $blk = $script:SysText.Substring($i, 2000)
        $blk | Should -Match 'davon \$nh von HUMig'
        $blk | Should -Match 'Remove-HMCredEntry "\$\(\$r\.Ziel\)"'
        $blk | Should -Not -Match 'cmdkey\.exe'
    }
}
Describe 'Anmeldedaten gelten nur fuer den PC, fuer den sie gespeichert sind (K1, S1, S2, S3, S7)' {
    BeforeAll {
        $script:K1Multi = Get-FwAst 'Functions\Tools-Multi.ps1'
        $script:K1Main = Get-FwAst 'HUMig.ps1'
        $script:K1MainText = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        $k1 = @()
        foreach ($n in @('Get-HMCredFor', 'Get-HMCredForAll', 'Request-HMExplorerAccess', 'Get-HMExplorerContext', 'Test-HMExplorerAnsweredThisSession', 'Test-HMAskExplorerAtConnect')) { $k1 += Get-FwFunction $script:K1Multi $n }
        foreach ($n in @('Use-HMSavedCredForConnect', 'Complete-HMCredSave', 'Get-HMCredCancelText')) { $k1 += Get-FwFunction $script:K1Main $n }
        . ([scriptblock]::Create($k1 -join "`n"))
        function Read-HMSavedCred([string]$Comp) { $script:Store[$Comp.ToUpper()] }
        function Save-HMSavedCred([string]$Comp, $Cred) { $script:SaveCalls.Add("$Comp|$($Cred.UserName)"); '' }
        function Remove-HMSavedCred([string]$Comp) { $true }
        function Out-Console { param($t, $l) $script:K1Lines.Add("$t") }
        function Test-HMElevated { $true }
        function Show-HMDialogBox { param($Owner, $Text, $Title, $Mode, $Icon, $Default, $Labels, $CloseResult) $script:K1Dialogs++; 'No' }
        function Save-HMExplorerCredDirect { param($Server, $Cred) $script:K1Direct.Add("$Server|$($Cred.UserName)"); '' }
        function Start-HMUserExplorer { param($Server, $Path, [switch]$NoExplorer, $DesktopName) $script:K1UserExplorer.Add("$Server"); $false }
        function Get-HMExplorerKey([string]$Server, [string]$User, [string]$DesktopName) { ("$env:COMPUTERNAME|$DesktopName|$Server|$User").ToUpper() }
        function Get-HMExplorerKind([string]$Key) { '' }
        function Add-HMExplorerSaved { param($Key, $Kind) }
        function Get-HMDesktopUserSid { $script:CimCalls++; $script:DSid }
        function Get-HMDesktopUserName { 'PC-TEST\Benutzer' }
        function Test-HMDesktopIsOwnAccount { $script:CimCalls++; $script:OwnAcct }
        function New-K1Cred([string]$User) { $ss = New-Object System.Security.SecureString; foreach ($ch in 'pw-1'.ToCharArray()) { $ss.AppendChar($ch) }; New-Object System.Management.Automation.PSCredential($User, $ss) }
    }
    BeforeEach {
        $script:Store = @{}; $script:SaveCalls = New-Object System.Collections.Generic.List[string]; $script:K1Lines = New-Object System.Collections.Generic.List[string]
        $script:K1Direct = New-Object System.Collections.Generic.List[string]; $script:K1UserExplorer = New-Object System.Collections.Generic.List[string]
        $script:K1Dialogs = 0; $script:CimCalls = 0; $script:DSid = ''; $script:OwnAcct = $false; $script:HMExplorerContext = $null
        $script:RemoteCred = $null; $script:HMCredFromStore = ''; $script:HMCredFor = ''; $script:HMCredSavePending = $null; $script:UserMode = $false
        $script:HMUserExplorerDone = @{}
    }
    Context 'Get-HMCredFor und Get-HMCredForAll' {
        It 'gespeicherte Anmeldedaten von PC-A: fuer PC-A (auch klein und mit Leerzeichen) ja, fuer PC-B nicht' {
            $c = New-K1Cred 'PC-A\Admin'; $script:RemoteCred = $c; $script:HMCredFromStore = 'PC-A'
            [object]::ReferenceEquals((Get-HMCredFor 'PC-A'), $c) | Should -BeTrue
            [object]::ReferenceEquals((Get-HMCredFor ' pc-a '), $c) | Should -BeTrue
            Get-HMCredFor 'PC-B' | Should -BeNullOrEmpty
            Get-HMCredFor '' | Should -BeNullOrEmpty
        }
        It 'eingetippte Anmeldedaten gelten wie bisher fuer jeden PC, ohne Anmeldedaten kommt $null' {
            $c = New-K1Cred 'DOM\Admin'; $script:RemoteCred = $c
            [object]::ReferenceEquals((Get-HMCredFor 'PC-B'), $c) | Should -BeTrue
            $script:RemoteCred = $null
            Get-HMCredFor 'PC-B' | Should -BeNullOrEmpty
        }
        It 'mehrere PCs: gespeicherte Anmeldedaten nur, wenn sie fuer jeden entfernten PC gelten (der lokale PC zaehlt nicht)' {
            $c = New-K1Cred 'PC-A\Admin'; $script:RemoteCred = $c; $script:HMCredFromStore = 'PC-A'
            [object]::ReferenceEquals((Get-HMCredForAll @('PC-A')), $c) | Should -BeTrue
            [object]::ReferenceEquals((Get-HMCredForAll @('pc-a', $env:COMPUTERNAME)), $c) | Should -BeTrue
            Get-HMCredForAll @('PC-A', 'PC-B') | Should -BeNullOrEmpty
            Get-HMCredForAll @('PC-B') | Should -BeNullOrEmpty
            $script:HMCredFromStore = ''
            [object]::ReferenceEquals((Get-HMCredForAll @('PC-A', 'PC-B')), $c) | Should -BeTrue
        }
    }
    Context 'Quelltext: kein Fernaufruf mit $script:RemoteCred direkt' {
        It 'jede Zeile mit $script:RemoteCred ist eine Zuweisung, Pruefung, Anzeige des Kontos oder steht in der ausdruecklichen Ausnahmeliste' {
            # erlaubt: Zuweisung, "ist etwas gesetzt", Kontoname anzeigen, der Rueckgabewert der Helfer, Vergleich per ReferenceEquals,
            # Speichern der beim Abfragen eingegebenen Anmeldedaten (Complete-HMCredSave, geschuetzt durch ReferenceEquals)
            $allowed = @(
                '\$script:RemoteCred\s*=[^=]',
                '(-not|!)\s*\$script:RemoteCred\b',
                '\bif\s*\(\s*\$script:RemoteCred\b',
                '\$script:RemoteCred\s+-(and|or)\b',
                '\$script:RemoteCred\.UserName',
                'return\s+\$script:RemoteCred\b',
                'ReferenceEquals\(',
                'Save-HMSavedCred \$k \$script:RemoteCred'
            )
            # Ausnahmen mit Begruendung: (Datei, Teiltext). Derzeit keine.
            $exceptions = @()
            $bad = New-Object System.Collections.Generic.List[string]
            $files = @(Get-Item (Join-Path $script:Root 'HUMig.ps1')) + @(Get-ChildItem (Join-Path $script:Root 'Functions') -Filter '*.ps1')
            foreach ($file in $files) {
                $rel = $file.FullName.Substring($script:Root.TrimEnd('\').Length + 1)
                $n = 0
                foreach ($line in (Get-Content -LiteralPath $file.FullName -Encoding UTF8)) {
                    $n++
                    if ($line -notmatch '\$script:RemoteCred') { continue }
                    $ok = $false
                    foreach ($a in $allowed) { if ($line -match $a) { $ok = $true; break } }
                    if (-not $ok) { foreach ($x in $exceptions) { if ($rel -eq $x[0] -and $line.Contains($x[1])) { $ok = $true; break } } }
                    if (-not $ok) { $bad.Add("${rel}:$n  $($line.Trim())") }
                }
            }
            ($bad -join "`n") | Should -Be ''
        }
        It 'die Mehr-PC-Aufrufe (App-Updates, Software, Treiber, Inventar, Fernwartung) nehmen Get-HMCredForAll' {
            foreach ($rel in 'Functions\UI-AppUpdates.ps1', 'Functions\Tools-Software.ps1', 'Functions\Tools-Drivers.ps1', 'Functions\Tools-School.ps1', 'Functions\Tools-Multi.ps1') {
                (Get-Content (Join-Path $script:Root $rel) -Raw) | Should -Match 'Get-HMCredForAll'
            }
        }
    }
    Context 'Select-HMFieldTarget und Verbinden' {
        It 'Select-HMFieldTarget ruft Use-HMSavedCredForConnect fuer den neuen PC auf, vor dem Wechsel des Ziels' {
            $f = Get-FwFunction $script:K1Main 'Select-HMFieldTarget'
            $f | Should -Match ([regex]::Escape('Use-HMSavedCredForConnect $f'))
            $f.IndexOf('Use-HMSavedCredForConnect $f') | Should -BeLessThan $f.IndexOf('$script:Target = @{')
        }
        It 'gespeicherter Eintrag von PC-B hat Vorrang vor den fuer PC-A eingetippten Anmeldedaten' {
            $typed = New-K1Cred 'PC-A\Typed'; $script:RemoteCred = $typed; $script:HMCredFor = 'PC-A'
            $script:Store['PC-B'] = New-K1Cred 'PC-B\Stored'
            Use-HMSavedCredForConnect 'pc-b'
            $script:RemoteCred.UserName | Should -Be 'PC-B\Stored'
            $script:HMCredFromStore | Should -Be 'PC-B'
            ($script:K1Lines -join ' ') | Should -Match 'Vorrang'
        }
        It 'ohne gespeicherten Eintrag fuer PC-B bleiben die eingetippten Anmeldedaten (wie bisher)' {
            $typed = New-K1Cred 'PC-A\Typed'; $script:RemoteCred = $typed; $script:HMCredFor = 'PC-A'
            Use-HMSavedCredForConnect 'PC-B'
            [object]::ReferenceEquals($script:RemoteCred, $typed) | Should -BeTrue
            $script:HMCredFromStore | Should -Be ''
        }
        It 'eingetippte Anmeldedaten desselben PCs oder ohne bekannten PC (AD-Anmeldung) werden nicht ersetzt' {
            $typed = New-K1Cred 'PC-A\Typed'; $script:RemoteCred = $typed; $script:HMCredFor = 'PC-A'
            $script:Store['PC-A'] = New-K1Cred 'PC-A\Stored'
            Use-HMSavedCredForConnect 'PC-A'
            [object]::ReferenceEquals($script:RemoteCred, $typed) | Should -BeTrue
            $script:HMCredFor = ''; $script:Store['PC-B'] = New-K1Cred 'PC-B\Stored'
            Use-HMSavedCredForConnect 'PC-B'
            [object]::ReferenceEquals($script:RemoteCred, $typed) | Should -BeTrue
        }
        It 'der PC der eingetippten Anmeldedaten wird beim Abfragen gemerkt (Fenster nach Fehlschlag und Rechtsklick)' {
            $script:K1MainText | Should -Match ([regex]::Escape('$script:RemoteCred = $c; $script:HMCredFromStore = ''''; $script:HMCredFor = "$comp".Trim().ToUpper()'))
            $script:K1MainText | Should -Match ([regex]::Escape('$script:HMCredFor = $(if ($c) { "$(Get-HMFieldComputer)".Trim().ToUpper() }'))
        }
    }
    Context 'Speicher-Entscheidung (S1)' {
        It 'Request-HMRemoteCred bindet die Entscheidung an das Anmeldedaten-Objekt' {
            (Get-FwFunction $script:K1Main 'Request-HMRemoteCred') | Should -Match ([regex]::Escape('@{ Comp = $k; Save = $sv; Cred = $cred }'))
        }
        It 'wurden die Anmeldedaten ersetzt (z.B. AD-Anmeldung), wird nichts gespeichert und die Entscheidung verfaellt' {
            $c1 = New-K1Cred 'PC-A\Admin'; $c2 = New-K1Cred 'DOM\DomAdmin'
            $script:HMCredSavePending = @{ Comp = 'PC-A'; Save = $true; Cred = $c1 }
            $script:RemoteCred = $c2
            Complete-HMCredSave 'PC-A'
            $script:SaveCalls.Count | Should -Be 0
            $script:HMCredSavePending | Should -BeNullOrEmpty
        }
        It 'sind es dieselben Anmeldedaten, wird gespeichert' {
            $c1 = New-K1Cred 'PC-A\Admin'
            $script:HMCredSavePending = @{ Comp = 'PC-A'; Save = $true; Cred = $c1 }
            $script:RemoteCred = $c1
            Complete-HMCredSave 'PC-A'
            @($script:SaveCalls) | Should -Be @('PC-A|PC-A\Admin')
        }
        It 'Use-HMSavedCredForConnect verwirft die Entscheidung, wenn die Anmeldedaten gewechselt wurden' {
            $c1 = New-K1Cred 'PC-A\Admin'
            $script:RemoteCred = $c1; $script:HMCredFor = 'PC-A'
            $script:HMCredSavePending = @{ Comp = 'PC-A'; Save = $true; Cred = $c1 }
            $script:Store['PC-B'] = New-K1Cred 'PC-B\Stored'
            Use-HMSavedCredForConnect 'PC-B'
            $script:HMCredSavePending | Should -BeNullOrEmpty
        }
        It 'verworfene Anmeldedaten (Antwort veraltet, Vorgang laeuft) loeschen die Entscheidung' {
            $i = $script:K1MainText.IndexOf('$c = Request-HMRemoteCred $comp (Get-HMCredPromptText')
            $i | Should -BeGreaterThan 0
            $blk = $script:K1MainText.Substring($i, 1200)
            $blk | Should -Match ([regex]::Escape('} else { $script:HMCredSavePending = $null }'))
        }
        It 'Start-HMADLoad nimmt Get-HMCredFor und setzt HMCredFor leer, wenn es Anmeldedaten ersetzt' {
            $f = Get-FwFunction $script:K1Multi 'Start-HMADLoad'
            $f | Should -Match ([regex]::Escape('$cred = Get-HMCredFor $srv'))
            $f | Should -Match ([regex]::Escape('$script:HMCredFor = '''''))
        }
        It 'Start-HMADLoad: eigenes Fenster statt Get-Credential, gespeicherte Anmeldedaten des PCs bleiben, AD-Daten eigene Variable' {
            $f = Get-FwFunction $script:K1Multi 'Start-HMADLoad'
            $f | Should -Not -Match '=\s*Get-Credential'
            $f | Should -Match 'Show-HMCredentialBox'
            $f | Should -Match ([regex]::Escape('$script:HMADCred = $cred'))
            $f | Should -Match ([regex]::Escape('if (-not $stored) {'))
            $f.IndexOf('if (-not $stored) {') | Should -BeLessThan $f.IndexOf('$script:RemoteCred = $cred')
        }
        It 'nach dem Speichern gelten eingetippte Anmeldedaten nur noch fuer diesen PC' {
            $t = Get-FwFunction (Get-FwAst 'HUMig.ps1') 'Complete-HMCredSave'
            $t | Should -Match ([regex]::Escape('$script:HMCredFromStore = $k'))
        }
        It 'Auftrag fuer mehrere PCs ohne passende gespeicherte Anmeldedaten sagt es in der Konsole' {
            $f = Get-FwFunction $script:K1Multi 'Get-HMCredForAll'
            $f | Should -Match 'laeuft fuer alle PCs mit der eigenen Anmeldung'
        }
    }
    Context 'Abbrechen im Anmeldefenster (S3)' {
        It 'mit gespeichertem Eintrag nennt der Text, dass er beim naechsten Verbinden gilt' {
            $script:Store['PC-A'] = New-K1Cred 'PC-A\Stored'
            $t = Get-HMCredCancelText 'pc-a'
            $t | Should -Match 'naechsten Verbinden'
            $t | Should -Match 'gespeicherten Anmeldedaten'
            $t | Should -Not -Match 'eigene Anmeldung wird verwendet'
        }
        It 'ohne gespeicherten Eintrag bleibt der Text' {
            Get-HMCredCancelText 'PC-A' | Should -Be 'Remote-Anmeldedaten entfernt - eigene Anmeldung wird verwendet'
        }
        It 'der Rechtsklick benutzt diesen Text' {
            $script:K1MainText | Should -Match ([regex]::Escape('(Get-HMCredCancelText (Get-HMFieldComputer))'))
        }
    }
    Context 'Explorer: nur Anmeldedaten dieses PCs, Zwischenspeicher (S7)' {
        It 'gespeicherte Anmeldedaten von PC-A: fuer PC-B kein Eintrag, keine Frage, kein CIM-Zugriff' {
            $script:RemoteCred = New-K1Cred 'PC-A\Admin'; $script:HMCredFromStore = 'PC-A'; $script:DSid = 'S-1-5-21-9-9-9-1001'
            Request-HMExplorerAccess 'PC-B.lan' | Should -BeFalse
            Request-HMExplorerAccess 'PC-B.lan' '\\PC-B.lan\C$' | Should -BeFalse
            $script:K1Direct.Count | Should -Be 0
            $script:K1UserExplorer.Count | Should -Be 0
            $script:K1Dialogs | Should -Be 0
            $script:CimCalls | Should -Be 0
            Test-HMAskExplorerAtConnect $true 'PC-B.lan' | Should -BeFalse
        }
        It 'Start-HMUserExplorer und Open-HMDrivePath nehmen Get-HMCredFor (Quelltext)' {
            (Get-FwFunction $script:K1Multi 'Start-HMUserExplorer') | Should -Match ([regex]::Escape('$cred = Get-HMCredFor $Server'))
            (Get-FwFunction $script:K1Multi 'Open-HMDrivePath') | Should -Match ([regex]::Escape('(Get-HMCredFor $Matches[1])'))
        }
        It 'Desktop-Konto wird je Sitzung nur einmal ermittelt, die zweite Anfrage ruft CIM nicht noch einmal' {
            $script:DSid = 'S-1-5-21-9-9-9-1001'
            (Get-HMExplorerContext).Relation | Should -Be 'Other'
            $first = $script:CimCalls
            $first | Should -BeGreaterThan 0
            (Get-HMExplorerContext).Relation | Should -Be 'Other'
            $script:CimCalls | Should -Be $first
        }
        It 'Unknown wird nicht gemerkt, eine spaetere Abfrage fragt neu' {
            $script:DSid = ''; $script:OwnAcct = $false
            (Get-HMExplorerContext).Relation | Should -Be 'Unknown'
            $script:HMExplorerContext | Should -BeNullOrEmpty
            $script:OwnAcct = $true
            (Get-HMExplorerContext).Relation | Should -Be 'Same'
            $script:HMExplorerContext | Should -Not -BeNullOrEmpty
        }
        It 'schon beantwortete Frage fuer PC und Benutzer: Request-HMExplorerAccess fragt weder CIM noch den Benutzer' {
            $script:RemoteCred = New-K1Cred 'PC-TEST\Admin'; $script:DSid = 'S-1-5-21-9-9-9-1001'
            $script:HMUserExplorerDone = @{ ("$env:COMPUTERNAME|PC-TEST\Benutzer|PC-TEST.lan|PC-TEST\Admin").ToUpper() = 'skip' }
            Request-HMExplorerAccess 'pc-test.lan' | Should -BeFalse
            $script:CimCalls | Should -Be 0
            $script:K1UserExplorer.Count | Should -Be 0
            # ein anderer PC ist nicht beantwortet: jetzt wird der Desktop-Benutzer ermittelt
            Request-HMExplorerAccess 'PC-ANDERS.lan' | Out-Null
            $script:CimCalls | Should -BeGreaterThan 0
        }
    }
}
