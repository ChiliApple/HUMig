#Requires -Version 5.1
# Pester-Tests (Pester 5): Sammel-Paket A - (1) Programme ohne Fenster (Infobereich, z.B. PowerToys) lassen sich bei "Schliessen" beenden,
# (2) Hinweis, wenn USMT aelter ist als das Windows. Die ECHTEN Funktionen kommen aus Migration-Engine.ps1 (kein Nachbau).
# Ohne feste Laufwerksbuchstaben ($TestDrive), ohne Adminrechte, ohne Fenster, ohne Netz. Selbst gestartete Prozesse werden immer beendet.

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    function New-SaJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
    function Get-SaLog($j) { @($j.Log.ToArray()) }
    # versteckter, fensterloser Prozess (Konsolenprogramm ohne sichtbares Fenster): laeuft 60 s, wenn ihn niemand beendet
    function Start-SaHidden {
        Start-Process -FilePath (Join-Path $env:WINDIR 'System32\ping.exe') -ArgumentList @('-n', '60', '127.0.0.1') -WindowStyle Hidden -PassThru
    }
    function Test-SaAlive([int]$Id) { return [bool](Get-Process -Id $Id -ErrorAction SilentlyContinue) }
    $script:SaPids = New-Object System.Collections.Generic.List[int]
}

AfterAll {
    foreach ($i in @($script:SaPids)) { Stop-Process -Id $i -Force -ErrorAction SilentlyContinue }
}

Describe 'Get-HMWindowlessProcs: nur Programme, die ganz ohne Fenster laufen' {
    It 'Prozess ohne Fenster in der eigenen Sitzung zaehlt' {
        $s = @([pscustomobject]@{ Id = 1; Name = 'PowerToys'; SameSession = $true; HasWindow = $false })
        @(Get-HMWindowlessProcs $s).Count | Should -Be 1
    }
    It 'Prozess mit Fenster zaehlt nicht' {
        $s = @([pscustomobject]@{ Id = 1; Name = 'notepad'; SameSession = $true; HasWindow = $true })
        @(Get-HMWindowlessProcs $s).Count | Should -Be 0
    }
    It 'andere Sitzung: Fensterzustand unbekannt, zaehlt nicht' {
        $s = @([pscustomobject]@{ Id = 1; Name = 'PowerToys'; SameSession = $false; HasWindow = $false })
        @(Get-HMWindowlessProcs $s).Count | Should -Be 0
    }
    It 'Unterprozesse eines Programms mit Fenster (gleicher Name) zaehlen nicht' {
        $s = @(
            [pscustomobject]@{ Id = 1; Name = 'chrome'; SameSession = $true; HasWindow = $true },
            [pscustomobject]@{ Id = 2; Name = 'chrome'; SameSession = $true; HasWindow = $false },
            [pscustomobject]@{ Id = 3; Name = 'PowerToys'; SameSession = $true; HasWindow = $false })
        $r = @(Get-HMWindowlessProcs $s)
        $r.Count | Should -Be 1
        $r[0].Id | Should -Be 3
    }
    It 'leere Eingabe ergibt nichts' {
        @(Get-HMWindowlessProcs @()).Count | Should -Be 0
        @(Get-HMWindowlessProcs $null).Count | Should -Be 0
    }
}

Describe 'Close-HMProcs: Programme ohne Fenster beenden' {
    BeforeEach { $script:Ctx = @{ IsRemote = $false; Account = '' } }
    It 'echter Prozess ohne Fenster wird nach dem hoeflichen Versuch beendet und gemeldet' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 20 $true)
        $left.Count | Should -Be 0
        Test-SaAlive $p.Id | Should -BeFalse
        $m = @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'hat kein Fenster \(Infobereich\) - wird beendet' })
        $m.Count | Should -Be 1
        "$($m[0].Msg)" | Should -Match 'ping'
    }
    It 'Prozess MIT Fenster wird ohne Force nie beendet (Fensterzustand vorgegeben)' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        Mock Invoke-HMTarget {
            if ("$Script" -match 'SameSession =') { return @([pscustomobject]@{ Id = [int]$ArgumentList[0][0]; Name = 'ping'; SameSession = $true; HasWindow = $true }) }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        @($left) | Should -Contain $p.Id
        Test-SaAlive $p.Id | Should -BeTrue
        @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'kein Fenster' }).Count | Should -Be 0
    }
    It 'ohne KillWindowless (alter Aufruf, z.B. App-Updates) bleibt das Verhalten unveraendert: kein Beenden' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 3)
        @($left) | Should -Contain $p.Id
        Test-SaAlive $p.Id | Should -BeTrue
    }
    It 'Abbrechen waehrend der Wartezeit: der Prozess wird nicht mehr hart beendet' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $job = New-SaJob; $job.Cancel = $true
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $true 3)
        Test-SaAlive $p.Id | Should -BeTrue
        @($left) | Should -Contain $p.Id
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    It 'Force (CloseForce) beendet wie bisher, ohne Meldung "kein Fenster"' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $true 2)
        $left.Count | Should -Be 0
        Test-SaAlive $p.Id | Should -BeFalse
        @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'kein Fenster' }).Count | Should -Be 0
        @($script:Ctx.LastForced) | Should -Be @('ping')
    }
    It 'Force mit KillWindowless (Schliessen in der Rueckfrage): Programm ohne Fenster geht schon nach rund 2 s zu, nicht erst am Ende' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        $job = New-SaJob
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $true 30 $true)
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 15
        $left.Count | Should -Be 0
        Test-SaAlive $p.Id | Should -BeFalse
        @($script:Ctx.LastKilled).Count | Should -Be 1
        @($script:Ctx.LastForced).Count | Should -Be 0
    }
    It 'Force mit KillWindowless: Programm, das sein Fenster behaelt (offene Rueckfrage), wird nach der Wartezeit beendet und in LastForced genannt' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { $r = @(& $Script @ArgumentList); foreach ($x in $r) { $x.HasWindow = $true }; return $r }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $true 3 $true)
        $left.Count | Should -Be 0
        Test-SaAlive $p.Id | Should -BeFalse
        @($script:Ctx.LastKilled).Count | Should -Be 0
        @($script:Ctx.LastForced) | Should -Be @('ping')
    }
    It 'Fehler beim Beenden erscheint als Warnzeile mit Fehlertext, der Prozess bleibt in der Rueckgabe' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        Mock Invoke-HMTarget {
            if ("$Script" -match "Result = 'Skipped'") { return @([pscustomobject]@{ Id = [int]$ArgumentList[0][0].Id; Name = 'ping'; Result = 'Failed'; Msg = 'Zugriff verweigert' }) }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        @($left) | Should -Contain $p.Id
        $w = @(Get-SaLog $job | Where-Object { $_.Lvl -eq 'Warning' -and "$($_.Msg)" -match 'liess sich nicht beenden: Zugriff verweigert' })
        $w.Count | Should -Be 1
    }
    It 'Beenden nach Prozessnummer: anderer Name oder andere Startzeit unter der Nummer wird NICHT beendet (Gone), derselbe Prozess schon (Killed)' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))[0]
        if ($st.HasWindow) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        $st.Start | Should -Not -Be 0
        $r1 = @(& $script:HMKillWindowlessScript @([pscustomobject]@{ Id = $p.Id; Name = 'anderer-name'; Start = $st.Start }))
        $r1[0].Result | Should -Be 'Gone'
        $r2 = @(& $script:HMKillWindowlessScript @([pscustomobject]@{ Id = $p.Id; Name = $st.Name; Start = ($st.Start + 12345678) }))
        $r2[0].Result | Should -Be 'Gone'
        Test-SaAlive $p.Id | Should -BeTrue
        $r3 = @(& $script:HMKillWindowlessScript @([pscustomobject]@{ Id = $p.Id; Name = $st.Name; Start = $st.Start }))
        $r3[0].Result | Should -Be 'Killed'
        $p.WaitForExit(5000) | Out-Null
        Test-SaAlive $p.Id | Should -BeFalse
    }
    It 'Close-HMProcs: Gone vom Kill-Skript wird gemeldet, Prozess bleibt, keine Warnung' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        Mock Invoke-HMTarget {
            if ("$Script" -match "Result = 'Skipped'") { return @([pscustomobject]@{ Id = [int]$ArgumentList[0][0].Id; Name = 'ping'; Result = 'Gone'; Msg = '' }) }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        @($left) | Should -Contain $p.Id
        @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'nicht mehr derselbe Prozess' }).Count | Should -Be 1
        @(Get-SaLog $job | Where-Object { $_.Lvl -eq 'Warning' }).Count | Should -Be 0
        @($script:Ctx.LastKilled).Count | Should -Be 0
    }
    It 'Zweite Pruefung: hatte das Programm beim Start ein Fenster und laeuft danach ohne Fenster weiter, wird der Rest beendet' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        $script:SaStateCalls = 0
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') {
                $script:SaStateCalls++
                $r = @(& $Script @ArgumentList)
                if ($script:SaStateCalls -eq 1) { foreach ($x in $r) { $x.HasWindow = $true } }
                return $r
            }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 6 $true)
        @($left).Count | Should -Be 0
        $script:SaStateCalls | Should -Be 2
        @($script:Ctx.LastKilled).Count | Should -Be 1
        Test-SaAlive $p.Id | Should -BeFalse
    }
    It 'Zweite Pruefung: zeigt das Programm dann noch ein Fenster, wird nichts beendet' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $script:SaStateCalls = 0
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { $script:SaStateCalls++; $r = @(& $Script @ArgumentList); foreach ($x in $r) { $x.HasWindow = $true }; return $r }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        $script:SaStateCalls | Should -Be 2   # beim Start und bei der zweiten Pruefung
        @($left) | Should -Contain $p.Id
        Test-SaAlive $p.Id | Should -BeTrue
        @($script:Ctx.LastKilled).Count | Should -Be 0
    }
    It 'Beenden schlaegt ganz fehl (Ausnahme): Warnzeile statt stiller Fehler' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        Mock Invoke-HMTarget {
            if ("$Script" -match "Result = 'Skipped'") { throw 'Verbindung getrennt' }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        [void](Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        @(Get-SaLog $job | Where-Object { $_.Lvl -eq 'Warning' -and "$($_.Msg)" -match 'Verbindung getrennt' }).Count | Should -Be 1
    }
}

Describe 'Enter-HMModule: Schliessen heisst wirklich zu (hoeflich bitten, dann beenden), nicht fuer Outlook' {
    BeforeEach {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'PowerToys'; Id = 77 }) }
        Mock Close-HMProcs { @() }
        $script:J = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false }
        $script:M = [pscustomobject]@{ Id = 'App_PowerToys'; Name = 'PowerToys'; Group = 'Apps'; CloseProcess = @('PowerToys'); CloseDefault = 'Close'; Items = @() }
    }
    It 'Entscheidung Close: hoeflich bitten, nach 10 s beenden, Programme ohne Fenster frueher (Force, KillWindowless, 10 s)' {
        $cat = @([pscustomobject]@{ Id = 'App_PowerToys'; CloseNoWindow = $true })
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = $cat } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $true -and $TimeoutSec -eq 10 }
    }
    It 'Entscheidung Close gilt fuer jedes Programm gleich, auch ohne Kennzeichen im Katalog' {
        $cat = @([pscustomobject]@{ Id = 'App_PowerToys' })
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = $cat } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $true -and $TimeoutSec -eq 10 }
    }
    It 'Nach der Wartezeit hart beendet: Aktion und Hinweis sagen es (Ungespeichertes verloren), Modul laeuft weiter' {
        Mock Close-HMProcs { $Ctx.LastForced = @('PowerToys'); @() }
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $script:M @{} 'Backup'
        $r.Skip | Should -BeFalse
        $r.ProcAction | Should -Be 'beendet (liess sich nicht schliessen)'
        @($r.Info | Where-Object { $_ -eq 'PowerToys liess sich nicht schliessen und wurde beendet - Ungespeichertes in diesem Programm ist verloren' }).Count | Should -Be 1
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'PowerToys beendet \(liess sich nicht schliessen\)$' }).Count | Should -Be 1
    }
    It 'Ohne Kennung des Zielbenutzers (Prozesse aller Benutzer zaehlen): nur hoeflich bitten, nie hart beenden' {
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = ''; AppCatalog = @() } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $KillWindowless -eq $false -and $TimeoutSec -eq 20 }
    }
    It 'Benutzer-Modus (eigene Sitzung): auch ohne Kennung wird beendet' {
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = ''; UserMode = $true; AppCatalog = @() } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $true }
    }
    It 'Konsolen (Windows Terminal) werden nur gebeten, nie hart beendet' {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'WindowsTerminal'; Id = 81 }) }
        $w = [pscustomobject]@{ Id = 'App_WindowsTerminal'; Name = 'Windows Terminal'; Group = 'Apps'; CloseProcess = @('WindowsTerminal'); Items = @() }
        [void](Enter-HMModule @{ ProcDecisions = @{ App_WindowsTerminal = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $w @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $KillWindowless -eq $false }
    }
    It 'Rueckfrage vor Backup und Restore bietet "notfalls beenden" nicht mehr an, der Hinweistext nennt 10 Sekunden und Outlook' {
        $ui = Get-Content -LiteralPath (Join-Path $script:Root 'Functions\UI-Apps.ps1') -Raw -Encoding UTF8
        $ui | Should -Match "@\(@\('Close', 'Schliessen'\), @\('Skip', 'Modul ueberspringen'\), @\('Copy', 'Trotzdem kopieren'\)\) \}"
        $ui | Should -Match 'Was nach 10 Sekunden noch laeuft, wird beendet'
        $ui | Should -Match 'werden nie beendet: bleibt Outlook offen'
    }
    It 'Browser-Modul (Gruppe Browser oder Chromium-Eintrag): ohne Fenster beenden erlaubt, auch ohne Katalog-Kennzeichen' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        Test-HMCloseNoWindow @{ } $b | Should -BeTrue
        $c = [pscustomobject]@{ Id = 'App_Brave'; Name = 'Brave'; Group = 'Apps'; CloseProcess = @('brave'); Items = @([pscustomobject]@{ Chromium = $true }) }
        Test-HMCloseNoWindow @{ } $c | Should -BeTrue
        $script:SaScan = 0
        Mock Get-HMRunningProcs { $script:SaScan++; if ($script:SaScan -eq 1) { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }) } else { @() } }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $true }
        $r.ProcAction | Should -Be 'geschlossen'
        $r.LockedHint | Should -BeFalse
        $script:SaScan | Should -Be 2   # nach dem Schliessen einmal nachgesehen, nichts neu gestartet
    }
    It 'Browser startet sich beim Schliessen ohne Fenster neu: nur beenden (keine Schliessen-Aufforderung), Aktion nennt es' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaScan = 0; $script:SaKill = 0
        Mock Get-HMRunningProcs { $script:SaScan++; if ($script:SaScan -eq 1) { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }) } elseif ($script:SaScan -eq 2) { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }, [pscustomobject]@{ Name = 'msedge'; Id = 91 }) } else { @() } }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++; $script:SaKillIds = @($ArgumentList[0] | ForEach-Object { [int]$_.Id }) }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        Should -Invoke Close-HMProcs -Times 1 -Exactly   # der Neustart bekommt keine Schliessen-Aufforderung
        $script:SaKill | Should -Be 1
        $script:SaKillIds | Should -Be @(90, 91)
        $r.Skip | Should -BeFalse
        $r.LockedHint | Should -BeTrue
        $r.ProcAction | Should -Be 'geschlossen, Neustart im Hintergrund beendet'
        @($r.Info | Where-Object { $_ -match 'laeuft nach dem Schliessen wieder' }).Count | Should -Be 0
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'hat sich ohne Fenster neu gestartet' }).Count | Should -Be 1
    }
    It 'Browser startet sich nach dem Beenden noch einmal: es wird nachgefasst, bis zweimal nichts mehr laeuft' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaScan = 0; $script:SaKill = 0
        # 1 vor dem Schliessen, 2 Neustart, 3 leer, 4 zweiter Neustart, 5 und 6 leer
        Mock Get-HMRunningProcs { $script:SaScan++; switch ($script:SaScan) { 1 { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }) } 2 { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }) } 4 { @([pscustomobject]@{ Name = 'msedge'; Id = 95 }) } default { @() } } }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++ }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        $script:SaKill | Should -Be 2
        $script:SaScan | Should -Be 6
        @($r.Warn).Count | Should -Be 0
        $r.ProcAction | Should -Be 'geschlossen, Neustart im Hintergrund beendet'
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'hat sich ohne Fenster neu gestartet' }).Count | Should -Be 1
    }
    It 'Browser laeuft ohne Fenster trotz Beenden weiter: Warnung mit Grund statt Hinweis, Modul wird trotzdem gesichert' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaKill = 0
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++; return @([pscustomobject]@{ Id = 90; Name = 'msedge'; Result = 'Failed'; Msg = 'Zugriff verweigert' }) }
        }
        $alt = $script:HMRespawnMaxSec; $script:HMRespawnMaxSec = 3
        try { $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup' } finally { $script:HMRespawnMaxSec = $alt }
        $script:HMRespawnMaxSec | Should -Be 12
        $script:SaKill | Should -BeGreaterThan 1
        $r.Skip | Should -BeFalse
        $r.LockedHint | Should -BeTrue
        @($r.Warn | Where-Object { $_ -match 'startet sich ohne Fenster immer wieder neu und liess sich nicht beenden \(Zugriff verweigert\)' }).Count | Should -Be 1
        @($r.Info | Where-Object { $_ -match 'laeuft nach dem Schliessen wieder' }).Count | Should -Be 0
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'msedge \(90\) liess sich nicht beenden: Zugriff verweigert' }).Count | Should -BeGreaterThan 0
    }
    It 'Browser laesst sich jedes Mal beenden, startet sich aber immer wieder: Warnung nennt die Zahl der Versuche' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { return @([pscustomobject]@{ Id = 90; Name = 'msedge'; Result = 'Killed'; Msg = '' }) }
        }
        $alt = $script:HMRespawnMaxSec; $script:HMRespawnMaxSec = 3
        try { $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup' } finally { $script:HMRespawnMaxSec = $alt }
        @($r.Warn | Where-Object { $_ -match 'startet sich ohne Fenster immer wieder neu \(\d+ mal beendet\)' }).Count | Should -Be 1
        @($r.Warn | Where-Object { $_ -match 'liess sich nicht beenden' }).Count | Should -Be 0
    }
    It 'Hilfsprozess endet zwischen Suchen und Zustandslesen: der Rest wird trotzdem beendet (kein stiller Abbruch)' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaScan = 0; $script:SaKill = 0; $script:SaKillIds = @()
        Mock Get-HMRunningProcs { $script:SaScan++; if ($script:SaScan -eq 1) { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }) } elseif ($script:SaScan -eq 2) { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }, [pscustomobject]@{ Name = 'msedge'; Id = 91 }) } else { @() } }
        Mock Invoke-HMTarget {
            # 91 ist beim Zustandslesen schon weg
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | Where-Object { [int]$_ -ne 91 } | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++; $script:SaKillIds = @($ArgumentList[0] | ForEach-Object { [int]$_.Id }) }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        $script:SaKill | Should -Be 1
        $script:SaKillIds | Should -Be @(90)
        @($r.Warn).Count | Should -Be 0
        $r.ProcAction | Should -Be 'geschlossen, Neustart im Hintergrund beendet'
    }
    It 'Abbrechen waehrend des Nachfassens: nichts wird mehr beendet, keine Warnung' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaKill = 0; $script:SaJob2 = New-SaJob
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { $script:SaJob2.Cancel = $true; return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++ }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:SaJob2 $b @{} 'Backup'
        $script:SaKill | Should -Be 0
        @($r.Warn).Count | Should -Be 0
    }
    It 'Browser zeigt beim Beenden ploetzlich ein Fenster (Skipped): Hinweis statt Warnung, kein weiteres Nachfassen' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaKill = 0
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 90 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = $false } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++; return @([pscustomobject]@{ Id = 90; Name = 'msedge'; Result = 'Skipped'; Msg = '' }) }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        $script:SaKill | Should -Be 1
        @($r.Warn).Count | Should -Be 0
        @($r.Info | Where-Object { $_ -match 'laeuft nach dem Schliessen wieder' }).Count | Should -Be 1
    }
    It 'Browser zeigt nach dem Schliessen wieder ein Fenster (vom Benutzer geoeffnet): nichts wird angefasst, Hinweis statt Fehler' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaKill = 0
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }, [pscustomobject]@{ Name = 'msedge'; Id = 79 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @($ArgumentList[0] | ForEach-Object { [pscustomobject]@{ Id = [int]$_; Name = 'msedge'; Start = [long]5; SameSession = $true; HasWindow = ([int]$_ -eq 78) } }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++ }
        }
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        Should -Invoke Close-HMProcs -Times 1 -Exactly
        $script:SaKill | Should -Be 0
        $r.Skip | Should -BeFalse
        $r.LockedHint | Should -BeTrue
        @($r.Info | Where-Object { $_ -match 'laeuft nach dem Schliessen wieder' }).Count | Should -Be 1
        $r.ProcAction | Should -Be 'geschlossen'
    }
    It 'Entfernter PC (Zustand andere Sitzung): Neustart wird nicht angefasst, nur Hinweis, keine lange Wartezeit' {
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaKill = 0
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 78 }) }
        Mock Invoke-HMTarget {
            if ("$Script" -match 'HasWindow = ') { return @([pscustomobject]@{ Id = 78; Name = 'msedge'; Start = [long]5; SameSession = $false; HasWindow = $false }) }
            if ("$Script" -match "Result = 'Skipped'") { $script:SaKill++ }
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Enter-HMModule @{ ProcDecisions = @{ Edge = 'CloseForce' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Backup'
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 6
        $script:SaKill | Should -Be 0
        Should -Invoke Close-HMProcs -Times 1 -Exactly
        @($r.Info | Where-Object { $_ -match 'laeuft nach dem Schliessen wieder' }).Count | Should -Be 1
    }
    It 'Kein Browser, und Browser im Restore: nach dem Schliessen wird nicht noch einmal gesucht' {
        $script:SaScan = 0
        Mock Get-HMRunningProcs { $script:SaScan++; @([pscustomobject]@{ Name = 'PowerToys'; Id = 77 }) }
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $script:M @{} 'Backup')
        $script:SaScan | Should -Be 1
        $b = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; Group = 'Browser'; CloseProcess = @('msedge'); Items = @() }
        $script:SaScan = 0
        [void](Enter-HMModule @{ ProcDecisions = @{ Edge = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $b @{} 'Restore')
        $script:SaScan | Should -Be 1
        Should -Invoke Close-HMProcs -Times 2 -Exactly -ParameterFilter { $Force -eq $true }
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $false }   # Restore eines Browsers: wie bisher
    }
    It 'ohne Katalog im Ctx wird Config\apps.default.json gelesen: nur PowerToys hat das Kennzeichen' {
        Test-HMCloseNoWindow @{ ToolRoot = $script:Root } $script:M | Should -BeTrue
        $names = @((Get-Content -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Apps | Where-Object { $_.CloseNoWindow -eq $true } | ForEach-Object { "$($_.Id)" })
        $names | Should -Be @('App_PowerToys')
        Test-HMCloseNoWindow @{ ToolRoot = $script:Root } ([pscustomobject]@{ Id = 'App_Everything'; CloseProcess = @('Everything') }) | Should -BeFalse
        Test-HMCloseNoWindow @{ } ([pscustomobject]@{ Id = 'Unbekannt' }) | Should -BeFalse
    }
    It 'eigener Eintrag in apps.json ohne Kennzeichen ueberschreibt den Standard (spaeter gewinnt)' {
        $tr = Join-Path $TestDrive 'tr'; New-Item -ItemType Directory -Path (Join-Path $tr 'Config') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $tr 'Config\apps.default.json') -Value '{"Apps":[{"Id":"App_X","CloseNoWindow":true}]}'
        Test-HMCloseNoWindow @{ ToolRoot = $tr } ([pscustomobject]@{ Id = 'App_X' }) | Should -BeTrue
        Set-Content -LiteralPath (Join-Path $tr 'Config\apps.json') -Value '{"Apps":[{"Id":"App_X"}]}'
        Test-HMCloseNoWindow @{ ToolRoot = $tr } ([pscustomobject]@{ Id = 'App_X' }) | Should -BeFalse
    }
    It 'Katalog-Editor behaelt CloseNoWindow beim Speichern (Extra), UI-AppEditor.ps1 unveraendert' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\UI-AppEditor.ps1'), [ref]$null, [ref]$null)
        foreach ($n in 'Get-HMAeList', 'ConvertTo-HMAeItem', 'ConvertTo-HMAeEntry', 'ConvertFrom-HMAeEntry') {
            $fd = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0]
            . ([scriptblock]::Create($fd.Extent.Text))
        }
        $a = (Get-Content -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Apps | Where-Object { $_.Id -eq 'App_PowerToys' }
        $back = ConvertFrom-HMAeEntry (ConvertTo-HMAeEntry $a)
        $back.CloseNoWindow | Should -BeTrue
    }
    It 'Programm laeuft trotz Beenden weiter (ohne Fehlertext): Modul uebersprungen, Warnung nennt keine entfallene Auswahl' {
        Mock Close-HMProcs { @(77) }
        Mock Invoke-HMTarget { @([pscustomobject]@{ Id = 77; Name = 'PowerToys'; SameSession = $true; HasWindow = $false }) }
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @([pscustomobject]@{ Id = 'App_PowerToys' }) } $script:J $script:M @{} 'Backup'
        $r.Skip | Should -BeTrue
        @($r.Warn).Count | Should -Be 1
        $r.Warn[0] | Should -Be 'PowerToys liess sich weder schliessen noch beenden - Modul uebersprungen. Programm selbst beenden.'
        $r.Warn[0] | Should -Not -Match 'notfalls'
    }
    It 'Beenden ohne Fenster gelungen: Meldung und Aktion sagen "beendet", nicht "geschlossen"' {
        Mock Close-HMProcs { $Ctx.LastKilled = @('PowerToys'); @() }
        $cat = @([pscustomobject]@{ Id = 'App_PowerToys'; CloseNoWindow = $true })
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = $cat } $script:J $script:M @{} 'Backup'
        $r.Skip | Should -BeFalse
        $r.ProcAction | Should -Be 'beendet (lief ohne Fenster)'
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'PowerToys beendet$' }).Count | Should -Be 1
        @($script:J.Log.ToArray() | Where-Object { "$($_.Msg)" -match 'PowerToys geschlossen' }).Count | Should -Be 0
    }
    It 'normal geschlossen (nichts beendet): weiter "geschlossen"' {
        Mock Close-HMProcs { @() }
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $script:M @{} 'Backup'
        $r.ProcAction | Should -Be 'geschlossen'
    }
    It 'Beenden gescheitert (z.B. Zugriff verweigert): Warnung rät "Programm selbst beenden", nicht "notfalls beenden"' {
        Mock Close-HMProcs { $Ctx.LastKillFailed = @('Zugriff verweigert'); @(77) }
        Mock Invoke-HMTarget { @([pscustomobject]@{ Id = 77; Name = 'PowerToys'; SameSession = $true; HasWindow = $false }) }
        $cat = @([pscustomobject]@{ Id = 'App_PowerToys'; CloseNoWindow = $true })
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = $cat } $script:J $script:M @{} 'Backup'
        $r.Warn[0] | Should -Be 'PowerToys laeuft ohne Fenster (Infobereich) und liess sich nicht beenden (Zugriff verweigert) - Modul uebersprungen. Programm selbst beenden.'
        $r.Warn[0] | Should -Not -Match 'notfalls'
    }
    It 'Programm mit Fenster, das auch das Beenden uebersteht: gleiche Warnung' {
        Mock Close-HMProcs { @(77) }
        Mock Invoke-HMTarget { @([pscustomobject]@{ Id = 77; Name = 'PowerToys'; SameSession = $true; HasWindow = $true }) }
        $r = Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1'; AppCatalog = @() } $script:J $script:M @{} 'Backup'
        $r.Warn[0] | Should -Be 'PowerToys liess sich weder schliessen noch beenden - Modul uebersprungen. Programm selbst beenden.'
    }
    It 'Outlook bleibt offen: wird nicht beendet, Modul uebersprungen, Warnung nennt den Grund' {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'OUTLOOK'; Id = 80 }) }
        Mock Close-HMProcs { @(80) }
        $o = [pscustomobject]@{ Id = 'Office'; Name = 'Office'; Group = 'Office'; CloseProcess = @('outlook'); CloseDefault = 'Copy'; RestoreClose = $true; Items = @() }
        $r = Enter-HMModule @{ ProcDecisions = @{ Office = 'Close' }; UserSid = 'S-1-5-21-1' } $script:J $o @{} 'Backup'
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $KillWindowless -eq $false -and $TimeoutSec -eq 60 }
        $r.Skip | Should -BeTrue
        $r.Warn[0] | Should -Be 'OUTLOOK liess sich nicht schliessen und wird nicht beendet (offene PST/OST koennten beschaedigt werden) - Modul uebersprungen. Programm selbst schliessen.'
    }
    It 'Entscheidung CloseForce: KillWindowless = false, Force wie bisher' {
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'CloseForce' }; UserSid = 'S-1-5-21-1' } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $true -and $KillWindowless -eq $false }
    }
    It 'Modul mit RestoreClose (Outlook): nie' {
        $o = [pscustomobject]@{ Id = 'Office'; Name = 'Office'; Group = 'Office'; CloseProcess = @('outlook'); CloseDefault = 'Copy'; RestoreClose = $true; Items = @() }
        [void](Enter-HMModule @{ ProcDecisions = @{ Office = 'Close' }; UserSid = 'S-1-5-21-1' } $script:J $o @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $KillWindowless -eq $false -and $TimeoutSec -eq 60 }
    }
    It 'Entscheidung CloseSoft (Restore Outlook): KillWindowless wird nicht gesetzt' {
        $o = [pscustomobject]@{ Id = 'Office'; Name = 'Office'; Group = 'Office'; CloseProcess = @('outlook'); CloseDefault = 'Copy'; RestoreClose = $true; Items = @() }
        $o | Add-Member -NotePropertyName RestoreCloseSkip -NotePropertyValue @('PST')
        [void](Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $script:J $o @{} 'Restore')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { -not $KillWindowless }
    }
}

Describe 'Get-HMUsmtAgeNote: USMT aelter als das Windows' {
    It 'aelter: Hinweis mit beiden Builds und dem Weg zur Loesung' {
        $n = Get-HMUsmtAgeNote -UsmtVersion '10.0.26100.1' -OsVersion '10.0.26300'
        $n | Should -Match 'USMT \(Build 26100\) ist aelter als dieses Windows \(Build 26300\)'
        $n | Should -Match 'Windows ADK'
        $n | Should -Match 'BIN\\USMT'
        $n | Should -Match 'Falls verfuegbar: neueres USMT'
    }
    It 'Aktivierungspaket auf demselben Grundstand: 22631 gegen 22621, 26200 gegen 26100, 19045 gegen 19041 ergeben keinen Hinweis' {
        Get-HMUsmtAgeNote '10.0.22621.1' '10.0.22631' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0.26100.1' '10.0.26200' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0.19041.1' '10.0.19045' | Should -BeNullOrEmpty
        foreach ($b in 19042, 19043, 19044) { Get-HMUsmtAgeNote '10.0.19041.1' "10.0.$b" | Should -BeNullOrEmpty }
    }
    It 'unbekannter hoeherer Build (26300 gegen 26100) und echt aelteres USMT (22621 gegen 26100) ergeben einen Hinweis mit den echten Builds' {
        Get-HMUsmtAgeNote '10.0.26100.1' '10.0.26300' | Should -Match 'Build 26100\) ist aelter als dieses Windows \(Build 26300\)'
        Get-HMUsmtAgeNote '10.0.22621.1' '10.0.26100' | Should -Match 'Build 22621\) ist aelter als dieses Windows \(Build 26100\)'
        Get-HMUsmtAgeNote '10.0.22621.1' '10.0.26200' | Should -Match 'Build 26200'
    }
    It 'Grundstand-Tabelle: Get-HMBaseBuild bildet ab, unbekannte Builds bleiben' {
        Get-HMBaseBuild 22631 | Should -Be 22621
        Get-HMBaseBuild 26300 | Should -Be 26300
        Get-HMBaseBuild 0 | Should -Be 0
    }
    It 'gleicher Build: kein Hinweis' { Get-HMUsmtAgeNote '10.0.26100.1' '10.0.26100' | Should -BeNullOrEmpty }
    It 'USMT neuer als Windows: kein Hinweis' { Get-HMUsmtAgeNote '10.0.26300.1' '10.0.26100' | Should -BeNullOrEmpty }
    It 'leere Versionen: kein Hinweis, kein Fehler' {
        Get-HMUsmtAgeNote '' '10.0.26300' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0.26100.1' '' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote $null $null | Should -BeNullOrEmpty
    }
    It 'unlesbare Versionen: kein Hinweis, kein Fehler' {
        { Get-HMUsmtAgeNote 'abc' '10.0.26300' } | Should -Not -Throw
        Get-HMUsmtAgeNote 'abc' '10.0.26300' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0' '10.0.26300' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0.26100.1' 'x.y.z' | Should -BeNullOrEmpty
        Get-HMUsmtAgeNote '10.0.99999999999999999999.1' '10.0.26300' | Should -BeNullOrEmpty
    }
    It 'eigene Bezeichnung fuer das Windows der Quelle' {
        (Get-HMUsmtAgeNote '10.0.22621.1' '10.0.26100' 'das Windows des gesicherten PCs') | Should -Match 'aelter als das Windows des gesicherten PCs \(Build 26100\)'
    }
    It 'Build mit fuehrenden Leerzeichen und vier Stellen wird gelesen' { ConvertTo-HMBuildNumber ' 10.0.26100.1234 ' | Should -Be 26100 }
}

Describe 'USMT-Hinweis im Backup und Restore: nur Protokollzeile (Info), kein Ergebnis' {
    BeforeAll {
        # Ausdruecke der Berichtszeile "USMT" aus Migration-Engine.ps1 (echter Code) zum Auswerten mit eigenen Werten
        $me = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\Migration-Engine.ps1'), [ref]$null, [ref]$null)
        $script:SaBackupFacts = @($me.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and "$($x.Left)" -eq '$facts' -and $x.Extent.Text -match "'Computer \(Quelle\)'" }, $true))[0].Extent.Text
        $script:SaRestoreUsmt = @($me.FindAll({ param($x) $x -is [System.Management.Automation.Language.IfStatementAst] -and $x.Extent.Text -like 'if ($Ctx.UsmtVersion)*' }, $true))[0].Extent.Text
    }
    BeforeEach {
        # entferntes Ziel nur zum Schein: kein Netzzugriff, keine Namensaufloesung (Aufrufe und Loeschen am UNC-Pfad attrappt)
        Mock Invoke-HMTarget { 'C:\Windows' }
        Mock Invoke-HMRobocopy { $null }
        Mock Remove-Item { }
    }
    It 'Backup: Hinweis genau einmal als Info-Zeile, Rueckgabewert und Status wie ohne Hinweis, Hinweis fuer den Bericht gemerkt' {
        $usmt = Join-Path $TestDrive 'usmt\amd64'; New-Item -ItemType Directory -Path $usmt -Force | Out-Null
        Mock Find-HMUsmt { $usmt }
        Mock Get-HMTargetOsVersion { '10.0.26300' }
        $mod = [pscustomobject]@{ Id = 'Usmt'; Name = 'Usmt' }
        $mk = { @{ IsRemote = $true; Computer = 'pc-test'; Account = 'TEST\a'; ToolRoot = $TestDrive; BackupPath = (Join-Path $TestDrive ('bk' + [guid]::NewGuid().ToString('N').Substring(0, 6))); Manifest = @{}; UsmtSkipped = @() } }
        Mock Get-HMUsmtVersion { '10.0.26100.1' }
        $ctx = & $mk; $job = New-SaJob
        $r = Backup-HMUsmt $ctx $job $mod
        $notes = @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'ist aelter als dieses Windows' })
        $notes.Count | Should -Be 1
        $notes[0].Lvl | Should -Be 'Info'
        "$($ctx.UsmtNote)" | Should -Match 'Build 26100'
        @(Get-SaLog $job | Where-Object { $_.Lvl -eq 'Warning' -and "$($_.Msg)" -match 'aelter als' }).Count | Should -Be 0
        # gleicher echter Aufruf mit nicht aelterem USMT: Status und Meldung des Ergebnisses sind identisch, die Hinweiszeile aendert sie nicht
        Mock Get-HMUsmtVersion { '10.0.26300.1' }
        $ctx2 = & $mk; $job2 = New-SaJob
        $r2 = Backup-HMUsmt $ctx2 $job2 $mod
        "$($r.Status)" | Should -Be "$($r2.Status)"
        "$($r.Msg)" | Should -Be "$($r2.Msg)"
        "$($r.Msg)" | Should -Not -Match 'aelter als dieses Windows'
        (Get-HMOverallStatus @($r) $false) | Should -Be (Get-HMOverallStatus @($r2) $false)
        @(@($r) | Where-Object { $_.Status -eq 'Warning' }).Count | Should -Be @(@($r2) | Where-Object { $_.Status -eq 'Warning' }).Count
    }
    It 'Backup ohne Hinweis, wenn USMT nicht aelter ist (auch Grundstand gleich): keine Zeile' {
        $usmt = Join-Path $TestDrive 'usmt2\amd64'; New-Item -ItemType Directory -Path $usmt -Force | Out-Null
        Mock Find-HMUsmt { $usmt }
        Mock Get-HMUsmtVersion { '10.0.22621.1' }
        Mock Get-HMTargetOsVersion { '10.0.22631' }
        $ctx = @{ IsRemote = $true; Computer = 'pc-test'; Account = 'TEST\a'; ToolRoot = $TestDrive; BackupPath = (Join-Path $TestDrive 'bk2'); Manifest = @{}; UsmtSkipped = @() }
        $job = New-SaJob
        [void](Backup-HMUsmt $ctx $job ([pscustomobject]@{ Id = 'Usmt'; Name = 'Usmt' }))
        @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'aelter als' }).Count | Should -Be 0
        "$($ctx.UsmtNote)" | Should -BeNullOrEmpty
    }
    It 'Restore: Ziel-Build und Quell-Build (Manifest) zaehlen, der neuere Grundstand gewinnt; eine Info-Zeile' {
        $usmt = Join-Path $TestDrive 'usmt3\amd64'; New-Item -ItemType Directory -Path $usmt -Force | Out-Null
        $bk = Join-Path $TestDrive 'bk3'; New-Item -ItemType Directory -Path (Join-Path $bk 'Usmt\STORE') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bk 'Usmt\STORE\USMT.MIG') -Value 'x'
        Mock Find-HMUsmt { $usmt }
        Mock Get-HMUsmtVersion { '10.0.22621.1' }
        Mock Get-HMTargetOsVersion { '10.0.22631' }
        Mock Invoke-HMTarget { 0 }
        $ctx = @{ IsRemote = $false; Computer = 'pc-test'; Account = 'TEST\a'; ToolRoot = $TestDrive; Threads = 2; UsmtSkipped = @()
            Backup = [pscustomobject]@{ Path = $bk; Legacy = $false; Account = 'TEST\a'; Manifest = [pscustomobject]@{ SourceOSVersion = '10.0.26100' } } }
        $job = New-SaJob
        try { [void](Restore-HMUsmt $ctx $job) } catch { }
        $notes = @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'ist aelter als' })
        $notes.Count | Should -Be 1
        "$($notes[0].Msg)" | Should -Match 'das Windows des gesicherten PCs \(Build 26100\)'
        $notes[0].Lvl | Should -Be 'Info'
    }
    It 'Berichtszeile USMT im Backup: Version plus " - Hinweis: ..." nur mit Hinweis' {
        $allBytes = 0; $verify = $null
        $m = @{ UsmtVersion = '10.0.26100.1'; SyncRoots = @(); Catalog = $null }
        $Ctx = @{ BackupPath = 'X'; UsmtNote = 'USMT (Build 26100) ist aelter als dieses Windows (Build 26300) - Test' }
        . ([scriptblock]::Create($script:SaBackupFacts))
        $facts['USMT'] | Should -Be 'Version 10.0.26100.1 - Hinweis: USMT (Build 26100) ist aelter als dieses Windows (Build 26300) - Test'
        $Ctx = @{ BackupPath = 'X' }
        . ([scriptblock]::Create($script:SaBackupFacts))
        $facts['USMT'] | Should -Be 'Version 10.0.26100.1'
    }
    It 'Berichtszeile USMT im Restore: Version plus " - Hinweis: ..." nur mit Hinweis' {
        $Ctx = @{ UsmtVersion = '10.0.22621.1'; UsmtNote = 'Hinweistext' }; $facts = [ordered]@{}
        . ([scriptblock]::Create($script:SaRestoreUsmt))
        $facts['USMT'] | Should -Be 'Version 10.0.22621.1 - Hinweis: Hinweistext'
        $Ctx = @{ UsmtVersion = '10.0.22621.1' }; $facts = [ordered]@{}
        . ([scriptblock]::Create($script:SaRestoreUsmt))
        $facts['USMT'] | Should -Be 'Version 10.0.22621.1'
    }
}

Describe 'Laufende Programme: Besitzer schnell aus dem Prozess-Token' {
    It 'eigener Prozess wird mit der eigenen Kennung gefunden' {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $me = (Get-Process -Id $PID).ProcessName
        $r = @(& $script:HMProcScript @($me) $sid $false)
        @($r | Where-Object { $_.Id -eq $PID }).Count | Should -Be 1
    }
    It 'fremde Kennung: eigener Prozess zaehlt nicht' {
        $me = (Get-Process -Id $PID).ProcessName
        $r = @(& $script:HMProcScript @($me) 'S-1-5-21-1-2-3-99999' $false)
        @($r | Where-Object { $_.Id -eq $PID }).Count | Should -Be 0
    }
    It 'viele Prozesse bleiben weit unter der Zeitgrenze (kein CIM-Aufruf je Prozess)' {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $ps = @(1..12 | ForEach-Object { Start-SaHidden })
        foreach ($p in $ps) { $script:SaPids.Add([int]$p.Id) }
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $r = @(& $script:HMProcScript @('ping') $sid $false)
            $sw.Stop()
            @($r | Where-Object { @($ps | ForEach-Object { $_.Id }) -contains $_.Id }).Count | Should -Be 12
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 6
        } finally { foreach ($p in $ps) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
    }
    It 'der Rueckfall ueber CIM ist noch vorhanden (Token nicht lesbar)' {
        "$script:HMProcScript" | Should -Match 'HMProcOwner'
        "$script:HMProcScript" | Should -Match 'GetOwnerSid'
    }
}
