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
        foreach ($v in 'r', 'r3', 'r2') { $e | Should -Match ('Get-HMSbWbadminErrorTextSafe \$' + $v + '\.Lines') }
        $e | Should -Not -Match 'Get-HMSbWbadminErrorText \$r'
        $e | Should -Match 'Get-HMSbVmModeText \$info ''siehe Vorab-Hinweise oben'' \} catch'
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
        $res = [pscustomobject]@{ Status = 'OK'; Notes = @(); Health = 'OK'; HealthText = ''; Report = ''; Minutes = 1; SizeBytes = [long]1GB; FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = 'VM-A' }
        $m = New-HMSbNotifyMessage -Result $res -ProfileName 'PROF-A' -Disk 'DISK-A-1' -Computer 'HOST-1' -Reminders @("Server-Backup 'PROF-A': Platte DISK-A-3 seit 25 Tagen nicht gesichert - Platte wechseln (Rotation)")
        $m.Level | Should -Be 'OK'
        # der NEUE Text, wie ihn Get-HMSbReminders wirklich erzeugt (nicht von Hand nachgeschrieben)
        $hf = Join-Path $TestDrive 'history2.json'
        foreach ($e in $script:HistA) { Add-HMSbHistory $hf $e }
        $r = @(Get-HMSbReminders $script:PrfP $hf)
        $neu = @($r | Where-Object { $_ -match 'aktuelle Platte - nicht wechseln' })
        $neu.Count | Should -Be 1
        foreach ($c in @($null, @{ SbError = $false; Reminder = $true }, @{ SbOK = $false; Reminder = $true })) {
            $m2 = New-HMSbNotifyMessage -Result $res -ProfileName 'PROF-A' -Disk 'DISK-A-1' -Computer 'HOST-1' -Reminders $neu -Cats $c
            $m2.Level | Should -Be 'OK'
            @($m2.Lines | Where-Object { $_ -match '^Erinnerung: .*aktuelle Platte' }).Count | Should -Be 1
        }
        # auch zusammen mit den alten Erinnerungen bleibt die Karte gruen
        (New-HMSbNotifyMessage -Result $res -ProfileName 'PROF-A' -Disk 'DISK-A-1' -Computer 'HOST-1' -Reminders $r).Level | Should -Be 'OK'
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
    It 'Lauf: Warnung steht im Protokoll und im Bericht, aber nicht als Notiz (Verlauf, Karte, Ereignis); Pruefpunkt-Pfad wird gelesen' {
        $script:EngSrc | Should -Match '\$hostVolWarn = \$pf; continue'
        $script:EngSrc | Should -Not -Match "'HostVolume' \{ \`$\(if"
        $script:EngSrc | Should -Match 'SnapshotPath = "\$\(\$vm\.SnapshotFileLocation\)"'
        # die Schleife meldet Protokoll und Hinweis (Bericht) VOR dem continue
        $s = $script:EngSrc
        $s.IndexOf('Write-HMSbLog "Vorab-Pruefung: $($pf.Text)"') | Should -BeLessThan $s.IndexOf('$hostVolWarn = $pf; continue')
    }
    It 'Fehlschlag der VM-Sicherung: moegliche Ursache als eigene Zeile in der Karte, nicht doppelt als Hinweis' {
        $res = [pscustomobject]@{ Status = 'Error'; Notes = @('Moegliche Ursache: VM-Dateien auf C: (VM-A)'); Health = 'OK'; HealthText = ''; Report = ''; Minutes = 1; SizeBytes = [long]1GB; FreeBytes = [long]1GB; TotalBytes = [long]2GB; LowSpace = $false; VersionCount = 0; VMs = ''; ErrorText = 'VMs: Fehler (0x80070091)'; PossibleCause = 'VM-Dateien auf C: (VM-A)' }
        $m = New-HMSbNotifyMessage -Result $res -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1'
        @($m.Lines | Where-Object { $_ -eq 'Moegliche Ursache: VM-Dateien auf C: (VM-A)' }).Count | Should -Be 1
        @($m.Lines | Where-Object { $_ -match '^Hinweis: Moegliche' }).Count | Should -Be 0
        @($m.Lines | Where-Object { $_ -match '^Grund: ' }).Count | Should -Be 1
        $res.PossibleCause = ''
        @((New-HMSbNotifyMessage -Result $res -ProfileName 'P' -Disk 'D-1' -Computer 'HOST-1').Lines | Where-Object { $_ -match 'Moegliche Ursache' }).Count | Should -Be 0
        $script:EngSrc | Should -Match '\$res\.PossibleCause = '
        $script:EngSrc | Should -Match "' Moegliche Ursache: ' \+ \`$causeTxt"
    }
    It 'Start-Rueckfrage: Hinweis "nur VM-Konfiguration auf C:" entfaellt fuer VMs, die die neue Warnung nennt' {
        $script:UiSrc | Should -Match 'Get-HMSbHostSysOverlap \$viSel'
        $script:UiSrc | Should -Match 'ConfigOnly -and \$ovNames -contains'
        # Format-Funktion bleibt fuer nicht gewaehlte VMs unveraendert
        $v = @([pscustomobject]@{ Name = 'VM-X'; Paths = @(); VmPath = "$($script:Sys)\v"; ConfigPath = "$($script:Sys)\v" })
        Format-HMSbSysDriveVms (Get-HMSbSysDriveVms $v $script:Sys) $script:Sys | Should -Match 'nur VM-Konfiguration'
        Format-HMSbSysDriveVms @() | Should -Be ''
    }
    It 'Cluster Shared Volumes unter dem Systemlaufwerk zaehlen nicht als Systemlaufwerk' {
        $v = New-HVm 'VM-CSV' @("$($script:Sys)\ClusterStorage\Volume1\a.vhdx") "$($script:Sys)\ClusterStorage\Volume1\VM-CSV" "$($script:Sys)\ClusterStorage\Volume1\VM-CSV" 1 "$($script:Sys)\ClusterStorage\Volume1\Snap"
        @(Get-HMSbHostSysOverlap @($v) $script:Sys).Count | Should -Be 0
        $w = New-HVm 'VM-W' @("$($script:Sys)\ClusterStorageX\a.vhdx") '' ''
        @(Get-HMSbHostSysOverlap @($w) $script:Sys).Count | Should -Be 1
        $x = New-HVm 'VM-X' @("$($script:Sys.ToLower())\clusterstorage\Volume2\a.vhdx", "$($script:Sys)\VMs\b.vhdx") '' ''
        @((Get-HMSbHostSysOverlap @($x) $script:Sys)[0].Kinds) | Should -Be @('Festplatte')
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

Describe 'Server-Backup: Nachbesserung - Ueberschriften, Mehrzahl, Sperrmerker, Absicherung' {
    It 'Ueberschriftszeilen mit Doppelpunkt und reine Verweise auf Protokolldateien sind kein Grund' {
        $in = @('Log of files for which backup failed:', 'Protokoll der Dateien, fuer die die Sicherung fehlgeschlagen ist:', 'Fehlerprotokoll: X:\Logs\Backup_Error-01-12-2026.log', 'X:\Logs\Backup_Error-01-12-2026.log',
            'The backup operation failed with error 0x80070091: the directory is not empty.', 'Der Sicherungsvorgang ist fehlgeschlagen.')
        $r = @(Get-HMSbWbadminErrorText $in)
        $r.Count | Should -Be 2
        $r[0] | Should -Match '0x80070091'
        $r[1] | Should -Be 'Der Sicherungsvorgang ist fehlgeschlagen.'
        @(Get-HMSbWbadminErrorText @('Log of files for which backup failed:', 'Protokoll der Dateien, fuer die die Sicherung fehlgeschlagen ist:')).Count | Should -Be 0
        # Zeile mit Fehlercode bleibt auch mit Doppelpunkt am Ende
        @(Get-HMSbWbadminErrorText @('Fehler 0x80070091:')).Count | Should -Be 1
    }
    It 'Mehrzahl und Einzahl: alle Kombinationen 0 / 1 / n als Satz' {
        function New-HM([int]$On, [int]$Off) {
            $l = New-Object System.Collections.ArrayList
            for ($i = 0; $i -lt $On; $i++) { [void]$l.Add([pscustomobject]@{ Name = "ON-$i"; OfflineHint = '' }) }
            for ($i = 0; $i -lt $Off; $i++) { [void]$l.Add([pscustomobject]@{ Name = "OFF-$i"; OfflineHint = 'x' }) }
            , @($l.ToArray())
        }
        Get-HMSbVmModeText (New-HM 0 0) | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
        Get-HMSbVmModeText (New-HM 1 0) | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
        Get-HMSbVmModeText (New-HM 3 0) | Should -Be 'Online-Sicherung ueber VSS, VMs laufen weiter'
        Get-HMSbVmModeText (New-HM 0 1) | Should -Be 'die VM ist nur offline sicherbar und wird kurz angehalten (siehe unten)'
        Get-HMSbVmModeText (New-HM 0 2) | Should -Be 'alle 2 VMs nur offline sicherbar, sie werden kurz angehalten (siehe unten)'
        Get-HMSbVmModeText (New-HM 1 1) | Should -Be '1 online ueber VSS, 1 nur offline (siehe unten)'
        Get-HMSbVmModeText (New-HM 2 3) | Should -Be '2 online ueber VSS, 3 nur offline (siehe unten)'
        $script:UiSrc | Should -Match 'Server laufen weiter\. VM-Sicherung: \$\(Get-HMSbVmModeText'
    }
    It 'Sperrmerker: zweiter Eintritt endet still, Zuruecksetzen in finally, Knopf fuer die Dauer gesperrt' {
        $u = $script:UiSrc
        $b = [regex]::Match($u, '(?s)function Start-HMSbBackup \{.*?\r?\n\}\r?\n').Value
        $b | Should -Match 'if \(\$script:SbStartBusy\) \{ return \}'
        $b.IndexOf('if ($script:SbStartBusy) { return }') | Should -BeLessThan $b.IndexOf('$script:SbStartBusy = $true')
        $b.IndexOf('$script:SbStartBusy = $true') | Should -BeLessThan $b.IndexOf('Get-HMSbListState')
        $b | Should -Match '(?s)\} finally \{.{0,300}?\$script:SbStartBusy = \$false'
        $b | Should -Match 'btnSbBackup\.IsEnabled = \$false'
        $b | Should -Match 'if \(-not \$script:JobRunning -and \$null -ne \$sbBtnWas\) \{ \$ui\.btnSbBackup\.IsEnabled = \$sbBtnWas \}'
        # AST: die Funktion parst und hat genau ein try/finally auf oberster Ebene mit dem Sperrmerker
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($u, [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-HMSbBackup' }, $true)
        $fn | Should -Not -BeNullOrEmpty
        $outer = @($fn.Body.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.TryStatementAst] -and $_.Finally })
        $outer.Count | Should -BeGreaterOrEqual 1
        $outer[-1].Finally.Extent.Text | Should -Match 'SbStartBusy = \$false'
    }
    It 'Neue Text-/Hinweisstellen im Hauptblock sind abgesichert (Fehler nur Debug-Zeile)' {
        Mock Write-HMSbLog { }
        Mock Get-HMSbWbadminErrorText { throw 'kaputt' }
        @(Get-HMSbWbadminErrorTextSafe @('x') 'VMs').Count | Should -Be 0
        Should -Invoke Write-HMSbLog -Times 1 -ParameterFilter { $Lvl -eq 'Debug' -and $Msg -match 'Grund \(VMs\) nicht ermittelt' }
    }
}

Describe 'Erinnerung aktuelle Platte: Aufrufer uebergeben die Platte des Laufs' {
    It 'Zeitplan-Task und manuelle Meldung rufen Get-HMSbReminders mit -CurrentDisk auf (Verlauf nicht noetig)' {
        $root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
        $task = [System.IO.File]::ReadAllText((Join-Path $root 'Functions\ServerBackup-Task.ps1'))
        $eng = [System.IO.File]::ReadAllText((Join-Path $root 'Functions\ServerBackup-Engine.ps1'))
        $task | Should -Match 'Get-HMSbReminders \$prof \$localHist -CurrentDisk "\$\(\$d\.Label\)"'
        $eng | Should -Match 'Get-HMSbReminders \$Ctx\.ProfileData "\$\(\$Ctx\.LocalHistory\)" -CurrentDisk "\$\(\$Ctx\.DiskLabel\)"'
        ([regex]::Matches($eng, 'Get-HMSbReminders ')).Count | Should -Be 1   # ein Aufruf (die Definition hat eine Klammer dahinter)
        ([regex]::Matches($task, 'Get-HMSbReminders ')).Count | Should -Be 1
    }
    It 'Schreiben des Verlaufs gescheitert: mit uebergebener Platte bekommt die Platte DIESES Laufs den Satz, nicht die des vorigen' {
        # Verlauf kennt nur den vorigen Lauf auf DISK-A-1 (der neue Eintrag fehlt), aktueller Lauf ist DISK-A-3
        $hf = Join-Path $TestDrive 'history-alt.json'
        foreach ($e in @($script:HistA | Where-Object { "$($_.Disk)" -eq 'DISK-A-1' })) { Add-HMSbHistory $hf $e }
        $abgeleitet = @(Get-HMSbReminders $script:PrfP $hf)
        @($abgeleitet | Where-Object { $_ -match 'DISK-A-1 .*aktuelle Platte' }).Count | Should -Be 1
        $r = @(Get-HMSbReminders $script:PrfP $hf -CurrentDisk 'DISK-A-3')
        @($r | Where-Object { $_ -match 'DISK-A-1 .*aktuelle Platte' }).Count | Should -Be 0
        @($r | Where-Object { $_ -match 'DISK-A-3 .*Platte wechseln' }).Count | Should -Be 0
        # leere Platte: wie bisher aus dem Verlauf
        @(Get-HMSbReminders $script:PrfP $hf -CurrentDisk '').Count | Should -Be $abgeleitet.Count
    }
}
