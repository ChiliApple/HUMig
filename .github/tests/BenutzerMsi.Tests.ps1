#Requires -Version 5.1
# Pester-Tests (Pester 5): App-Updates - MSI-Programme mit Deinstallations-Eintrag fuer alle Benutzer, die Windows Installer nur fuer
# einen Benutzer kennt, gehoeren ins Benutzerkonto (als SYSTEM scheitert das Entfernen der alten Version, 0x8A150030).
# Die ECHTEN Funktionen kommen aus AppUpdates-Worker.ps1. Gearbeitet wird in einem eigenen Registry-Zweig des Benutzers, ohne Adminrechte, ohne Netz.

BeforeAll {
    $script:Root = $(if ($env:HMBM_ROOT) { $env:HMBM_ROOT } else { Split-Path (Split-Path $PSScriptRoot -Parent) -Parent })
    $tk = $null; $er = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1'), [ref]$tk, [ref]$er)
    $src = foreach ($n in @('ConvertTo-WPackedGuid', 'Test-WUserOnlyMsi', 'Get-WScopeMap', 'ConvertTo-WKey', 'Get-WScopeInfo', 'Get-WScope')) {
        $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
        if (-not $fn) { throw "Funktion $n fehlt in AppUpdates-Worker.ps1" }
        $fn.Extent.Text
    }
    . ([scriptblock]::Create(($src -join "`n")))
    $script:BmBase = "HKCU:\Software\HUMig-Test-$([guid]::NewGuid().ToString('N').Substring(0, 12))"
    $script:BmUnM = "$script:BmBase\UninstallM"; $script:BmUnW = "$script:BmBase\UninstallW"; $script:BmUnU = "$script:BmBase\UninstallU"
    $script:BmProdM = "$script:BmBase\ProdM"; $script:BmProdU = "$script:BmBase\ProdU"
    foreach ($k in @($script:BmUnM, $script:BmUnW, $script:BmUnU, $script:BmProdM, $script:BmProdU)) { New-Item -Path $k -Force | Out-Null }
    function Add-BmEntry([string]$Root, [string]$Key, [string]$Name, $Msi) {
        New-Item -Path "$Root\$Key" -Force | Out-Null
        if ($Name) { New-ItemProperty -Path "$Root\$Key" -Name DisplayName -Value $Name -Force | Out-Null }
        if ($null -ne $Msi) { New-ItemProperty -Path "$Root\$Key" -Name WindowsInstaller -Value ([int]$Msi) -PropertyType DWord -Force | Out-Null }
    }
    function Get-BmMap { Get-WScopeMap -MachineKeys @($script:BmUnM, $script:BmUnW) -UserKey $script:BmUnU -MachineProducts $script:BmProdM -UserProducts $script:BmProdU }
    # A: MSI, nur fuer den Benutzer registriert (ein Programm, das ein Benutzer ohne Adminrechte installiert hat)
    Add-BmEntry $script:BmUnM '{BCCBDF6A-9448-4838-944B-2CB9539D572E}' 'Blender' 1
    New-Item -Path "$script:BmProdU\A6FDBCCB8449838449B4C29B35D975E2" -Force | Out-Null
    # B: MSI, fuer alle Benutzer registriert
    Add-BmEntry $script:BmUnM '{11111111-2222-3333-4444-555555555555}' 'Node.js' 1
    New-Item -Path "$script:BmProdM\11111111222233334444555555555555" -Force | Out-Null
    # C: MSI, fuer alle Benutzer UND fuer den Benutzer registriert -> bleibt alle Benutzer
    Add-BmEntry $script:BmUnW '{AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}' 'Doppelt Programm' 1
    New-Item -Path "$script:BmProdM\AAAAAAAABBBBCCCCDDDDEEEEEEEEEEEE" -Force | Out-Null
    New-Item -Path "$script:BmProdU\AAAAAAAABBBBCCCCDDDDEEEEEEEEEEEE" -Force | Out-Null
    # D: MSI, nirgends registriert (z.B. fuer einen ANDEREN Benutzer) -> wie bisher alle Benutzer
    Add-BmEntry $script:BmUnM '{12345678-90AB-CDEF-1234-567890ABCDEF}' 'Fremdes Programm' 1
    # E: kein MSI, Schluessel ist trotzdem ein Produktcode, der beim Benutzer registriert ist -> alle Benutzer
    Add-BmEntry $script:BmUnM '{0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F}' 'Kein MSI' 0
    New-Item -Path "$script:BmProdU\F0F0F0F0F0F0F0F0F0F0F0F0F0F0F0F0" -Force | Out-Null
    # F: MSI-Kennzeichen, Schluessel ist kein Produktcode
    Add-BmEntry $script:BmUnM 'Programm_is1' 'Setup Programm' 1
    # G: Eintrag ohne Namen
    Add-BmEntry $script:BmUnM '{22222222-2222-2222-2222-222222222222}' '' 1
    # H: echter Eintrag des Benutzers
    Add-BmEntry $script:BmUnU 'BenutzerApp' 'Benutzer App' $null
}
AfterAll { if ($script:BmBase -and (Test-Path -LiteralPath $script:BmBase)) { Remove-Item -LiteralPath $script:BmBase -Recurse -Force -ErrorAction SilentlyContinue } }

Describe 'App-Updates: MSI nur fuer einen Benutzer registriert' {
    It 'ConvertTo-WPackedGuid packt den Produktcode wie Windows Installer' {
        ConvertTo-WPackedGuid '{BCCBDF6A-9448-4838-944B-2CB9539D572E}' | Should -Be 'A6FDBCCB8449838449B4C29B35D975E2'
        ConvertTo-WPackedGuid '{bccbdf6a-9448-4838-944b-2cb9539d572e}' | Should -Be 'A6FDBCCB8449838449B4C29B35D975E2'
        ConvertTo-WPackedGuid '{01234567-89AB-CDEF-0123-456789ABCDEF}' | Should -Be '76543210BA98FEDC1032547698BADCFE'
    }
    It 'ConvertTo-WPackedGuid liefert leer, wenn es kein Produktcode in Klammern ist' {
        foreach ($x in @('', 'Programm_is1', 'BCCBDF6A-9448-4838-944B-2CB9539D572E', '{BCCBDF6A-9448-4838-944B-2CB9539D572E}_1', '{BCCBDF6A-9448-4838-944B-2CB9539D572}', '..\..\{BCCBDF6A-9448-4838-944B-2CB9539D572E}')) {
            ConvertTo-WPackedGuid $x | Should -Be ''
        }
    }
    It 'Test-WUserOnlyMsi: nur MSI mit Produktcode, beim Benutzer registriert und nicht fuer alle Benutzer' {
        $e = { param($k, $m) [pscustomobject]@{ PSChildName = $k; WindowsInstaller = $m } }
        Test-WUserOnlyMsi (& $e '{BCCBDF6A-9448-4838-944B-2CB9539D572E}' 1) $script:BmProdM $script:BmProdU | Should -BeTrue
        Test-WUserOnlyMsi (& $e '{11111111-2222-3333-4444-555555555555}' 1) $script:BmProdM $script:BmProdU | Should -BeFalse
        Test-WUserOnlyMsi (& $e '{AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE}' 1) $script:BmProdM $script:BmProdU | Should -BeFalse
        Test-WUserOnlyMsi (& $e '{12345678-90AB-CDEF-1234-567890ABCDEF}' 1) $script:BmProdM $script:BmProdU | Should -BeFalse
        Test-WUserOnlyMsi (& $e '{0F0F0F0F-0F0F-0F0F-0F0F-0F0F0F0F0F0F}' 0) $script:BmProdM $script:BmProdU | Should -BeFalse
        Test-WUserOnlyMsi (& $e 'Programm_is1' 1) $script:BmProdM $script:BmProdU | Should -BeFalse
        Test-WUserOnlyMsi $null $script:BmProdM $script:BmProdU | Should -BeFalse
    }
    It 'Test-WUserOnlyMsi: fehlende oder leere Zweige heissen wie bisher (alle Benutzer)' {
        $x = [pscustomobject]@{ PSChildName = '{BCCBDF6A-9448-4838-944B-2CB9539D572E}'; WindowsInstaller = 1 }
        Test-WUserOnlyMsi $x "$script:BmBase\gibtesnicht" "$script:BmBase\auchnicht" | Should -BeFalse
        Test-WUserOnlyMsi $x '' '' | Should -BeFalse
    }
    It 'Get-WScopeMap ordnet nur das beim Benutzer registrierte MSI dem Benutzer zu' {
        $m = Get-BmMap
        $m.UserMsi | Should -Contain 'Blender'
        $m.User | Should -Contain 'Benutzer App'
        $m.User | Should -Not -Contain 'Blender'
        $m.Machine | Should -Not -Contain 'Blender'
        foreach ($n in @('Node.js', 'Doppelt Programm', 'Fremdes Programm', 'Kein MSI', 'Setup Programm')) { $m.Machine | Should -Contain $n; $m.User | Should -Not -Contain $n; $m.UserMsi | Should -Not -Contain $n }
        @($m.User).Count | Should -Be 1
        @($m.UserMsi).Count | Should -Be 1
        @($m.Machine).Count | Should -Be 5
    }
    It 'Get-WScope liefert fuer das Paket den Bereich Benutzer bzw. alle Benutzer' {
        $m = Get-BmMap
        Get-WScope $m 'Blender' | Should -Be 'User'
        Get-WScope $m 'Node.js' | Should -Be 'Machine'
        Get-WScope $m 'Doppelt Programm' | Should -Be 'Machine'
        Get-WScope $m 'Fremdes Programm' | Should -Be 'Machine'
        Get-WScope $m 'Unbekanntes Paket' | Should -Be 'Machine'
    }
    It 'ein nur beim Benutzer registriertes MSI zieht aehnlich oder gleich benannte Programme fuer alle Benutzer nicht mit' {
        $m = @{ Machine = @('Microsoft Teams', 'Blender'); User = @(); UserMsi = @('Microsoft Teams Meeting Add-in for Microsoft Office', 'Blender', 'Python Launcher') }
        Get-WScope $m 'Microsoft Teams' | Should -Be 'Machine'
        Get-WScope $m 'Microsoft Teams Meeting Add-in for Microsoft Office' | Should -Be 'User'
        Get-WScope $m 'Blender' | Should -Be 'Machine'          # gleicher Name in beiden Listen: alle Benutzer geht vor
        Get-WScope $m 'Python Launcher (64-bit)' | Should -Be 'User'   # ueber den Vergleichsschluessel
        Get-WScope $m 'Python Launcher Extras' | Should -Be 'Machine'  # Teilname zaehlt bei UserMsi nicht
        Get-WScope @{ Machine = @(); User = @('Mozilla Firefox') } 'Mozilla Firefox (x64 de)' | Should -Be 'User'   # Karte ohne UserMsi (aeltere Aufrufer)
    }
    It 'Get-WScopeMap laeuft mit den echten Standardpfaden ohne Fehler' {
        $m = Get-WScopeMap
        $m.ContainsKey('Machine') | Should -BeTrue
        $m.ContainsKey('User') | Should -BeTrue
        $m.ContainsKey('UserMsi') | Should -BeTrue
    }
    It 'der Worker ruft Get-WScopeMap beim Lesen ohne Parameter auf (echte Pfade)' {
        $w = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\AppUpdates-Worker.ps1') -Raw
        $w | Should -Match '\$smap = Get-WScopeMap\r?\n'
    }
}
