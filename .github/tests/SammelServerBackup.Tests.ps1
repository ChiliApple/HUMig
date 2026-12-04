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
