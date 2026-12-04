#Requires -Version 5.1
# Pester-Tests (Pester 5) fuer Sammelpunkt C des Server-Backups: Art der VM-Sicherung, Wartezeiger, Fehlergrund, geplante Datenmenge,
# Plattenerinnerung, VM-Dateien auf dem Laufwerk der Host-Sicherung.
# Nur Attrappen - kein wbadmin, keine Platten, kein Hyper-V, keine festen Laufwerksbuchstaben, keine Adminrechte noetig.

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
    . (Join-Path $script:Root 'Functions\UI-Status.ps1')
    $script:EngSrc = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
    $script:UiSrc = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1')
}

Describe 'Server-Backup: Art der VM-Sicherung in Rueckfrage und Protokoll' {
    It 'online und laufen weiter nur, wenn keine gewaehlte VM einen OfflineHint hat' {
        $v = @([pscustomobject]@{ Name = 'VM-A'; OfflineHint = '' }, [pscustomobject]@{ Name = 'VM-B'; OfflineHint = '' })
        Get-HMSbVmModeText $v | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
        Get-HMSbVmModeText @() | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
    }
    It 'gemischt: X online, Y nur offline mit Verweis' {
        $v = @([pscustomobject]@{ Name = 'VM-A'; OfflineHint = '' }, [pscustomobject]@{ Name = 'VM-B'; OfflineHint = 'dynamische Datentraeger im Gast' }, [pscustomobject]@{ Name = 'VM-C'; OfflineHint = 'x' })
        $t = Get-HMSbVmModeText $v
        $t | Should -Be '1 online ueber VSS, 2 nur offline (siehe unten)'
        $t | Should -Not -Match 'laufen weiter'
        Get-HMSbVmModeText $v 'siehe Vorab-Hinweise oben' | Should -Match 'siehe Vorab-Hinweise oben'
    }
    It 'nur offline: ehrlicher Text ohne online-Behauptung' {
        $t = Get-HMSbVmModeText @([pscustomobject]@{ Name = 'VM-A'; OfflineHint = 'dynamische Datentraeger im Gast' })
        $t | Should -Match 'nur offline'
        $t | Should -Not -Match 'Online-Sicherung'
    }
    It 'Objekte ohne OfflineHint-Eigenschaft gelten als online' {
        Get-HMSbVmModeText @([pscustomobject]@{ Name = 'VM-A' }) | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
    }
    It 'Rueckfrage und Protokoll nutzen dieselbe Funktion, kein fester Satz mehr' {
        $script:EngSrc | Should -Match 'Get-HMSbVmModeText \$info'
        $script:EngSrc | Should -Not -Match 'wbadmin: VMs sichern -> \$target \(Online-Sicherung'
        $script:UiSrc | Should -Match 'Get-HMSbVmModeText \$viSel'
    }
}

Describe 'Server-Backup: Vorab-Pruefung mit Wartezeiger, Konsolenzeile und Zeitmessung' {
    It 'Get-HMSbPreflight meldet die Dauer der Teilpruefungen in -Timing, ohne das Ergebnis zu aendern' {
        Mock Find-HMSbForeignBackups { @() }
        Mock Get-HMSbShadowRisks { @() }
        $t = @{}
        $a = @(Get-HMSbPreflight $null @() @() 'X:' (Get-Date) 60 -Timing $t)
        $b = @(Get-HMSbPreflight $null @() @() 'X:' (Get-Date) 60)
        $t.ContainsKey('Aufgabenplanung') | Should -BeTrue
        $t.ContainsKey('Schattenkopien') | Should -BeTrue
        [double]$t['Aufgabenplanung'] | Should -BeGreaterOrEqual 0
        $a.Count | Should -Be $b.Count
    }
    It 'Start-HMSbBackup: Konsolenzeile vor den Abfragen, Wartezeiger ueber alle bis zur Rueckfrage, sicher zurueckgesetzt' {
        $u = $script:UiSrc
        $i0 = $u.IndexOf("Out-Console 'Server-Backup: Vorab-Pruefung laeuft ...'")
        $i1 = $u.IndexOf('Get-HMSbPendingReboot) (Get-HMSbActiveHours)')
        $i2 = $u.IndexOf('Get-HMSbPreflight $p $vi $vols')
        $i3 = $u.IndexOf('Get-HMSbAliveRuns (Split-Path')
        $i4 = $u.IndexOf('$bgWhy = Get-HMSbBackgroundBlock')
        $i5 = $u.IndexOf('Vorab-Pruefung nach {0:N1} s abgeschlossen')
        $i6 = $u.IndexOf("Show-HMDialogBox -Owner `$script:Window -Text `$m2 -Title 'Server-Backup'")
        $i0 | Should -BeGreaterThan 0
        $i0 | Should -BeLessThan $i1
        $i1 | Should -BeLessThan $i2
        $i2 | Should -BeLessThan $i3
        $i3 | Should -BeLessThan $i4
        $i4 | Should -BeLessThan $i5
        $i5 | Should -BeLessThan $i6
        $u | Should -Match '(?s)OverrideCursor = \[System\.Windows\.Input\.Cursors\]::Wait.{0,200}DispatcherPriority\]::Render'
        $u | Should -Match '(?s)\} finally \{\s+try \{ \[System\.Windows\.Input\.Mouse\]::OverrideCursor = \$null \} catch \{ \}\s+Out-Console \(''Server-Backup: Vorab-Pruefung nach'
        # der Preflight setzt den Zeiger nicht mehr selbst zurueck (sonst waere er vor den restlichen Abfragen weg)
        $u | Should -Not -Match 'try \{ \$pf = @\(Get-HMSbPreflight .* finally \{ \[System\.Windows\.Input\.Mouse\]'
    }
}
