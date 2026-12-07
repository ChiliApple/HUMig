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
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')   # Test-HMReparse, Test-HMSafePath (echte Funktionen)
    . ([scriptblock]::Create((Get-SoFnText $script:CommonAst @('Test-HMFileReadableBy', 'Test-HMTrustedOwner', 'Get-HMHandleInfo', 'Test-HMStreamTrustedOwner', 'Set-HMViewWhy', 'Get-HMStreamSddl', 'Get-HMViewAuthInfo', 'Get-HMDesktopTokenSids', 'Get-HMSdRisk', 'Test-HMDirUserWritable', 'New-HMLockedDir', 'Initialize-HMViewRoot', 'Test-HMViewSource', 'Read-HMViewBytes', 'Copy-HMViewLinks', 'Get-HMViewLinkNote', 'New-HMViewCopy', 'Remove-HMViewFolder', 'Clear-HMViewCopies', 'Get-HMTokenElevationType', 'Get-HMViewUserSid', 'Get-HMViewablePath'))))
    . ([scriptblock]::Create((Get-SoFnText $script:MainAst @('Get-HMCloseCandidates', 'Request-HMCloseWindows', 'Get-HMStillOpenCount', 'Get-HMCloseReport', 'Get-HMCloseLeftovers', 'Stop-HMCloseLeftovers', 'Get-HMLeftoverReport'))))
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

Describe 'Punkt 1: Ordner-Pruefungen (Besitzer, beschreibbar, Anlegen)' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
    }
    It 'Test-HMDirUserWritable: nur SYSTEM, Administratoren und freigegebenes Konto: nicht beschreibbar' {
        $d = Join-Path $script:Dir 'gesperrt'
        New-HMLockedDir $d @(, @($script:Me, 'FullControl'))
        Test-HMDirUserWritable $d @($script:Me) | Should -BeFalse
    }
    It 'Test-HMDirUserWritable: Benutzer mit Aendern-Recht oder Jeder mit Schreiben: beschreibbar; nur Lesen genuegt nicht' {
        foreach ($case in @(@('S-1-5-32-545', 'Modify', $true), @('S-1-1-0', 'WriteData', $true), @('S-1-5-32-545', 'ReadAndExecute', $false))) {
            $d = Join-Path $script:Dir ("t_" + ($case[0] -replace '\W', '_') + $case[1])
            New-HMLockedDir $d @(@($script:Me, 'FullControl'), @($case[0], $case[1]))
            Test-HMDirUserWritable $d @($script:Me) | Should -Be $case[2] -Because "$($case[0]) $($case[1])"
        }
    }
    It 'Test-HMTrustedOwner: eigene Datei ja, fremde Windows-Datei (Besitzer nicht SYSTEM/Administratoren/eigenes Konto) nein, fehlender Pfad nein' {
        $f = Join-Path $script:Dir 'eigen.txt'; [System.IO.File]::WriteAllText($f, 'x')
        Test-HMTrustedOwner $f | Should -BeTrue
        Test-HMTrustedOwner (Join-Path $script:Dir 'gibtsnicht.txt') | Should -BeFalse
        $w = Join-Path $env:SystemRoot 'System32\notepad.exe'
        $owner = (Get-Acl -LiteralPath $w).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        if (@('S-1-5-18', 'S-1-5-32-544', $script:Me) -contains $owner) { Set-ItResult -Skipped -Because 'Besitzer der Windows-Datei ist hier vertrauenswuerdig'; return }
        Test-HMTrustedOwner $w | Should -BeFalse
    }
    It 'Initialize-HMViewRoot streng: fehlender Ordner wird angelegt, vorhandener beschreibbarer, Verknuepfung oder falscher Besitzer: abgelehnt' {
        $par = Join-Path $script:Dir 'par'; New-HMLockedDir $par @(, @($script:Me, 'FullControl'))
        Initialize-HMViewRoot (Join-Path $par 'A') -Strict -FullControlSid @($script:Me) | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $par 'A') | Should -BeTrue
        Initialize-HMViewRoot (Join-Path $par 'A') -Strict -FullControlSid @($script:Me) -OwnerCheck { param($p) $false } | Should -BeFalse
        New-HMLockedDir (Join-Path $par 'B') @(@($script:Me, 'FullControl'), @('S-1-5-32-545', 'Modify'))
        Initialize-HMViewRoot (Join-Path $par 'B') -Strict -FullControlSid @($script:Me) | Should -BeFalse
        Initialize-HMViewRoot (Join-Path $par 'gibtsnicht') -Strict -NoCreate -FullControlSid @($script:Me) | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $par 'gibtsnicht') | Should -BeFalse
    }
}

Describe 'Punkt 1: Ansicht-Kopie New-HMViewCopy' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Src = Join-Path $script:Dir 'Bericht_Test.html'
        New-SoFile $script:Src '<html>Inhalt aeoeue</html>' @(, @('S-1-5-18', 'FullControl', 'Allow'))
        # Elternordner gesperrt (nur SYSTEM, Administratoren, Testkonto), darunter die Wurzel "Ansicht"
        $script:Par = Join-Path $script:Dir 'Par'
        New-HMLockedDir $script:Par @(, @($script:Me, 'FullControl'))
        $script:Ans = Join-Path $script:Par 'Ansicht'
    }
    It 'Kopie liegt unter dem Wurzelordner, hat Dateiname und Inhalt, Benutzer darf sie lesen, das Original bleibt gesperrt' {
        Test-HMFileReadableBy $script:Src $script:UserSid | Should -BeFalse
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $c | Should -Not -BeNullOrEmpty
        (Split-Path -Leaf $c) | Should -Be 'Bericht_Test.html'
        (Split-Path -Parent (Split-Path -Parent $c)) | Should -Be $script:Ans
        (Split-Path -Leaf (Split-Path -Parent $c)) | Should -Match '^[0-9a-f]{32}$'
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
    It 'Ordner entsteht mit fertigen Rechten (kein geerbter Eintrag fuer Benutzer), auch unter PowerShell 7' {
        $d = Join-Path $script:Par 'direkt'
        New-HMLockedDir $d @(, @($script:Me, 'FullControl'))
        $acl = Get-Acl -LiteralPath $d
        $acl.AreAccessRulesProtected | Should -BeTrue
        @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]) | Where-Object { $_.IsInherited }).Count | Should -Be 0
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
    It 'Streng (-RequireTrustedOwner): geschuetzte Kette mit vertrauenswuerdigem Besitzer erlaubt die Kopie' {
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -RequireTrustedOwner
        $c | Should -Not -BeNullOrEmpty
    }
    It 'Streng: Besitzerpruefung faellt durch (Pruefer eingespeist): keine Kopie, nichts geschrieben' {
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -RequireTrustedOwner -OwnerCheck { param($p) $false }
        $c | Should -Be ''
        @(Get-ChildItem -LiteralPath $script:Par -Recurse -Force | Where-Object { -not $_.PSIsContainer }).Count | Should -Be 0
    }
    It 'Streng: Ansicht fuer normale Benutzer beschreibbar: keine Kopie' {
        New-HMLockedDir $script:Ans @(@($script:Me, 'FullControl'), @('S-1-5-32-545', 'Modify'))
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -RequireTrustedOwner | Should -Be ''
        @(Get-ChildItem -LiteralPath $script:Ans -Force).Count | Should -Be 0
    }
    It 'Streng: Elternordner (HUMig) fuer normale Benutzer beschreibbar: keine Kopie' {
        $par2 = Join-Path $script:Dir 'Par2'
        New-HMLockedDir $par2 @(@($script:Me, 'FullControl'), @('S-1-5-32-545', 'Modify'))
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root (Join-Path $par2 'Ansicht') -FullControlSid @($script:Me) -RequireTrustedOwner | Should -Be ''
    }
    It 'Quelle: falsche Endung, Ordner, zu gross, Besitzer nicht vertrauenswuerdig: keine Kopie' {
        $txt = Join-Path $script:Dir 'x.txt'; [System.IO.File]::WriteAllText($txt, 'x')
        New-HMViewCopy -Path $txt -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        $dirHtml = Join-Path $script:Dir 'ordner.html'; [void](New-Item -ItemType Directory -Path $dirHtml)
        New-HMViewCopy -Path $dirHtml -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -MaxBytes 5 | Should -Be ''
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -OwnerCheck { param($p) $false } | Should -Be ''
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -MaxBytes 1000 | Should -Not -BeNullOrEmpty
    }
    It 'Quelle ueber eine Verknuepfung im Pfad (Junction auf einen Ordner): keine Kopie' {
        $real = Join-Path $script:Dir 'echt'; [void](New-Item -ItemType Directory -Path $real)
        New-SoFile (Join-Path $real 'Bericht.html') 'geheim' @()
        $link = Join-Path $script:Dir 'weg'
        [void](New-Item -ItemType Junction -Path $link -Target $real)
        try {
            Test-HMViewSource (Join-Path $real 'Bericht.html') | Should -BeTrue
            Test-HMViewSource (Join-Path $link 'Bericht.html') | Should -BeFalse
            New-HMViewCopy -Path (Join-Path $link 'Bericht.html') -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
            @(Get-ChildItem -LiteralPath $script:Par -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer }).Count | Should -Be 0
        } finally { [System.IO.Directory]::Delete($link, $false) }
    }
}

Describe 'Punkt 1: Aufraeumen Clear-HMViewCopies / Remove-HMViewFolder' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Par = Join-Path $script:Dir 'Par'
        New-HMLockedDir $script:Par @(, @($script:Me, 'FullControl'))
        $script:Ans = Join-Path $script:Par 'Ansicht'
        New-HMLockedDir $script:Ans @(, @($script:Me, 'FullControl'))
        function New-SoView([string]$Name = '', [int]$AgeDays = 3, [switch]$WithFile) {
            if (-not $Name) { $Name = [guid]::NewGuid().ToString('N') }
            $d = Join-Path $script:Ans $Name
            [void](New-Item -ItemType Directory -Path $d)
            if ($WithFile) { [System.IO.File]::WriteAllText((Join-Path $d 'Bericht.html'), 'x') }
            if ($AgeDays -gt 0) { [System.IO.Directory]::SetLastWriteTime($d, (Get-Date).AddDays(-$AgeDays)) }
            return $d
        }
    }
    It 'Alte Ansicht-Ordner mit eigenem Namen werden geloescht, junge bleiben' {
        $old = New-SoView -WithFile; $young = New-SoView -AgeDays 0 -WithFile
        Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1
        Test-Path -LiteralPath $old | Should -BeFalse
        Test-Path -LiteralPath $young | Should -BeTrue
    }
    It 'Ordner mit fremdem Namen werden nie angefasst, auch wenn alt' {
        $x = New-SoView -Name 'alt' -WithFile; $y = New-SoView -Name ('A' * 32) -WithFile; $z = New-SoView -Name (([guid]::NewGuid().ToString('N')).ToUpper()) -WithFile
        Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1
        foreach ($p in $x, $y, $z) { Test-Path -LiteralPath $p | Should -BeTrue }
    }
    It 'Ordner mit Unterordner oder Verknuepfung darin bleiben unberuehrt, das Ziel der Verknuepfung auch' {
        $out = Join-Path $script:Dir 'aussen'; [void](New-Item -ItemType Directory -Path $out)
        [System.IO.File]::WriteAllText((Join-Path $out 'wichtig.txt'), 'bleibt')
        $withSub = New-SoView -WithFile
        [void](New-Item -ItemType Directory -Path (Join-Path $withSub 'inner'))
        [System.IO.File]::WriteAllText((Join-Path $withSub 'inner\a.txt'), 'x')
        $withLink = New-SoView -WithFile
        [void](New-Item -ItemType Junction -Path (Join-Path $withLink 'link') -Target $out)
        [System.IO.Directory]::SetLastWriteTime($withSub, (Get-Date).AddDays(-3)); [System.IO.Directory]::SetLastWriteTime($withLink, (Get-Date).AddDays(-3))
        try {
            Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1
            Test-Path -LiteralPath (Join-Path $withSub 'inner\a.txt') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $withSub 'Bericht.html') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $withLink 'Bericht.html') | Should -BeTrue
            [System.IO.File]::ReadAllText((Join-Path $out 'wichtig.txt')) | Should -Be 'bleibt'
        } finally { [System.IO.Directory]::Delete((Join-Path $withLink 'link'), $false) }
    }
    It 'Eine Verknuepfung mit passendem Namen direkt unter Ansicht wird nicht angefasst (auch nicht entfernt), das Ziel bleibt' {
        $out = Join-Path $script:Dir 'aussen2'; [void](New-Item -ItemType Directory -Path $out)
        [System.IO.File]::WriteAllText((Join-Path $out 'wichtig.txt'), 'bleibt')
        $link = Join-Path $script:Ans ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Junction -Path $link -Target $out)
        try {
            [System.IO.Directory]::SetLastWriteTime($out, (Get-Date).AddDays(-3))
            Clear-HMViewCopies -Root $script:Ans -OlderThanDays 0
            Test-Path -LiteralPath $link | Should -BeTrue
            [System.IO.File]::ReadAllText((Join-Path $out 'wichtig.txt')) | Should -Be 'bleibt'
            Remove-HMViewFolder $link $script:Ans | Should -BeFalse
        } finally { [System.IO.Directory]::Delete($link, $false) }
    }
    It 'Besitzer nicht vertrauenswuerdig (Pruefer eingespeist): nichts wird geloescht' {
        $old = New-SoView -WithFile
        Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1 -OwnerCheck { param($p) $false }
        Test-Path -LiteralPath $old | Should -BeTrue
    }
    It 'Streng: Kette in Ordnung loescht, Ansicht fuer Benutzer beschreibbar loescht nichts' {
        $old = New-SoView -WithFile
        Clear-HMViewCopies -Root $script:Ans -OlderThanDays 1 -RequireTrustedOwner -FullControlSid @($script:Me)
        Test-Path -LiteralPath $old | Should -BeFalse
        $ans2 = Join-Path $script:Par 'Ansicht2'
        New-HMLockedDir $ans2 @(@($script:Me, 'FullControl'), @('S-1-5-32-545', 'Modify'))
        $d2 = Join-Path $ans2 ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $d2); [System.IO.Directory]::SetLastWriteTime($d2, (Get-Date).AddDays(-3))
        Clear-HMViewCopies -Root $ans2 -OlderThanDays 1 -RequireTrustedOwner -FullControlSid @($script:Me)
        Test-Path -LiteralPath $d2 | Should -BeTrue
    }
    It 'Sitzungs-Aufraeumen loescht nur die vermerkten Ordner mit eigenem Namen' {
        $mine = New-SoView -AgeDays 0 -WithFile; $other = New-SoView -AgeDays 0 -WithFile; $odd = New-SoView -Name 'meins' -AgeDays 0 -WithFile
        $script:HMViewCopies = New-Object System.Collections.Generic.List[string]
        $script:HMViewCopies.Add($mine); $script:HMViewCopies.Add($odd)
        Clear-HMViewCopies -Root $script:Ans
        Test-Path -LiteralPath $mine | Should -BeFalse
        Test-Path -LiteralPath $other | Should -BeTrue
        Test-Path -LiteralPath $odd | Should -BeTrue
        $script:HMViewCopies.Count | Should -Be 0
    }
    It 'Verknuepfung als Wurzel oder fehlende Wurzel: kein Fehler, nichts geloescht' {
        $out = Join-Path $script:Dir 'aussen3'; [void](New-Item -ItemType Directory -Path $out)
        $inner = Join-Path $out ([guid]::NewGuid().ToString('N')); [void](New-Item -ItemType Directory -Path $inner)
        [System.IO.File]::WriteAllText((Join-Path $inner 'Bericht.html'), 'bleibt')
        [System.IO.Directory]::SetLastWriteTime($inner, (Get-Date).AddDays(-3))
        $link = Join-Path $script:Dir 'wurzel-link'
        [void](New-Item -ItemType Junction -Path $link -Target $out)
        try {
            { Clear-HMViewCopies -Root $link -OlderThanDays 0 } | Should -Not -Throw
            { Clear-HMViewCopies -Root (Join-Path $script:Dir 'gibtsnicht') -OlderThanDays 0 } | Should -Not -Throw
            Test-Path -LiteralPath (Join-Path $inner 'Bericht.html') | Should -BeTrue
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
    It 'Kopie nicht moeglich: wie bisher das Original, mit ehrlicher Meldung' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { '' }
        Get-HMViewablePath $script:ViewSrc $script:UserSid | Should -Be $script:ViewSrc
        $script:Con.Count | Should -Be 1
        $script:Con[0] | Should -Match 'sichere Kopie zur Ansicht war nicht moeglich'
        $script:HMViewCopies.Count | Should -Be 0
    }
    It 'Alte Reste werden erst nach erfolgreicher Kopie aufgeraeumt, nie vorher' {
        Mock Test-HMFileReadableBy { $false }
        Mock Clear-HMViewCopies { }
        $script:HMViewSwept = $false
        Mock New-HMViewCopy { '' }
        [void](Get-HMViewablePath $script:ViewSrc $script:UserSid)
        Should -Invoke Clear-HMViewCopies -Times 0
        Mock New-HMViewCopy { Join-Path $script:ViewTmp 'sub2\Backups.html' }
        [void](Get-HMViewablePath $script:ViewSrc $script:UserSid)
        Should -Invoke Clear-HMViewCopies -Times 1 -ParameterFilter { $OlderThanDays -eq 1 }
    }
    It 'Get-HMViewUserSid: Desktop-SID unveraendert; eigene SID nur bei Token Full (geteilt, angehoben)' {
        Get-HMViewUserSid $script:UserSid 1 | Should -Be $script:UserSid
        Get-HMViewUserSid '' 2 | Should -Be $script:Me
        Get-HMViewUserSid '' 1 | Should -Be ''
        Get-HMViewUserSid '' 3 | Should -Be ''
        Get-HMViewUserSid '' 0 | Should -Be ''
    }
    It 'Volles Token ohne Aufteilung (Default) oder nicht angehoben (Limited): keine Pruefung, keine Kopie, Original' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { 'sollte-nicht-kommen' }
        foreach ($et in 1, 3, 0) { Get-HMViewablePath $script:ViewSrc '' $et | Should -Be $script:ViewSrc }
        Should -Invoke Test-HMFileReadableBy -Times 0
        Should -Invoke New-HMViewCopy -Times 0
        $script:Con.Count | Should -Be 0
    }
    It 'Angehobenes geteiltes Token (Full) ohne fremde Desktop-SID: Regel gilt fuer das eigene Konto' {
        Mock Test-HMFileReadableBy { $true }
        Get-HMViewablePath $script:ViewSrc '' 2 | Should -Be $script:ViewSrc
        Should -Invoke Test-HMFileReadableBy -Times 1 -ParameterFilter { $Sid -eq $script:Me }
    }
    It 'Get-HMTokenElevationType liefert 0 bis 3' {
        Get-HMTokenElevationType | Should -BeIn @(0, 1, 2, 3)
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
        (Get-HMCloseReport 0 0)[0] | Should -Be 'Kein Programm mit Fenster gefunden'
        (Get-HMCloseReport 0 0 3)[0] | Should -Be '3 Programme mit Fenster gefunden, aber keines hat die Aufforderung zum Schliessen angenommen'
        (Get-HMCloseReport 0 0 1)[0] | Should -Be '1 Programm mit Fenster gefunden, es hat die Aufforderung zum Schliessen aber nicht angenommen'
        (Get-HMCloseReport 2 0 5)[0] | Should -Be '2 Programme zum Schliessen aufgefordert: alle Fenster sind zu'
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
        $blk | Should -Match 'kein Fenster hatten, bleiben offen'
        $blk | Should -Match 'ohne Fenster weiter \(z\.B\. Edge im Hintergrund\), wird es nach etwa 10 Sekunden beendet'
        $blk | Should -Match 'DispatcherTimer'
        $blk | Should -Not -Match 'Start-Sleep'
        # Reste erst in der zweiten Stufe (3 s melden, weitere 7 s spaeter beenden), nur fuer die Namen der gebetenen Programme
        $blk | Should -Match 'FromSeconds\(3\)'
        $blk | Should -Match 'FromSeconds\(7\)'
        $blk | Should -Match 'Stop-HMCloseLeftovers @\(Get-HMCloseLeftovers \$script:CloseAsked\)'
        # Stufe 0 setzt zuerst die Wartezeit und kehrt immer zurueck: ein Fehler beim Melden fuehrt nie zum Beenden nach 3 s
        $blk | Should -Match '(?s)CloseStage = 1.{0,200}try \{ \$src\.Interval = \[TimeSpan\]::FromSeconds\(7\) \} catch \{ \}.{0,300}catch \{ \}\s+return\s+\}\s+\$src\.Stop\(\)'
        $blk | Should -Match 'nie Office und Kennwortverwaltungen'
        # Knopf bis zur Meldung gesperrt, danach (auch bei Fehler) wieder frei; Fund ohne angenommene Aufforderung hat eigenen Satz
        $blk | Should -Match 'BtnCloseApps\.IsEnabled = \$false'
        $blk | Should -Match 'finally \{ try \{ \$script:BtnCloseApps\.IsEnabled = \$true'
        $blk | Should -Match 'Get-HMCloseReport 0 0 \$cand\.Count'
    }
    Context 'Reste ohne Fenster' {
        BeforeAll {
            $t = [System.IO.File]::ReadAllText((Join-Path $script:Root 'HUMig.ps1'))
            $script:HMCloseKeepRx = [regex]::Match($t, "(?m)^\`$script:HMCloseKeepRx = '([^']+)'").Groups[1].Value
            function New-SoRest([int]$Id, [string]$Name, [int]$Sess, [int]$Wnd) { [pscustomobject]@{ Id = $Id; ProcessName = $Name; SessionId = $Sess; MainWindowHandle = [IntPtr]$Wnd } }
        }
        It 'Ausnahmeliste ist geladen und schuetzt PowerShell, Explorer und Windows-eigene Fensterwirte' {
            $script:HMCloseKeepRx | Should -Not -BeNullOrEmpty
            foreach ($n in 'powershell', 'pwsh', 'explorer', 'ApplicationFrameHost', 'TextInputHost', 'conhost', 'WindowsTerminal', 'cmd', 'rundll32', 'dllhost', 'msedgewebview2', 'OUTLOOK', 'outlook', 'WINWORD', 'EXCEL', 'KeePassXC', 'Enpass') { $n | Should -Match $script:HMCloseKeepRx }
            foreach ($n in 'msedge', 'chrome', 'firefox', 'slack', 'explorerX', 'cmdx') { $n | Should -Not -Match $script:HMCloseKeepRx }
        }
        It 'Reste: nur der gebetene Prozess selbst (Nummer und Name), eigene Sitzung, kein Prozess des Namens mit Fenster' {
            Mock Get-Process {
                if ($Id) { return (New-SoRest $PID 'powershell' 1 5) }
                @((New-SoRest 31 'msedge' 1 0), (New-SoRest 32 'msedge' 1 0), (New-SoRest 33 'chrome' 1 0), (New-SoRest 34 'chrome' 1 77), (New-SoRest 35 'slack' 2 0),
                  (New-SoRest 36 'PowerToys' 1 0), (New-SoRest 37 'ApplicationFrameHost' 1 0), (New-SoRest 38 'OUTLOOK' 1 0), (New-SoRest 39 'cmd' 1 0),
                  (New-SoRest 40 'anderes' 1 0), (New-SoRest $PID 'msedge' 1 0))
            }
            function New-SoAsk([int]$Id, [string]$Name) { [pscustomobject]@{ Id = $Id; Name = $Name } }
            # 31: gebeten, laeuft ohne Fenster weiter -> Rest. 32: gleichnamig, aber nicht gebeten -> bleibt
            @(Get-HMCloseLeftovers @((New-SoAsk 31 'msedge')) | ForEach-Object { $_.Id }) | Should -Be @(31)
            # chrome: ein Prozess des Namens zeigt noch ein Fenster -> nichts
            @(Get-HMCloseLeftovers @((New-SoAsk 33 'chrome'))).Count | Should -Be 0
            # andere Sitzung, Ausnahmeliste (Fensterwirt, Outlook, cmd), eigener Prozess, schon beendet (99)
            @(Get-HMCloseLeftovers @((New-SoAsk 35 'slack'), (New-SoAsk 37 'ApplicationFrameHost'), (New-SoAsk 38 'OUTLOOK'), (New-SoAsk 39 'cmd'), (New-SoAsk $PID 'msedge'), (New-SoAsk 99 'weg'))).Count | Should -Be 0
            # Nummer inzwischen von einem anderen Programm belegt -> nichts
            @(Get-HMCloseLeftovers @((New-SoAsk 40 'notepad'))).Count | Should -Be 0
            @(Get-HMCloseLeftovers @()).Count | Should -Be 0
        }
        It 'Beenden: Erfolg, von selbst beendet und gescheitert werden getrennt gemeldet' {
            Mock Stop-Process { if ($Id -eq 42) { throw 'Zugriff verweigert' }; if ($Id -eq 43) { throw 'Prozess nicht gefunden' } }
            Mock Get-Process { if ($Id -eq 42) { New-SoRest 42 'b' 1 0 } }
            $r = Stop-HMCloseLeftovers @((New-SoRest 41 'a' 1 0), (New-SoRest 42 'b' 1 0), (New-SoRest 43 'c' 1 0), (New-SoRest 44 'a' 1 0))
            @($r.Killed) | Should -Be @('a', 'c')
            @($r.Failed) | Should -Be @('b')
            Should -Invoke Stop-Process -Times 4 -Exactly
            $n = Stop-HMCloseLeftovers @()
            @($n.Killed).Count | Should -Be 0; @($n.Failed).Count | Should -Be 0
        }
        It 'Beenden: scheitert ein Prozess eines Namens, zaehlt der Name nur als gescheitert' {
            Mock Stop-Process { if ($Id -eq 52) { throw 'Zugriff verweigert' } }
            Mock Get-Process { if ($Id -eq 52) { New-SoRest 52 'a' 1 0 } }
            $r = Stop-HMCloseLeftovers @((New-SoRest 51 'a' 1 0), (New-SoRest 52 'a' 1 0))
            @($r.Killed).Count | Should -Be 0
            @($r.Failed) | Should -Be @('a')
        }
        It 'Meldungen als Satz gelesen (keine, eins, mehrere, gescheitert)' {
            @(Get-HMLeftoverReport @() @()).Count | Should -Be 0
            $a = @(Get-HMLeftoverReport @('msedge') @())
            $a.Count | Should -Be 1
            $a[0].Text | Should -Be '1 Programm lief ohne Fenster weiter und wurde beendet: msedge'
            $a[0].Level | Should -Be 'Info'
            $b = @(Get-HMLeftoverReport @('msedge', 'slack') @('x'))
            $b.Count | Should -Be 2
            $b[0].Text | Should -Be '2 Programme liefen ohne Fenster weiter und wurden beendet: msedge, slack'
            $b[1].Text | Should -Be '1 Programm laeuft ohne Fenster weiter und liess sich nicht beenden: x'
            $b[1].Level | Should -Be 'Warning'
            (@(Get-HMLeftoverReport @() @('x', 'y'))[0]).Text | Should -Be '2 Programme laufen ohne Fenster weiter und liessen sich nicht beenden: x, y'
        }
    }
}

Describe 'Reiterleiste: aktiver Reiter mit gruenem Rand und Schein' {
    It 'Stil TabItem: Rand an jedem Reiter, gewaehlter Reiter gruen mit Schein, gleiche Groesse wie zuvor' {
        [xml]$x = Get-Content -LiteralPath (Join-Path $script:Root 'XAML\MainWindow.xaml') -Raw -Encoding UTF8
        $ns = New-Object System.Xml.XmlNamespaceManager $x.NameTable
        $ns.AddNamespace('p', 'http://schemas.microsoft.com/winfx/2006/xaml/presentation'); $ns.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
        $st = @($x.SelectNodes("//p:Style[@TargetType='TabItem' and not(@x:Key)]", $ns))
        $st.Count | Should -Be 1
        $bd = $st[0].SelectSingleNode(".//p:Border[@x:Name='Bd']", $ns)
        $bd.BorderThickness | Should -Be '1,1,1,0'
        $bd.Padding | Should -Be '15,1,15,2'   # 16,2 ohne Rand = 15,1 mit Rand oben und seitlich
        $tr = $st[0].SelectSingleNode(".//p:Trigger[@Property='IsSelected']", $ns)
        @($tr.SelectNodes("p:Setter[@TargetName='Bd' and @Property='BorderBrush' and @Value='{StaticResource CatGreen}']", $ns)).Count | Should -Be 1
        $fx = $tr.SelectSingleNode("p:Setter[@Property='Effect']//p:DropShadowEffect", $ns)
        $fx | Should -Not -BeNullOrEmpty
        $fx.ShadowDepth | Should -Be '0'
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

Describe 'Ansichtskopie: Quelle am geoeffneten Handle pruefen' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Src = Join-Path $script:Dir 'Bericht_H.html'
        New-SoFile $script:Src '<html>h</html>' @(, @('S-1-5-18', 'FullControl', 'Allow'))
        $script:Par = Join-Path $script:Dir 'Par'
        New-HMLockedDir $script:Par @(, @($script:Me, 'FullControl'))
        $script:Ans = Join-Path $script:Par 'Ansicht'
    }
    It 'Get-HMHandleInfo liefert Attribute, genau 1 Link und den endgueltigen Pfad der geoeffneten Datei' {
        $s = [System.IO.File]::Open($script:Src, 'Open', 'Read', 'Read')
        try {
            $i = Get-HMHandleInfo $s
            $i | Should -Not -BeNullOrEmpty
            $i.Links | Should -Be 1
            ($i.Attr -band [int][System.IO.FileAttributes]::Directory) | Should -Be 0
            [System.IO.Path]::GetFileName($i.Final) | Should -Be 'Bericht_H.html'
            Test-HMStreamTrustedOwner $s | Should -BeTrue
            Test-HMViewSource $script:Src $null 52428800 $s | Should -BeTrue
            Test-HMViewSource $script:Src $null 5 $s | Should -BeFalse
            Test-HMViewSource $script:Src { param($p) $false } 52428800 $s | Should -BeFalse
        } finally { $s.Dispose() }
    }
    It 'Normalfall kopiert weiter' {
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Not -BeNullOrEmpty
    }
    It 'Handle zeigt auf eine andere Datei als der Pfad (Austausch nach dem Oeffnen): keine Quelle' {
        $other = Join-Path $script:Dir 'andere.html'; [System.IO.File]::WriteAllText($other, 'x')
        $s = [System.IO.File]::Open($other, 'Open', 'Read', 'Read')
        try { Test-HMViewSource $script:Src $null 52428800 $s | Should -BeFalse } finally { $s.Dispose() }
    }
    It 'Hardlink-Quelle (zweiter Name) ergibt keine Kopie' {
        $hl = Join-Path $script:Dir 'Bericht_Link.html'
        try { [void](New-Item -ItemType HardLink -Path $hl -Target $script:Src -ErrorAction Stop) } catch { Set-ItResult -Skipped -Because 'Hardlink hier nicht anlegbar'; return }
        New-HMViewCopy -Path $hl -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        @(Get-ChildItem -LiteralPath $script:Par -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer }).Count | Should -Be 0
    }
    It 'Quelle ueber Junction im Pfad bleibt abgelehnt (endgueltiger Pfad stimmt nicht)' {
        $real = Join-Path $script:Dir 'echt2'; [void](New-Item -ItemType Directory -Path $real)
        New-SoFile (Join-Path $real 'B.html') 'x' @()
        $link = Join-Path $script:Dir 'weg2'
        [void](New-Item -ItemType Junction -Path $link -Target $real)
        try {
            $s = [System.IO.File]::Open((Join-Path $link 'B.html'), 'Open', 'Read', 'Read')
            try { Test-HMViewSource (Join-Path $link 'B.html') $null 52428800 $s | Should -BeFalse } finally { $s.Dispose() }
        } finally { [System.IO.Directory]::Delete($link, $false) }
    }
}
Describe 'Ansichtskopie: Quelle nach Schutz der Datei pruefen (Get-HMSdRisk) und Gruende sichtbar' {
    BeforeAll {
        $script:Fremd = 'S-1-5-21-1111111111-2222222222-3333333333-1001'     # Konto des PCs, auf dem das Backup entstand
        $script:FremdB = 'S-1-5-21-1111111111-2222222222-3333333333-1002'
        $script:LocAuth = 'S-1-5-21-2000000001-2000000002-2000000003'        # Autoritaet dieses (Test-)PCs
        $script:Desk = 'S-1-5-21-2000000001-2000000002-2000000003-1002'      # Desktop-Benutzer
        $script:Own = 'S-1-5-21-2000000001-2000000002-2000000003-1003'       # eigenes Konto
        function New-SoSddl([string]$Owner, [string[]]$Aces) { "O:${Owner}G:SYD:PAI" + (($Aces | ForEach-Object { "($_)" }) -join '') }
        function Get-SoRisk([string]$Sddl, [bool]$Dom = $false, [string[]]$Auth = @($script:LocAuth)) { Get-HMSdRisk $Sddl $script:Desk $script:Own $Auth $Dom }
    }
    It 'Backup von einem anderen PC: Besitzer und Eintraege fremder Konten (nicht aufloesbar), Rest nur SYSTEM und Administratoren: geschuetzt' {
        $s = New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;FA;;;$($script:Fremd)", "A;;0x1301bf;;;$($script:FremdB)")
        Get-SoRisk $s | Should -Be ''
    }
    It 'Dasselbe auf einem Domaenen-PC (oder ohne bekannte Kennungen): Risiko, weil fremde Kennungen dort Domaenenkonten sein koennen' {
        $s = New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;FA;;;$($script:Fremd)")
        Get-SoRisk $s $true | Should -Match "darf von $($script:Fremd) geaendert werden"
        Get-SoRisk $s $false @() | Should -Match 'geaendert werden'
    }
    It 'Eintrag mit Schreibrecht fuer ein Konto dieses PCs (gleiche Autoritaet), auch Gruppe S-1-5-21 mit anderem Rid: Risiko' {
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;0x1301bf;;;$($script:LocAuth)-1010")) | Should -Match 'geaendert werden'
    }
    It 'Schreibrecht fuer Benutzer, Authentifizierte Benutzer, Jeder, INTERAKTIV, Hauptbenutzer oder Desktop-Benutzer: Risiko; nur Lesen: kein Risiko' {
        foreach ($sid in 'S-1-5-32-545', 'S-1-5-11', 'S-1-1-0', 'S-1-5-4', 'S-1-5-32-547', $script:Desk) {
            Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;0x1301bf;;;$sid")) | Should -Match "darf von $([regex]::Escape($sid))" -Because $sid
            Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;0x1200a9;;;$sid")) | Should -Be '' -Because "lesen $sid"
        }
    }
    It 'Mit den Kennungen aus dem Token des Desktop-Benutzers zaehlt nur, was ihm oder seiner Gruppe gehoert - auch auf einem Domaenen-PC' {
        $dom = 'S-1-5-21-4000000001-4000000002-4000000003'      # Domaene
        $tok = @($script:Desk, "$dom-513", "$dom-2001", 'S-1-1-0', 'S-1-5-32-545', 'S-1-5-11')
        function Get-SoTokRisk([string]$Sddl) { Get-HMSdRisk $Sddl $script:Desk $script:Own @() $true $tok }
        # Backup von einem anderen PC, Konten des Quell-PCs mit Vollzugriff: auf dem Domaenen-PC jetzt geschuetzt
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;FA;;;$($script:Fremd)", "A;;0x1301bf;;;$($script:FremdB)")) | Should -Be ''
        # Domaenenkonto und Domaenengruppe, zu denen der Benutzer NICHT gehoert, und ein anderes lokales Konto: geschuetzt
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;FA;;;$dom-1500", "A;;FA;;;$dom-2002", "A;;FA;;;$($script:LocAuth)-1010")) | Should -Be ''
        # Gruppe aus seinem Token (Domaenen-Benutzer, eigene Gruppe): Risiko
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;0x1301bf;;;$dom-513")) | Should -Match "darf von $dom-513 \(Gruppe des Desktop-Benutzers\) geaendert werden"
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;0x2;;;$dom-2001")) | Should -Match 'Gruppe des Desktop-Benutzers'
        # er selbst, Jeder, Benutzer, Authentifizierte Benutzer und unbekannte andere Kennungen bleiben Risiko; nur Lesen bleibt erlaubt
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;FA;;;$($script:Desk)")) | Should -Match 'Desktop-Benutzer'
        foreach ($sid in 'S-1-1-0', 'S-1-5-32-545', 'S-1-5-11', 'S-1-5-4', 'S-1-12-1-1-2-3-4', 'S-1-15-2-1') {
            Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;0x1301bf;;;$sid")) | Should -Match 'geaendert werden' -Because $sid
        }
        Get-SoTokRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;0x1200a9;;;$dom-513")) | Should -Be ''
        Get-SoTokRisk (New-SoSddl $script:Desk @('A;;FA;;;SY')) | Should -Match 'Besitzer ist der Desktop-Benutzer'
        Get-SoTokRisk (New-SoSddl "$dom-2001" @('A;;FA;;;SY')) | Should -Match 'Besitzer ist eine Gruppe des Desktop-Benutzers'
        Get-SoTokRisk (New-SoSddl "$dom-2002" @('A;;FA;;;SY')) | Should -Be ''
        # ohne Token (leer oder nur leere Eintraege): alte vorsichtige Regel
        Get-HMSdRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;FA;;;$($script:Fremd)")) $script:Desk $script:Own @() $true @() | Should -Match 'geaendert werden'
        Get-HMSdRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;FA;;;$($script:Fremd)")) $script:Desk $script:Own @() $true @('') | Should -Match 'geaendert werden'
    }
    It 'Kennungen des Desktop-Benutzers kommen aus dem Token eines Explorers dieser Sitzung, das ihm gehoert; sonst leer' {
        $sess = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        Mock Get-CimInstance { @([pscustomobject]@{ ProcessId = 11; SessionId = $sess + 1 }, [pscustomobject]@{ ProcessId = 22; SessionId = $sess }, [pscustomobject]@{ ProcessId = 33; SessionId = $sess }) }
        $rd = { param($ProcId) switch ([int]$ProcId) { 11 { @('S-1-5-21-9-9-9-1002', 'S-1-1-0') } 22 { @('S-1-5-21-9-9-9-1001', 'S-1-1-0') } 33 { @('S-1-5-21-9-9-9-1002', 'S-1-5-21-8-8-8-513', 'S-1-1-0') } } }
        (@(Get-HMDesktopTokenSids 'S-1-5-21-9-9-9-1002' $rd) -join '|') | Should -Be 'S-1-5-21-9-9-9-1002|S-1-5-21-8-8-8-513|S-1-1-0'
        @(Get-HMDesktopTokenSids 'S-1-5-21-9-9-9-1003' $rd).Count | Should -Be 0 -Because 'kein Explorer dieses Benutzers'
        @(Get-HMDesktopTokenSids 'S-1-5-21-9-9-9-1002' { param($ProcId) throw 'kein Zugriff' }).Count | Should -Be 0
        @(Get-HMDesktopTokenSids 'S-1-5-21-9-9-9-1002' { param($ProcId) @('S-1-5-21-9-9-9-1002') }).Count | Should -Be 0 -Because 'Token ohne Gruppen gilt als nicht gelesen'
        @(Get-HMDesktopTokenSids '' $rd).Count | Should -Be 0
        ([bool]($script:HMViewTokSids -and $script:HMViewTokSids.ContainsKey('S-1-5-21-9-9-9-1002'))) | Should -BeFalse -Because 'Aufrufe mit -Reader (Tests) merken nichts'
        # Gruppen, die im Token nur noch "deny only" sind, muessen mitgelesen werden (sonst liesse sich eine Gruppe verstecken)
        (Get-SoFnText $script:CommonAst @('Get-HMDesktopTokenSids')) | Should -Match 'denyonly'
        (Get-SoFnText $script:CommonAst @('Test-HMViewSource')) | Should -Match 'Get-HMDesktopTokenSids \$Sid'
        Mock Get-CimInstance { throw 'WMI haengt' }
        @(Get-HMDesktopTokenSids 'S-1-5-21-9-9-9-1002' $rd).Count | Should -Be 0
    }
    It 'Objekt-Eintrag (OA) mit Schreibrecht zaehlt wie ein normaler Eintrag: Risiko fuer Jeder, kein Risiko fuer SYSTEM oder nur Lesen' {
        $g = '00000000-0000-0000-0000-00000000abcd'
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "OA;;FA;;$g;WD")) | Should -Match 'darf von S-1-1-0 geaendert werden'
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "OA;;FA;$g;;WD")) | Should -Match 'darf von S-1-1-0 geaendert werden'
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "OA;;FA;;$g;SY")) | Should -Be ''
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "OA;;0x1200a9;;$g;WD")) | Should -Be ''
    }
    It 'Die Abfrage nach Domaene und lokalen Konten hat eine Zeitgrenze (haengt das Fenster nicht auf)' {
        $t = Get-SoFnText $script:CommonAst @('Get-HMViewAuthInfo')
        ([regex]::Matches($t, 'Get-CimInstance')).Count | Should -Be 2
        ([regex]::Matches($t, 'Get-CimInstance[^\r\n|)]*-OperationTimeoutSec \d+')).Count | Should -Be 2
        (Get-SoFnText $script:CommonAst @('Get-HMDesktopTokenSids')) | Should -Match 'Get-CimInstance[^\r\n|)]*-OperationTimeoutSec \d+'
    }
    It 'Jedes der Schreibrechte einzeln zaehlt: Schreiben, Anhaengen, Loeschen, Rechte aendern, Besitz, GENERIC_WRITE, GENERIC_ALL' {
        foreach ($m in '0x2', '0x4', '0x10', '0x40', '0x100', '0x10000', '0x40000', '0x80000', '0x40000000', '0x10000000') {
            Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', "A;;${m};;;BU")) | Should -Match 'S-1-5-32-545' -Because $m
        }
    }
    It 'SYSTEM, Administratoren, TrustedInstaller und das eigene Konto duerfen schreiben' {
        $ti = 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA', "A;;FA;;;$ti", "A;;FA;;;$($script:Own)")) | Should -Be ''
    }
    It 'Nur vererbender Eintrag (InheritOnly) und Deny-Eintraege zaehlen nicht' {
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;OICIIO;FA;;;BU', 'D;;FA;;;WD')) | Should -Be ''
    }
    It 'Keine DACL, kaputter Text: kein Schutz erkennbar (Grund steht da)' {
        Get-SoRisk "O:$($script:Fremd)G:SY" | Should -Match 'keine DACL'
        Get-SoRisk 'das ist kein SDDL' | Should -Match 'keine DACL|nicht lesbar'
        Get-SoRisk "O:SYG:SYD:PAI(A;;FA;;;SY)(Z;;FA;;;SY)" | Should -Match 'nicht lesbar'
        Get-SoRisk '' | Should -Match 'keine DACL|nicht lesbar'
    }
    It 'Besitzer: ein fremder Besitzer ist keine Bedingung, der Desktop-Benutzer als Besitzer schon' {
        Get-SoRisk (New-SoSddl $script:Fremd @('A;;FA;;;SY', 'A;;FA;;;BA')) | Should -Be ''
        Get-SoRisk (New-SoSddl 'BA' @('A;;FA;;;SY', 'A;;FA;;;BA')) | Should -Be ''
        Get-SoRisk (New-SoSddl $script:Desk @('A;;FA;;;SY', 'A;;FA;;;BA')) | Should -Match 'Besitzer ist der Desktop-Benutzer'
    }
}
Describe 'Ansichtskopie: Gruende der Ablehnung stehen in HMViewWhy und in der Meldung' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Src = Join-Path $script:Dir 'Bericht_G.html'
        New-SoFile $script:Src '<html>g</html>' @(, @('S-1-5-18', 'FullControl', 'Allow'))
        $script:Par = Join-Path $script:Dir 'Par'
        New-HMLockedDir $script:Par @(, @($script:Me, 'FullControl'))
        $script:Ans = Join-Path $script:Par 'Ansicht'
        $script:HMViewAuthInfo = [pscustomobject]@{ DomainJoined = $false; Authorities = @('S-1-5-21-2000000001-2000000002-2000000003') }
        $script:SddlFremd = "O:S-1-5-21-1111111111-2222222222-3333333333-1001G:SYD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;S-1-5-21-1111111111-2222222222-3333333333-1001)"
        $script:SddlUsers = "O:S-1-5-21-1111111111-2222222222-3333333333-1001G:SYD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1301bf;;;BU)"
        $script:Con = New-Object System.Collections.Generic.List[string]
        $script:HMViewSwept = $true; $script:HMViewCopies = New-Object System.Collections.Generic.List[string]
    }
    AfterEach { $script:HMViewAuthInfo = $null }
    It 'Quelle mit Besitzer und Eintraegen eines fremden PCs (am geoeffneten Handle ausgewertet): Kopie entsteht' {
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) $script:SddlFremd }
        $c | Should -Not -BeNullOrEmpty
        $script:HMViewWhy | Should -Be ''
        [System.IO.File]::ReadAllText($c) | Should -Be '<html>g</html>'
    }
    It 'Quelle fuer Benutzer beschreibbar: keine Kopie, Grund nennt SID' {
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) $script:SddlUsers } | Should -Be ''
        $script:HMViewWhy | Should -Match '^Quelle: darf von S-1-5-32-545 geaendert werden'
        @(Get-ChildItem -LiteralPath $script:Par -Recurse -Force | Where-Object { -not $_.PSIsContainer }).Count | Should -Be 0
    }
    It 'Quelle gehoert dem Desktop-Benutzer: keine Kopie' {
        $s = "O:$($script:UserSid)G:SYD:PAI(A;;FA;;;SY)(A;;FA;;;BA)"
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) $s } | Should -Be ''
        $script:HMViewWhy | Should -Match 'Besitzer ist der Desktop-Benutzer'
    }
    It 'Keine DACL oder nicht lesbare Rechte: keine Kopie' {
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) 'O:SYG:SY' } | Should -Be ''
        $script:HMViewWhy | Should -Match 'keine DACL'
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) throw 'kein Zugriff' } | Should -Be ''
        $script:HMViewWhy | Should -Match 'Pruefung nicht moeglich \(.*kein Zugriff'
    }
    It 'Echte Rechte vom Handle: Datei nur fuer SYSTEM und das eigene Konto: Kopie' {
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Not -BeNullOrEmpty
    }
    It 'Echte Rechte vom Handle: Datei mit Aendern-Recht fuer Benutzer: keine Kopie' {
        $u = Join-Path $script:Dir 'U.html'
        New-SoFile $u 'x' @(, @('S-1-5-32-545', 'Modify', 'Allow'))
        New-HMViewCopy -Path $u -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
        $script:HMViewWhy | Should -Match 'S-1-5-32-545'
    }
    It 'Gruende: Endung, Hardlinks, Handle-Pfad, Groesse, Eingespeister Besitzer' {
        $t = Join-Path $script:Dir 'x.txt'; [System.IO.File]::WriteAllText($t, 'x')
        [void](Test-HMViewSource $t); $script:HMViewWhy | Should -Match 'Endung'
        $s = [System.IO.File]::Open($script:Src, 'Open', 'Read', 'ReadWrite')
        try {
            [void](Test-HMViewSource $script:Src $null 5 $s); $script:HMViewWhy | Should -Match 'groesser als 5'
            [void](Test-HMViewSource $script:Src { param($p) $false } 52428800 $s); $script:HMViewWhy | Should -Match 'Besitzer nicht vertrauenswuerdig'
        } finally { $s.Dispose() }
        $other = Join-Path $script:Dir 'andere.html'; [System.IO.File]::WriteAllText($other, 'x')
        $s = [System.IO.File]::Open($other, 'Open', 'Read', 'ReadWrite')
        try { [void](Test-HMViewSource $script:Src $null 52428800 $s); $script:HMViewWhy | Should -Match 'Pfad des Handles weicht ab \(.*andere\.html' } finally { $s.Dispose() }
        $hl = Join-Path $script:Dir 'Link.html'
        $made = $false
        try { [void](New-Item -ItemType HardLink -Path $hl -Target $script:Src -ErrorAction Stop); $made = $true } catch { $made = $false }
        if ($made) {
            New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
            $script:HMViewWhy | Should -Match 'mehrere Hardlinks \(2\)'
        }
    }
    It 'Ansichtsordner: Verknuepfung, fuer Benutzer beschreibbar, Ordner nicht anlegbar - je mit Grund' {
        New-HMLockedDir $script:Ans @(@($script:Me, 'FullControl'), @('S-1-5-32-545', 'Modify'))
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -RequireTrustedOwner | Should -Be ''
        $script:HMViewWhy | Should -Match 'Ansichtsordner: .*fuer Benutzer beschreibbar'
        $real = Join-Path $script:Dir 'echt'; [void](New-Item -ItemType Directory -Path $real)
        $link = Join-Path $script:Par 'weg'
        [void](New-Item -ItemType Junction -Path $link -Target $real)
        try {
            New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $link -FullControlSid @($script:Me) | Should -Be ''
            $script:HMViewWhy | Should -Match 'ist eine Verknuepfung'
        } finally { [System.IO.Directory]::Delete($link, $false) }
        $blocker = Join-Path $script:Dir 'datei'; [System.IO.File]::WriteAllText($blocker, 'x')
        New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root (Join-Path $blocker 'Ansicht') -FullControlSid @($script:Me) | Should -Be ''
        $script:HMViewWhy | Should -Match 'Ordner anlegen'
    }
    It 'Noch offener Schreiber (Mitschreiben erlaubt): Kopie; Schreiber mit Sperre: kein Absturz, Grund steht da' {
        $w = [System.IO.File]::Open($script:Src, 'Open', 'Write', 'Read')
        try { New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Not -BeNullOrEmpty } finally { $w.Dispose() }
        $w = [System.IO.File]::Open($script:Src, 'Open', 'Write', 'None')
        try {
            New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) | Should -Be ''
            $script:HMViewWhy | Should -Match '^Quelle oeffnen: '
        } finally { $w.Dispose() }
    }
    It 'Meldung zeigt den Grund in Klammern vor dem Satzende; ohne Grund wie bisher' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { $script:HMViewWhy = 'Quelle: Test-Grund'; '' }
        Get-HMViewablePath $script:Src $script:UserSid | Should -Be $script:Src
        $script:Con.Count | Should -Be 1
        $script:Con[0] | Should -Match 'war nicht moeglich \(Quelle: Test-Grund\) - die Datei wird wie bisher geoeffnet\.$'
        $script:Con.Clear()
        Mock New-HMViewCopy { '' }
        Get-HMViewablePath $script:Src $script:UserSid | Should -Be $script:Src
        $script:Con[0] | Should -Match 'war nicht moeglich - die Datei wird wie bisher geoeffnet\.$'
    }
    It 'Unerwarteter Fehler in Get-HMViewablePath: Meldung mit Fehlertext, Original wird geoeffnet' {
        Mock Test-HMFileReadableBy { $false }
        Mock New-HMViewCopy { throw 'kaputt' }
        Get-HMViewablePath $script:Src $script:UserSid | Should -Be $script:Src
        $script:Con[0] | Should -Match 'Fehler: kaputt'
    }
}

Describe 'Ansichtskopie: verlinkte Berichte gehen mit (Copy-HMViewLinks)' {
    BeforeEach {
        $script:Dir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        [void](New-Item -ItemType Directory -Path $script:Dir)
        $script:Par = Join-Path $script:Dir 'Par'
        New-HMLockedDir $script:Par @(, @($script:Me, 'FullControl'))
        $script:Ans = Join-Path $script:Par 'Ansicht'
        $script:Bak = Join-Path $script:Dir 'BACKUPS'
        $script:Sub = Join-Path $script:Bak '2026-01-01_PC_Test'
        [void](New-Item -ItemType Directory -Path $script:Sub)
        $r = @(, @('S-1-5-18', 'FullControl', 'Allow'))
        New-SoFile (Join-Path $script:Sub 'Bericht_A.html') '<html>A</html>' $r
        New-SoFile (Join-Path $script:Sub 'Bericht_B C.html') '<html>B</html>' $r
        New-SoFile (Join-Path $script:Sub 'Notiz.txt') 'Text' $r
        New-SoFile (Join-Path $script:Dir 'aussen.html') '<html>aussen</html>' $r
        $script:Src = Join-Path $script:Bak 'Backups.html'
        $script:Html = '<html>' + [string][char]0xE4 + [string][char]0x20AC + '<a href="2026-01-01_PC_Test/Bericht_A.html">A</a><a href="2026-01-01_PC_Test/Bericht_B%20C.html">B</a>' +
            '<a href="2026-01-01_PC_Test/Bericht_A.html">A nochmal</a><a href="../aussen.html">x</a><a href="2026-01-01_PC_Test/fehlt.html">f</a>' +
            '<a href="https://example.org/seite.html">w</a><a href="2026-01-01_PC_Test/Notiz.txt">t</a><a href="2026-01-01_PC_Test%5CBericht_A.html">bs</a></html>'
        New-SoFile $script:Src $script:Html $r
    }
    It 'Berichte unter dem Ordner der Quelle liegen flach neben der Kopie, Verweise sind umgeschrieben, der Rest bleibt Byte fuer Byte' {
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $c | Should -Not -BeNullOrEmpty
        $d = Split-Path -Parent $c
        @(Get-ChildItem -LiteralPath $d -Directory).Count | Should -Be 0
        (@(Get-ChildItem -LiteralPath $d -File | ForEach-Object { $_.Name } | Sort-Object) -join '|') | Should -Be 'Backups.html|v001_Bericht_A.html|v002_Bericht_B C.html'
        [System.IO.File]::ReadAllText((Join-Path $d 'v001_Bericht_A.html')) | Should -Be '<html>A</html>'
        [System.IO.File]::ReadAllText((Join-Path $d 'v002_Bericht_B C.html')) | Should -Be '<html>B</html>'
        Test-HMFileReadableBy (Join-Path $d 'v001_Bericht_A.html') $script:UserSid | Should -BeTrue
        $want = $script:Html.Replace('href="2026-01-01_PC_Test/Bericht_A.html"', 'href="v001_Bericht_A.html"').Replace('href="2026-01-01_PC_Test/Bericht_B%20C.html"', 'href="v002_Bericht_B%20C.html"')
        [System.IO.File]::ReadAllText($c) | Should -BeExactly $want
        $script:HMViewLinked.Copied | Should -Be 2
        $script:HMViewLinked.Failed | Should -Be 3     # ../aussen.html, fehlt.html, Verweis mit \ ; Internet-Adresse und .txt zaehlen nicht
        $script:HMViewWhy | Should -Be ''
        Remove-HMViewFolder $d $script:Ans { param($p) $true } | Should -BeTrue
    }
    It 'Verlinkter Bericht, den normale Benutzer aendern koennten, oder mit zweitem Hardlink: geht nicht mit, Verweis bleibt' {
        $u = "O:S-1-5-21-1111111111-2222222222-3333333333-1001G:SYD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1301bf;;;BU)"
        $ok = "O:S-1-5-21-1111111111-2222222222-3333333333-1001G:SYD:PAI(A;;FA;;;SY)(A;;FA;;;BA)"
        $script:SoSd = @{ u = $u; ok = $ok }
        [void](cmd /c mklink /H (Join-Path $script:Sub 'zweit.html') (Join-Path $script:Sub 'Bericht_B C.html') 2>&1)
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -SdProvider { param($p) if ($p -like '*Bericht_A.html') { $script:SoSd.u } else { $script:SoSd.ok } }
        $c | Should -Not -BeNullOrEmpty
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $c) -File).Count | Should -Be 1
        [System.IO.File]::ReadAllText($c) | Should -BeExactly $script:Html
        $script:HMViewLinked.Copied | Should -Be 0
        $script:HMViewLinked.Failed | Should -Be 5
    }
    It 'Verknuepfungs-Ordner im Verweis: geht nicht mit' {
        $ziel = Join-Path $script:Dir 'woanders'; [void](New-Item -ItemType Directory -Path $ziel)
        New-SoFile (Join-Path $ziel 'Bericht_J.html') '<html>J</html>' @(, @('S-1-5-18', 'FullControl', 'Allow'))
        [void](cmd /c mklink /J (Join-Path $script:Bak 'link') $ziel 2>&1)
        try {
            Test-Path -LiteralPath (Join-Path $script:Bak 'link\Bericht_J.html') | Should -BeTrue -Because 'die Verknuepfung muss fuer diesen Test bestehen'
            [System.IO.File]::WriteAllText($script:Src, '<html><a href="link/Bericht_J.html">J</a></html>')   # Rechte der Datei bleiben
            $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
            $c | Should -Not -BeNullOrEmpty
            @(Get-ChildItem -LiteralPath (Split-Path -Parent $c) -File).Count | Should -Be 1
            $script:HMViewLinked.Failed | Should -Be 1
        } finally { [void](cmd /c rmdir (Join-Path $script:Bak 'link') 2>&1) }
    }
    It 'Grenzen: Anzahl und Gesamtgroesse; -NoLinks kopiert nur die Datei selbst' {
        $b = [System.IO.File]::ReadAllBytes($script:Src)
        $d1 = Join-Path $script:Par 'g1'; New-HMLockedDir $d1 @(, @($script:Me, 'FullControl'))
        [void](Copy-HMViewLinks -Bytes $b -SrcFile $script:Src -Sub $d1 -Sid $script:UserSid -MaxLinks 1)
        $script:HMViewLinked.Copied | Should -Be 1
        @(Get-ChildItem -LiteralPath $d1 -File).Count | Should -Be 1
        $d2 = Join-Path $script:Par 'g2'; New-HMLockedDir $d2 @(, @($script:Me, 'FullControl'))
        [void](Copy-HMViewLinks -Bytes $b -SrcFile $script:Src -Sub $d2 -Sid $script:UserSid -MaxTotal 20)
        $script:HMViewLinked.Copied | Should -Be 1
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me) -NoLinks
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $c) -File).Count | Should -Be 1
        [System.IO.File]::ReadAllText($c) | Should -BeExactly $script:Html
    }
    It 'Fehler beim Mitkopieren geht nie nach aussen: unveraenderte Bytes kommen zurueck' {
        $b = [System.IO.File]::ReadAllBytes($script:Src)
        $r = Copy-HMViewLinks -Bytes $b -SrcFile $script:Src -Sub (Join-Path $script:Par 'gibt-es-nicht') -Sid $script:UserSid
        ([System.BitConverter]::ToString($r)) | Should -Be ([System.BitConverter]::ToString($b))
        $script:HMViewLinked.Copied | Should -Be 0
    }
    It 'Ein unbrauchbarer Verweis (Pfad zu lang, Sternchen, andere Datei als Bericht_, tiefer verschachtelt) haelt die anderen nicht auf' {
        $lang = ('x' * 300)
        $h = '<html><a href="2026-01-01_PC_Test/Bericht_A.html">A</a><a href="' + $lang + '/Bericht_L.html">L</a><a href="2026-01-01_PC_Test/Bericht_x*.html">S</a>' +
            '<a href="2026-01-01_PC_Test/Notiz.html">N</a><a href="2026-01-01_PC_Test/tief/Bericht_T.html">T</a><a HREF="2026-01-01_PC_Test/Bericht_B%20C.html">B</a></html>'
        [System.IO.File]::WriteAllText($script:Src, $h)
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $c | Should -Not -BeNullOrEmpty
        $script:HMViewLinked.Copied | Should -Be 2
        $script:HMViewLinked.Failed | Should -Be 4
        $t = [System.IO.File]::ReadAllText($c)
        $t | Should -Match 'href="v001_Bericht_A\.html"'
        $t | Should -Match 'HREF="v002_Bericht_B%20C\.html"'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $c) -File).Count | Should -Be 3
    }
    It 'Bericht, den der Desktop-Benutzer selbst lesen darf (und aendern koennte): keine Kopie, der Verweis zeigt auf das Original' {
        $a = Join-Path $script:Sub 'Bericht_A.html'
        New-SoFile (Join-Path $script:Sub 'Bericht_D E.html') '<html>D</html>' @(@('S-1-5-18', 'FullControl', 'Allow'), @($script:UserSid, 'FullControl', 'Allow'))
        $h = '<html><a href="2026-01-01_PC_Test/Bericht_A.html">A</a><a href="2026-01-01_PC_Test/Bericht_D%20E.html">D</a></html>'
        [System.IO.File]::WriteAllText($script:Src, $h)
        $c = New-HMViewCopy -Path $script:Src -Sid $script:UserSid -Root $script:Ans -FullControlSid @($script:Me)
        $c | Should -Not -BeNullOrEmpty
        $script:HMViewLinked.Copied | Should -Be 1
        $script:HMViewLinked.Direct | Should -Be 1
        $script:HMViewLinked.Failed | Should -Be 0
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $c) -File).Count | Should -Be 2
        $uri = ([System.Uri](Join-Path $script:Sub 'Bericht_D E.html')).AbsoluteUri
        $uri | Should -Match '^file:///.*Bericht_D%20E\.html$'
        [System.IO.File]::ReadAllText($c) | Should -BeExactly ('<html><a href="v001_Bericht_A.html">A</a><a href="' + $uri + '">D</a></html>')
        Get-HMViewLinkNote $script:HMViewLinked | Should -Match '1 verlinkter Bericht ist mitkopiert\. 1 verlinkten Bericht darf der Browser selbst lesen, der Verweis zeigt auf das Original\. Andere Verweise'
        Get-HMViewLinkNote ([pscustomobject]@{ Copied = 0; Direct = 4; Failed = 0 }) | Should -Match '^ 4 verlinkte Berichte darf der Browser selbst lesen, die Verweise zeigen auf das Original\. Andere'
    }
    It 'Meldung nennt mitkopierte und nicht mitkopierte Berichte' {
        Get-HMViewLinkNote ([pscustomobject]@{ Copied = 0; Failed = 0 }) | Should -Be ' Verweise in der Kopie auf andere Dateien des Backups funktionieren nicht.'
        Get-HMViewLinkNote ([pscustomobject]@{ Copied = 3; Failed = 0 }) | Should -Be ' 3 verlinkte Berichte sind mitkopiert. Andere Verweise auf Dateien des Backups funktionieren in der Kopie nicht.'
        Get-HMViewLinkNote ([pscustomobject]@{ Copied = 1; Failed = 1 }) | Should -Match '^ 1 verlinkter Bericht ist mitkopiert\. 1 verlinkter Bericht liess sich nicht mitkopieren'
        Get-HMViewLinkNote $null | Should -Match 'funktionieren nicht\.$'
    }
}
