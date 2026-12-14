#Requires -Version 5.1
# Pester-Tests (Pester 5): Save-HMExplorerCredDirect (Typ-2-Eintrag wie cmdkey /add) ueberschreibt keinen fremden Eintrag
#  - kein Eintrag vorhanden: schreiben
#  - Eintrag mit Kennzeichnung 'HUMig Anmeldedaten': ersetzen (auch mit anderem Benutzer)
#  - fremder Eintrag (andere oder keine Kennzeichnung) mit demselben Benutzernamen (ohne Gross/Klein): ersetzen, Rueckgabe ''
#  - fremder Eintrag mit anderem Benutzer (z.B. eigene cmdkey-Anmeldung fuer Netzlaufwerke): nichts schreiben, Text mit Benutzer und Weg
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
    foreach ($n in @('Initialize-HMCredApi', 'Get-HMCredInfo', 'Write-HMCredEntry', 'Save-HMExplorerCredDirect')) { $src += Get-FwFunction $script:EngAst $n }
    . ([scriptblock]::Create(($src -join "`n")))
    $asg = $script:EngAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMSavedCredMark' }, $true)
    if (-not $asg) { throw 'Variable HMSavedCredMark fehlt' }
    $script:HMSavedCredMark = $asg.Right.Expression.Value
    Initialize-HMCredApi
    function New-TestSecure([string]$Text) {
        $s = New-Object System.Security.SecureString
        foreach ($ch in $Text.ToCharArray()) { $s.AppendChar($ch) }
        $s.MakeReadOnly()
        return $s
    }
    function New-TestCred([string]$User, [string]$Pass) { return (New-Object System.Management.Automation.PSCredential($User, (New-TestSecure $Pass))) }
    function New-TestHost { return ('hmtest-' + [guid]::NewGuid().ToString('N') + '.invalid') }
    # fremder Eintrag (Typ, Kommentar und Benutzer frei), Kennwort als UTF-16 ohne Abschluss
    function New-ForeignEntry([string]$Target, [int]$Type, [string]$Comment, [string]$User, [string]$Pass) {
        $ptr = [System.Runtime.InteropServices.Marshal]::StringToHGlobalUni($Pass)
        try {
            $c = New-Object HMNet.Cred+CREDENTIAL
            $c.Type = $Type; $c.TargetName = $Target; $c.Comment = $Comment
            $c.CredentialBlobSize = $Pass.Length * 2; $c.CredentialBlob = $ptr; $c.Persist = 2; $c.UserName = $User
            if (-not [HMNet.Cred]::CredWriteW([ref]$c, 0)) { throw "CredWriteW Fehler $([System.Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
        } finally { [System.Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
    }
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
    $script:Made = New-Object System.Collections.Generic.List[string]
}

AfterAll {
    Remove-TestEntries
    # nichts darf uebrig bleiben (cmdkey /list, nur lesen)
    $left = @(& cmdkey.exe /list 2>&1 | Where-Object { "$_" -match 'hmtest-' })
    if ($left.Count) { throw "Testeintraege bleiben in der Anmeldeinformationsverwaltung: $($left -join ' | ')" }
}

Describe 'Save-HMExplorerCredDirect: fremde Typ-2-Eintraege bleiben unangetastet' {
    BeforeEach { $script:Made = New-Object System.Collections.Generic.List[string]; $script:H = New-TestHost; $script:Made.Add($script:H) }
    AfterEach { Remove-TestEntries }

    It 'kein Eintrag vorhanden: wird geschrieben (Kennzeichnung, Benutzer)' {
        Save-HMExplorerCredDirect $script:H (New-TestCred 'PC-TEST\Admin' 'Kennwort1') | Should -Be ''
        $raw = Get-RawCred $script:H 2
        $raw.User | Should -Be 'PC-TEST\Admin'
        $raw.Comment | Should -Be 'HUMig Anmeldedaten'
    }
    It 'Eintrag mit der HUMig-Kennzeichnung und anderem Benutzer: wird ersetzt' {
        New-ForeignEntry $script:H 2 'HUMig Anmeldedaten' 'alt' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'neu' 'p') | Should -Be ''
        (Get-RawCred $script:H 2).User | Should -Be 'neu'
    }
    It 'fremder Eintrag mit demselben Benutzer (Gross/Klein egal): wird ersetzt, Rueckgabe leer, danach mit Kennzeichnung' {
        New-ForeignEntry $script:H 2 'Netzlaufwerk von Hand' 'PC-Test\Admin' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'pc-test\admin' 'p') | Should -Be ''
        $raw = Get-RawCred $script:H 2
        $raw.User | Should -Be 'pc-test\admin'
        $raw.Comment | Should -Be 'HUMig Anmeldedaten'
    }
    It 'fremder Eintrag ohne Kommentar mit demselben Benutzer: wird ersetzt' {
        New-ForeignEntry $script:H 2 '' 'u' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'U' 'p') | Should -Be ''
        (Get-RawCred $script:H 2).Comment | Should -Be 'HUMig Anmeldedaten'
    }
    It 'fremder Eintrag mit anderem Benutzer: nichts geschrieben, Text nennt Server, Benutzer und den Weg zum Entfernen' {
        New-ForeignEntry $script:H 2 'Netzlaufwerk von Hand' 'MEINPC\eigener' 'x'
        $r = Save-HMExplorerCredDirect $script:H (New-TestCred 'PC-TEST\Admin' 'p')
        $r | Should -Not -Be ''
        $r | Should -Match ([regex]::Escape($script:H))
        $r | Should -Match ([regex]::Escape('MEINPC\eigener'))
        $r | Should -Match 'Gespeicherte Anmeldedaten'
        $r | Should -Match '^[\x20-\x7E]+$'
        $raw = Get-RawCred $script:H 2
        $raw.User | Should -Be 'MEINPC\eigener'
        $raw.Comment | Should -Be 'Netzlaufwerk von Hand'
    }
    It 'fremder Eintrag ohne Kommentar mit anderem Benutzer: ebenfalls nicht ueberschrieben' {
        New-ForeignEntry $script:H 2 '' 'eigener' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'anderer' 'p') | Should -Not -Be ''
        (Get-RawCred $script:H 2).User | Should -Be 'eigener'
    }
    It 'Benutzername nur aus Leerzeichen: Text, auch ein vorhandener Eintrag bleibt' {
        New-ForeignEntry $script:H 2 '' 'eigener' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred ' ' 'p') | Should -Not -Be ''
        (Get-RawCred $script:H 2).User | Should -Be 'eigener'
    }
    It 'ein Typ-1-Eintrag desselben Namens zaehlt nicht: Typ 2 wird geschrieben, Typ 1 bleibt' {
        New-ForeignEntry $script:H 1 'anderes Programm' 'fremd' 'x'
        Save-HMExplorerCredDirect $script:H (New-TestCred 'u' 'p') | Should -Be ''
        (Get-RawCred $script:H 2).User | Should -Be 'u'
        (Get-RawCred $script:H 1).Comment | Should -Be 'anderes Programm'
    }
}
