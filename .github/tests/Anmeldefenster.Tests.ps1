#Requires -Version 5.1
# Pester-Tests (Pester 5): Anmeldefenster mit optionalem Haken "Anmeldedaten speichern" (Get-HMCredBoxXaml, Show-HMCredentialBox)
# Das Fenster wird NIE angezeigt: nur die XAML wird geladen (XamlReader.Parse) und die Steuerelemente werden geprueft.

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
    $script:UiAst = Get-FwAst 'Functions\UI-Common.ps1'
    $script:XamlSrc = Get-FwFunction $script:UiAst 'Get-HMCredBoxXaml'
    $script:BoxSrc = Get-FwFunction $script:UiAst 'Show-HMCredentialBox'
    . ([scriptblock]::Create($script:XamlSrc))
    $script:MainText = [IO.File]::ReadAllText((Join-Path $script:Root 'HUMig.ps1'))
    $script:Sta = ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')
    $script:LongText = 'In der Anmeldeinformationsverwaltung von PC-A\Admin fuer PC-TEST.lan speichern - HUMig fragt dann nicht mehr'
    if ($script:Sta) { Add-Type -AssemblyName PresentationFramework }
}

Describe 'Anmeldefenster: XAML ohne und mit Haken' {
    It 'ohne SaveText: kein Haken, alle bisherigen Steuerelemente da' -Skip:(-not ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')) {
        $w = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml))
        $w.FindName('chkSave') | Should -BeNullOrEmpty
        foreach ($n in 'txt', 'txtUser', 'pwd', 'btnOk', 'btnCancel', 'txtErr') { $w.FindName($n) | Should -Not -BeNullOrEmpty -Because $n }
        $w.FindName('btnOk').Content | Should -Be 'Verbinden'
    }
    It 'ohne SaveText: leerer und nur aus Leerzeichen bestehender Text gleich' {
        (Get-HMCredBoxXaml '   ') | Should -Be (Get-HMCredBoxXaml '')
        (Get-HMCredBoxXaml) | Should -Not -Match 'chkSave|HMSAVE'
    }
    It 'mit SaveText: Haken mit dem Text, umbrechend, Tooltip, Standard nicht gesetzt' -Skip:(-not ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')) {
        $w = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml $script:LongText))
        $c = $w.FindName('chkSave')
        $c | Should -Not -BeNullOrEmpty
        $c.Content.Text | Should -Be $script:LongText
        $c.Content.TextWrapping | Should -Be 'Wrap'
        $c.IsChecked | Should -BeFalse
        "$($c.ToolTip)" | Should -Match 'Anmeldeinformationsverwaltung'
        "$($c.ToolTip)" | Should -Match 'Gespeicherte Anmeldedaten'
        foreach ($n in 'txt', 'txtUser', 'pwd', 'btnOk', 'btnCancel', 'txtErr') { $w.FindName($n) | Should -Not -BeNullOrEmpty -Because $n }
        "$($w.FindName('pwd').ToolTip)" | Should -Not -Match 'nicht gespeichert'
    }
    It 'Sonderzeichen im Text (Ampersand, spitze Klammern, Anfuehrungszeichen) machen die XAML nicht kaputt' -Skip:(-not ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA')) {
        $t = 'A & B <C> "D"'
        $w = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml $t))
        $w.FindName('chkSave').Content.Text | Should -Be $t
    }
    It 'Haken steht unter dem Kennwortfeld und vor der Fehlerzeile' {
        $x = Get-HMCredBoxXaml 'speichern'
        $x.IndexOf('x:Name="pwd"') | Should -BeLessThan $x.IndexOf('x:Name="chkSave"')
        $x.IndexOf('x:Name="chkSave"') | Should -BeLessThan $x.IndexOf('x:Name="txtErr"')
    }
    It 'XAML enthaelt keine fremden Ressourcen (nur Farben, keine Uri, kein Pack, keine Bilder, keine Ressourcenwoerterbuecher)' {
        foreach ($t in '', 'speichern') {
            $x = Get-HMCredBoxXaml $t
            $x | Should -Not -Match '(?i)https?://(?!schemas\.microsoft\.com)'
            $x | Should -Not -Match '(?i)pack://|ResourceDictionary|Source=|ImageSource|<Image|clr-namespace|\.dll|file:'
        }
    }
}

Describe 'Anmeldefenster: Rueckgabe von Show-HMCredentialBox' {
    It 'Parameter SaveText (string, leer) und SaveChecked (bool, $false) sind da' {
        $ast = [scriptblock]::Create($script:BoxSrc).Ast
        $f = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
        $p = @{}; foreach ($a in $f.Body.ParamBlock.Parameters) { $p[$a.Name.VariablePath.UserPath] = $a }
        $p['SaveText'].StaticType.Name | Should -Be 'String'
        $p['SaveText'].DefaultValue.Value | Should -Be ''
        $p['SaveChecked'].StaticType.Name | Should -Be 'Boolean'
        $p['SaveChecked'].DefaultValue.Extent.Text | Should -Be '$false'
    }
    It 'ohne SaveText bleibt der Rueckgabeweg: nackte PSCredential, Rueckfall Get-Credential unveraendert' {
        $script:BoxSrc | Should -Match '(?s)if \(-not \$withSave\) \{ return \$cred \}'
        $script:BoxSrc | Should -Match "if \(\`$PSVersionTable\.PSEdition -ne 'Desktop'\) \{ return \`$null \}"
        $script:BoxSrc | Should -Match 'if \(\$withSave -and \$gc\) \{ return \[pscustomobject\]@\{ Credential = \$gc; Save = \[bool\]\$SaveChecked \} \}'
        $script:BoxSrc | Should -Match 'return \[pscustomobject\]@\{ Credential = \$cred; Save = \(\$w\.FindName\(''chkSave''\)\.IsChecked -eq \$true\) \}'
        # Rueckfall auf Get-Credential nur beim Laden der XAML, nicht nach dem Anzeigen
        $script:BoxSrc.IndexOf('Get-Credential -Message') | Should -BeLessThan $script:BoxSrc.IndexOf('ShowDialog')
    }
    It 'Anfangszustand des Hakens kommt aus SaveChecked, nur mit SaveText' {
        $script:BoxSrc | Should -Match "if \(\`$withSave\) \{ \`$w\.FindName\('chkSave'\)\.IsChecked = \`$SaveChecked \}"
    }
    It 'Request-HMRemoteCred nutzt den Haken und gibt an seine Aufrufer weiter nur eine PSCredential zurueck' {
        $i = $script:MainText.IndexOf('function Request-HMRemoteCred')
        $i | Should -BeGreaterThan 0
        $j = $script:MainText.IndexOf("`n}", $i)
        $body = $script:MainText.Substring($i, $j - $i)
        $body | Should -Match '-SaveText \$saveText -SaveChecked \$had'
        $body | Should -Match ([regex]::Escape('$cred = $r.Credential; $sv = [bool]$r.Save'))
        $body | Should -Match ([regex]::Escape('return $cred'))
        $body | Should -Not -Match 'return \$r\b'
    }
    It 'nur Request-HMRemoteCred setzt SaveText, alle anderen Aufrufer bekommen weiter eine PSCredential' {
        $n = 0
        foreach ($m in [regex]::Matches($script:MainText, '(?m)^.*Show-HMCredentialBox.*$')) { $n++; if ($m.Value -match 'SaveText') { $m.Value | Should -Match '\$r = Show-HMCredentialBox .*-SaveText \$saveText' } }
        $n | Should -BeGreaterThan 0
        @([regex]::Matches($script:MainText, 'Show-HMCredentialBox [^\r\n]*-SaveText')).Count | Should -Be 1
    }
}
