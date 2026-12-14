#Requires -Version 5.1
# Pester-Tests (Pester 5): gespeicherte Anmeldedaten je PC in der Anmeldeinformationsverwaltung
#  - Typ 1 (GENERIC) mit Kennzeichnung: HUMig liest das Kennwort wieder (Roundtrip, Umlaute, fremde Eintraege bleiben unangetastet)
#  - Typ 2 (DOMAIN_PASSWORD) wie cmdkey /add: Kennwort nicht lesbar (leerer Blob), Benutzername stimmt
#  - das alte Aufraeumen der voruebergehenden Eintraege fasst Eintraege mit der neuen Kennzeichnung nie an
# Die ECHTEN Funktionen kommen per AST aus Functions\Migration-Engine.ps1. Es werden nur Ziele 'hmtest-<guid>.invalid' benutzt
# und alle wieder geloescht. Ohne Adminrechte, ohne Netz.

BeforeAll {
    $script:Root = $(if ($env:HMFW_ROOT) { $env:HMFW_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    $tk = $null; $er = $null
    $script:EngAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\Migration-Engine.ps1'), [ref]$tk, [ref]$er)
    function Get-FwFunction($Ast, [string]$Name) {
        $fn = $Ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $Name }, $true)
        if (-not $fn) { throw "Funktion $Name fehlt" }
        return $fn.Extent.Text
    }
    $src = @()
    foreach ($n in @('Initialize-HMCredApi', 'Initialize-HMCredEnumApi', 'Get-HMCredComment', 'Get-HMCredListFile', 'Read-HMCredList', 'Write-HMCredList',
            'Test-HMPidAlive', 'Remove-HMExplorerCred', 'Clear-HMExplorerCredLeftovers', 'Get-HMSavedCredTarget', 'Get-HMCredInfo', 'Write-HMCredEntry',
            'Read-HMSavedCred', 'Save-HMSavedCred', 'Remove-HMSavedCred', 'Get-HMSavedCredList', 'Save-HMExplorerCredDirect')) { $src += Get-FwFunction $script:EngAst $n }
    . ([scriptblock]::Create(($src -join "`n")))
    foreach ($v in @('HMCredMark', 'HMSavedCredPrefix', 'HMSavedCredMark')) {
        $asg = $script:EngAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq "`$script:$v" }, $true)
        if (-not $asg) { throw "Variable $v fehlt" }
        Set-Variable -Name $v -Scope Script -Value $asg.Right.Expression.Value
    }
    $script:HMExplorerCred = $null
    Initialize-HMCredApi
    function New-TestSecure([string]$Text) {
        $s = New-Object System.Security.SecureString
        foreach ($ch in $Text.ToCharArray()) { $s.AppendChar($ch) }
        $s.MakeReadOnly()
        return $s
    }
    function New-TestCred([string]$User, [string]$Pass) { return (New-Object System.Management.Automation.PSCredential($User, (New-TestSecure $Pass))) }
    function New-TestHost { return ('hmtest-' + [guid]::NewGuid().ToString('N') + '.invalid') }
    # fremder Eintrag (Typ und Kommentar frei), Kennwort als UTF-16 ohne Abschluss
    function New-ForeignCred([string]$Target, [int]$Type, [string]$Comment, [string]$Pass) {
        $ptr = [System.Runtime.InteropServices.Marshal]::StringToHGlobalUni($Pass)
        try {
            $c = New-Object HMNet.Cred+CREDENTIAL
            $c.Type = $Type; $c.TargetName = $Target; $c.Comment = $Comment
            $c.CredentialBlobSize = $Pass.Length * 2; $c.CredentialBlob = $ptr; $c.Persist = 2; $c.UserName = 'fremd'
            if (-not [HMNet.Cred]::CredWriteW([ref]$c, 0)) { throw "CredWriteW Fehler $([System.Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        } finally { [System.Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
    }
    # Rohlesen: @{ User; Comment; BlobSize } oder $null
    function Get-RawCred([string]$Target, [int]$Type) {
        $p = [IntPtr]::Zero
        if (-not [HMNet.Cred]::CredReadW($Target, $Type, 0, [ref]$p)) { return $null }
        try {
            $c = [System.Runtime.InteropServices.Marshal]::PtrToStructure($p, [type][HMNet.Cred+CREDENTIAL])
            return [pscustomobject]@{ User = "$($c.UserName)"; Comment = "$($c.Comment)"; BlobSize = [int]$c.CredentialBlobSize }
        } finally { [HMNet.Cred]::CredFree($p) }
    }
    function Remove-TestEntries {
        foreach ($t in @($script:Made)) { foreach ($ty in 1, 2) { try { [void][HMNet.Cred]::CredDeleteW($t, $ty, 0) } catch { } } }
        $script:Made = New-Object System.Collections.Generic.List[string]
    }
    function Get-PlainFromCred($Cred) { return $Cred.GetNetworkCredential().Password }
    $script:Made = New-Object System.Collections.Generic.List[string]
}

Describe 'Anmeldespeicher: Typ 1 (HUMig-Eintrag)' {
    BeforeEach { $script:Made = New-Object System.Collections.Generic.List[string]; $script:H = New-TestHost; $script:T = Get-HMSavedCredTarget $script:H; $script:Made.Add($script:T) }
    AfterEach { Remove-TestEntries }

    It 'Ziel: Vorsatz plus grosser, gekuerzter Name, leer bleibt leer' {
        Get-HMSavedCredTarget '  dm-mini01.lan ' | Should -Be 'HUMig:DM-MINI01.LAN'
        Get-HMSavedCredTarget '' | Should -Be ''
        Get-HMSavedCredTarget $null | Should -Be ''
    }
    It 'Speichern und Lesen: Benutzer und Kennwort stimmen, Eintrag ist Typ 1 mit Kennzeichnung' {
        Save-HMSavedCred $script:H (New-TestCred 'PC\Admin' 'Geheim-123!') | Should -Be ''
        $c = Read-HMSavedCred $script:H
        $c | Should -Not -BeNullOrEmpty
        $c.UserName | Should -Be 'PC\Admin'
        (Get-PlainFromCred $c) | Should -Be 'Geheim-123!'
        $raw = Get-RawCred $script:T 1
        $raw.Comment | Should -Be 'HUMig Anmeldedaten'
        $raw.BlobSize | Should -Be ('Geheim-123!'.Length * 2)
    }
    It 'Umlaute und Sonderzeichen im Kennwort bleiben erhalten' {
        $pw = 'Gr' + [char]0x00FC + [char]0x00DF + 'e-' + [char]0x00C4 + [char]0x00D6 + [char]0x00DC + [char]0x00E4 + [char]0x00F6 + '#%"'
        Save-HMSavedCred $script:H (New-TestCred 'u' $pw) | Should -Be ''
        (Get-PlainFromCred (Read-HMSavedCred $script:H)) | Should -BeExactly $pw
    }
    It 'Speichern ersetzt einen eigenen Eintrag' {
        Save-HMSavedCred $script:H (New-TestCred 'a' 'eins') | Should -Be ''
        Save-HMSavedCred $script:H (New-TestCred 'b' 'zwei') | Should -Be ''
        $c = Read-HMSavedCred $script:H
        $c.UserName | Should -Be 'b'
        (Get-PlainFromCred $c) | Should -Be 'zwei'
    }
    It 'Lesen: fehlender Eintrag und leerer Name geben $null, ohne Ausnahme' {
        Read-HMSavedCred $script:H | Should -BeNullOrEmpty
        Read-HMSavedCred '' | Should -BeNullOrEmpty
    }
    It 'Lesen: Eintrag ohne Kennzeichnung gibt $null' {
        New-ForeignCred $script:T 1 'anderes Programm' 'x'
        Read-HMSavedCred $script:H | Should -BeNullOrEmpty
    }
    It 'Speichern verweigert das Ueberschreiben eines fremden Eintrags und schreibt nichts' {
        New-ForeignCred $script:T 1 'anderes Programm' 'fremdes-Kennwort'
        $r = Save-HMSavedCred $script:H (New-TestCred 'neu' 'neu')
        $r | Should -Not -Be ''
        $r | Should -Match '^[\x20-\x7E]+$'
        $raw = Get-RawCred $script:T 1
        $raw.User | Should -Be 'fremd'
        $raw.Comment | Should -Be 'anderes Programm'
    }
    It 'Speichern ohne Benutzernamen oder PC-Namen gibt einen Text und schreibt nichts' {
        Save-HMSavedCred $script:H (New-TestCred ' ' 'x') | Should -Not -Be ''
        Save-HMSavedCred '' (New-TestCred 'u' 'x') | Should -Not -Be ''
        Get-RawCred $script:T 1 | Should -BeNullOrEmpty
    }
    It 'Entfernen: loescht nur mit Kennzeichnung' {
        Save-HMSavedCred $script:H (New-TestCred 'u' 'p') | Should -Be ''
        Remove-HMSavedCred $script:H | Should -BeTrue
        Get-RawCred $script:T 1 | Should -BeNullOrEmpty
        Remove-HMSavedCred $script:H | Should -BeFalse
    }
    It 'Entfernen: ein fremder Eintrag bleibt stehen' {
        New-ForeignCred $script:T 1 'anderes Programm' 'x'
        Remove-HMSavedCred $script:H | Should -BeFalse
        Get-RawCred $script:T 1 | Should -Not -BeNullOrEmpty
    }
    It 'Liste: enthaelt den eigenen Eintrag, nicht den fremden' {
        $h2 = New-TestHost; $t2 = Get-HMSavedCredTarget $h2; $script:Made.Add($t2)
        Save-HMSavedCred $script:H (New-TestCred 'PC\Admin' 'p') | Should -Be ''
        New-ForeignCred $t2 1 'anderes Programm' 'x'
        $l = @(Get-HMSavedCredList)
        $mine = @($l | Where-Object { $_.Comp -ieq $script:H })
        $mine.Count | Should -Be 1
        $mine[0].User | Should -Be 'PC\Admin'
        @($l | Where-Object { $_.Comp -ieq $h2 }).Count | Should -Be 0
    }
}

Describe 'Anmeldespeicher: Typ 2 (wie cmdkey /add) und altes Aufraeumen' {
    BeforeEach {
        $script:Made = New-Object System.Collections.Generic.List[string]
        $script:H = New-TestHost; $script:Made.Add($script:H)
        $script:OldLocal = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = Join-Path $TestDrive 'local'
        New-Item -ItemType Directory -Path $env:LOCALAPPDATA -Force | Out-Null
    }
    AfterEach { $env:LOCALAPPDATA = $script:OldLocal; Remove-TestEntries }

    It 'legt einen Typ-2-Eintrag an: Ziel genau wie angegeben, Benutzer stimmt, Blob beim Lesen leer, Kennzeichnung gesetzt' {
        Save-HMExplorerCredDirect $script:H (New-TestCred 'DM-MINI01\HUAdmin' 'Kennwort1') | Should -Be ''
        $raw = Get-RawCred $script:H 2
        $raw | Should -Not -BeNullOrEmpty
        $raw.User | Should -Be 'DM-MINI01\HUAdmin'
        $raw.BlobSize | Should -Be 0
        $raw.Comment | Should -Be 'HUMig Anmeldedaten'
        Get-RawCred $script:H 1 | Should -BeNullOrEmpty
        Read-HMSavedCred $script:H | Should -BeNullOrEmpty
    }
    It 'ersetzt einen vorhandenen Typ-2-Eintrag gleichen Namens und laesst Typ 1 desselben Namens in Ruhe' {
        New-ForeignCred $script:H 1 'anderes Programm' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'a' 'p1') | Should -Be ''
        Save-HMExplorerCredDirect $script:H (New-TestCred 'b' 'p2') | Should -Be ''
        (Get-RawCred $script:H 2).User | Should -Be 'b'
        (Get-RawCred $script:H 1).Comment | Should -Be 'anderes Programm'
    }
    It 'ohne Servername oder Benutzername: Text und nichts geschrieben' {
        Save-HMExplorerCredDirect '' (New-TestCred 'u' 'p') | Should -Not -Be ''
        Save-HMExplorerCredDirect $script:H (New-TestCred ' ' 'p') | Should -Not -Be ''
        Get-RawCred $script:H 2 | Should -BeNullOrEmpty
    }
    It 'Remove-HMExplorerCred -Target laesst Eintraege mit der neuen Kennzeichnung stehen (Typ 2 und Typ 1)' {
        $t1 = Get-HMSavedCredTarget $script:H; $script:Made.Add($t1)
        Save-HMExplorerCredDirect $script:H (New-TestCred 'u' 'p') | Should -Be ''
        Save-HMSavedCred $script:H (New-TestCred 'u' 'p') | Should -Be ''
        Remove-HMExplorerCred -Target $script:H
        Remove-HMExplorerCred -Target $t1
        Get-RawCred $script:H 2 | Should -Not -BeNullOrEmpty
        Get-RawCred $t1 1 | Should -Not -BeNullOrEmpty
    }
    It 'Clear-HMExplorerCredLeftovers laesst Eintraege mit der neuen Kennzeichnung stehen, auch wenn sie in der Liste stehen' {
        $t1 = Get-HMSavedCredTarget $script:H; $script:Made.Add($t1)
        Save-HMExplorerCredDirect $script:H (New-TestCred 'u' 'p') | Should -Be ''
        Save-HMSavedCred $script:H (New-TestCred 'u' 'p') | Should -Be ''
        $f = Get-HMCredListFile
        New-Item -ItemType Directory -Path (Split-Path $f -Parent) -Force | Out-Null
        Set-Content -LiteralPath $f -Value @("$($script:H)|999999", "$t1|999999") -Encoding UTF8
        Clear-HMExplorerCredLeftovers
        Get-RawCred $script:H 2 | Should -Not -BeNullOrEmpty
        Get-RawCred $t1 1 | Should -Not -BeNullOrEmpty
    }
    It 'Gegenprobe: das alte Aufraeumen loescht einen Typ-2-Eintrag mit der alten Kennzeichnung weiterhin' {
        New-ForeignCred $script:H 2 $script:HMCredMark 'x'
        $f = Get-HMCredListFile
        New-Item -ItemType Directory -Path (Split-Path $f -Parent) -Force | Out-Null
        Set-Content -LiteralPath $f -Value @("$($script:H)|999999") -Encoding UTF8
        Clear-HMExplorerCredLeftovers
        Get-RawCred $script:H 2 | Should -BeNullOrEmpty
    }
}

AfterAll {
    Remove-TestEntries
    $left = @(& cmdkey.exe /list 2>&1 | Where-Object { "$_" -match '(?i)hmtest' })
    if ($left.Count) { foreach ($l in $left) { if ("$l" -match '(?i)Target:\s*(?:\S+=)?(\S*hmtest\S*)') { foreach ($ty in 1, 2) { [void][HMNet.Cred]::CredDeleteW($Matches[1], $ty, 0) } } } }
}

Describe 'Anmeldespeicher: keine Reste' {
    It 'cmdkey /list enthaelt keinen hmtest-Eintrag' {
        Remove-TestEntries
        @(& cmdkey.exe /list 2>&1 | Where-Object { "$_" -match '(?i)hmtest' }).Count | Should -Be 0
    }
}
