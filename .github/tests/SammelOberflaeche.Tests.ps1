#Requires -Version 5.1
# Pester-Tests (Pester 5): Sammelpunkte der Oberflaeche.
#  1. Berichte auf einem fremden PC: Lesbarkeitsregel und Ansicht-Kopie (UI-Common.ps1: Test-HMFileReadableBy, New-HMViewCopy, Clear-HMViewCopies ...)
#  2. Knopf "Alle offenen Programme schliessen" (Texte und Zaehlung)
#  3. Knopffarben (Ja-Farbe im Dialog, Signier-Rueckfragen, "Neuer Code")
#  4. Statuswort im Verlauf der App-Updates nicht doppelt
# Die ECHTEN Funktionen kommen aus dem Syntaxbaum (kein Nachbau). Ohne feste Laufwerke, ohne Fenster, ohne Adminrechte;
# laeuft auf dem CI-Runner (Administrator) genauso wie auf einem Entwicklungs-PC (Standardbenutzer).

BeforeAll {
    $script:Root = $(if ($env:HMSAMMEL_ROOT) { $env:HMSAMMEL_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    function Get-SoAst([string]$Rel) { [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $Rel), [ref]$null, [ref]$null) }
    function Get-SoFnText($Ast, [string[]]$Names) {
        $o = New-Object System.Text.StringBuilder
        foreach ($n in $Names) {
            $f = @($Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0]
            if (-not $f) { throw "Funktion $n fehlt" }
            [void]$o.AppendLine($f.Extent.Text)
        }
        return $o.ToString()
    }
    $script:CommonAst = Get-SoAst 'Functions\UI-Common.ps1'
    $script:MainAst = Get-SoAst 'HUMig.ps1'
    # Funktionen laden (Dot-Sourcen im BeforeAll-Bereich, sonst waeren sie danach weg)
    . ([scriptblock]::Create((Get-SoFnText (Get-SoAst 'Functions\Migration-Engine.ps1') @('Test-HMReparse'))))
    . ([scriptblock]::Create((Get-SoFnText $script:CommonAst @('Test-HMFileReadableBy', 'Test-HMTrustedOwner', 'New-HMLockedDir', 'New-HMViewCopy', 'Remove-HMViewTree', 'Clear-HMViewCopies', 'Get-HMViewUserSid', 'Get-HMViewablePath'))))
    . ([scriptblock]::Create((Get-SoFnText $script:MainAst @('Get-HMCloseCandidates', 'Request-HMCloseWindows', 'Get-HMStillOpenCount', 'Get-HMCloseReport'))))
    function Out-Console([string]$Msg, [string]$Lvl = 'Info') { $script:Con.Add("$Lvl|$Msg") }

    $script:Me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $script:UserSid = 'S-1-5-32-546'   # Gaeste: stellt "Desktop-Benutzer" dar, gehoert sicher nicht zu den Sammel-SIDs
    # Datei mit genau diesen Rechten (Vererbung aus). Regeln: @(SID, Rechte, Allow|Deny). Das eigene Konto bekommt Vollzugriff,
    # damit der Test selbst lesen und aufraeumen kann (zaehlt in der Pruefung nur, wenn es die geprueft SID ist).
    function New-SoFile([string]$Path, [string]$Text, [object[]]$Rules) {
        [System.IO.File]::WriteAllText($Path, $Text)
        $acl = Get-Acl -LiteralPath $Path
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($r in @($acl.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]))) { [void]$acl.RemoveAccessRuleSpecific($r) }
        foreach ($r in (@(, @($script:Me, 'FullControl', 'Allow')) + @($Rules))) {
            if (-not $r) { continue }
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier("$($r[0])")), [System.Security.AccessControl.FileSystemRights]"$($r[1])", [System.Security.AccessControl.AccessControlType]"$($r[2])")))
        }
        Set-Acl -LiteralPath $Path -AclObject $acl
    }
}

Describe 'Punkt 1: Lesbarkeitsregel Test-HMFileReadableBy' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
    }
    It 'Nur SYSTEM und Administratoren (Backup-Ordner): nicht lesbar' {
        $f = Join-Path $script:Dir 'a.html'
        New-SoFile $f 'x' @(@('S-1-5-18', 'FullControl', 'Allow'), @('S-1-5-32-544', 'FullControl', 'Allow'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeFalse
    }
    It 'Administratoren-Eintrag mit Leserecht allein zaehlt nicht' {
        $f = Join-Path $script:Dir 'b.html'
        New-SoFile $f 'x' @(, @('S-1-5-32-544', 'ReadAndExecute', 'Allow'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeFalse
    }
    It 'Allow-Eintrag fuer die SID des Benutzers: lesbar' {
        $f = Join-Path $script:Dir 'c.html'
        New-SoFile $f 'x' @(, @($script:UserSid, 'ReadAndExecute', 'Allow'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeTrue
    }
    It 'Jeder, Authentifizierte Benutzer, Benutzer, INTERAKTIV: lesbar' {
        foreach ($s in 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545', 'S-1-5-4') {
            $f = Join-Path $script:Dir ("w_$($s -replace '\W','_').html")
            New-SoFile $f 'x' @(, @($s, 'Read', 'Allow'))
            Test-HMFileReadableBy $f $script:UserSid | Should -BeTrue -Because $s
        }
    }
    It 'Eintrag fuer einen anderen Benutzer zaehlt nicht' {
        $f = Join-Path $script:Dir 'd.html'
        New-SoFile $f 'x' @(, @('S-1-5-32-547', 'ReadAndExecute', 'Allow'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeFalse
    }
    It 'Allow ohne Leserecht (nur Schreiben) zaehlt nicht' {
        $f = Join-Path $script:Dir 'e.html'
        New-SoFile $f 'x' @(, @($script:UserSid, 'WriteData', 'Allow'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeFalse
    }
    It 'Deny mit Leserecht fuer die SID sperrt trotz Jeder' {
        $f = Join-Path $script:Dir 'f.html'
        New-SoFile $f 'x' @(@('S-1-1-0', 'Read', 'Allow'), @($script:UserSid, 'ReadData', 'Deny'))
        Test-HMFileReadableBy $f $script:UserSid | Should -BeFalse
    }
    It 'Nicht lesbare ACL, fehlender Pfad oder fehlende SID: wie bisher oeffnen (lesbar)' {
        Test-HMFileReadableBy (Join-Path $script:Dir 'gibtsnicht.html') $script:UserSid | Should -BeTrue
        $f = Join-Path $script:Dir 'g.html'
        New-SoFile $f 'x' @()
        Test-HMFileReadableBy $f '' | Should -BeTrue
        Test-HMFileReadableBy '' $script:UserSid | Should -BeTrue
    }
}

Describe 'Punkt 1: Ansicht-Kopie New-HMViewCopy' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Src = Join-Path $script:Dir 'Bericht_Test.html'
        New-SoFile $script:Src '<html>Inhalt aeoeue</html>' @(, @('S-1-5-18', 'FullControl', 'Allow'))
        $script:Ans = Join-Path $script:Dir 'Ansicht'
    }
    It 'Kopie liegt unter dem Wurzelordner, hat Dateiname und Inhalt, Benutzer darf sie lesen, das Original bleibt gesperrt' {
        Test-HMFileReadableBy $script:Src $script:UserSid | Should -BeFalse
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $c | Should -Not -BeNullOrEmpty
        (Split-Path -Leaf $c) | Should -Be 'Bericht_Test.html'
        (Split-Path -Parent (Split-Path -Parent $c)) | Should -Be $script:Ans
        [System.IO.File]::ReadAllText($c) | Should -Be '<html>Inhalt aeoeue</html>'
        Test-HMFileReadableBy $c $script:UserSid | Should -BeTrue
        Test-HMFileReadableBy $script:Src $script:UserSid | Should -BeFalse
        @(Get-ChildItem -LiteralPath $script:Ans -Recurse -File).Count | Should -Be 1
    }
    It 'Ansicht ist geschuetzt: kein Eintrag fuer Benutzer, nur SYSTEM, Administratoren (und im Test das eigene Konto)' {
        [void](New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me))
        $acl = Get-Acl -LiteralPath $script:Ans
        $acl.AreAccessRulesProtected | Should -BeTrue
        $sids = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value } | Sort-Object -Unique)
        $sids | Should -Contain 'S-1-5-18'
        $sids | Should -Contain 'S-1-5-32-544'
        $sids | Should -Not -Contain $script:UserSid
    }
    It 'Jede Kopie bekommt einen eigenen zufaelligen Unterordner' {
        $a = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $b = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $a | Should -Not -BeNullOrEmpty; $b | Should -Not -BeNullOrEmpty
        (Split-Path -Parent $a) | Should -Not -Be (Split-Path -Parent $b)
    }
    It 'Fehlende Quelldatei oder SID: keine Kopie' {
        New-HMViewCopy -Path (Join-Path $script:Dir 'nix.html') -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        New-HMViewCopy -Path $script:Src -Sid '' -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
    }
    It 'Verknuepfung (Junction) als Ansichtsordner: Abbruch, nichts im Ziel der Verknuepfung' {
        $target = Join-Path $script:Dir 'ziel'
        [void](New-Item -ItemType Directory -Path $target)
        $link = Join-Path $script:Dir 'Ansicht-Link'
        [void](New-Item -ItemType Junction -Path $link -Target $target)
        try {
            Test-HMReparse $link | Should -BeTrue
            New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $link -FullControlSid @($script:Me) | Should -Be ''
            @(Get-ChildItem -LiteralPath $target -Force).Count | Should -Be 0
        } finally { [System.IO.Directory]::Delete($link, $false) }
    }
    It 'Ansicht ist ein Ordner, der dem eigenen Konto gehoert: mit -RequireTrustedOwner erlaubt (eigenes Konto zaehlt als vertrauenswuerdig)' {
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -RequireTrustedOwner
        $c | Should -Not -BeNullOrEmpty
    }
}

Describe 'Punkt 1: Aufraeumen Clear-HMViewCopies' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Ans = Join-Path $script:Dir 'Ansicht'
        [void](New-Item -ItemType Directory -Path $script:Ans -Force)
    }
    It 'Alte Unterordner werden geloescht, junge bleiben, eine Verknuepfung im alten Ordner wird nicht verfolgt' {
        $out = Join-Path $script:Dir 'aussen'
        [void](New-Item -ItemType Directory -Path $out)
        [System.IO.File]::WriteAllText((Join-Path $out 'wichtig.txt'), 'bleibt')
        $old = Join-Path $script:Ans 'alt'; $young = Join-Path $script:Ans 'jung'
        [void](New-Item -ItemType Directory -Path $old); [void](New-Item -ItemType Directory -Path $young)
        [System.IO.File]::WriteAllText((Join-Path $old 'Bericht.html'), 'x'); [System.IO.File]::WriteAllText((Join-Path $young 'Bericht.html'), 'x')
        [void](New-Item -ItemType Junction -Path (Join-Path $old 'link') -Target $out)
        [System.IO.Directory]::SetLastWriteTime($old, (Get-Date).AddDays(-3))
        Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1
        Test-Path -LiteralPath $old | Should -BeFalse
        Test-Path -LiteralPath $young | Should -BeTrue
        [System.IO.File]::ReadAllText((Join-Path $out 'wichtig.txt')) | Should -Be 'bleibt'
    }
    It 'Sitzungs-Aufraeumen loescht nur die vermerkten Ordner' {
        $mine = Join-Path $script:Ans 'meins'; $other = Join-Path $script:Ans 'fremd'
        [void](New-Item -ItemType Directory -Path $mine); [void](New-Item -ItemType Directory -Path $other)
        [System.IO.File]::WriteAllText((Join-Path $mine 'Bericht.html'), 'x')
        $script:HMViewCopies = New-Object System.Collections.Generic.List[string]
        $script:HMViewCopies.Add($mine)
        Clear-HMViewCopies
        Test-Path -LiteralPath $mine | Should -BeFalse
        Test-Path -LiteralPath $other | Should -BeTrue
        $script:HMViewCopies.Count | Should -Be 0
    }
    It 'Verknuepfung als Wurzel oder fehlende Wurzel: kein Fehler, nichts geloescht' {
        $out = Join-Path $script:Dir 'aussen2'
        [void](New-Item -ItemType Directory -Path $out)
        [System.IO.File]::WriteAllText((Join-Path $out 'wichtig.txt'), 'bleibt')
        [System.IO.Directory]::SetLastWriteTime($out, (Get-Date).AddDays(-3))
        $link = Join-Path $script:Dir 'wurzel-link'
        [void](New-Item -ItemType Junction -Path $link -Target $out)
        try {
            { Clear-HMViewCopies -Root $link -OlderThanDays 0 } | Should -Not -Throw
            { Clear-HMViewCopies -Root (Join-Path $script:Dir 'gibtsnicht') -OlderThanDays 0 } | Should -Not -Throw
            Test-Path -LiteralPath (Join-Path $out 'wichtig.txt') | Should -BeTrue
        } finally { [System.IO.Directory]::Delete($link, $false) }
    }
}

Describe 'Punkt 1: Einbindung in Open-HMFile und Beenden' {
    BeforeAll {
        $script:ViewTmp = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:ViewTmp)
        $script:ViewSrc = Join-Path $script:ViewTmp 'Backups.html'
        [System.IO.File]::WriteAllText($script:ViewSrc, 'x')
    }
    BeforeEach { $script:Con = New-Object System.Collections.Generic.List[string]; $script:HMViewSwept = $true; $script:HMViewCopies = New-Object System.Collections.Generic.List[string] }
    It 'Lesbare Datei: Original, keine Kopie, keine Meldung' {
        Mock Test-HMFileReadableBy { $true }
        Mock New-HMViewCopy { 'sollte-nicht-kommen' }
        Get-HMViewablePath $script:ViewSrc $script:UserSid | Should -Be $script:ViewSrc
        Should -Invoke New-HMViewCopy -Times 0
        $script:Con.Count | Should -Be 0
    }
    It 'Nicht lesbare Datei: Kopie wird geoeffnet, vermerkt, gemeldet' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { Join-Path $script:ViewTmp 'sub1\Backups.html' }
        Get-HMViewablePath $script:ViewSrc $script:UserSid | Should -Be (Join-Path $script:ViewTmp 'sub1\Backups.html')
        $script:HMViewCopies[0] | Should -Be (Join-Path $script:ViewTmp 'sub1')
        $script:Con.Count | Should -Be 1
        $script:Con[0] | Should -Match 'darf den geschuetzten Backup-Ordner nicht lesen'
        $script:Con[0] | Should -Match 'wird beim Beenden geloescht'
    }
    It 'Kopie nicht moeglich: wie bisher das Original' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { '' }
        Get-HMViewablePath $script:ViewSrc $script:UserSid | Should -Be $script:ViewSrc
        $script:Con.Count | Should -Be 0
    }
    It 'Get-HMViewUserSid gibt die uebergebene SID unveraendert zurueck' {
        Get-HMViewUserSid $script:UserSid | Should -Be $script:UserSid
    }
    It 'Open-HMFile nutzt die Regel nur fuer HTML-Dateien, HUMig raeumt beim Beenden auf' {
        $t = (Get-SoFnText $script:CommonAst @('Open-HMFile'))
        $t | Should -Match "if \(\`$ext -in @\('\.html', '\.htm'\)\) \{\s*\`$Path = Get-HMViewablePath \`$Path \`$us"
        ([regex]::Matches($t, 'Get-HMViewablePath')).Count | Should -Be 1
        $m = @($script:MainAst.FindAll({ param($x) $x -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and "$($x.Member)" -eq 'Add_Closing' }, $true))[0]
        $m.Arguments[0].Extent.Text | Should -Match 'Clear-HMViewCopies'
    }
}

Describe 'Punkt 2: Alle offenen Programme schliessen' {
    BeforeAll {
        function New-SoProc([int]$Id, [string]$Name, [string]$Title, [bool]$CloseOk = $true) {
            $o = [pscustomobject]@{ Id = $Id; ProcessName = $Name; MainWindowTitle = $Title; Closed = 0 }
            $o | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value ([scriptblock]::Create("`$this.Closed++; return `$$CloseOk")) -Force
            return $o
        }
    }
    It 'Kandidaten: nur Programme mit Fenstertitel, ohne PowerShell, pwsh, ISE, Explorer und ohne den eigenen Prozess' {
        Mock Get-Process {
            @((New-SoProc 1001 'notepad' 'Unbenannt - Editor'), (New-SoProc 1002 'powershell' 'HUMig'), (New-SoProc 1003 'pwsh' 'x'), (New-SoProc 1004 'powershell_ise' 'x'),
              (New-SoProc 1005 'explorer' 'Ordner'), (New-SoProc 1006 'dienst' ''), (New-SoProc $PID 'chrome' 'eigener Prozess'), (New-SoProc 1007 'chrome' 'Tab'))
        }
        @(Get-HMCloseCandidates | ForEach-Object { $_.Id }) | Should -Be @(1001, 1007)
    }
    It 'Zaehlung: nur Programme, bei denen die Aufforderung ankam (CloseMainWindow = wahr)' {
        $a = New-SoProc 11 'a' 'A'; $b = New-SoProc 12 'b' 'B' $false; $c = New-SoProc 13 'c' 'C'
        $ids = @(Request-HMCloseWindows @($a, $b, $c))
        $ids | Should -Be @(11, 13)
        $b.Closed | Should -Be 1
        @(Request-HMCloseWindows @()).Count | Should -Be 0
    }
    It 'Noch offen: laufendes Programm mit Fenstertitel zaehlt, beendetes oder ohne Fenster nicht' {
        Mock Get-Process {
            switch ($Id) { 21 { New-SoProc 21 'a' 'noch da' } 22 { New-SoProc 22 'b' '' } default { $null } }
        }
        Get-HMStillOpenCount @(21, 22, 23) | Should -Be 1
        Get-HMStillOpenCount @() | Should -Be 0
    }
    It 'Meldungen als Satz gelesen (keine, eins, mehrere, offen)' {
        (Get-HMCloseReport 0 0)[0] | Should -Be 'Kein Programm mit Fenster gefunden, das zum Schliessen aufgefordert werden konnte'
        (Get-HMCloseReport 1 0)[0] | Should -Be '1 Programm zum Schliessen aufgefordert: das Fenster ist zu'
        (Get-HMCloseReport 3 0)[0] | Should -Be '3 Programme zum Schliessen aufgefordert: alle Fenster sind zu'
        (Get-HMCloseReport 3 0)[1] | Should -Be 'Success'
        (Get-HMCloseReport 3 1)[0] | Should -Be '3 Programme zum Schliessen aufgefordert: 2 zu, 1 noch offen (z.B. wegen einer Speichern-Abfrage)'
        (Get-HMCloseReport 1 1)[0] | Should -Be '1 Programm zum Schliessen aufgefordert: 0 zu, 1 noch offen (z.B. wegen einer Speichern-Abfrage)'
        (Get-HMCloseReport 2 9)[0] | Should -Match ': 0 zu, 2 noch offen'
        (Get-HMCloseReport 3 1)[1] | Should -Be 'Info'
    }
    It 'Knopf: ehrliche Texte (keine Behauptung von Datenverlust oder Schliessen ohne Rueckfrage), Zeitgeber statt Warten' {
        $t = [System.IO.File]::ReadAllText((Join-Path $script:Root 'HUMig.ps1'))
        $i = $t.IndexOf('$bc = New-Object System.Windows.Controls.Button'); $j = $t.IndexOf('[void]$ui.pnlSysTools.Children.Add($bc)')
        $i | Should -BeGreaterThan 0; $j | Should -BeGreaterThan $i
        $blk = $t.Substring($i, $j - $i)
        $blk | Should -Not -Match 'OHNE Rueckfrage|ohne Rueckfrage|gehen verloren'
        $blk | Should -Match 'fragen selbst nach'
        $blk | Should -Match 'Infobereich bleiben offen'
        $blk | Should -Match 'DispatcherTimer'
        $blk | Should -Not -Match 'Start-Sleep'
    }
}

Describe 'Punkt 3: Knopffarben' {
    BeforeAll {
        function Get-SoParam($Ast, [string]$Fn, [string]$Param) {
            $f = @($Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $Fn }, $true))[0]
            $ps = $(if ($f.Parameters) { $f.Parameters } else { $f.Body.ParamBlock.Parameters })
            return @($ps | Where-Object { $_.Name.VariablePath.UserPath -eq $Param })[0]
        }
        function Get-SoCmds($Ast, [string]$Name) {
            return @($Ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] -and $x.GetCommandName() -eq $Name }, $true))
        }
        $script:MainText = [System.IO.File]::ReadAllText((Join-Path $script:Root 'HUMig.ps1'))
    }
    It 'Show-HMDialogBox und Confirm-Action haben den optionalen Parameter YesColor, Standard leer' {
        foreach ($c in @(@($script:CommonAst, 'Show-HMDialogBox'), @($script:MainAst, 'Confirm-Action'))) {
            $p = Get-SoParam $c[0] $c[1] 'YesColor'
            $p | Should -Not -BeNullOrEmpty -Because $c[1]
            $p.StaticType.Name | Should -Be 'String'
            "$($p.DefaultValue.Value)" | Should -Be ''
        }
    }
    It 'Dialog: ohne YesColor bleibt es wie bisher (Warnung/Fehler rot, sonst blau), mit gueltiger YesColor wird sie genommen' {
        $t = Get-SoFnText $script:CommonAst @('Show-HMDialogBox')
        $t | Should -Match '\$yesCol = \$\(if \(\$YesColor -match ''[^'']*''\) \{ \$YesColor \} elseif \(\$Icon -in @\(''Warning'', ''Error''\)\) \{ ''#FFF38BA8'' \} else \{ ''#FF89B4FA'' \}\)'
    }
    It 'Confirm-Action reicht YesColor nur weiter, wenn sie gesetzt ist' {
        $t = Get-SoFnText $script:MainAst @('Confirm-Action')
        $t | Should -Match 'if \(\$YesColor\) \{ \$yc\.YesColor = \$YesColor \}'
        $t | Should -Match '-Labels \$Labels @yc'
    }
    It 'Beide Signier-Rueckfragen sind orange (Peach #FFFAB387), sonst setzt niemand YesColor' {
        $c1 = @(Get-SoCmds $script:MainAst 'Confirm-Action' | Where-Object { $_.Extent.Text -match "'Release signieren'" })
        $c1.Count | Should -Be 1
        $c1[0].Extent.Text | Should -Match "-YesColor '#FFFAB387'"
        $c2 = @(Get-SoCmds $script:MainAst 'Show-HMDialogBox' | Where-Object { $_.Extent.Text -match "-Title 'Release signieren'" })
        $c2.Count | Should -Be 1
        $c2[0].Extent.Text | Should -Match "-YesColor '#FFFAB387'"
        ([regex]::Matches($script:MainText, "-YesColor '")).Count | Should -Be 2
    }
    It 'Der Peach-Farbwert stimmt mit dem Theme ueberein' {
        $x = [System.IO.File]::ReadAllText((Join-Path $script:Root 'XAML\MainWindow.xaml'))
        $x | Should -Match 'x:Key="CatPeach"\s+Color="#FFFAB387"'
    }
    It 'Neuer Code im Handy-Fenster nutzt den neutralen Style BtnDefault, nicht BtnBlue' {
        $r = [System.IO.File]::ReadAllText((Join-Path $script:Root 'Functions\UI-Remote.ps1'))
        $r | Should -Match 'x:Name="btnNewCode" Content="Neuer Code" Style="\{DynamicResource BtnDefault\}"'
        $r | Should -Not -Match 'x:Name="btnNewCode"[^>]*BtnBlue'
    }
}

Describe 'Punkt 4: Statuswort im Verlauf der App-Updates' {
    BeforeAll {
        . ([scriptblock]::Create((Get-SoFnText (Get-SoAst 'Functions\UI-AppUpdates.ps1') @('Add-HMAuStatusWord'))))
        $script:AuText = [System.IO.File]::ReadAllText((Join-Path $script:Root 'Functions\UI-AppUpdates.ps1'))
    }
    It 'Text beginnt schon mit dem Statuswort: unveraendert (Gross-/Kleinschreibung egal)' {
        Add-HMAuStatusWord 'uebersprungen' 'uebersprungen - Programm laeuft' | Should -Be 'uebersprungen - Programm laeuft'
        Add-HMAuStatusWord 'uebersprungen' 'Uebersprungen - Programm laeuft' | Should -Be 'Uebersprungen - Programm laeuft'
        Add-HMAuStatusWord 'FEHLER' 'fehler: Installer beendet mit 1603' ': ' | Should -Be 'fehler: Installer beendet mit 1603'
        Add-HMAuStatusWord 'uebersprungen' '  uebersprungen - mit Leerraum' | Should -Be '  uebersprungen - mit Leerraum'
        Add-HMAuStatusWord 'uebersprungen' 'uebersprungen' | Should -Be 'uebersprungen'
    }
    It 'Text ohne Statuswort: Wort wird vorangestellt, mit dem gewaehlten Trenner' {
        Add-HMAuStatusWord 'OK' 'aktualisiert auf 1.2' | Should -Be 'OK - aktualisiert auf 1.2'
        Add-HMAuStatusWord 'FEHLER' 'Installer beendet mit 1603' ': ' | Should -Be 'FEHLER: Installer beendet mit 1603'
        Add-HMAuStatusWord 'uebersprungen' 'kein Update noetig' | Should -Be 'uebersprungen - kein Update noetig'
    }
    It 'Nur ganze Woerter zaehlen (OKAY ist nicht OK), leerer Text und leeres Wort' {
        Add-HMAuStatusWord 'OK' 'OKAY gemacht' | Should -Be 'OK - OKAY gemacht'
        Add-HMAuStatusWord 'OK' '' | Should -Be 'OK'
        Add-HMAuStatusWord 'OK' $null | Should -Be 'OK'
        Add-HMAuStatusWord '' 'nur Text' | Should -Be 'nur Text'
    }
    It 'Sonderzeichen im Statuswort stoeren den Vergleich nicht' {
        Add-HMAuStatusWord 'a.b' 'axb weiter' | Should -Be 'a.b - axb weiter'
    }
    It 'Beide Stellen (Verlaufsliste und Hinweis nach dem Lauf) benutzen die Hilfsfunktion, kein "$st - $(" mehr' {
        ([regex]::Matches($script:AuText, 'Add-HMAuStatusWord')).Count | Should -Be 3   # Definition + 2 Aufrufe
        $script:AuText | Should -Not -Match '"\$st - '
        $script:AuText | Should -Match "Ergebnis = \(Add-HMAuStatusWord \`$st "
        $script:AuText | Should -Match "Hinweis = \(Add-HMAuStatusWord .* ': '\)"
    }
}
