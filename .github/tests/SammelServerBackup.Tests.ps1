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

Describe 'Server-Backup: Grund eines wbadmin-Fehlers in Karte, Bericht und Verlauf' {
    BeforeAll {
        $script:DeOut = @(
            'wbadmin 1.0 - Befehlszeilentool fuer die Sicherung', '(C) Copyright Microsoft Corporation.', '',
            'Die Sicherung wird gestartet.', 'Es wird eine Schattenkopie fuer Volume(s) VM-A erstellt.',
            'Die Sicherung der Dateien von VM-A wird ausgefuehrt, 12 % kopiert.', 'Die Sicherung der Dateien von VM-A wird ausgefuehrt, 13 % kopiert.',
            'Fehler beim Loeschen von [X:\WindowsImageBackup\HOST-1\Backup 2026-12-01], waehrend die Ziel-VHD geloescht wurde. Das Verzeichnis ist nicht leer. (0x80070091)',
            'Fehler beim Sichern von "VM-A (Online)".', 'Fehler beim Sichern von "VM-A (Online)".',
            'Zusammenfassung der Sicherung:', 'Der Sicherungsvorgang ist fehlgeschlagen.', 'Protokoll: X:\Logs\Backup_Error-01-12-2026.log')
        $script:EnOut = @('wbadmin 1.0 - Backup command-line tool', 'The backup operation to X: is starting.', 'Creating a shadow copy of the volumes specified for backup.',
            'The backup operation failed because the destination VHD could not be deleted. Error 0x80070091: The directory is not empty.', 'Summary of the backup operation:', 'The backup operation that started at 12-01-2026 has failed.')
    }
    It 'deutsche Ausgabe: Zeile mit Fehlercode zuerst, wenige Zeilen, ohne Fortschritt, Leerzeilen und Doppelte' {
        $r = @(Get-HMSbWbadminErrorText $script:DeOut)
        $r.Count | Should -Be 3
        $r[0] | Should -Match '0x80070091'
        $r[0] | Should -Match 'Verzeichnis ist nicht leer'
        @($r | Where-Object { $_ -match '%' }).Count | Should -Be 0
        @($r | Select-Object -Unique).Count | Should -Be 3
        @($r | Where-Object { $_ -match 'Fehler beim Sichern von' }).Count | Should -Be 1
    }
    It 'englische Ausgabe: Fehlercode und Fehlerwoerter' {
        $r = @(Get-HMSbWbadminErrorText $script:EnOut)
        $r.Count | Should -Be 2
        $r[0] | Should -Match '0x80070091'
        $r[1] | Should -Match 'has failed'
    }
    It 'ohne Fehlercode: Zeilen mit Fehlerwoertern' {
        $r = @(Get-HMSbWbadminErrorText @('Die Sicherung laeuft.', 'Der Sicherungsvorgang ist fehlgeschlagen.'))
        $r | Should -Be @('Der Sicherungsvorgang ist fehlgeschlagen.')
    }
    It 'nur Fortschritt, Kopf und Leerzeilen: leer' {
        @(Get-HMSbWbadminErrorText @('wbadmin 1.0', '', '  ', 'Die Sicherung der Dateien wird ausgefuehrt, 45 % kopiert.', 'Fehler beim Kopieren 50 %')).Count | Should -Be 0
        @(Get-HMSbWbadminErrorText @()).Count | Should -Be 0
        @(Get-HMSbWbadminErrorText $null).Count | Should -Be 0
    }
    It 'kuerzt Zeilen auf die Hoechstlaenge und die Zahl der Zeilen' {
        $long = 'Fehler 0x80070091 ' + ('x' * 500)
        $r = @(Get-HMSbWbadminErrorText @($long, 'Fehler 0x80070005 a', 'Fehler 0x80070006 b', 'Fehler 0x80070007 c'))
        $r.Count | Should -Be 3
        $r[0].Length | Should -Be 300
        $r[0] | Should -Match '\.\.\.$'
        @(Get-HMSbWbadminErrorText @('Fehler 0x80070005 a', 'Fehler 0x80070006 b') -Max 1).Count | Should -Be 1
    }
    It 'Teams-Karte: eigene Zeile "Grund: ..." bei Fehllauf, nicht doppelt als Hinweis' {
        $res = [pscustomobject]@{ Status = 'Error'; Notes = @('VM-Sicherung fehlgeschlagen - nicht gesichert: VM-A, wbadmin Exitcode -3', 'Grund: Fehler (0x80070091)'); Health = 'OK'; HealthText = ''; Report = ''
            Minutes = 24; SizeBytes = [long]100GB; FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = ''; VmsFailed = 'VM-A'; VmsUnknown = ''; Volumes = ''; HostSystem = ''; ErrorText = 'VMs: Fehler beim Loeschen (0x80070091)' }
        $m = New-HMSbNotifyMessage -Result $res -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1'
        @($m.Lines | Where-Object { $_ -eq 'Grund: VMs: Fehler beim Loeschen (0x80070091)' }).Count | Should -Be 1
        @($m.Lines | Where-Object { $_ -match 'Grund: Fehler \(0x' }).Count | Should -Be 0
        @($m.Lines | Where-Object { $_ -match '^Hinweis: VM-Sicherung fehlgeschlagen' }).Count | Should -Be 1
        $m.Level | Should -Be 'Error'
        $ok = $res.PSObject.Copy(); $ok.Status = 'OK'; $ok.Notes = @(); $ok.ErrorText = ''
        @((New-HMSbNotifyMessage -Result $ok -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1').Lines | Where-Object { $_ -match '^Grund' }).Count | Should -Be 0
    }
    It 'Lauf: alle drei wbadmin-Phasen liefern Grund in Ergebnis, Verlauf-Hinweis und Bericht-Hinweis' {
        $e = $script:EngSrc
        $e | Should -Match 'ErrorText = '''''
        foreach ($v in 'r', 'r3', 'r2') { $e | Should -Match ('Get-HMSbWbadminErrorText \$' + $v + '\.Lines') }
        $e | Should -Match '\$res\.ErrorText = \(@\(\$errParts\) -join '' \| ''\)'
        ([regex]::Matches($e, '\$notes \+= "Grund: ')).Count | Should -Be 3
        ([regex]::Matches($e, "' Grund laut wbadmin-Ausgabe: '")).Count | Should -Be 3
    }
}

Describe 'Server-Backup: Datenmenge und Tempo bei Fehllauf (geplante Menge)' {
    BeforeAll {
        $script:ResE = [pscustomobject]@{ Status = 'Error'; Notes = @(); Health = 'OK'; HealthText = ''; Report = ''; Minutes = 24; SizeBytes = [long]100GB; MBs = 70.0
            FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = ''; VmsFailed = 'VM-A'; VmsUnknown = ''; Volumes = ''; HostSystem = ''; ErrorText = '' }
    }
    It 'Karte: bei Fehler "Datenmenge (geplant)" und kein MB/s' {
        $m = New-HMSbNotifyMessage -Result $script:ResE -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1'
        $d = @($m.Lines | Where-Object { $_ -match '^Dauer' })
        $d.Count | Should -Be 1
        $d[0] | Should -Match 'Datenmenge \(geplant\) ca\. 100'
        $d[0] | Should -Not -Match 'MB/s'
    }
    It 'Karte: bei Erfolg wie bisher mit Datenmenge und MB/s' {
        $ok = $script:ResE.PSObject.Copy(); $ok.Status = 'OK'; $ok.VmsFailed = ''
        $d = @((New-HMSbNotifyMessage -Result $ok -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1').Lines | Where-Object { $_ -match '^Dauer' })
        $d[0] | Should -Match 'Datenmenge ca\. 100'
        $d[0] | Should -Not -Match 'geplant'
        $d[0] | Should -Match 'MB/s'
    }
    It 'Bericht: bei Fehler "Datenmenge (geplant)" und Schreibtempo "-", bei Erfolg wie bisher' {
        $f = Join-Path $TestDrive 'rep'; New-Item -ItemType Directory -Path $f -Force | Out-Null
        $e = [pscustomobject]@{ Status = 'Error'; Date = '2026-12-01 22:00'; Profile = 'P'; Host = 'HOST-1'; Disk = 'D-1'; DiskSerial = ''; VMs = ''; VmsFailed = 'VM-A'; VmsUnknown = ''; Volumes = ''; VolVersionId = ''
            Minutes = 24; SizeGB = 100; MBs = 70; Versions = -1; ShadowStorage = ''; VersionId = ''; HostConfig = $false; HostSystem = $false; HostVersionId = ''; Export = ''; Tool = 'HUMig test' }
        Write-HMSbReport -Path (Join-Path $f 'e.html') -Entry $e -Hints @() -Folder $f -Ctx @{}
        $h = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $f 'e.html')
        $h | Should -Match '<th>Datenmenge \(geplant\)</th><td>ca\. 100 GB geplant'
        $h | Should -Not -Match 'Gesicherte Datenmenge'
        $h | Should -Match '<th>Schreibtempo</th><td>-</td>'
        $e.Status = 'OK'
        Write-HMSbReport -Path (Join-Path $f 'o.html') -Entry $e -Hints @() -Folder $f -Ctx @{}
        $o = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $f 'o.html')
        $o | Should -Match '<th>Gesicherte Datenmenge</th>'
        $o | Should -Match 'ca\. 70 MB/s'
    }
    It 'Laufzeit-Schaetzung nutzt MB/s auch aus Fehllaeufen (bewusst vorsichtig, bestehender Test) - unveraendert' {
        $h = @([pscustomobject]@{ Profile = 'PROFIL-A'; Status = 'OK'; Minutes = 372; MBs = 97; Date = '2026-09-29 11:48' }, [pscustomobject]@{ Profile = 'PROFIL-A'; Status = 'Error'; Minutes = 100; MBs = 15; Date = '2026-10-30 08:26' })
        Get-HMSbEstimateMinutes $h 'PROFIL-A' (2150GB) | Should -Be ([Math]::Round(2150GB / 1MB / 15 / 60, 0))
    }
    It 'Hinweis "Platte langsam" wird bei Fehllauf nicht gebildet' {
        $script:EngSrc | Should -Match 'if \(\$rate -gt 0 -and \$status -ne ''Error''\)'
    }
}

Describe 'Server-Backup: Erinnerung "Platte wechseln" nicht fuer die aktuelle Platte' {
    BeforeAll {
        $script:PrfP = [pscustomobject]@{ Name = 'PROF-A'; DiskPrefix = 'DISK-A'; Disks = 3; ArchiveDisks = 0; WarnDays = 14 }
        function New-HEnt([string]$Disk, [string]$St, [int]$DaysAgo) { [pscustomobject]@{ Date = (Get-Date).AddDays(-$DaysAgo).ToString('yyyy-MM-dd HH:mm'); Profile = 'PROF-A'; Disk = $Disk; Status = $St } }
        $script:HistA = @((New-HEnt 'DISK-A-1' 'OK' 20), (New-HEnt 'DISK-A-3' 'OK' 25), (New-HEnt 'DISK-A-2' 'OK' 4), (New-HEnt 'DISK-A-1' 'Error' 0))
    }
    It 'Statusdaten ohne Angabe der aktuellen Platte: wie bisher "Platte wechseln" fuer jede alte Platte' {
        $s = Get-HMStatusData -SbProfiles @($script:PrfP) -SbHistory $script:HistA
        $t = @($s.Warnings | ForEach-Object { "$($_.Text)" })
        @($t | Where-Object { $_ -match 'Platte DISK-A-1 seit \d+ Tagen nicht gesichert - Platte wechseln \(Rotation\)' }).Count | Should -Be 1
        @($t | Where-Object { $_ -match 'Platte DISK-A-3 seit \d+ Tagen nicht gesichert - Platte wechseln \(Rotation\)' }).Count | Should -Be 1
    }
    It 'Statusdaten mit aktueller Platte: diese sagt "erfolgreich sichern", die anderen bleiben beim Wechsel' {
        $s = Get-HMStatusData -SbProfiles @($script:PrfP) -SbHistory $script:HistA -SbAttachedDisks @('DISK-A-1')
        $t = @($s.Warnings | ForEach-Object { "$($_.Text)" })
        $a1 = @($t | Where-Object { $_ -match 'Platte DISK-A-1 ' })
        @($a1 | Where-Object { $_ -match 'ohne erfolgreiche Sicherung \(aktuelle Platte - nicht wechseln, sondern erfolgreich sichern\)' }).Count | Should -Be 1
        @($a1 | Where-Object { $_ -match 'Platte wechseln' }).Count | Should -Be 0
        @($t | Where-Object { $_ -match 'Platte DISK-A-3 seit \d+ Tagen nicht gesichert - Platte wechseln \(Rotation\)' }).Count | Should -Be 1
    }
    It 'Karte/Zeitplan: Get-HMSbReminders nimmt die Platte des neuesten Verlaufseintrags als aktuelle Platte' {
        $hf = Join-Path $TestDrive 'history.json'
        foreach ($e in $script:HistA) { Add-HMSbHistory $hf $e }
        $r = @(Get-HMSbReminders $script:PrfP $hf)
        @($r | Where-Object { $_ -match 'DISK-A-1 .*ohne erfolgreiche Sicherung \(aktuelle Platte' }).Count | Should -Be 1
        @($r | Where-Object { $_ -match 'DISK-A-1 .*Platte wechseln' }).Count | Should -Be 0
        @($r | Where-Object { $_ -match 'DISK-A-3 .*Platte wechseln \(Rotation\)' }).Count | Should -Be 1
        # ausdrucklich andere aktuelle Platte
        $r2 = @(Get-HMSbReminders $script:PrfP $hf 'DISK-A-3')
        @($r2 | Where-Object { $_ -match 'DISK-A-3 .*ohne erfolgreiche Sicherung' }).Count | Should -Be 1
        @($r2 | Where-Object { $_ -match 'DISK-A-1 .*Platte wechseln \(Rotation\)' }).Count | Should -Be 1
    }
    It 'Karte: die neue Zeile faerbt die Karte nicht orange und wird nicht als Plattenzustand gewertet' {
        $m = New-HMSbNotifyMessage -Result ([pscustomobject]@{ Status = 'OK'; Notes = @(); Health = 'OK'; HealthText = ''; Report = ''; Minutes = 1; SizeBytes = [long]1GB; FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = 'VM-A' }) -ProfileName 'PROF-A' -Disk 'DISK-A-1' -Computer 'HOST-1' -Reminders @("Server-Backup 'PROF-A': Platte DISK-A-3 seit 25 Tagen nicht gesichert - Platte wechseln (Rotation)")
        $m.Level | Should -Be 'OK'
    }
    It 'Statusseite der App reicht die angesteckten Platten aus der Liste des Reiters Server-Backup durch' {
        $u = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:Root 'Functions\UI-Status.ps1')
        $u | Should -Match '-SbAttachedDisks \$sbAtt'
        $u | Should -Match '\$script:SbDrives'
    }
}

Describe 'Server-Backup: VM-Dateien auf dem Laufwerk der Host-Sicherung (Warnung, keine Sperre)' {
    BeforeAll {
        $script:Sys = "$env:SystemDrive"
        if (-not $script:Sys) { $script:Sys = 'C:' }
        $script:Oth = $(if ($script:Sys.ToUpper() -eq 'D:') { 'E:' } else { 'D:' })
        function New-HVm([string]$Name, [string[]]$Paths, [string]$VmPath, [string]$Cfg, [int]$Cp = 0, [string]$Snap = '') {
            [pscustomobject]@{ Name = $Name; Paths = $Paths; VmPath = $VmPath; ConfigPath = $Cfg; Checkpoints = $Cp; SnapshotPath = $Snap; OfflineHint = '' }
        }
    }
    It 'erkennt Konfiguration auf dem Systemlaufwerk (der Fall aus den Fehllaeufen), auch ohne Festplatte dort' {
        $v = New-HVm 'VM-A' @("$($script:Oth)\VMs\a.vhdx") "$($script:Oth)\VMs" "$($script:Sys)\ProgramData\Microsoft\Windows\Hyper-V"
        $r = @(Get-HMSbHostSysOverlap @($v) $script:Sys)
        $r.Count | Should -Be 1
        $r[0].Name | Should -Be 'VM-A'
        @($r[0].Kinds) | Should -Be @('Konfiguration')
        $r[0].Drive | Should -Be $script:Sys.ToUpper()
    }
    It 'erkennt Festplatte, VM-Ordner und Pruefpunkte, Pruefpunkt-Pfad nur bei vorhandenen Pruefpunkten' {
        $v = New-HVm 'VM-B' @("$($script:Sys)\VMs\b.vhdx") "$($script:Sys)\VMs" "$($script:Oth)\cfg" 2 "$($script:Sys)\Snap"
        $r = @(Get-HMSbHostSysOverlap @($v) $script:Sys)
        @($r[0].Kinds) | Should -Be @('Festplatte', 'VM-Ordner', 'Pruefpunkte')
        $v0 = New-HVm 'VM-B' @() "$($script:Oth)\VMs" "$($script:Oth)\cfg" 0 "$($script:Sys)\Snap"
        @(Get-HMSbHostSysOverlap @($v0) $script:Sys).Count | Should -Be 0
    }
    It 'keine Treffer, wenn alle Dateien auf anderen Laufwerken liegen' {
        $v = New-HVm 'VM-C' @("$($script:Oth)\a.vhdx") "$($script:Oth)\VMs" "$($script:Oth)\VMs" 1 "$($script:Oth)\Snap"
        @(Get-HMSbHostSysOverlap @($v) $script:Sys).Count | Should -Be 0
        @(Get-HMSbHostSysOverlap @() $script:Sys).Count | Should -Be 0
        @(Get-HMSbHostSysOverlap $null $script:Sys).Count | Should -Be 0
    }
    It 'Text nennt VM, Art der Datei, Laufwerk und Abhilfe; Kurzfassung ohne Abhilfe' {
        $v = New-HVm 'VM-A' @() '' "$($script:Sys)\cfg"
        $r = @(Get-HMSbHostSysOverlap @($v) $script:Sys)
        $t = Format-HMSbHostSysOverlap $r
        $t | Should -Match 'VM-A \(Konfiguration\)'
        $t | Should -Match ([regex]::Escape($script:Sys.ToUpper()))
        $t | Should -Match 'VM-Dateien auf ein anderes Laufwerk verschieben oder VMs und Host-System auf getrennte Platten sichern'
        $s = Format-HMSbHostSysOverlap $r -Short
        $s | Should -Match 'VM-A \(Konfiguration\)'
        $s | Should -Not -Match 'Abhilfe'
        Format-HMSbHostSysOverlap @() | Should -Be ''
    }
    It 'Vorab-Pruefung: Warnung nur mit VMs UND Host-System, keine Sperre (Lvl Warning), Text im Ergebnis' {
        Mock Find-HMSbForeignBackups { @() }
        Mock Get-HMSbShadowRisks { @() }
        Mock Get-HMSbHostSysOverlap { @([pscustomobject]@{ Name = 'VM-A'; Kinds = @('Konfiguration'); Drive = 'C:' }) }
        $v = New-HVm 'VM-A' @() '' ''
        $pf = @(Get-HMSbPreflight $null @($v) @() 'X:' (Get-Date) 60 -HostSystem)
        $h = @($pf | Where-Object { $_.Kind -eq 'HostVolume' })
        $h.Count | Should -Be 1
        $h[0].Lvl | Should -Be 'Warning'
        $h[0].Text | Should -Match 'VM-A \(Konfiguration\)'
        $h[0].Short | Should -Not -Match 'Abhilfe'
        @(Get-HMSbPreflight $null @($v) @() 'X:' (Get-Date) 60 | Where-Object { $_.Kind -eq 'HostVolume' }).Count | Should -Be 0
        @(Get-HMSbPreflight $null @() @() 'X:' (Get-Date) 60 -HostSystem | Where-Object { $_.Kind -eq 'HostVolume' }).Count | Should -Be 0
    }
    It 'Lauf und Zeitplan: Warnung kommt ins Protokoll (Vorab-Pruefung), in die Hinweise und als Notiz in die Karte; Pruefpunkt-Pfad wird gelesen' {
        $script:EngSrc | Should -Match "'HostVolume' \{ \`$\(if \(\`$pf\.Short\)"
        $script:EngSrc | Should -Match 'SnapshotPath = "\$\(\$vm\.SnapshotFileLocation\)"'
        $m = New-HMSbNotifyMessage -Result ([pscustomobject]@{ Status = 'OK'; Notes = @('Hinweis: VM-Dateien auf C:, das auch die Host-Sicherung sichert: VM-A (Konfiguration).'); Health = 'OK'; HealthText = ''; Report = ''; Minutes = 1; SizeBytes = [long]1GB; FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = 'VM-A' }) -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1'
        @($m.Lines | Where-Object { $_ -match '^Hinweis: VM-Dateien auf C:' }).Count | Should -Be 1
        $m.Level | Should -Be 'OK'
    }
    It 'Get-HMSbVmList liefert den Pruefpunkt-Pfad der VM mit' {
        # Ersatz-Befehle, falls das Hyper-V-Modul fehlt (Pester kann nur vorhandene Befehle mocken)
        function Get-VM { param($ErrorAction) }; function Get-VMHardDiskDrive { param($VM, $ErrorAction) }; function Get-VMSnapshot { param($VM, $ErrorAction) }
        Mock Get-HMSbOfflineReasons { @{} }
        Mock Get-VM { @([pscustomobject]@{ Name = 'VM-A'; State = 'Running'; Path = 'X:\VMs'; ConfigurationLocation = 'X:\VMs'; SnapshotFileLocation = 'X:\Snap'; Id = [guid]::NewGuid() }) }
        Mock Get-VMHardDiskDrive { @() }
        Mock Get-VMSnapshot { @([pscustomobject]@{ Name = 's1' }) }
        $l = @(Get-HMSbVmList)
        $l[0].SnapshotPath | Should -Be 'X:\Snap'
        $l[0].Checkpoints | Should -Be 1
    }
}
