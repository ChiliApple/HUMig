#Requires -Version 5.1
# Pester-Tests (Pester 5): Explorer-Frage (2.1.40) - Esc/X wird nicht dauerhaft gemerkt, geloeschter Explorer-Eintrag
# laesst HUMig wieder fragen. Die ECHTEN Funktionen kommen per AST aus den Programmdateien. Ohne Fenster, ohne Aenderung am PC.

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    function Get-XmAst([string]$Rel) { $tk = $null; $er = $null; return [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $Rel), [ref]$tk, [ref]$er) }
    function Get-XmFunction($Ast, [string]$Name) {
        $fn = $Ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $Name }, $true)
        if (-not $fn) { throw "Funktion $Name fehlt" }
        return $fn.Extent.Text
    }
    $script:TmAst = Get-XmAst 'Functions\Tools-Multi.ps1'
    $script:UcAst = Get-XmAst 'Functions\UI-Common.ps1'
    $script:TsAst = Get-XmAst 'Functions\Tools-System.ps1'
    $src = @(foreach ($n in 'Get-HMExplorerSavedFile', 'Get-HMExplorerKind', 'Add-HMExplorerSaved', 'Remove-HMExplorerSavedFor') { Get-XmFunction $script:TmAst $n })
    $src += Get-XmFunction $script:TsAst 'Remove-HMCredEntry'
    . ([scriptblock]::Create($src -join "`n"))
    function Write-JsonFile([string]$Path, $Obj) { $d = Split-Path $Path -Parent; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; ($Obj | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $Path -Encoding UTF8 }
}
Describe 'Explorer-Frage: Esc und geloeschte Eintraege' {
    BeforeEach {
        $script:ConfigDir = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:HMUserExplorerDone = @{}
        $pc = "$env:COMPUTERNAME".ToUpper()
        Add-HMExplorerSaved "$pc|PC\U|SRV-A.LAN|SRV-A\ADMIN" 'save'
        Add-HMExplorerSaved "$pc|PC\U|SRV-A.LAN|SRV-A\OTHER" 'skip'
        Add-HMExplorerSaved "$pc|PC\U|SRV-B.LAN|SRV-B\ADMIN" 'save'
        Add-HMExplorerSaved "FREMDPC|PC\U|SRV-A.LAN|SRV-A\ADMIN" 'save'
        $script:HMUserExplorerDone["$pc|PC\U|SRV-A.LAN|SRV-A\ADMIN"] = 'save'
    }
    It 'vergisst nur "gespeichert" fuer diesen Server an diesem PC, "Nicht noetig" und andere bleiben' {
        $pc = "$env:COMPUTERNAME".ToUpper()
        Remove-HMExplorerSavedFor 'srv-a.lan' | Should -Be 1
        Get-HMExplorerKind "$pc|PC\U|SRV-A.LAN|SRV-A\ADMIN" | Should -Be ''
        Get-HMExplorerKind "$pc|PC\U|SRV-A.LAN|SRV-A\OTHER" | Should -Be 'skip'
        Get-HMExplorerKind "$pc|PC\U|SRV-B.LAN|SRV-B\ADMIN" | Should -Be 'save'
        Get-HMExplorerKind "FREMDPC|PC\U|SRV-A.LAN|SRV-A\ADMIN" | Should -Be 'save'
        $script:HMUserExplorerDone.Count | Should -Be 0
        Remove-HMExplorerSavedFor 'srv-a.lan' | Should -Be 0
        Remove-HMExplorerSavedFor '' | Should -Be 0
    }
    It 'Loeschen im Werkzeug ruft das Vergessen nur nach erfolgreichem cmdkey /delete auf' {
        $t = Get-XmFunction $script:TsAst 'Remove-HMCredEntry'
        $t | Should -Match ([regex]::Escape('if ($ok -and (Get-Command Remove-HMExplorerSavedFor'))
        $t | Should -Match ([regex]::Escape('(Remove-HMExplorerSavedFor $t)'))
    }
    It 'Esc/X im Dialog: eigener Rueckgabewert, kein Abbrechen-Knopf, beide Explorer-Fragen merken dann nichts' {
        $d = Get-XmFunction $script:UcAst 'Show-HMDialogBox'
        $d | Should -Match ([regex]::Escape("[string]`$CloseResult = ''"))
        $d | Should -Match ([regex]::Escape('if ($b[0] -eq $cancelKey -and -not $CloseResult) { $btn.IsCancel = $true }'))
        $d | Should -Match ([regex]::Escape("if (`$e.Key -eq 'Escape' -and `$sd.Tag.Close)"))
        foreach ($n in 'Request-HMExplorerAccess', 'Start-HMUserExplorer') {
            $f = Get-XmFunction $script:TmAst $n
            $f | Should -Match ([regex]::Escape("-CloseResult 'Later'"))
            $f | Should -Match ([regex]::Escape("if (`$a -eq 'Later') { `$script:HMUserExplorerDone[`$key] = 'later'; return `$false }"))
            $f.IndexOf("if (`$a -eq 'Later')") | Should -BeLessThan $f.IndexOf("Add-HMExplorerSaved `$key 'skip'")
        }
    }
}
