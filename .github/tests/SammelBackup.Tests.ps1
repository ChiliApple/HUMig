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
    It 'Force (CloseForce) beendet wie bisher, ohne Meldung "kein Fenster"' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $true 2 $true)
        $left.Count | Should -Be 0
        Test-SaAlive $p.Id | Should -BeFalse
        @(Get-SaLog $job | Where-Object { "$($_.Msg)" -match 'kein Fenster' }).Count | Should -Be 0
    }
    It 'Fehler beim Beenden erscheint als Warnzeile mit Fehlertext, der Prozess bleibt in der Rueckgabe' {
        $p = Start-SaHidden; $script:SaPids.Add($p.Id)
        $st = @(& $script:HMProcStateScript ([int[]]@($p.Id)))
        if (-not @(Get-HMWindowlessProcs $st).Count) { Set-ItResult -Skipped -Because 'der Testprozess hat in dieser Sitzung ein Fenster'; return }
        Mock Invoke-HMTarget {
            if ("$Script" -match "Result = 'Skipped'") { return @([pscustomobject]@{ Id = [int]$ArgumentList[0][0]; Name = 'ping'; Result = 'Failed'; Msg = 'Zugriff verweigert' }) }
            & $Script @ArgumentList
        }
        $job = New-SaJob
        $left = @(Close-HMProcs $script:Ctx $job @([pscustomobject]@{ Id = $p.Id; Name = 'ping' }) $false 4 $true)
        @($left) | Should -Contain $p.Id
        $w = @(Get-SaLog $job | Where-Object { $_.Lvl -eq 'Warning' -and "$($_.Msg)" -match 'liess sich nicht beenden: Zugriff verweigert' })
        $w.Count | Should -Be 1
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

Describe 'Enter-HMModule: KillWindowless nur bei "Schliessen" ohne Force und nicht fuer Outlook' {
    BeforeEach {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'PowerToys'; Id = 77 }) }
        Mock Close-HMProcs { @() }
        $script:J = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false }
        $script:M = [pscustomobject]@{ Id = 'App_PowerToys'; Name = 'PowerToys'; Group = 'Apps'; CloseProcess = @('PowerToys'); CloseDefault = 'Close'; Items = @() }
    }
    It 'Entscheidung Close: KillWindowless = true' {
        [void](Enter-HMModule @{ ProcDecisions = @{ App_PowerToys = 'Close' }; UserSid = 'S-1-5-21-1' } $script:J $script:M @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $KillWindowless -eq $true -and $TimeoutSec -eq 20 }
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
