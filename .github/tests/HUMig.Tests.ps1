#Requires -Version 5.1
# Pester-Tests (Pester 5) fuer reine Logik-Funktionen von HUMig - laufen bei jedem Push auf GitHub (Windows PowerShell 5.1)

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    $script:AppRoot = $script:Root
    $script:ConfigDir = Join-Path $TestDrive 'Config'
    $script:LogDir = Join-Path $TestDrive 'Logs'
    . (Join-Path $script:Root 'Functions\Core-Update.ps1')
    . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
    . (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1')
    function New-HMRel($Tag, $Pre, $Assets = @(), $Draft = $false) {
        [pscustomobject]@{ tag_name = $Tag; prerelease = $Pre; draft = $Draft; published_at = '2026-10-01T08:00:00Z'; body = "Notiz $Tag"; assets = $Assets }
    }
}

Describe 'Update: Versionen und Kanal' {
    It 'erkennt Versionen aus Tags' {
        "$(ConvertTo-HMVersion 'v2.0.53')" | Should -Be '2.0.53'
        "$(ConvertTo-HMVersion '2.0.9')" | Should -Be '2.0.9'
        ConvertTo-HMVersion 'backup-20260101' | Should -BeNullOrEmpty
    }
    It 'sortiert numerisch (2.0.10 > 2.0.9) und ignoriert Entwuerfe' {
        $l = ConvertTo-HMReleaseList @((New-HMRel 'v2.0.9' $false), (New-HMRel 'v2.0.10' $false), (New-HMRel 'v2.0.99' $false @() $true), (New-HMRel 'backup-x' $false))
        @($l).Count | Should -Be 2
        "$($l[0].Version)" | Should -Be '2.0.10'
    }
    It 'Kanal Stabil nimmt nur freigegebene, Test auch Vorab-Releases' {
        $l = ConvertTo-HMReleaseList @((New-HMRel 'v2.0.54' $true), (New-HMRel 'v2.0.53' $false))
        (Select-HMRelease $l 'Stable').Tag | Should -Be 'v2.0.53'
        (Select-HMRelease $l 'Test').Tag | Should -Be 'v2.0.54'
        Select-HMRelease @() 'Stable' | Should -BeNullOrEmpty
    }
    It 'Signaturpflicht: nur Releases mit Pruefsumme und Signatur' {
        $m = [pscustomobject]@{ name = 'HUMig-files.sha256'; browser_download_url = 'https://x/m'; url = 'https://api/m' }
        $s = [pscustomobject]@{ name = 'HUMig-files.sha256.p7s'; browser_download_url = 'https://x/s'; url = 'https://api/s' }
        $l = ConvertTo-HMReleaseList @((New-HMRel 'v2.0.56' $false @($m)), (New-HMRel 'v2.0.55' $false @($m, $s)), (New-HMRel 'v2.0.54' $false @($s)))
        (Select-HMRelease $l 'Stable' -SignedOnly).Tag | Should -Be 'v2.0.55'
        (Select-HMRelease $l 'Stable').Tag | Should -Be 'v2.0.56'
        Select-HMRelease @(ConvertTo-HMReleaseList @(New-HMRel 'v2.0.56' $false @($m))) 'Test' -SignedOnly | Should -BeNullOrEmpty
    }
    It 'findet Pruefsummen- und Signatur-Datei im Release' {
        $a = @([pscustomobject]@{ name = 'HUMig-files.sha256'; browser_download_url = 'https://x/m'; url = 'https://api/m' }, [pscustomobject]@{ name = 'HUMig-files.sha256.p7s'; browser_download_url = 'https://x/s'; url = 'https://api/s' })
        $r = @(ConvertTo-HMReleaseList @(New-HMRel 'v2.0.53' $false $a))[0]
        $r.ManifestUrl | Should -Be 'https://x/m'
        $r.SignatureApi | Should -Be 'https://api/s'
    }
    It 'liest update.json (Standard: offizielle Quelle, Kanal Stabil, nur signiert)' {
        $d = Join-Path $TestDrive 'cfg1'; New-Item -ItemType Directory -Path $d -Force | Out-Null
        $c = Get-HMUpdateConfig $d
        $c.Channel | Should -Be 'Stable'; $c.Owner | Should -Be 'ChiliApple'
        $c.RequireSignature | Should -BeTrue; $c.DefaultSigner | Should -BeTrue; $c.SignerThumbprint | Should -Match '^[0-9A-F]{40}$'
        Set-Content (Join-Path $d 'update.json') '{"Channel":"Test","UseBranch":true}' -Encoding UTF8
        $c = Get-HMUpdateConfig $d
        $c.Channel | Should -Be 'Test'; $c.RequireSignature | Should -BeTrue; $c.UseBranch | Should -BeFalse
        Set-Content (Join-Path $d 'update.json') '{"AllowUnsigned":true,"UseBranch":true}' -Encoding UTF8
        $c = Get-HMUpdateConfig $d
        $c.RequireSignature | Should -BeFalse; $c.UseBranch | Should -BeTrue
        Set-Content (Join-Path $d 'update.json') '{"Owner":"Schule","Repo":"Eigen"}' -Encoding UTF8
        $c = Get-HMUpdateConfig $d
        $c.RequireSignature | Should -BeFalse; $c.SignerThumbprint | Should -Be ''
        Set-Content (Join-Path $d 'update.json') '{"Owner":"Schule","Repo":"Eigen","SignerThumbprint":"ab:cd ef"}' -Encoding UTF8
        $c = Get-HMUpdateConfig $d
        $c.RequireSignature | Should -BeTrue; $c.SignerThumbprint | Should -Be 'ABCDEF'; $c.DefaultSigner | Should -BeFalse
    }
}

Describe 'Update: Pruefsumme und Signatur' {
    It 'liest die Pruefsummen-Datei (sha256sum-Format)' {
        $m = ConvertFrom-HMManifest (('a' * 64) + "  Functions/X.ps1`n" + ('B' * 64) + " *Docs/a b.html`r`nkaputt")
        $m.Count | Should -Be 2
        $m['Docs/a b.html'] | Should -Be ('b' * 64)
    }
    It 'berechnet SHA256 wie Get-FileHash' {
        $f = Join-Path $TestDrive 'h.bin'; [System.IO.File]::WriteAllBytes($f, [byte[]](1..200))
        Get-HMFileSha256 $f | Should -Be (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLower()
    }
    It 'prueft die Signatur (gueltig / anderes Zertifikat / veraendert / fehlt)' {
        try { Add-Type -AssemblyName System.Security -ErrorAction Stop } catch { }
        $cert = $null; $fromStore = $false
        try {
            if (Get-Command New-SelfSignedCertificate -ErrorAction SilentlyContinue) {
                $cert = New-SelfSignedCertificate -Subject 'CN=HUMig CI Test' -Type CodeSigningCert -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddDays(1)
                $fromStore = $true
            } else {
                $rsa = [System.Security.Cryptography.RSA]::Create(2048)
                $req = New-Object System.Security.Cryptography.X509Certificates.CertificateRequest -ArgumentList 'CN=HUMig CI Test', $rsa, ([System.Security.Cryptography.HashAlgorithmName]::SHA256), ([System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
                $cert = $req.CreateSelfSigned((Get-Date).AddDays(-1), (Get-Date).AddDays(1))
            }
            $man = [System.Text.Encoding]::UTF8.GetBytes(('a' * 64) + "  HUMig.ps1`n")
            $ci = New-Object System.Security.Cryptography.Pkcs.ContentInfo -ArgumentList (, [byte[]]$man)
            $cms = New-Object System.Security.Cryptography.Pkcs.SignedCms -ArgumentList $ci, $true
            $cms.ComputeSignature((New-Object System.Security.Cryptography.Pkcs.CmsSigner -ArgumentList $cert), $true)
            $sig = $cms.Encode()
            Test-HMManifestSignature $man $sig $cert.Thumbprint | Should -BeNullOrEmpty
            Test-HMManifestSignature $man $sig ('0' * 40) | Should -Match 'anderen Zertifikat'
            $man2 = [System.Text.Encoding]::UTF8.GetBytes(('b' * 64) + "  HUMig.ps1`n")
            Test-HMManifestSignature $man2 $sig $cert.Thumbprint | Should -Match 'ungueltig'
            Test-HMManifestSignature $man $null $cert.Thumbprint | Should -Match 'keine Signatur'
            Test-HMManifestSignature $man $sig '' | Should -Match 'Fingerabdruck'
            # Signieren wie in HUMig (Release signieren)
            $sig2 = New-HMManifestSignature $man $cert
            Test-HMManifestSignature $man $sig2 $cert.Thumbprint | Should -BeNullOrEmpty
            if ($fromStore) { (Get-HMSigningCert $cert.Thumbprint).Thumbprint | Should -Be $cert.Thumbprint }
            Get-HMSigningCert ('0' * 40) | Should -BeNullOrEmpty
        } finally { if ($fromStore -and $cert) { Remove-Item -LiteralPath "Cert:\CurrentUser\My\$($cert.Thumbprint)" -Force -ErrorAction SilentlyContinue } }
    }
}

Describe 'Server-Backup: Hilfsfunktionen' {
    It 'Dauer lesbar' {
        Format-HMDuration 372 | Should -Be '6 h 12 min'
        Format-HMDuration 5.5 | Should -Be '5 min 30 s'
        Format-HMDuration 45 | Should -Be '45 min'
        Format-HMDuration 0.5 | Should -Be '30 s'
    }
    It 'Archiv-Platten (Prefix-A1, -A2 ...)' {
        Test-HMSbArchiveLabel 'HUMIG-GYM-A1' 'HUMIG-GYM' | Should -BeTrue
        Test-HMSbArchiveLabel 'humig-gym-a12' 'HUMIG-GYM' | Should -BeTrue
        Test-HMSbArchiveLabel 'HUMIG-GYM-1' 'HUMIG-GYM' | Should -BeFalse
        Test-HMSbArchiveLabel 'HUMIG-GYMA-1' 'HUMIG-GYM' | Should -BeFalse
        Test-HMSbArchiveLabel 'X-A2' '' | Should -BeTrue
    }
    It 'Nach Sicherung je Platte (auswerfen/offline)' {
        $p = ConvertTo-HMSbProfile ([pscustomobject]@{ Name = 'Gym'; DiskPrefix = 'HUMIG-GYM'; Disks = 2; DiskAfter = [pscustomobject]@{ 'HUMIG-GYM-1' = 'Eject'; 'HUMIG-GYM-2' = 'Unsinn' } })
        Get-HMSbAfterMode $p 'humig-gym-1' | Should -Be 'Eject'
        Get-HMSbAfterMode $p 'HUMIG-GYM-2' | Should -Be ''
        Get-HMSbAfterMode ([pscustomobject]@{ DiskAfter = @{ 'A' = 'Offline' } }) 'a' | Should -Be 'Offline'
    }
    It 'VMs mit Dateien auf C: (Host-System)' {
        $v = @(
            [pscustomobject]@{ Name = 'DC'; Paths = @('D:\Hyper-V\DC.vhdx'); VmPath = 'D:\Hyper-V'; ConfigPath = 'D:\Hyper-V' },
            [pscustomobject]@{ Name = 'WSUS'; Paths = @('C:\VMs\wsus.vhdx', 'D:\x.vhdx'); VmPath = 'D:\VMs'; ConfigPath = 'D:\VMs' },
            [pscustomobject]@{ Name = 'Print'; Paths = @('D:\p.vhdx'); VmPath = 'C:\ProgramData\Microsoft\Windows\Hyper-V'; ConfigPath = 'C:\ProgramData\Microsoft\Windows\Hyper-V' })
        $l = @(Get-HMSbSysDriveVms $v 'C:')
        $l.Count | Should -Be 2
        @($l | Where-Object { -not $_.ConfigOnly }).Name | Should -Be 'WSUS'
        @($l | Where-Object { $_.ConfigOnly }).Name | Should -Be 'Print'
        Format-HMSbSysDriveVms (Get-HMSbSysDriveVms @($v[0]) 'C:') 'C:' | Should -Be ''
    }
    It 'Veto-Grund beim Auswerfen' {
        Format-HMSbVeto 'CR 23, Veto 5 STORAGE\Volume' | Should -Match 'noch geoeffnet'
        Format-HMSbVeto 'Geraet nicht gefunden' | Should -Be 'Geraet nicht gefunden'
    }
    It 'Plattenstatus: Rotation, Archiv faellig, Hinweise' {
        $now = Get-Date
        $e = { param($d, $disk, $st = 'OK') [pscustomobject]@{ Date = $now.AddDays(-$d).ToString('yyyy-MM-dd HH:mm'); Profile = 'Gym'; Disk = $disk; Status = $st } }
        $p = ConvertTo-HMSbProfile ([pscustomobject]@{ Name = 'Gym'; DiskPrefix = 'HUMIG-GYM'; Disks = 3; ArchiveDisks = 2; ArchiveDays = 30 })
        $m = Get-HMSbDiskStatus $p @((& $e 0 'HUMIG-GYM-1' 'Error'), (& $e 1 'HUMIG-GYM-1'), (& $e 8 'HUMIG-GYM-2'), (& $e 20 'HUMIG-GYM-3'), (& $e 10 'HUMIG-GYM-A1'), (& $e 50 'HUMIG-GYM-A2'))
        @($m.Rotation).Count | Should -Be 3
        @($m.Archive).Count | Should -Be 2
        @($m.Rotation[2].Tags | ForEach-Object { $_.Text }) | Should -Contain 'naechste laut Rotation'
        @($m.Rotation[0].Tags | ForEach-Object { $_.Text }) | Should -Contain 'letzter Lauf fehlgeschlagen'
        $m.Rotation[2].Dot | Should -Be '#FFFAB387'
        @($m.Archive[1].Tags | ForEach-Object { $_.Text }) | Should -Contain 'naechste in 20 Tagen'
        $m2 = Get-HMSbDiskStatus $p @()
        @($m2.Hints | ForEach-Object { $_.Text }) -join ' ' | Should -Match 'Noch keine erfolgreiche Sicherung'
        @($m2.Archive[0].Tags | ForEach-Object { $_.Text }) | Should -Contain 'faellig'
    }
}

Describe 'App-Updates (WinGet)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1')
        function global:Get-WinGetPackage { param($Source) }
        function global:Update-WinGetPackage { param($Id, $Source, $MatchOption, $Mode, [switch]$IncludeUnknown) }
        if (-not (Get-Command Write-HMLog -ErrorAction SilentlyContinue)) { function global:Write-HMLog($Job, $Msg, $Lvl) { } }
        if (-not (Get-Command Test-HMCancel -ErrorAction SilentlyContinue)) { function global:Test-HMCancel($Job) { $false } }
    }
    It 'Ausnahmen: Muster auf Paket-ID oder Name' {
        $ex = @([pscustomobject]@{ Pattern = 'Microsoft.Edge*'; Reason = 'selbst' }, [pscustomobject]@{ Pattern = '*Next-Exam*'; Reason = 'Pruefung' })
        (Find-HMAuExclusion ([pscustomobject]@{ Id = 'Microsoft.EdgeWebView2Runtime'; Name = 'WebView2' }) $ex).Reason | Should -Be 'selbst'
        (Find-HMAuExclusion ([pscustomobject]@{ Id = 'X.Y'; Name = 'Next-Exam 1.4' }) $ex).Reason | Should -Be 'Pruefung'
        Find-HMAuExclusion ([pscustomobject]@{ Id = 'Mozilla.Firefox'; Name = 'Mozilla Firefox' }) $ex | Should -BeNullOrEmpty
    }
    It 'Ergebnis lesbar' {
        Format-HMAuResult 'Ok' 0 0 $false | Should -Be 'aktualisiert'
        Format-HMAuResult 'Ok' 0 0 $true | Should -Match 'Neustart'
        Format-HMAuResult 'InstallError' 1603 0 $false | Should -Match '1603.*Programm laeuft'
    }
    It 'winget.exe-Code (als SYSTEM) lesbar' {
        (Format-HMAuCliResult 0 '').Ok | Should -BeTrue
        $r = Format-HMAuCliResult -1978335189 ''
        $r.Ok | Should -BeFalse; $r.Text | Should -Match '0x8A15002B'
        $r = Format-HMAuCliResult -1978334967 ''
        $r.Ok | Should -BeTrue; $r.Reboot | Should -BeTrue
        (Format-HMAuCliResult 5 'Zugriff verweigert').Text | Should -Match 'Zugriff verweigert'
    }
    It 'Aktualisieren: je PC ein Auftrag, Uebersprungen bei laufendem Programm, Ergebnis je PC' {
        $global:AuCall = $null
        Mock Invoke-HMAuTarget {
            $global:AuCall = @{ Computers = @($Computers); Op = $Op; Payload = $Payload }
            $out = @{}
            foreach ($k in @($Payload.ByPc.Keys)) {
                $res = @(foreach ($i in @($Payload.ByPc[$k].Items)) {
                        if ($i.Id -eq 'A.A') { [pscustomobject]@{ Id = 'A.A'; Status = 'Cli'; Code = -1978334967; Text = '' } }
                        elseif ($i.Id -eq 'B.B') { [pscustomobject]@{ Id = 'B.B'; Status = 'InstallError'; InstallerErrorCode = 1603; ExtendedErrorCode = 0; Reboot = $false } }
                    })
                $out[$k] = [pscustomobject]@{ Results = $res; Errors = @() }
            }
            $out
        }
        $job = @{ Log = $null; Progress = 0; Status = ''; Cancel = $false; Result = $null }
        $lk = "$env:COMPUTERNAME".ToUpper()
        $ctx = @{ Op = 'Update'; ByPc = @{
                $lk = @{ UserSid = 'S-1-5-21-1'; UserAccount = 'PC\lehrer'; Items = @(
                        [pscustomobject]@{ Id = 'A.A'; Name = 'Alpha'; Source = 'winget'; Installed = '1'; Available = '2'; Scope = 'Machine' },
                        [pscustomobject]@{ Id = 'C.C'; Name = 'Gamma'; Source = 'winget'; Installed = '1'; Available = '2'; Scope = 'User' }) }
                'PC-R2' = @{ UserSid = ''; UserAccount = ''; Items = @([pscustomobject]@{ Id = 'B.B'; Name = 'Beta'; Source = 'winget'; Installed = '1'; Available = '2'; Scope = 'Machine' }) }
            }
            Running = @([pscustomobject]@{ Id = 'C.C'; Name = 'Gamma'; Running = 'gamma (1)'; Procs = @() }); ProcDecisions = @{ 'C.C' = 'Skip' }
        }
        Start-HMAppUpdate -Ctx $ctx -Job $job
        $global:AuCall.Op | Should -Be 'Update'
        @($global:AuCall.Computers).Count | Should -Be 2
        @($global:AuCall.Payload.ByPc[$lk].Items).Count | Should -Be 1   # Gamma uebersprungen
        $it = @($job.Result.Items)
        $it.Count | Should -Be 3
        ($it | Where-Object Id -eq 'A.A').Status | Should -Be 'OK'
        ($it | Where-Object Id -eq 'A.A').Computer | Should -Be $lk
        ($it | Where-Object Id -eq 'B.B').Computer | Should -Be 'PC-R2'
        ($it | Where-Object Id -eq 'B.B').Text | Should -Match '1603'
        ($it | Where-Object Id -eq 'C.C').Status | Should -Be 'Skipped'
        $job.Result.Status | Should -Be 'Warning'
        $job.Result.Reboot | Should -BeTrue
    }
    It 'Ziel-Skripte: gueltige Syntax, Ziel-PC findet seinen Auftrag' {
        foreach ($f in 'AppUpdates-Target.ps1', 'AppUpdates-Auto.ps1', 'AppUpdates-Worker.ps1') {
            $t = $null; $e = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root "Functions\$f"), [ref]$t, [ref]$e)
            @($e).Count | Should -Be 0
        }
        Get-HMAuPcKey 'localhost' | Should -Be "$env:COMPUTERNAME".ToUpper()
        Get-HMAuPcKey 'pc-01.schule.local' | Should -Be 'PC-01.SCHULE.LOCAL'
        (Format-HMAuCliResult -1978335215 '').Text | Should -Match 'Pruefsumme'
    }
    It 'WinGet-Modul im eigenen Prozess: Ausgabe, Ergebnis, Fehler, Absturz, Zeitlimit (HUMig bleibt offen)' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        $lines = New-Object System.Collections.Generic.List[string]
        $r = Invoke-HMAuIsolated "L 'Info' 'eins'; L 'Success' 'zwei|drei'; [Console]::Out.WriteLine('R|1.2.3')" 60 { param($m, $l) $lines.Add("$l=$m") }
        $r.Ok | Should -BeTrue
        $r.Result | Should -Be '1.2.3'
        @($lines) | Should -Be @('Info=eins', 'Success=zwei|drei')
        $r = Invoke-HMAuIsolated "throw 'kaputt'" 60
        $r.Ok | Should -BeFalse; $r.Crashed | Should -BeFalse; $r.Error | Should -Be 'kaputt'
        $r = Invoke-HMAuIsolated "[Environment]::FailFast('Test')" 60
        $r.Ok | Should -BeFalse; $r.Crashed | Should -BeTrue
        (Format-HMAuCrash $r) | Should -Match 'abgestuerzt \(Code 0x[0-9A-F]{8}\)'
        $r = Invoke-HMAuIsolated 'Start-Sleep -Seconds 60' 2
        $r.TimedOut | Should -BeTrue; $r.Crashed | Should -BeFalse
        $r = Invoke-HMAuIsolated 'Start-Sleep -Seconds 60' 60 -Job @{ Cancel = $true }
        $r.Cancelled | Should -BeTrue; $r.Ok | Should -BeFalse
    }
    It 'WinGet-Modul wird nie im HUMig-Prozess geladen (Status, Einrichten, Ziel-PC)' {
        $eng = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1') -Raw -Encoding UTF8
        $st = [regex]::Match($eng, '(?s)function Get-HMAuState \{.*?\n\}').Value
        $st | Should -Not -BeNullOrEmpty
        $st | Should -Not -Match '(?m)^\s*Import-Module \$script:HMAuModule'
        $st | Should -Match 'Invoke-HMAuIsolated'
        $in = [regex]::Match($eng, '(?s)function Install-HMAuWinGet\(\$Job\) \{.*?(?=\r?\n# ---|\r?\nfunction )').Value
        $in | Should -Match 'Invoke-HMAuIsolated'
        $in = $in -replace '(?s)@".*?\n"@', ''   # Skript fuer den eigenen Prozess (Here-String) zaehlt nicht
        $in | Should -Not -Match '(?m)^\s*(Import-Module|Repair-WinGetPackageManager|Assert-WinGetPackageManager)\b'
        $tg = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw -Encoding UTF8
        $tw = [regex]::Match($tg, '(?s)function Install-TWinGet \{.*?\n\}').Value
        $tw | Should -Match 'EncodedCommand'
        $tw | Should -Not -Match '(?m)^\s*(Import-Module|Repair-WinGetPackageManager)\b'
    }
    It 'Zeitplan lesen (ScheduleGet): Protokoll des Zeitplans wird schnell zu JSON, Zeilen als reine Zeichenketten' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        # Ziel-Skript in eigenem Prozess mit Zeitgrenze (haengt es, wird der Prozess beendet); ProgramData zeigt in den Testordner
        $pd = Join-Path $TestDrive 'PD'
        $ad = Join-Path $pd 'HUMig\AppUpdates\auto'
        New-Item -ItemType Directory -Path $ad -Force | Out-Null
        $want = @(1..100 | ForEach-Object { '25.11.2026 03:{0:00} Programm {1}: aktualisiert (Ä Ö Ü ß)' -f ($_ % 60), $_ })
        [System.IO.File]::WriteAllLines((Join-Path $ad 'log.txt'), [string[]]$want, (New-Object System.Text.UTF8Encoding $true))
        $tg = Join-Path $script:Root 'Functions\AppUpdates-Target.ps1'
        $sc = "`$env:ProgramData = '$($pd -replace "'", "''")'`n" +
        "foreach (`$o in @(& '$($tg -replace "'", "''")' -Op 'ScheduleGet' -Payload @{})) { if (`"`$(`$o.HMAu)`" -eq 'R') { [Console]::Out.WriteLine('R|' + `$o.J) } }"
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-HMAuIsolated $sc 60
        $sw.Stop()
        $r.TimedOut | Should -BeFalse -Because "nach $([int]$sw.Elapsed.TotalSeconds) s abgebrochen"
        $r.Ok | Should -BeTrue -Because "$($r.Error)"
        $j = $r.Result | ConvertFrom-Json
        @($j.Errors).Count | Should -Be 0
        $log = @($j.Log)
        $log.Count | Should -Be 80
        foreach ($l in $log) { $l | Should -BeOfType [string] }
        $log[79] | Should -Be $want[99]
        $log[0] | Should -Be $want[20]
    }
}

Describe 'Migration: Robocopy-Auswertung' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
    }
    It 'Zusammenfassung: Fehler und Extras (nur im Backup) werden gelesen' {
        $t = @'
               Insgesamt   KopiertÜbersprungenKeine Übereinstimmung    FEHLER    Extras
    Verzeich.:        12         0        12         0         0         1
      Dateien:       120        10       105         0         5         7
        Bytes:    100000     20000     70000         0     10000      3000
'@
        $s = Get-HMRobocopySummary $t
        $s.FilesTotal | Should -Be 120
        $s.FilesFailed | Should -Be 5
        $s.FilesExtra | Should -Be 7
        $s.BytesCopied | Should -Be 20000
    }
    It 'Zusammenfassung ohne Extras-Spalte (aeltere Ausgabe) bleibt lesbar' {
        $s = Get-HMRobocopySummary '   Files :  3  1  2  0  0'
        $s.FilesTotal | Should -Be 3
        $s.FilesExtra | Should -Be 0
    }
}

Describe 'Schutz von ProgramData\HUMig (Core-Protect.ps1)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $script:OldPD = $env:ProgramData
        function Get-HMTestAcl([string]$Path) {
            $a = [System.IO.Directory]::GetAccessControl($Path)
            [pscustomobject]@{
                Protected = $a.AreAccessRulesProtected
                Owner = $a.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
                Rules = @($a.GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]) | ForEach-Object { "$($_.IdentityReference.Value)=$($_.FileSystemRights)" } | Sort-Object)
            }
        }
    }
    AfterEach { $env:ProgramData = $script:OldPD }
    It 'legt den Ordner an: Besitzer Administratoren, Vererbung aus, nur SYSTEM/Admins schreiben, Benutzer lesen' {
        if (-not $script:IsAdmin) { Set-ItResult -Skipped -Because 'braucht Administratorrechte'; return }
        $env:ProgramData = Join-Path $TestDrive 'pd1'; New-Item -ItemType Directory -Path $env:ProgramData -Force | Out-Null
        Protect-HMDataDir | Should -Match 'abgesichert'
        $a = Get-HMTestAcl (Join-Path $env:ProgramData 'HUMig')
        $a.Protected | Should -BeTrue
        $a.Owner | Should -Be 'S-1-5-32-544'
        ($a.Rules -join ';') | Should -Be 'S-1-5-18=FullControl;S-1-5-32-544=FullControl;S-1-5-32-545=ReadAndExecute, Synchronize'
        Protect-HMDataDir | Should -BeNullOrEmpty   # zweiter Aufruf: schon geschuetzt, nichts zu tun
    }
    It 'entfernt Verknuepfungen nur als Link (Ziel bleibt) und setzt Rechte im Inhalt zurueck' {
        if (-not $script:IsAdmin) { Set-ItResult -Skipped -Because 'braucht Administratorrechte'; return }
        $env:ProgramData = Join-Path $TestDrive 'pd2'
        $root = Join-Path $env:ProgramData 'HUMig'
        $outside = Join-Path $TestDrive 'aussen'; New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'wichtig.txt') -Value 'bleibt'
        New-Item -ItemType Directory -Path (Join-Path $root 'AppUpdates\auto') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'AppUpdates\auto\auto.ps1') -Value 'x'
        New-Item -ItemType Junction -Path (Join-Path $root 'Link') -Target $outside | Out-Null
        # wie ein Benutzer-Eintrag aus alten Versionen: Schreib-/Loeschrecht fuer Benutzer
        $null = & icacls.exe (Join-Path $root 'AppUpdates') /grant '*S-1-5-32-545:(OI)(CI)M'
        $null = & icacls.exe $root /grant '*S-1-5-32-545:(OI)(CI)(RX,D)'
        Protect-HMDataDir | Should -Match 'abgesichert'
        Test-Path -LiteralPath (Join-Path $root 'Link') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $outside 'wichtig.txt') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $root 'AppUpdates\auto\auto.ps1') | Should -BeTrue
        $s = Get-HMTestAcl (Join-Path $root 'AppUpdates')
        $s.Protected | Should -BeFalse
        @($s.Rules).Count | Should -Be 0          # keine eigenen Eintraege mehr, nur geerbte
        $s.Owner | Should -Be 'S-1-5-32-544'
        (Get-HMTestAcl $root).Rules -join ';' | Should -Not -Match 'S-1-5-32-545=.*(Modify|Delete)'
    }
    It 'ist die Wurzel selbst eine Verknuepfung, wird nur der Link entfernt' {
        if (-not $script:IsAdmin) { Set-ItResult -Skipped -Because 'braucht Administratorrechte'; return }
        $env:ProgramData = Join-Path $TestDrive 'pd3'; New-Item -ItemType Directory -Path $env:ProgramData -Force | Out-Null
        $tgt = Join-Path $TestDrive 'ziel3'; New-Item -ItemType Directory -Path $tgt -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $tgt 'daten.txt') -Value 'bleibt'
        New-Item -ItemType Junction -Path (Join-Path $env:ProgramData 'HUMig') -Target $tgt | Out-Null
        Protect-HMDataDir | Should -Match 'abgesichert'
        ((Get-Item -LiteralPath (Join-Path $env:ProgramData 'HUMig') -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) | Should -Be 0
        Test-Path -LiteralPath (Join-Path $tgt 'daten.txt') | Should -BeTrue
        (Get-HMTestAcl $tgt).Protected | Should -BeFalse   # Ziel unveraendert
    }
    It 'Invoke-HMTargetProtected: Absicherung vor dem Skript, Argumente kommen an' {
        if (-not $script:IsAdmin) { Set-ItResult -Skipped -Because 'braucht Administratorrechte'; return }
        $env:ProgramData = Join-Path $TestDrive 'pd4'; New-Item -ItemType Directory -Path $env:ProgramData -Force | Out-Null
        $r = Invoke-HMTargetProtected @{ IsRemote = $false } { param($a, $b) "$a|$b|$HMProtected" } @('x', 'y z')
        $r | Should -Be 'x|y z|True'
        (Get-HMTestAcl (Join-Path $env:ProgramData 'HUMig')).Protected | Should -BeTrue
        Invoke-HMTargetProtected @{ IsRemote = $false; UserMode = $true } { param($a) "um:$a" } @('1') | Should -Be 'um:1'
    }
    Context 'Profil-Sicherung pruefen (Test-HMProfileBackup)' {
        BeforeAll {
            $script:Bd = Join-Path $TestDrive 'ProfilSicherung'; New-Item -ItemType Directory -Path $script:Bd -Force | Out-Null
            $script:Sid = 'S-1-5-21-111-222-333-1001'
            function New-HMTestReg([string]$Sid, [string]$Img, [string]$Key = '') {
                if (-not $Key) { $Key = "HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid" }
                $hex = (@([System.Text.Encoding]::Unicode.GetBytes($Img + [char]0)) | ForEach-Object { '{0:x2}' -f $_ }) -join ','
                $f = Join-Path $script:Bd "ProfileList_$($Sid)_20261010_120000.reg"
                $txt = "Windows Registry Editor Version 5.00`r`n`r`n[$Key]`r`n`"ProfileImagePath`"=hex(2):$($hex.Substring(0, 30))\`r`n  $($hex.Substring(30))`r`n`"Flags`"=dword:00000000`r`n"
                Set-Content -LiteralPath $f -Value $txt -Encoding Unicode
                return $f
            }
            function New-HMTestBackup([string]$Sid, [string]$Path, [string]$Reg) {
                [pscustomobject]@{ Sid = $Sid; Path = $Path; AltPath = "$Path.alt_20261010_120000"; Reg = $Reg }
            }
            $script:Json = Join-Path $script:Bd "Profil_$($script:Sid)_20261010_120000.json"
        }
        It 'echte Sicherung (wie von Profil erneuern angelegt) ist gueltig' {
            $reg = New-HMTestReg $script:Sid '%SystemDrive%\Users\max'
            $b = New-HMTestBackup $script:Sid "$env:SystemDrive\Users\max" $reg
            Test-HMProfileBackup $b $script:Json $script:Bd "$env:SystemDrive\Users" | Should -BeNullOrEmpty
        }
        It 'Entra-ID-SID ist gueltig' {
            $sid = 'S-1-12-1-111-222-333-444'
            $reg = New-HMTestReg $sid "$env:SystemDrive\Users\eva"
            $b = New-HMTestBackup $sid "$env:SystemDrive\Users\eva" $reg
            Test-HMProfileBackup $b (Join-Path $script:Bd "Profil_$($sid)_20261010_120000.json") $script:Bd "$env:SystemDrive\Users" | Should -BeNullOrEmpty
        }
        It 'lehnt Faelschungen ab' {
            $reg = New-HMTestReg $script:Sid "$env:SystemDrive\Users\max"
            $ok = New-HMTestBackup $script:Sid "$env:SystemDrive\Users\max" $reg
            $pd = "$env:SystemDrive\Users"
            # SID-Format
            Test-HMProfileBackup ([pscustomobject]@{ Sid = '..\..\x'; Path = $ok.Path; AltPath = $ok.AltPath; Reg = $reg }) $script:Json $script:Bd $pd | Should -Match 'SID'
            # Dateiname passt nicht zur SID
            Test-HMProfileBackup $ok (Join-Path $script:Bd 'Profil_S-1-5-21-9-9-9-9_20261010_120000.json') $script:Bd $pd | Should -Match 'Dateiname'
            # Profil ausserhalb des Profilverzeichnisses
            Test-HMProfileBackup ([pscustomobject]@{ Sid = $script:Sid; Path = "$env:ProgramData\boese"; AltPath = "$env:ProgramData\boese.alt_20261010_120000"; Reg = $reg }) $script:Json $script:Bd $pd | Should -Match 'nicht direkt unter'
            # gesicherter Ordner frei gewaehlt
            Test-HMProfileBackup ([pscustomobject]@{ Sid = $script:Sid; Path = $ok.Path; AltPath = "$env:SystemDrive\Temp\x"; Reg = $reg }) $script:Json $script:Bd $pd | Should -Match 'gesicherter Ordner'
            # .reg von woanders
            $fremd = Join-Path $TestDrive "ProfileList_$($script:Sid)_20261010_120000.reg"; Copy-Item $reg $fremd
            Test-HMProfileBackup ([pscustomobject]@{ Sid = $script:Sid; Path = $ok.Path; AltPath = $ok.AltPath; Reg = $fremd }) $script:Json $script:Bd $pd | Should -Match 'stammt nicht'
            # .reg mit fremdem Schluessel
            $reg2 = New-HMTestReg $script:Sid "$env:SystemDrive\Users\max" 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
            Test-HMProfileBackup $ok $script:Json $script:Bd $pd | Should -Match 'andere Registry'
            # .reg zeigt auf einen anderen Ordner
            $reg3 = New-HMTestReg $script:Sid "$env:SystemDrive\Users\angreifer"
            Test-HMProfileBackup $ok $script:Json $script:Bd $pd | Should -Match 'anderen Ordner'
        }
    }
}

Describe 'Aufbewahrung, Backup-Ordner und Platte einrichten (Code-Pruefung H1, H2, M1, N1)' {
    BeforeAll {
        # einzelne Funktionen aus Dateien laden, die sonst die Oberflaeche brauchen (direkt hier, damit sie in den Tests sichtbar sind)
        $want = @(
            @('Functions\UI-Quality.ps1', @('Get-HMBackupDate', 'Get-HMRetentionCandidates', 'Test-HMBackupUsable', 'Format-HMBackupStatus')),
            @('Functions\Migration-Engine.ps1', @('Remove-HMBackupFolder', 'Get-HMBackupList', 'Test-HMInArchive', 'Test-HMBackupArchived'))
        )
        foreach ($w in $want) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $w[0]), [ref]$null, [ref]$null)
            foreach ($n in $w[1]) {
                $f = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true))[0]
                if (-not $f) { throw "Funktion $n fehlt in $($w[0])" }
                . ([scriptblock]::Create($f.Extent.Text))
            }
        }
        function New-HMTestBk([int]$DaysAgo, [string]$Status) {
            [pscustomobject]@{ Name = "B$DaysAgo"; Computer = 'PC1'; Sid = 'S-1-5-21-1-2-3-1001'; User = 'max'; Legacy = $false; Status = $Status; Path = "X:\B$DaysAgo"
                Created = (Get-Date).AddDays(-$DaysAgo).ToString('yyyy-MM-dd HH:mm:ss') }
        }
    }
    It 'H2: defekte neue Backups verdraengen das einzige gute nicht' {
        $l = @((New-HMTestBk 1 'Error'), (New-HMTestBk 2 'Running'), (New-HMTestBk 3 'Cancelled'), (New-HMTestBk 9 'OK'))
        @(Get-HMRetentionCandidates -Backups $l -Days 0 -Keep 2).Count | Should -Be 0
    }
    It 'M1: neueste N brauchbare bleiben, defekte nur mit neuerem brauchbaren, laufende nie' {
        $l = @((New-HMTestBk 1 'OK'), (New-HMTestBk 2 'Error'), (New-HMTestBk 3 'Cancelled'), (New-HMTestBk 4 'Running'), (New-HMTestBk 5 'OK'), (New-HMTestBk 6 'Warning'), (New-HMTestBk 7 'OK'))
        $c = @(Get-HMRetentionCandidates -Backups $l -Days 0 -Keep 3)
        @($c | ForEach-Object { $_.Backup.Name }) | Sort-Object | Should -Be @('B2', 'B3', 'B7')
        @($c | Where-Object { $_.Backup.Name -eq 'B7' })[0].Rank | Should -Be 4
    }
    It 'Archiv: zaehlt bei der Aufbewahrung nicht mit und wird nie vorgeschlagen' {
        $a = New-HMTestBk 60 'OK'; $a | Add-Member -NotePropertyName Archived -NotePropertyValue $true
        $l = @((New-HMTestBk 1 'OK'), (New-HMTestBk 40 'OK'), $a, (New-HMTestBk 70 'OK'))
        @(Get-HMRetentionCandidates -Backups $l -Days 30 -Keep 1 | ForEach-Object { $_.Backup.Name }) | Sort-Object | Should -Be @('B40', 'B70')
        # nur ein Archiv: nichts vorzuschlagen
        @(Get-HMRetentionCandidates -Backups @($a) -Days 1 -Keep 0).Count | Should -Be 0
    }
    It 'das neueste brauchbare Backup wird nie vorgeschlagen (auch Keep 0 + Tage)' {
        $l = @((New-HMTestBk 40 'OK'), (New-HMTestBk 50 'OK'))
        @(Get-HMRetentionCandidates -Backups $l -Days 30 -Keep 0 | ForEach-Object { $_.Backup.Name }) | Should -Be @('B50')
    }
    It 'N1: Backup-Ordner als Junction - nur der Link wird entfernt, Ziel bleibt; Liste ignoriert ihn' {
        $root = Join-Path $TestDrive 'BACKUPS'; New-Item -ItemType Directory -Path $root -Force | Out-Null
        $target = Join-Path $TestDrive 'Fremd'; New-Item -ItemType Directory -Path $target -Force | Out-Null
        '{ "Status": "OK" }' | Set-Content (Join-Path $target 'manifest.json'); 'wichtig' | Set-Content (Join-Path $target 'daten.txt')
        $link = Join-Path $root 'PC1_max_20260101_120000'
        cmd /c mklink /J "$link" "$target" | Out-Null
        Test-Path -LiteralPath $link | Should -BeTrue
        @(Get-HMBackupList -Root $root -Modules @()).Count | Should -Be 0
        Remove-HMBackupFolder $link | Should -Be 'OK'
        Test-Path -LiteralPath $link | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $target 'daten.txt') | Should -BeTrue
    }
    Context 'H1: Platte einrichten prueft direkt vor dem Loeschen' {
        BeforeAll {
            $script:Disk = [pscustomobject]@{ Number = 3; UniqueId = 'USBSTOR\A1'; SerialNumber = 'SN-A'; Size = 1000GB; FriendlyName = 'Platte A'; BusType = 'USB'; IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false; PartitionStyle = 'GPT' }
            $script:Id = Get-HMSbDiskIdentity $script:Disk
        }
        It 'ohne Merkmale: Abbruch' {
            { Initialize-HMSbDisk -Number 3 -Label 'TEST-1' } | Should -Throw '*nicht eindeutig*'
        }
        It 'andere Platte unter derselben Nummer: Abbruch, nichts geloescht' {
            Mock Get-Disk { [pscustomobject]@{ Number = 3; UniqueId = 'USBSTOR\B2'; SerialNumber = 'SN-B'; Size = 2000GB; FriendlyName = 'Platte B'; BusType = 'USB'; IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false; PartitionStyle = 'GPT' } }
            Mock Clear-Disk { }
            { Initialize-HMSbDisk -Number 3 -Label 'TEST-1' -ExpectId $script:Id } | Should -Throw '*andere Platte*'
            Should -Invoke Clear-Disk -Times 0
        }
        It 'VM-Dateien auf der Platte: Abbruch, nichts geloescht' {
            Mock Get-Disk { $script:Disk }
            Mock Get-HMSbVmDiskNumbers { 3 }
            Mock Clear-Disk { }
            { Initialize-HMSbDisk -Number 3 -Label 'TEST-1' -ExpectId $script:Id } | Should -Throw '*Hyper-V*'
            Should -Invoke Clear-Disk -Times 0
        }
    }
}

Describe 'Fortlaufendes Backup: an der Quelle geloeschte Dateien beiseitelegen' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        function New-HMTestFile([string]$Path, [string]$Text = 'x') {
            $d = Split-Path $Path -Parent; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
            [System.IO.File]::WriteAllText($Path, $Text)
        }
    }
    It 'Robocopy-Zusammenfassung: Ordner-Extras deutsch und englisch' {
        $de = (Get-HMRobocopySummary "   Verzeich.:         3         1         2         0         0         4`r`n    Dateien:        10         2         8         0         0         5")
        $de.HaveDirs | Should -BeTrue; $de.DirsExtra | Should -Be 4; $de.FilesExtra | Should -Be 5
        $en = (Get-HMRobocopySummary "    Dirs :         3         1         2         0         0         2`r`n   Files :        10         2         8         0         0         0")
        $en.HaveDirs | Should -BeTrue; $en.DirsExtra | Should -Be 2
    }
    It 'verschiebt nur sicher geloeschte Dateien; Ausgeschlossenes, Cloud-Ordner und Vorhandenes bleiben' {
        $src = Join-Path $TestDrive 'Quelle'; $bk = Join-Path $TestDrive 'BACKUPS\PC_max_1'; $dst = Join-Path $bk 'Dokumente\Eigene'
        New-HMTestFile "$src\bleibt.txt"; New-HMTestFile "$src\sub\bleibt2.txt"; New-HMTestFile "$src\geaendert.txt" 'neu'
        New-HMTestFile "$src\OneDrive\cloud.txt"
        # Backup-Stand (aelter): alles von damals + inzwischen an der Quelle geloeschte Dateien
        New-HMTestFile "$dst\bleibt.txt"; New-HMTestFile "$dst\sub\bleibt2.txt"; New-HMTestFile "$dst\geaendert.txt" 'alt'
        New-HMTestFile "$dst\weg.txt"; New-HMTestFile "$dst\sub\weg2.txt"; New-HMTestFile "$dst\ordnerweg\a.txt"; New-HMTestFile "$dst\ordnerweg\tief\b.txt"
        New-HMTestFile "$dst\Temp\ausgeschlossen.txt"      # per Ordnername ausgeschlossen
        New-HMTestFile "$dst\alt.tmp"                      # per Dateimuster ausgeschlossen
        New-HMTestFile "$dst\OneDrive\nurimbackup.txt"     # Cloud-Ordner (voller Quellpfad ausgeschlossen)
        $ctx = @{ BackupPath = $bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $src -Dst $dst -XD @('Temp', "$src\OneDrive") -XF @('*.tmp')
        $r.Error | Should -BeNullOrEmpty
        $r.Moved | Should -Be 4
        $g = $ctx.DeletedDir
        $g | Should -Match '_GELOESCHT\\\d{8}_\d{6}$'
        foreach ($x in 'weg.txt', 'sub\weg2.txt', 'ordnerweg\a.txt', 'ordnerweg\tief\b.txt') {
            Test-Path -LiteralPath "$dst\$x" | Should -BeFalse
            Test-Path -LiteralPath "$g\Dokumente\Eigene\$x" | Should -BeTrue
        }
        Test-Path -LiteralPath "$dst\ordnerweg" | Should -BeFalse   # leer gewordene Ordner werden entfernt
        foreach ($x in 'bleibt.txt', 'sub\bleibt2.txt', 'geaendert.txt', 'Temp\ausgeschlossen.txt', 'alt.tmp', 'OneDrive\nurimbackup.txt') { Test-Path -LiteralPath "$dst\$x" | Should -BeTrue }
        # Suche/Katalog sehen _GELOESCHT nicht als Teil des Backups
        . (Join-Path $script:Root 'Functions\Migration-Quality.ps1')
        @(Get-HMBackupFiles $bk | Where-Object { $_.Rel -like '_GELOESCHT*' }).Count | Should -Be 0
    }
    It 'Quelle nicht erreichbar: nichts wird verschoben' {
        $bk = Join-Path $TestDrive 'BACKUPS\PC_max_2'; $dst = Join-Path $bk 'Dokumente\Eigene'
        New-HMTestFile "$dst\datei.txt"
        $ctx = @{ BackupPath = $bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src (Join-Path $TestDrive 'gibtsnicht') -Dst $dst
        $r.Moved | Should -Be 0
        Test-Path -LiteralPath "$dst\datei.txt" | Should -BeTrue
    }
    It 'Archiv: markieren/aufheben, Liste zeigt es, wird nie geloescht, _GELOESCHT bleibt' {
        $root = Join-Path $TestDrive 'ARCH'; $bk = Join-Path $root '2026-01-01_1200_PC1_max'
        New-HMTestFile "$bk\Dokumente\a.txt"
        New-HMTestFile "$bk\_GELOESCHT\20200101_120000\Mod\alt.txt"
        '{ "Status": "OK", "SourceComputer": "PC1", "UserName": "max", "UserSid": "S-1-5-21-1", "Created": "2026-01-01 12:00:00", "Modules": [] }' | Set-Content -LiteralPath "$bk\manifest.json" -Encoding UTF8
        Test-HMBackupArchived $bk | Should -BeFalse
        @(Get-HMBackupList -Root $root -Modules @())[0].Archived | Should -BeFalse
        Set-HMBackupArchive $bk $true | Should -Be 'OK'
        $f = Join-Path $bk 'HUMig-Archiv.txt'
        Test-Path -LiteralPath $f | Should -BeTrue
        # ohne Schreibschutz (manche NAS lassen ihn sonst nicht mehr entfernen)
        [int]((Get-Item -LiteralPath $f -Force).Attributes -band [System.IO.FileAttributes]::ReadOnly) | Should -Be 0
        Set-HMBackupArchive $bk $true | Should -Be 'OK'   # schon markiert: bleibt so
        @(Get-HMBackupList -Root $root -Modules @())[0].Archived | Should -BeTrue
        # nie loeschen: Backup selbst, beiseitegelegte Laeufe (Ablauf und von Hand)
        Remove-HMBackupFolder $bk | Should -Match 'Archiv'
        $ex = Remove-HMDeletedExpired $bk 90
        $ex.Removed | Should -Be 0; @($ex.Errors).Count | Should -Be 1
        Remove-HMBackupFolder "$bk\_GELOESCHT\20200101_120000" | Should -Match 'Archiv'
        Remove-HMBackupFolder "$bk\_GELOESCHT" | Should -Match 'Archiv'
        Test-Path -LiteralPath "$bk\_GELOESCHT\20200101_120000\Mod\alt.txt" | Should -BeTrue
        Test-Path -LiteralPath "$bk\Dokumente\a.txt" | Should -BeTrue
        # aufheben: danach wieder normal loeschbar
        Set-HMBackupArchive $bk $false | Should -Be 'OK'
        Test-Path -LiteralPath $f | Should -BeFalse
        Set-HMBackupArchive $bk $false | Should -Be 'OK'
        @(Get-HMBackupList -Root $root -Modules @())[0].Archived | Should -BeFalse
        Remove-HMBackupFolder $bk | Should -Be 'OK'
        Test-Path -LiteralPath $bk | Should -BeFalse
        Set-HMBackupArchive (Join-Path $root 'gibtsnicht') $true | Should -Match '^FEHLER'
        # schreibgeschuetzte Markierung aus 2.1.5 laesst sich aufheben
        New-Item -ItemType Directory -Path $bk -Force | Out-Null
        [System.IO.File]::WriteAllText($f, 'alt'); [System.IO.File]::SetAttributes($f, [System.IO.FileAttributes]::ReadOnly)
        Test-HMBackupArchived $bk | Should -BeTrue
        Set-HMBackupArchive $bk $false | Should -Be 'OK'
        Test-Path -LiteralPath $f | Should -BeFalse
    }
    It 'Archiv: fortlaufendes Backup (Engine, Zeitplan, Oberflaeche) schreibt nie hinein' {
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match 'if \(\$Ctx\.ExistingBackup -and \(Test-HMBackupArchived \$Ctx\.ExistingBackup\)\) \{ \$archSkip = [^\r\n]*\$Ctx\.ExistingBackup = \$null \}'
        # Reihenfolge: Pruefung vor dem Weiterfuehren
        $eng.IndexOf('Test-HMBackupArchived $Ctx.ExistingBackup') | Should -BeLessThan $eng.IndexOf('if ($prev) { $Ctx.BackupPath = $Ctx.ExistingBackup }')
        $task = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Backup-Task.ps1')
        $task | Should -Match 'if \(\$mine\.Count -and \$mine\[0\]\.Archived\) \{ \$archived = '
        $task | Should -Match 'elseif \(\$mine\.Count\) \{ \$ctx\.ExistingBackup = '
        $gui = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'HUMig.ps1')
        $gui | Should -Match 'if \(\$cand\.Count -and -not \$cand\[0\]\.Archived\) \{ return \$cand\[0\] \}'
        $gui | Should -Match "'btnArchiveBackup'"
        $x = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'XAML\MainWindow.xaml')
        $x | Should -Match 'x:Name="btnArchiveBackup"'
        $x | Should -Match 'Header="Archiv" Binding="\{Binding Archiv\}"'
    }
    It 'entfernt beiseitegelegte Laeufe erst nach der eingestellten Zahl von Tagen' {
        $bk = Join-Path $TestDrive 'BACKUPS\PC_max_3'
        New-HMTestFile "$bk\_GELOESCHT\20200101_120000\Mod\alt.txt"
        $neu = (Get-Date).ToString('yyyyMMdd_HHmmss'); New-HMTestFile "$bk\_GELOESCHT\$neu\Mod\neu.txt"
        (Remove-HMDeletedExpired $bk 0).Removed | Should -Be 0
        (Remove-HMDeletedExpired $bk 90).Removed | Should -Be 1
        Test-Path -LiteralPath "$bk\_GELOESCHT\20200101_120000" | Should -BeFalse
        Test-Path -LiteralPath "$bk\_GELOESCHT\$neu\Mod\neu.txt" | Should -BeTrue
    }
}

Describe 'PS 5.1: JSON-Arrays aus ConvertFrom-Json' {
    It 'Zuweisen und dann @() liefert jedes Element einzeln (auch unter Windows PowerShell 5.1)' {
        $j = '[{"Index":1,"Path":"C:\\a"},{"Index":2,"Path":"C:\\b"}]' | ConvertFrom-Json
        @($j).Count | Should -Be 2
        @($j)[1].Index | Should -Be 2
    }
    It 'kein Code nutzt @(... | ConvertFrom-Json) oder verarbeitet das Array direkt im Pipeline-Schritt' {
        # unter PS 5.1 kommt ein JSON-Array als EIN Objekt aus ConvertFrom-Json - @() und ForEach-Object sehen dann nur ein Element
        $bad = @()
        foreach ($f in @(Get-ChildItem -Path (Join-Path $script:Root 'Functions'), $script:Root -Filter *.ps1 -File)) {
            $n = 0
            foreach ($l in (Get-Content -LiteralPath $f.FullName -Encoding UTF8)) {
                $n++
                if ($l -match '^\s*#') { continue }
                if ($l -match '@\([^()]*\|\s*ConvertFrom-Json\s*\)' -or ($l -match 'ConvertFrom-Json\s*\|\s*(ForEach-Object|Where-Object|%|\?)\s*\{' -and $l -notmatch 'ConvertFrom-Json\s*\|\s*ForEach-Object\s*\{\s*\$_\s*\}')) { $bad += "$($f.Name):$n" }
            }
        }
        $bad | Should -BeNullOrEmpty
    }
}

Describe 'Schutz vor Massenloeschung, Zaehler, Originalort' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\Tools-School.ps1'), [ref]$null, [ref]$null)
        $f = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Get-HMOriginalPath' }, $true))[0]
        . ([scriptblock]::Create($f.Extent.Text))
        function New-HMTestFile([string]$Path, [string]$Text = 'x') {
            $d = Split-Path $Path -Parent; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
            [System.IO.File]::WriteAllText($Path, $Text)
        }
    }
    It 'fehlen ungewoehnlich viele Dateien, wird nichts beiseitegelegt (Massenloeschung)' {
        $src = Join-Path $TestDrive 'Q1'; $bk = Join-Path $TestDrive 'B1'; $dst = Join-Path $bk 'Dokumente\Eigene'
        1..100 | ForEach-Object { New-HMTestFile "$dst\d$_.docx" }
        1..30 | ForEach-Object { New-HMTestFile "$src\d$_.docx" }
        $ctx = @{ BackupPath = $bk }
        $r = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $src -Dst $dst -TotalFiles 30 -MassPercent 20 -MassMin 50
        $r.Mass | Should -BeTrue
        $r.Count | Should -Be 70
        $r.Moved | Should -Be 0
        @(Get-ChildItem -LiteralPath $dst -File).Count | Should -Be 100
        Test-Path -LiteralPath (Join-Path $bk '_GELOESCHT') | Should -BeFalse
        # Schutz aus (0 %): wird beiseitegelegt
        $r2 = Move-HMDeletedFromBackup -Ctx $ctx -Job $null -Src $src -Dst $dst -TotalFiles 30 -MassPercent 0
        $r2.Moved | Should -Be 70
    }
    It 'zaehlt beiseitegelegte Dateien und schreibt den Zaehler ins manifest.json' {
        $bk = Join-Path $TestDrive 'B2'
        New-HMTestFile "$bk\_GELOESCHT\20261011_120000\Mod\a.txt" 'abc'; New-HMTestFile "$bk\_GELOESCHT\20261011_120000\Mod\b.txt" 'de'
        '{ "Status": "OK", "Modules": [ { "Id": "Mod" } ], "MassDeleteAlert": [ "x" ] }' | Set-Content -LiteralPath "$bk\manifest.json" -Encoding UTF8
        $i = Get-HMDeletedInfo $bk
        $i.Files | Should -Be 2; $i.Bytes | Should -Be 5
        Update-HMManifestDeleted $bk -ClearAlert
        $m = Get-Content -LiteralPath "$bk\manifest.json" -Raw | ConvertFrom-Json
        [int]$m.Deleted.Files | Should -Be 2
        $m.Status | Should -Be 'OK'
        $m.PSObject.Properties['MassDeleteAlert'] | Should -BeNullOrEmpty
    }
    It 'findet den Originalort (normale Eintraege, beiseitegelegte, Zusaetzliche Ordner)' {
        $bk = Join-Path $TestDrive 'B3'
        New-Item -ItemType Directory -Path "$bk\ExtraFolders" -Force | Out-Null
        $fj = '[{"Index":1,"Path":"D:\\Projekte"},{"Index":2,"Path":"E:\\Daten"}]'
        [System.IO.File]::WriteAllText("$bk\ExtraFolders\folders.json", $fj)
        $b = [pscustomobject]@{ Path = $bk; ProfilePath = 'C:\Users\max'; Manifest = [pscustomobject]@{ Modules = @(
            [pscustomobject]@{ Id = 'Dokumente'; Items = @([pscustomobject]@{ Name = 'DOCS'; Source = 'C:\Users\max\Documents' }) },
            [pscustomobject]@{ Id = 'ExtraFolders'; Items = @([pscustomobject]@{ Name = 'ExtraFolders'; Source = '' }) }) } }
        Get-HMOriginalPath $b 'Dokumente\DOCS\Brief\a.docx' | Should -Be 'C:\Users\max\Documents\Brief\a.docx'
        Get-HMOriginalPath $b '_GELOESCHT\20261011_120000\Dokumente\DOCS\b.docx' | Should -Be 'C:\Users\max\Documents\b.docx'
        Get-HMOriginalPath $b 'ExtraFolders\FOLDER2\x\y.txt' | Should -Be 'E:\Daten\x\y.txt'
        Get-HMOriginalPath $b 'Registry\HKCU.reg' | Should -BeNullOrEmpty
    }
}

Describe 'Startseite Status und Hinweise beim Start' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\UI-Status.ps1')
        $script:Now = [datetime]'2026-10-20 10:00'
        function D([int]$Ago) { $script:Now.AddDays(-$Ago).ToString('yyyy-MM-dd HH:mm') }
        function Row($Name, $Def, $Zustand = 'bereit') { [pscustomobject]@{ Name = $Name; Wann = 'taeglich 12:00'; Last = "$($Def.LastRun)"; Result = ''; Next = ''; Zustand = $Zustand; Def = $Def } }
    }
    It 'Zeitplaene: ohne Erfolg seit X Tagen, fehlgeschlagen, fehlende Aufgabe, alter Zeitplan ohne LastSuccess' {
        $rows = @(
            (Row 'Alt'    ([pscustomobject]@{ LastRun = (D 10); LastStatus = 'Error'; LastSuccess = (D 10) })),
            (Row 'Gut'    ([pscustomobject]@{ LastRun = (D 1); LastStatus = 'OK'; LastSuccess = (D 1) })),
            (Row 'Fehler' ([pscustomobject]@{ LastRun = (D 0); LastStatus = 'Error'; LastSuccess = (D 2) })),
            (Row 'Weg'    ([pscustomobject]@{ LastRun = (D 0); LastStatus = 'OK' }) 'fehlt'),
            (Row 'Frueher' ([pscustomobject]@{ LastRun = (D 3); LastStatus = 'Warning' })))
        $s = Get-HMStatusData -BsRows $rows -Now $script:Now -StaleDays 8
        ($s.Schedules | Where-Object Name -eq 'Alt').Level | Should -Be 'Error'
        ($s.Schedules | Where-Object Name -eq 'Gut').Level | Should -Be 'OK'
        ($s.Schedules | Where-Object Name -eq 'Fehler').Note | Should -Match 'fehlgeschlagen'
        ($s.Schedules | Where-Object Name -eq 'Weg').Note | Should -Match 'fehlt'
        ($s.Schedules | Where-Object Name -eq 'Frueher').Level | Should -Be 'OK'
        @($s.Warnings | Where-Object { $_.Text -match "'Alt'" }).Count | Should -Be 1
        (@($s.Warnings | Where-Object { $_.Text -match "'Alt'" })[0].Text) | Should -Match 'fehlgeschlagen|kein erfolgreicher'
    }
    It 'Server-Backup: Platte seit X Tagen nicht gesichert, Archiv faellig' {
        $p = [pscustomobject]@{ Name = 'Gym'; DiskPrefix = 'HUMIG-GYM'; Disks = 2; WarnDays = 14; ArchiveDisks = 1; ArchiveDays = 30 }
        $h = @([pscustomobject]@{ Date = (D 1); Profile = 'Gym'; Disk = 'HUMIG-GYM-1'; Status = 'OK' }, [pscustomobject]@{ Date = (D 20); Profile = 'Gym'; Disk = 'HUMIG-GYM-2'; Status = 'OK' }, [pscustomobject]@{ Date = (D 40); Profile = 'Gym'; Disk = 'HUMIG-GYM-A1'; Status = 'OK' })
        $s = Get-HMStatusData -SbProfiles @($p) -SbHistory $h -Now $script:Now
        $t = @($s.Warnings | ForEach-Object { $_.Text }) -join ' | '
        $t | Should -Match 'Platte HUMIG-GYM-2 seit 20 Tagen'
        $t | Should -Match 'Archiv-Sicherung faellig'
        $t | Should -Not -Match 'HUMIG-GYM-1 seit'
        $s.Server[0].Level | Should -Be 'OK'
    }
    It 'App-Updates: Fehler verschwinden nach spaeterem Erfolg oder wenn die letzte Suche kein Update mehr findet' {
        $a = @(
            [pscustomobject]@{ Date = (D 3); Computer = 'PC1'; Id = 'A.A'; Name = 'App A'; Status = 'Error' },
            [pscustomobject]@{ Date = (D 1); Computer = 'pc1'; Id = 'A.A'; Name = 'App A'; Status = 'OK' },
            [pscustomobject]@{ Date = (D 2); Computer = 'PC1'; Id = 'B.B'; Name = 'App B'; Status = 'Error' },
            [pscustomobject]@{ Date = (D 2); Computer = 'PC1'; Id = 'C.C'; Name = 'App C'; Status = 'Error' },
            [pscustomobject]@{ Date = (D 1); Computer = 'PC2'; Id = 'A.A'; Name = 'App A'; Status = 'Error' },
            [pscustomobject]@{ Date = (D 2); Computer = 'PC2'; Id = 'D.D'; Name = 'App D'; Status = 'OK' },
            [pscustomobject]@{ Date = (D 1); Computer = 'PC2'; Id = 'D.D'; Name = 'App D'; Status = 'Error' },
            [pscustomobject]@{ Date = (D 1); Computer = 'PC2'; Id = 'E.E'; Name = 'App E'; Status = 'Skipped' })
        # A auf PC1 spaeter OK -> erledigt; Erfolg auf anderem PC zaehlt nicht; Erfolg VOR dem Fehler zaehlt nicht; uebersprungen ist kein Fehler
        @(Get-HMAuOpenFailures $a | ForEach-Object { "$($_.Computer)/$($_.Name)" }) | Sort-Object | Should -Be @('PC1/App B', 'PC1/App C', 'PC2/App A', 'PC2/App D')
        # letzte Suche nach den Fehlern: auf PC1 steht nur noch C an -> B erledigt; PC2 nicht gesucht -> bleibt
        $srch = @{ At = (D 0); Ids = @{ 'pc1' = @('c.c') } }
        @(Get-HMAuOpenFailures $a $srch | ForEach-Object { "$($_.Computer)/$($_.Name)" }) | Sort-Object | Should -Be @('PC1/App C', 'PC2/App A', 'PC2/App D')
        # Suche vor dem Fehler zaehlt nicht
        @(Get-HMAuOpenFailures $a @{ At = (D 5); Ids = @{ 'PC1' = @() } }).Count | Should -Be 4
        # Erfolg in derselben Minute (Wiederholung) erledigt den Fehler
        @(Get-HMAuOpenFailures @([pscustomobject]@{ Date = (D 1); Computer = 'PC9'; Id = 'Q'; Name = 'Q'; Status = 'Error' }, [pscustomobject]@{ Date = (D 1); Computer = 'PC9'; Id = 'Q'; Name = 'Q'; Status = 'OK' })).Count | Should -Be 0
        $s = Get-HMStatusData -AuHistory $a -Now $script:Now -AuSearch $srch
        @($s.Apps | Where-Object { $_.Computer -eq 'PC1' })[0].Failed | Should -Be 1
        @($s.Apps | Where-Object { $_.Computer -eq 'PC1' })[0].FailedNames | Should -Be @('App C')
    }
    It 'Backups: neuestes je PC/Benutzer, Massenloeschung als Hinweis; App-Updates mit Fehlern' {
        $b = @(
            [pscustomobject]@{ Computer = 'PC1'; Sid = 'S-1'; User = 'max'; Created = (D 5); Status = 'OK'; SizeBytes = 10; Manifest = $null },
            [pscustomobject]@{ Computer = 'PC1'; Sid = 'S-1'; User = 'max'; Created = (D 1); Status = 'Warning'; SizeBytes = 10; Manifest = [pscustomobject]@{ MassDeleteAlert = @('x') } },
            [pscustomobject]@{ Computer = 'PC2'; Sid = 'S-2'; User = 'eva'; Created = (D 2); Status = 'OK'; SizeBytes = 10; Manifest = $null })
        $a = @([pscustomobject]@{ Date = (D 1); Computer = 'PC1'; Name = '7-Zip'; Status = 'OK' }, [pscustomobject]@{ Date = (D 2); Computer = 'PC1'; Name = 'VLC'; Status = 'Error' }, [pscustomobject]@{ Date = (D 30); Computer = 'PC3'; Name = 'Alt'; Status = 'Error' })
        $s = Get-HMStatusData -Backups $b -AuHistory $a -Now $script:Now
        @($s.Backups).Count | Should -Be 2
        ($s.Backups | Where-Object Computer -eq 'PC1').Mass | Should -BeTrue
        @($s.Warnings | Where-Object { $_.Text -match 'Verschluesselungstrojaner' }).Count | Should -Be 1
        @($s.Apps).Count | Should -Be 1
        $s.Apps[0].Failed | Should -Be 1
        $s.Apps[0].FailedNames | Should -Contain 'VLC'
    }
}

Describe 'Restore: fehlende Programme zuerst, Programm-Module ohne Programm auslassen' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Quality.ps1')
        . (Join-Path $script:Root 'Functions\UI-Apps.ps1')
        $script:Cat = @(
            [pscustomobject]@{ Id = 'App_KeePass'; Name = 'KeePass'; Detect = '^KeePass'; Package = 'keepass'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) },
            [pscustomobject]@{ Id = 'App_Vlc'; Name = 'VLC'; Detect = '^VLC media player'; WingetId = 'VideoLAN.VLC'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\vlc' }) },
            [pscustomobject]@{ Id = 'App_Ohne'; Name = 'Ohne'; Detect = ''; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\x' }) })
    }
    It 'Plan: Paket der Softwareverteilung vor WinGet, schon installierte (auch andere Version) nicht' {
        $src = @([pscustomobject]@{ Name = 'KeePass Password Safe 2.57'; Version = '2.57' }, [pscustomobject]@{ Name = 'VLC media player'; Version = '3.0' }, [pscustomobject]@{ Name = 'Notepad++ (64-bit x64)'; Version = '8.6' }, [pscustomobject]@{ Name = 'Unbekannt Tool'; Version = '1' })
        $pk = @([pscustomobject]@{ Id = 'keepass-2.57'; Settings = [pscustomobject]@{ Name = 'KeePass'; DetectName = '' } })
        $p = Get-HMMissingAppPlan -Src $src -Have @('Notepad++ (64-bit x64)') -Packages $pk -Catalog $script:Cat
        @($p.Rows).Count | Should -Be 3
        $p.Packages.ContainsKey('keepass-2.57') | Should -BeTrue
        $p.Winget.ContainsKey('winget:VideoLAN.VLC') | Should -BeTrue
        $p.NoPkg | Should -Be 1
        $p.Installable | Should -Be 2
    }
    It 'Restore: nur Programme der angehakten Module anbieten, andere nur zaehlen' {
        $src = @([pscustomobject]@{ Name = 'KeePass Password Safe 2.57'; Version = '2.57' }, [pscustomobject]@{ Name = 'VLC media player'; Version = '3.0' }, [pscustomobject]@{ Name = 'Unbekannt Tool'; Version = '1' })
        $p = Get-HMMissingAppPlan -Src $src -Have @() -Packages @() -Catalog $script:Cat -OnlyApps @('App_Vlc') -Restrict
        @($p.Rows).Count | Should -Be 1
        $p.Rows[0][1] | Should -Be 'VLC media player'
        $p.Other | Should -Be 2
        $p.Installable | Should -Be 1
        $n = Get-HMMissingAppPlan -Src $src -Have @() -Packages @() -Catalog $script:Cat -OnlyApps @() -Restrict
        @($n.Rows).Count | Should -Be 0
        $n.Other | Should -Be 3
        $mods = @([pscustomobject]@{ Id = 'App_Vlc'; Catalog = $true; AppId = 'App_Vlc' }, [pscustomobject]@{ Id = 'Chrome' }, [pscustomobject]@{ Id = 'Office' }, [pscustomobject]@{ Id = 'Desktop' })
        $a = @(Get-HMRestoreModuleApps $mods)
        $a | Should -Contain 'App_Vlc'
        $a | Should -Contain 'App_Chrome'
        $a | Should -Contain 'App_Office'
        $a.Count | Should -Be 3
        $ui = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-Apps.ps1')
        $ui | Should -Match '-OnlyApps \$only -Restrict'
    }
    It 'Luecke: Programm-Module, deren Programm am Ziel fehlt; ohne Erkennung nie auslassen' {
        $mods = @([pscustomobject]@{ Id = 'App_KeePass'; Catalog = $true; AppId = 'App_KeePass' }, [pscustomobject]@{ Id = 'App_Vlc'; Catalog = $true; AppId = 'App_Vlc' }, [pscustomobject]@{ Id = 'App_Ohne'; Catalog = $true; AppId = 'App_Ohne' }, [pscustomobject]@{ Id = 'Desktop'; Scope = 'User' })
        $g = @(Get-HMRestoreAppGap -Modules $mods -Software @([pscustomobject]@{ Name = 'VLC media player'; Version = '3.0' }) -Catalog $script:Cat)
        @($g).Count | Should -Be 1
        $g[0].Id | Should -Be 'App_KeePass'
        $g[0].Name | Should -Be 'KeePass'
    }
}

Describe 'Kontrolle nach dem Restore (fehlende Dateien am Ziel)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        function New-HMTestFile([string]$Path) { $d = Split-Path $Path -Parent; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; [System.IO.File]::WriteAllText($Path, 'x') }
    }
    It 'findet Dateien, die im Backup liegen, am Ziel aber fehlen - Zielpfade in der Liste' {
        $src = Join-Path $TestDrive 'BK\Dokumente'; $dst = Join-Path $TestDrive 'Ziel\Dokumente'
        New-HMTestFile "$src\a.txt"; New-HMTestFile "$src\sub\b.txt"; New-HMTestFile "$src\c.txt"
        New-HMTestFile "$dst\a.txt"; New-HMTestFile "$dst\extra.txt"
        $ctx = @{ MissingAfter = (New-Object System.Collections.Generic.List[string]) }
        $r = Test-HMRestoredItem -Ctx $ctx -Job $null -Src $src -Dst $dst -DstLocal 'C:\Users\max\Documents'
        $r.Error | Should -BeNullOrEmpty
        $r.Missing | Should -Be 2
        $ctx.MissingAfter | Should -Contain 'C:\Users\max\Documents\c.txt'
        $ctx.MissingAfter | Should -Contain 'C:\Users\max\Documents\sub\b.txt'
    }
}

Describe 'Plattenzustand (SMART) der Server-Backup-Platten' {
    It 'Bewertung: gut, ohne Detailwerte, Warnung, Defekt, steigende Fehler' {
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Healthy'; Counters = $true; Temperature = 35; PowerOnHours = 1200 })).Level | Should -Be 'OK'
        $v = Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Healthy'; Counters = $false })
        $v.Level | Should -Be 'OK'; $v.Text | Should -Match 'keine Detailwerte'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Unknown'; Counters = $false })).Level | Should -Be 'Unknown'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Warning' })).Level | Should -Be 'Warning'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Unhealthy' })).Level | Should -Be 'Error'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Healthy'; Counters = $true; ReadErrorsUncorrected = 3 })).Level | Should -Be 'Warning'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Healthy'; Counters = $true; ReadErrorsUncorrected = 5 }) ([pscustomobject]@{ ReadErrorsUncorrected = 3 })).Level | Should -Be 'Error'
        (Get-HMSbHealthVerdict ([pscustomobject]@{ Health = 'Healthy'; Counters = $true; Temperature = 62 })).Text | Should -Match 'zu warm'
        ConvertTo-HMSbHealthText 2 | Should -Be 'Unhealthy'
    }
    It 'Messwerte je Platte merken (hoechstens 30) und letzte Messung bewerten' {
        $f = Join-Path $TestDrive 'ServerBackup\disk-health.json'
        foreach ($i in 1..32) { Add-HMSbHealthStore $f 'HUMIG-GYM-1' ([pscustomobject]@{ Date = "2026-10-$('{0:D2}' -f [Math]::Min(28, $i)) 10:00"; Health = 'Healthy'; Counters = $true; ReadErrorsUncorrected = $(if ($i -eq 32) { 1 } else { 0 }) }) }
        Add-HMSbHealthStore $f 'HUMIG-GYM-2' ([pscustomobject]@{ Date = '2026-10-01 10:00'; Health = 'Unhealthy' })
        $st = Read-HMSbHealthStore $f
        @($st['HUMIG-GYM-1']).Count | Should -Be 30
        $sum = Get-HMSbHealthSummary $st
        $sum['HUMIG-GYM-1'].Verdict.Level | Should -Be 'Error'   # Fehler gestiegen (0 -> 1)
        $sum['HUMIG-GYM-2'].Verdict.Level | Should -Be 'Error'
    }
    It 'Startseite: Plattenzustand als Hinweis und in der Stufe' {
        . (Join-Path $script:Root 'Functions\UI-Status.ps1')
        $now = [datetime]'2026-10-20 10:00'
        $p = [pscustomobject]@{ Name = 'Gym'; DiskPrefix = 'HUMIG-GYM'; Disks = 2; WarnDays = 14; ArchiveDisks = 0; ArchiveDays = 30 }
        $h = @([pscustomobject]@{ Date = '2026-10-19 10:00'; Profile = 'Gym'; Disk = 'HUMIG-GYM-1'; Status = 'OK' }, [pscustomobject]@{ Date = '2026-10-18 10:00'; Profile = 'Gym'; Disk = 'HUMIG-GYM-2'; Status = 'OK' })
        $hs = @{ 'HUMIG-GYM-2' = [pscustomobject]@{ Last = $null; Verdict = [pscustomobject]@{ Level = 'Warning'; Text = '3 nicht behebbare Lese-/Schreibfehler'; Detail = '' } } }
        $s = Get-HMStatusData -SbProfiles @($p) -SbHistory $h -Now $now -SbHealth $hs
        $s.Server[0].Level | Should -Be 'Warning'
        @($s.Warnings | Where-Object { $_.Text -match 'HUMIG-GYM-2 - 3 nicht behebbare' }).Count | Should -Be 1
        ($s.Server[0].Disks | Where-Object Label -eq 'HUMIG-GYM-2').Health | Should -Be 'Warning'
    }
}

Describe 'Fortlaufendes Backup: herausgenommene Ordner und neu ausgeschlossene Pfade' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        function New-HMTestFile([string]$Path) { $d = Split-Path $Path -Parent; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }; [System.IO.File]::WriteAllText($Path, 'x') }
    }
    It 'Zusaetzliche Ordner behalten ihre Nummer; neue bekommen eine nie benutzte, herausgenommene werden erkannt' {
        $bk = Join-Path $TestDrive 'BK1'; $d = Join-Path $bk 'ExtraFolders'; New-Item -ItemType Directory -Path $d -Force | Out-Null
        '[{"Index":1,"Path":"C:\\A"},{"Index":2,"Path":"C:\\B"},{"Index":3,"Path":"C:\\C\\"}]' | Set-Content -LiteralPath (Join-Path $d 'folders.json') -Encoding UTF8
        '[{"Index":4,"Path":"C:\\D","Removed":"2026-10-01 10:00"}]' | Set-Content -LiteralPath (Join-Path $d 'folders-alt.json') -Encoding UTF8
        $m = Get-HMExtraFolderMap $bk @('C:\A', 'c:\c', 'C:\E')
        ($m.Map | Where-Object Path -eq 'C:\A').Index | Should -Be 1
        ($m.Map | Where-Object Path -eq 'c:\c').Index | Should -Be 3
        ($m.Map | Where-Object Path -eq 'C:\E').Index | Should -Be 5
        @($m.Removed).Count | Should -Be 1
        $m.Removed[0].Path | Should -Be 'C:\B'
        # ohne vorhandenes Backup: 1..n
        $m2 = Get-HMExtraFolderMap (Join-Path $TestDrive 'leer') @('C:\X', 'C:\Y')
        @($m2.Map | ForEach-Object { $_.Index }) -join ',' | Should -Be '1,2'
    }
    It 'neu ausgeschlossener Pfad wird beiseitegelegt, schon frueher ausgeschlossener und unbekannte Vorgabe bleiben' {
        $bk = Join-Path $TestDrive 'BK2'; $dst = Join-Path $bk 'Profil'
        New-HMTestFile "$dst\Gross\a.bin"; New-HMTestFile "$dst\Gross\sub\b.bin"; New-HMTestFile "$dst\Alt\x.txt"; New-HMTestFile "$dst\bleibt.txt"
        $ctx = @{ BackupPath = $bk; PrevExcludePaths = @('C:\Users\max\Alt'); Options = @{ ExcludePaths = @('C:\Users\max\Alt', 'C:\Users\max\Gross\') } }
        $r = Move-HMNewlyExcluded $ctx 'C:\Users\max' $dst
        $r.Files | Should -Be 2
        Test-Path -LiteralPath "$dst\Gross" | Should -BeFalse
        Test-Path -LiteralPath "$($ctx.DeletedDir)\Profil\Gross\sub\b.bin" | Should -BeTrue
        Test-Path -LiteralPath "$dst\Alt\x.txt" | Should -BeTrue
        Test-Path -LiteralPath "$dst\bleibt.txt" | Should -BeTrue
        $ctx2 = @{ BackupPath = $bk; PrevExcludePaths = $null; Options = @{ ExcludePaths = @('C:\Users\max\Alt') } }
        (Move-HMNewlyExcluded $ctx2 'C:\Users\max' $dst).Files | Should -Be 0
        Test-Path -LiteralPath "$dst\Alt\x.txt" | Should -BeTrue
    }
}

Describe 'Browser vor Backup/Restore schliessen' {
    BeforeAll { . (Join-Path $script:Root 'Functions\Migration-Engine.ps1') }
    It 'Edge, Chrome, Firefox fragen nach dem Schliessen; ohne Abfrage wird trotzdem kopiert' {
        $j = Get-Content -LiteralPath (Join-Path $script:Root 'Config\modules.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $mods = @($j.Modules)
        foreach ($x in @(@('Edge', 'msedge'), @('Chrome', 'chrome'), @('Firefox', 'firefox'), @('Office', 'outlook'))) {
            $m = @($mods | Where-Object { $_.Id -eq $x[0] })[0]
            @($m.CloseProcess) | Should -Contain $x[1]
            $m.CloseDefault | Should -Be 'Copy'
        }
        @($mods | Where-Object { $_.Id -eq 'Office' })[0].RestoreClose | Should -BeTrue
        @(@($mods | Where-Object { $_.Id -eq 'Office' })[0].RestoreCloseSkip) | Should -Contain 'PST'
        $vsc = @((Get-Content -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json).Apps | Where-Object { $_.Id -eq 'App_VSCode' })[0]
        @(@($vsc.Items)[0].XD) | Should -Contain 'askpass'
    }
    It 'Restore: Outlook (RestoreClose) nur sanft schliessen, nie hart beenden; bleibt es offen, nur PST auslassen' {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'outlook'; Id = 77 }) }
        Mock Close-HMProcs { @() }
        $job = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false }
        $m = [pscustomobject]@{ Id = 'Office'; Name = 'Office'; Group = 'Office'; CloseProcess = @('outlook'); CloseDefault = 'Copy'; RestoreClose = $true; Items = @() }
        $m | Add-Member -NotePropertyName RestoreCloseSkip -NotePropertyValue @('PST')
        $r = Enter-HMModule @{ ProcDecisions = @{ Office = 'Copy' }; UserSid = 'S-1-5-21-1' } $job $m @{} 'Restore'
        $r.ProcAction | Should -Be 'geschlossen'
        @($r.SkipItems).Count | Should -Be 0
        # nie hart beenden (Force = false), laengere Wartezeit
        Should -Invoke Close-HMProcs -Times 1 -ParameterFilter { $Force -eq $false -and $TimeoutSec -eq 60 }
        # bleibt Outlook offen: nur PST auslassen, Modul nicht ueberspringen
        Mock Close-HMProcs { @([pscustomobject]@{ Name = 'outlook'; Id = 77 }) }
        $r2 = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m @{} 'Restore'
        $r2.Skip | Should -BeFalse
        @($r2.SkipItems) | Should -Be @('PST')
        $r2.Warn[0] | Should -Match 'nicht hart beendet'
        # Entscheidung Ueberspringen wird respektiert
        $r3 = Enter-HMModule @{ ProcDecisions = @{ Office = 'Skip' }; UserSid = 'S-1-5-21-1' } $job $m @{} 'Restore'
        $r3.Skip | Should -BeTrue
        # Backup ohne Entscheidung: trotzdem kopieren, gesperrte Dateien nur Hinweis
        $b = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        $b.LockedHint | Should -BeTrue
        $b.Skip | Should -BeFalse
    }
    It 'Restore ohne Profil am Ziel: Umgebung ohne Profilpfade statt Abbruch; USMT-Code 14 erklaert' {
        $e = Get-HMTargetEnv @{ IsRemote = $false } '' ''
        $e.PROFILE | Should -BeNullOrEmpty
        $e.APPDATA | Should -BeNullOrEmpty
        $e.LOCALAPPDATA | Should -BeNullOrEmpty
        $e2 = Get-HMTargetEnv @{ IsRemote = $false } '' (Join-Path $TestDrive 'Users\x')
        $e2.APPDATA | Should -Match 'AppData.Roaming$'
        Get-HMUsmtCodeText 14 '' | Should -Match 'lokales Konto fehlt'
    }
    It 'Geplantes Backup: Outlook/Browser schliessen (CloseForce, Outlook 60 s) oder nur Hinweis zum Nachsichern' {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'outlook'; Id = 77 }) }
        Mock Close-HMProcs { @() }
        $job = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false }
        $m = [pscustomobject]@{ Id = 'Office'; Name = 'Office'; Group = 'Office'; CloseProcess = @('outlook'); CloseDefault = 'Copy'; RestoreClose = $true; Items = @() }
        $r = Enter-HMModule @{ ProcDecisions = @{ Office = 'CloseForce' }; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        $r.ProcAction | Should -Be 'geschlossen (notfalls beendet)'
        Should -Invoke Close-HMProcs -Times 1 -ParameterFilter { $Force -eq $true -and $TimeoutSec -eq 60 }
        $e = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; CloseProcess = @('msedge'); CloseDefault = 'Copy' }
        [void](Enter-HMModule @{ ProcDecisions = @{ Edge = 'CloseForce' }; UserSid = 'S-1-5-21-1' } $job $e @{} 'Backup')
        Should -Invoke Close-HMProcs -Times 1 -ParameterFilter { $Force -eq $true -and $TimeoutSec -eq 20 }
        # ohne Haken: trotzdem kopiert, Hinweis zum Nachsichern
        $h = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1'; ScheduledOpenHint = $true } $job $m @{} 'Backup'
        $h.ProcAction | Should -Be 'trotzdem kopiert'
        (@($h.Info) -join ' ') | Should -Match 'bald von Hand nachsichern'
        # B27: Outlook im geplanten Backup nur sanft, nie beenden; bleibt es offen, trotzdem kopiert + Hinweis
        Mock Close-HMProcs { @([pscustomobject]@{ Name = 'outlook'; Id = 77 }) }
        $s1 = Enter-HMModule @{ ProcDecisions = @{ Office = 'CloseSoftCopy' }; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        $s1.Skip | Should -BeFalse
        $s1.ProcAction | Should -Be 'nicht geschlossen - trotzdem kopiert'
        (@($s1.Info) -join ' ') | Should -Match 'nicht beendet'
        Should -Invoke Close-HMProcs -Times 1 -Exactly -ParameterFilter { $Force -eq $false -and $TimeoutSec -eq 60 }
        Mock Close-HMProcs { @() }
        $h2 = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        (@($h2.Info) -join ' ') | Should -Not -Match 'bald von Hand nachsichern'
        $tsk = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Backup-Task.ps1')
        $tsk | Should -Match '\$closeApps = \(\$script:Def\.CloseApps -eq \$true\)'
        $tsk | Should -Match "'CloseSoftCopy' \} else \{ 'CloseForce' \}"
        $tsk | Should -Match 'ProcDecisions = \$procDec; ScheduledOpenHint = \(-not \$closeApps\)'
        $tsk | Should -Match 'diese Module bald von Hand nachsichern'
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match "-like '\*\.pst' \}\)\.Count\) \{ \`$st = 'Warning'"
        $bs = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-BackupSchedule.ps1')
        $bs | Should -Match 'x:Name="chkClose"'
        $bs | Should -Match 'CloseApps = \[bool\]\$r\.CloseApps'
        $bs | Should -Match 'Outlook/Browser schliessen an/aus'
        $bs | Should -Match 'rbLogon\.IsChecked -and \$chkClose\.IsChecked'
    }
    It 'Entscheidung: ohne Abfrage kopieren (CloseDefault), Ueberspringen und ohne CloseDefault auslassen' {
        Mock Get-HMRunningProcs { @([pscustomobject]@{ Name = 'msedge'; Id = 42 }) }
        $job = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false }
        $m = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; CloseProcess = @('msedge'); CloseDefault = 'Copy' }
        $r = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        $r.Skip | Should -BeFalse
        $r.ProcAction | Should -Be 'trotzdem kopiert'
        # Browser trotzdem kopiert: nur Hinweis, gesperrte Dateien kein Fehler
        $r.LockedHint | Should -BeTrue
        @($r.Warn).Count | Should -Be 0
        @($r.Info).Count | Should -Be 1
        # Restore oder Programm ohne CloseDefault Copy: weiter Warnung
        $rr = Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m @{} 'Restore'
        $rr.LockedHint | Should -BeFalse
        @($rr.Warn).Count | Should -Be 1
        $mo = [pscustomobject]@{ Id = 'Outlook'; Name = 'Outlook'; CloseProcess = @('msedge') }
        $ro = Enter-HMModule @{ ProcDecisions = @{ Outlook = 'Copy' }; UserSid = 'S-1-5-21-1' } $job $mo @{} 'Backup'
        $ro.LockedHint | Should -BeFalse
        @($ro.Warn).Count | Should -Be 1
        $r2 = Enter-HMModule @{ ProcDecisions = @{ Edge = 'Skip' }; UserSid = 'S-1-5-21-1' } $job $m @{} 'Backup'
        $r2.Skip | Should -BeTrue
        $m3 = [pscustomobject]@{ Id = 'App_X'; Name = 'X'; CloseProcess = @('x') }
        (Enter-HMModule @{ ProcDecisions = @{}; UserSid = 'S-1-5-21-1' } $job $m3 @{} 'Backup').Skip | Should -BeTrue
    }
}

Describe 'Protokolle direkt mit dem Browser oeffnen' {
    BeforeAll { . (Join-Path $script:Root 'Functions\UI-Common.ps1') }
    It 'baut die Befehlszeile richtig (Chrome/Edge --single-argument, Firefox mit Anfuehrungszeichen, ohne Platzhalter)' {
        Mock Test-Path { $true }
        Mock Start-Process { $script:LastArgs = "$ArgumentList"; $script:LastExe = "$FilePath" }
        $f = 'E:\HUMig\BACKUPS\a b\Bericht_Backup.html'
        Start-HMCommandWithFile '"C:\Program Files\Google\Chrome\Application\chrome.exe" --single-argument %1' $f | Should -BeTrue
        $script:LastExe | Should -Be 'C:\Program Files\Google\Chrome\Application\chrome.exe'
        $script:LastArgs | Should -Be "--single-argument $f"
        Start-HMCommandWithFile '"C:\Program Files\Mozilla Firefox\firefox.exe" -osint -url "%1"' $f | Should -BeTrue
        $script:LastArgs | Should -Be "-osint -url `"$f`""
        Start-HMCommandWithFile '"C:\x\browser.exe"' $f | Should -BeTrue
        $script:LastArgs | Should -Be "`"$f`""
        Start-HMCommandWithFile '' $f | Should -BeFalse
    }
}

Describe 'Umzugs-Assistent: Stand und Ablauf' {
    BeforeAll {
        function Out-Console { param($m, $l) }
        . (Join-Path $script:Root 'Functions\UI-Wizard.ps1')
        $script:WizFile = Join-Path $TestDrive 'umzug.json'
    }
    It 'speichert den Stand, liest ihn wieder (fortsetzbar) und ignoriert abgeschlossene' {
        $script:WizState = New-HMWizState
        $script:WizState.Source = [pscustomobject]@{ Computer = 'PC-ALT'; Account = 'SCHULE\max'; Folder = 'max'; SID = 'S-1-5-21-1'; NoProfile = $false }
        Set-HMWizDone 1; $script:WizState.Step = 2
        Save-HMWizState
        $r = Read-HMWizState
        $r.Step | Should -Be 2
        @($r.Done) | Should -Contain 1
        $r.Source.Computer | Should -Be 'PC-ALT'
        $script:WizState.Finished = '2026-10-11 12:00'; Save-HMWizState
        Read-HMWizState | Should -BeNullOrEmpty
    }
    It 'Backup und Restore melden ihr Ende: weiter zum naechsten Schritt, nur wenn erwartet' {
        $script:Wiz = $null
        $script:WizState = New-HMWizState; $script:WizState.Step = 3
        $script:WizWaitFor = ''
        Update-HMWizardAfterJob 'Backup' @{ Cancel = $false; Result = [pscustomobject]@{ Status = 'OK' } } 'E:\B\1'
        $script:WizState.Step | Should -Be 3          # nicht vom Assistenten gestartet
        $script:WizWaitFor = 'Backup'
        Update-HMWizardAfterJob 'Backup' @{ Cancel = $false; Result = [pscustomobject]@{ Status = 'Error' } } 'E:\B\1'
        $script:WizState.Step | Should -Be 3          # fehlgeschlagen: bleibt
        $script:WizWaitFor = 'Backup'
        Update-HMWizardAfterJob 'Backup' @{ Cancel = $false; Result = [pscustomobject]@{ Status = 'Warning' } } 'E:\B\2'
        $script:WizState.Step | Should -Be 4
        $script:WizState.BackupPath | Should -Be 'E:\B\2'
        $script:WizState.Step = 5; $script:WizWaitFor = 'Restore'
        Update-HMWizardAfterJob 'Restore' @{ Cancel = $false; Result = [pscustomobject]@{ Status = 'OK'; Report = 'E:\B\2\Bericht_Restore.html' } }
        $script:WizState.Step | Should -Be 6
        $script:WizState.RestoreReport | Should -Be 'E:\B\2\Bericht_Restore.html'
        @($script:WizState.Done) -join ',' | Should -Be '3,5'
    }
}

Describe 'Fortschritt nach Datenmenge (Backup)' {
    BeforeAll { . (Join-Path $script:Root 'Functions\Migration-Engine.ps1') }
    It 'Gewicht auch fuer Eintraege ueber 2 GiB (long statt int), ohne Plan 4 MB' {
        $m = [pscustomobject]@{ Id = 'Docs' }; $i = [pscustomobject]@{ Type = 'Folder'; Name = 'DOCS'; Path = 'C:\x'; Handler = '' }
        $p = @{ (Get-HMPlanKey $m $i) = [long]3GB }
        Get-HMPlanWeight $p $m $i | Should -Be ([double](3GB + 4MB))
        $p[(Get-HMPlanKey $m $i)] = [long]900GB
        Get-HMPlanWeight $p $m $i | Should -Be ([double]900GB + [double]4MB)
        Get-HMPlanWeight @{} $m $i | Should -Be ([double]4MB)
        Get-HMPlanWeight $null $m $i | Should -Be ([double]4MB)
    }
}

Describe 'Listen-Rueckgaben (return ,@()) erst zuweisen' {
    It 'keine Funktion mit "return ,..." wird in @() gewickelt oder in eine Pipeline gegeben (alle Skripte)' {
        $files = @(Get-ChildItem -Path $script:Root -Filter *.ps1 -File -Recurse | Where-Object { $_.FullName -notmatch '[\\/]\.github[\\/]' })
        $names = @(); $asts = @{}
        foreach ($f in $files) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            $asts[$f.FullName] = $ast
            foreach ($fd in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
                $rets = $fd.Body.FindAll({ param($a) $a -is [System.Management.Automation.Language.ReturnStatementAst] -and $a.Pipeline -and $a.Pipeline.Extent.Text -match '^\s*,' }, $false)
                # auch "..., $x" als letzte Anweisung ohne return
                $last = $null; if ($fd.Body.EndBlock -and $fd.Body.EndBlock.Statements.Count) { $last = $fd.Body.EndBlock.Statements[$fd.Body.EndBlock.Statements.Count - 1] }
                if (@($rets).Count -or ($last -is [System.Management.Automation.Language.PipelineAst] -and $last.Extent.Text -match '^\s*,')) { $names += $fd.Name }
            }
        }
        $names = @($names | Select-Object -Unique)
        $names | Should -Contain 'Get-HMRemotePushRequests'
        $names | Should -Contain 'Get-HMHUPilotRisk'
        # Verwendung per AST: Aufruf in einer Pipeline mit mehreren Gliedern oder als einziger Inhalt von @(...)
        $bad = @()
        foreach ($k in $asts.Keys) {
            $calls = $asts[$k].FindAll({ param($a) $a -is [System.Management.Automation.Language.CommandAst] -and $names -contains $a.GetCommandName() }, $true)
            foreach ($c in $calls) {
                $p = $c.Parent
                if ($p -is [System.Management.Automation.Language.PipelineAst]) {
                    $isBad = $p.PipelineElements.Count -gt 1
                    $sb = $p.Parent
                    if ($sb -is [System.Management.Automation.Language.StatementBlockAst] -and $sb.Parent -is [System.Management.Automation.Language.ArrayExpressionAst] -and $sb.Statements.Count -eq 1) { $isBad = $true }
                    if ($isBad) { $bad += "$([IO.Path]::GetFileName($k)):$($c.Extent.StartLineNumber)" }
                }
            }
        }
        $bad | Should -BeNullOrEmpty
        # Gegenprobe: der Test erkennt die Fehlverwendung auch ueber Zeilenumbrueche
        $probe = [System.Management.Automation.Language.Parser]::ParseInput("`$x = @(`n Get-HMRemotePushRequests `$a)`nGet-HMHUPilotRisk `$a (`$b) | Where-Object { `$_ }", [ref]$null, [ref]$null)
        $pc = $probe.FindAll({ param($a) $a -is [System.Management.Automation.Language.CommandAst] -and $names -contains $a.GetCommandName() }, $true)
        @($pc | Where-Object { ($_.Parent.PipelineElements.Count -gt 1) -or ($_.Parent.Parent.Parent -is [System.Management.Automation.Language.ArrayExpressionAst]) }).Count | Should -Be 2
    }
    It 'Get-HMSbAllHistory / Read-HMSbHistory werden nie direkt in @() oder einer Pipeline verwendet' {
        # die Funktionen geben die Liste als EIN Objekt zurueck - @(Aufruf) bzw. Aufruf | Where-Object sehen nur 1 Element
        $bad = @()
        foreach ($f in @(Get-ChildItem -Path (Join-Path $script:Root 'Functions'), $script:Root -Filter *.ps1 -File)) {
            $n = 0
            foreach ($l in @(Get-Content -LiteralPath $f.FullName -Encoding UTF8)) {
                $n++
                if ($l -match '@\(\s*(Get-HMSbAllHistory|Read-HMSbHistory)\b' -or $l -match '(Get-HMSbAllHistory|Read-HMSbHistory)\b[^|;)]*\|') { $bad += "$($f.Name):$n" }
            }
        }
        $bad | Should -BeNullOrEmpty
    }
    It 'Startseite zaehlt Laeufe aus einer Liste korrekt (Regression Status "noch keine erfolgreiche Sicherung")' {
        . (Join-Path $script:Root 'Functions\UI-Status.ps1')
        function Get-HMTestList { return ,@([pscustomobject]@{ Date = '2026-10-19 10:00'; Profile = 'Gym'; Disk = 'HUMIG-GYM-1'; Status = 'OK' }, [pscustomobject]@{ Date = '2026-10-18 10:00'; Profile = 'Gym'; Disk = 'HUMIG-GYM-2'; Status = 'OK' }) }
        $tmp = Get-HMTestList
        $p = [pscustomobject]@{ Name = 'Gym'; DiskPrefix = 'HUMIG-GYM'; Disks = 2; WarnDays = 14; ArchiveDisks = 0; ArchiveDays = 30 }
        $s = Get-HMStatusData -SbProfiles @($p) -SbHistory @($tmp) -Now ([datetime]'2026-10-20 10:00')
        $s.Server[0].Runs | Should -Be 2
        $s.Server[0].Level | Should -Be 'OK'
    }
}

Describe 'Teams-Benachrichtigung (Workflow-Webhook)' {
    BeforeAll { . (Join-Path $script:Root 'Functions\Core-Notify.ps1') }
    It 'prueft die Adresse: https, keine alte Connector-Adresse' {
        Test-HMTeamsWebhookUrl '' | Should -Not -BeNullOrEmpty
        Test-HMTeamsWebhookUrl 'http://prod-01.westeurope.logic.azure.com/x' | Should -Match 'https'
        Test-HMTeamsWebhookUrl 'https://schule.webhook.office.com/webhookb2/x' | Should -Match 'Connector'
        Test-HMTeamsWebhookUrl 'https://prod-01.westeurope.logic.azure.com:443/workflows/abc/triggers/manual/paths/invoke?sig=x' | Should -BeNullOrEmpty
        Test-HMTeamsWebhookHostKnown 'https://default123.environment.api.powerplatform.com/powerautomate/x' | Should -BeTrue
        Test-HMTeamsWebhookHostKnown 'https://example.org/x' | Should -BeFalse
    }
    It 'Nachricht ist eine Adaptive Card im Format der Workflows-Vorlage' {
        $j = New-HMTeamsPayload -Title 'Server-Backup FEHLGESCHLAGEN' -Lines @('Platte: X-1', '', 'Hinweis: y') -Level 'Error' -Source 'SRV'
        $o = $j | ConvertFrom-Json
        $o.type | Should -Be 'message'
        $a = @($o.attachments)
        $a.Count | Should -Be 1
        $a[0].contentType | Should -Be 'application/vnd.microsoft.card.adaptive'
        $a[0].content.type | Should -Be 'AdaptiveCard'
        $b = @($a[0].content.body)
        $b[0].text | Should -Be 'Server-Backup FEHLGESCHLAGEN'
        $b[0].color | Should -Be 'Attention'
        $b.Count | Should -Be 4   # Titel, 2 Zeilen (leere entfaellt), Fusszeile
        $b[3].text | Should -Match '^SRV'
    }
    It 'Senden ohne eingetragene Adresse: kein Fehler, nur Hinweis' {
        Mock Get-HMNotifyConfig { [pscustomobject]@{ Url = ''; OnSuccess = $false; Configured = $false; Error = '' } }
        Send-HMNotify -Title 't' -Level 'Error' | Should -BeNullOrEmpty
        Send-HMTeamsMessage -Title 't' | Should -Match 'kein Teams-Webhook'
    }
    It 'Kategorien: Standardwerte, unbekannte Kategorie = ein, Konfiguration ueberschreibt' {
        $d = Get-HMNotifyDefaultCats
        $d['SbError'] | Should -BeTrue
        $d['SbOK'] | Should -BeFalse
        $d['MassDelete'] | Should -BeTrue
        $d.Keys.Count | Should -Be $script:HMNotifyCats.Count
        Test-HMNotifyCat $null 'SbOK' | Should -BeFalse
        Test-HMNotifyCat $null 'GibtEsNicht' | Should -BeTrue
        $cfg = [pscustomobject]@{ Cats = @{ SbOK = $true; Health = $false } }
        Test-HMNotifyCat $cfg 'SbOK' | Should -BeTrue
        Test-HMNotifyCat $cfg 'Health' | Should -BeFalse
        Test-HMNotifyCat ([pscustomobject]@{ Url = '' }) 'Reminder' | Should -BeTrue
    }
    It 'ausgeschaltete Kategorie sendet nichts' {
        Mock Get-HMNotifyConfig { [pscustomobject]@{ Url = 'https://localhost:1/x'; OnSuccess = $false; Cats = @{ MassDelete = $false }; Configured = $true; Error = '' } }
        Send-HMNotify -Title 't' -Level 'Error' -Category 'MassDelete' | Should -BeNullOrEmpty
    }
    It 'mehrere Ziele: jede Meldung nur an Ziele mit eingeschalteter Kategorie' {
        $a = Get-HMNotifyDefaultCats; $a['SbOK'] = $true
        $b = Get-HMNotifyDefaultCats; $b['MassDelete'] = $false
        Mock Get-HMNotifyConfig { [pscustomobject]@{ Configured = $true; Error = ''; Url = 'https://x.logic.azure.com/a'; Cats = $a
            Targets = @([pscustomobject]@{ Id = 'a'; Name = 'nur ich'; Url = 'https://x.logic.azure.com/a'; Cats = $a }, [pscustomobject]@{ Id = 'b'; Name = 'Kanal'; Url = 'https://x.logic.azure.com/b'; Cats = $b }) } }
        Mock Send-HMTeamsMessage { '' }
        Send-HMNotify -Title 't' -Level 'Error' -Category 'MassDelete' | Should -Be 'Teams-Benachrichtigung: nur ich: gesendet'
        Should -Invoke Send-HMTeamsMessage -Times 1 -Exactly -ParameterFilter { $Url -like '*/a' }
        Send-HMNotify -Title 't' -Level 'OK' | Should -Match '^Teams-Benachrichtigung: nur ich: gesendet$'
        Send-HMNotify -Title 't' -Level 'Error' -Category 'SbError' | Should -Match 'nur ich: gesendet; Kanal: gesendet'
    }
    It 'Ziele pruefen: Name, doppelte Namen, Adresse, Hoechstzahl' {
        $u = 'https://x.logic.azure.com/a'
        Test-HMNotifyTargets @() | Should -BeNullOrEmpty
        Test-HMNotifyTargets @(@{ Name = 'A'; Url = $u }, @{ Name = 'B'; Url = $u }) | Should -BeNullOrEmpty
        Test-HMNotifyTargets @(@{ Name = ''; Url = $u }) | Should -Match 'keinen Namen'
        Test-HMNotifyTargets @(@{ Name = 'A'; Url = $u }, @{ Name = 'a'; Url = $u }) | Should -Match 'doppelt'
        Test-HMNotifyTargets @(@{ Name = 'A'; Url = '' }) | Should -Match "Ziel 'A'"
        Test-HMNotifyTargets @(1..11 | ForEach-Object { @{ Name = "Z$_"; Url = $u } }) | Should -Match 'hoechstens'
    }
    It 'Kategorien aus gelesener Liste: unbekannte ignoriert, fehlende = Standard' {
        $c = ConvertTo-HMNotifyCats ([pscustomobject]@{ SbOK = $true; Health = $false; Unsinn = $true })
        $c['SbOK'] | Should -BeTrue
        $c['Health'] | Should -BeFalse
        $c['SbError'] | Should -BeTrue
        $c.ContainsKey('Unsinn') | Should -BeFalse
        (ConvertTo-HMNotifyCats @{ Space = $false })['Space'] | Should -BeFalse
    }
    It 'Einstellungsfenster erkennt Aenderungen an den Zielen' {
        . (Join-Path $script:Root 'Functions\UI-Settings.ps1')
        $l1 = @(@{ Id = 'a'; Name = 'Kanal'; Url = 'https://x/a'; Cats = (Get-HMNotifyDefaultCats) })
        $k1 = Get-HMTeamsListKey $l1
        $l1[0].Cats['SbOK'] = $true
        Get-HMTeamsListKey $l1 | Should -Not -Be $k1
        Get-HMTeamsListKey @() | Should -Be ''
    }
    It 'gibt die Adresse nie in Fehlermeldungen aus' {
        $r = Send-HMTeamsMessage -Title 't' -Url 'https://localhost:1/workflows/geheim?sig=GEHEIM'
        $r | Should -Match 'fehlgeschlagen'
        $r | Should -Not -Match 'GEHEIM'
    }
}

Describe 'Teams-Meldung Server-Backup (Kategorien, eine Karte je Lauf)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Core-Notify.ps1')
        $script:AllOn = Get-HMNotifyDefaultCats; foreach ($k in @($script:AllOn.Keys)) { $script:AllOn[$k] = $true }
        function New-TestRes([string]$St = 'OK', [string[]]$Notes = @(), [string]$Health = 'OK', [switch]$Low) {
            [pscustomobject]@{ Status = $St; Notes = $Notes; Health = $Health; HealthText = "Zustand $Health"; Report = 'E:\HUMig-ServerBackup\2026-10-11_Gym'
                Minutes = 42; SizeBytes = [long]200GB; FreeBytes = $(if ($Low) { [long]50GB } else { [long]1500GB }); TotalBytes = [long]2000GB; LowSpace = [bool]$Low
                VersionCount = 12; OldestVersion = '01.09.2026 22:00'; NewestVersion = '11.10.2026 22:00'; VMs = 'DC1, FS1'; Volumes = ''; HostSystem = 'ja' }
        }
    }
    It 'Speicherplatz knapp: weniger frei als benoetigt oder unter 10 %' {
        Test-HMSbLowSpace -Free 50GB -Total 2000GB -Need 200GB | Should -BeTrue
        Test-HMSbLowSpace -Free 150GB -Total 2000GB -Need 100GB | Should -BeTrue
        Test-HMSbLowSpace -Free 1500GB -Total 2000GB -Need 200GB | Should -BeFalse
        Test-HMSbLowSpace -Free 0 -Total 0 -Need 0 | Should -BeFalse
    }
    It 'Erfolg mit Standard-Kategorien: keine Meldung' {
        New-HMSbNotifyMessage -Result (New-TestRes) -ProfileName 'Gym' -Disk 'HUMIG-GYM-1' -Cats (Get-HMNotifyDefaultCats) | Should -BeNullOrEmpty
    }
    It 'Erfolg mit SbOK: Details mit Stand und Speicher' {
        $m = New-HMSbNotifyMessage -Result (New-TestRes) -ProfileName 'Gym' -Disk 'HUMIG-GYM-1' -Cats $script:AllOn -Computer 'HV1'
        $m.Level | Should -Be 'OK'
        $m.Title | Should -Be "Server-Backup 'Gym' auf HV1 erfolgreich"
        ($m.Lines -join '|') | Should -Match 'Versionen auf der Platte: 12'
        ($m.Lines -join '|') | Should -Match 'frei von'
        ($m.Lines -join '|') | Should -Match 'Dauer 42 min'
        ($m.Lines -join '|') | Should -Match 'VMs: DC1, FS1'
        ($m.Lines -join '|') | Should -Match 'Bericht\.html'
    }
    It 'Details aus: nur Platte und Bericht' {
        $c = $script:AllOn.Clone(); $c['Details'] = $false
        $m = New-HMSbNotifyMessage -Result (New-TestRes) -ProfileName 'Gym' -Disk 'D1' -Cats $c
        ($m.Lines -join '|') | Should -Not -Match 'Versionen'
        @($m.Lines).Count | Should -Be 2
    }
    It 'Fehler wird gemeldet, auch wenn Erfolg aus ist' {
        $m = New-HMSbNotifyMessage -Result (New-TestRes -St 'Error' -Notes @('Fehler: x')) -ProfileName 'Gym' -Disk 'D1' -Cats (Get-HMNotifyDefaultCats)
        $m.Level | Should -Be 'Error'
        $m.Title | Should -Match 'FEHLGESCHLAGEN'
        ($m.Lines -join '|') | Should -Match 'Hinweis: Fehler: x'
    }
    It 'nur Plattenzustand auffaellig: Warnung ueber Kategorie Health, abschaltbar' {
        $r = New-TestRes -St 'Warning' -Notes @('Platte: Warnung') -Health 'Warning'
        $c = Get-HMNotifyDefaultCats
        $m = New-HMSbNotifyMessage -Result $r -ProfileName 'Gym' -Disk 'D1' -Cats $c
        $m.Level | Should -Be 'Warning'
        ($m.Lines -join '|') | Should -Match 'Plattenzustand: Zustand Warning'
        ($m.Lines -join '|') | Should -Not -Match 'Hinweis: Platte'
        $c['Health'] = $false
        New-HMSbNotifyMessage -Result $r -ProfileName 'Gym' -Disk 'D1' -Cats $c | Should -BeNullOrEmpty
    }
    It 'Erinnerung und Speicherplatz als eigene Kategorien' {
        $c = Get-HMNotifyDefaultCats
        $m = New-HMSbNotifyMessage -Result (New-TestRes -Low) -ProfileName 'Gym' -Disk 'D1' -Reminders @('Plattenwechsel faellig') -Cats $c
        $m.Level | Should -Be 'Warning'
        ($m.Lines -join '|') | Should -Match 'Erinnerung: Plattenwechsel'
        ($m.Lines -join '|') | Should -Match 'Speicherplatz knapp'
        $c['Reminder'] = $false; $c['Space'] = $false
        New-HMSbNotifyMessage -Result (New-TestRes -Low) -ProfileName 'Gym' -Disk 'D1' -Reminders @('x') -Cats $c | Should -BeNullOrEmpty
    }
}

Describe 'Teams-Meldung geplanter Profil-Backups (Weitergabe als SYSTEM)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Core-Notify.ps1')
        $env:HUMIG_RELAY_NORUN = '1'
        . (Join-Path $script:Root 'Functions\Notify-Relay.ps1')
        function New-TestState([string]$St = 'OK', [switch]$Mass) {
            [pscustomobject]@{ Key = 'S-1-5-21-1|abcdefgh'; Name = 'Taeglich'; Account = 'SCHULE\lehrer1'; Computer = 'NB001'; LastRun = '2026-10-11 12:00'
                LastStatus = $St; LastMessage = '1,2 GB, Dauer 3 min'; LastBackup = 'E:\Backups\2026-10-11_1200_NB001_lehrer1'; LastMassDelete = [bool]$Mass }
        }
    }
    AfterAll { Remove-Item Env:\HUMIG_RELAY_NORUN -ErrorAction SilentlyContinue }
    It 'Standard: Fehler, uebersprungen, Warnung melden - Erfolg nicht' {
        $c = Get-HMNotifyDefaultCats
        (New-HMProfileNotifyMessage -State (New-TestState 'Error') -Cats $c).Level | Should -Be 'Error'
        (New-HMProfileNotifyMessage -State (New-TestState 'Skipped') -Cats $c).Title | Should -Match 'uebersprungen'
        (New-HMProfileNotifyMessage -State (New-TestState 'Warning') -Cats $c).Level | Should -Be 'Warning'
        New-HMProfileNotifyMessage -State (New-TestState 'OK') -Cats $c | Should -BeNullOrEmpty
    }
    It 'Erfolg mit PbOK: Titel mit Zeitplan, Benutzer, PC; Details mit Backup-Ordner' {
        $c = Get-HMNotifyDefaultCats; $c['PbOK'] = $true
        $m = New-HMProfileNotifyMessage -State (New-TestState 'OK') -Cats $c
        $m.Title | Should -Be "Profil-Backup 'Taeglich' von SCHULE\lehrer1 an NB001: erfolgreich"
        $m.Level | Should -Be 'OK'
        ($m.Lines -join '|') | Should -Match 'Backup: E:\\Backups'
        $c['Details'] = $false
        ((New-HMProfileNotifyMessage -State (New-TestState 'OK') -Cats $c).Lines -join '|') | Should -Not -Match 'Backup:'
    }
    It 'Massenloeschung wird als Fehler gemeldet, auch wenn Erfolg/Warnung aus sind' {
        $c = Get-HMNotifyDefaultCats; $c['PbWarning'] = $false
        $m = New-HMProfileNotifyMessage -State (New-TestState 'Warning' -Mass) -Cats $c
        $m.Level | Should -Be 'Error'
        $m.Title | Should -Match 'MASSENLOESCHUNG'
        $c['MassDelete'] = $false
        New-HMProfileNotifyMessage -State (New-TestState 'Warning' -Mass) -Cats $c | Should -BeNullOrEmpty
    }
    It 'Text aus der Benutzer-Datei wird entschaerft (Steuerzeichen, Links, Laenge)' {
        ConvertTo-HMNotifySafeText "a`tb[Link](https://x)" | Should -Be 'a bLink(https :// x)'
        (ConvertTo-HMNotifySafeText ('x' * 1000)).Length | Should -BeLessThan 410
    }
    It 'Weitergabe nur noetig, wenn ein Ziel Profil-Backup-Kategorien oder Massenloeschung hat' {
        $c = Get-HMNotifyDefaultCats
        Test-HMNotifyRelayNeeded @([pscustomobject]@{ Cats = $c }) | Should -BeTrue
        foreach ($n in @('PbError', 'PbSkipped', 'PbWarning', 'PbOK')) { $c[$n] = $false }
        Test-HMNotifyRelayNeeded @([pscustomobject]@{ Cats = $c }) | Should -BeTrue
        $c['MassDelete'] = $false
        Test-HMNotifyRelayNeeded @([pscustomobject]@{ Cats = $c }) | Should -BeFalse
        Test-HMNotifyRelayNeeded @() | Should -BeFalse
    }
    It 'meldet nur neue, junge Laeufe und hoechstens alle 10 Minuten je Zeitplan' {
        $now = [datetime]'2026-10-11 12:05'
        $r = New-TestState
        Test-HMRelayDue $r $null $now | Should -BeTrue
        Test-HMRelayDue $r ([pscustomobject]@{ Run = '2026-10-11 12:00'; Sent = '' }) $now | Should -BeFalse
        Test-HMRelayDue $r ([pscustomobject]@{ Run = '2026-10-11 11:00'; Sent = '2026-10-11 12:01:00' }) $now | Should -BeFalse
        Test-HMRelayDue $r ([pscustomobject]@{ Run = '2026-10-11 11:00'; Sent = '2026-10-11 11:01:00' }) $now | Should -BeTrue
        Test-HMRelayDue $r $null ([datetime]'2026-10-11 15:00') | Should -BeFalse
        $r.LastRun = 'Unsinn'; Test-HMRelayDue $r $null $now | Should -BeFalse
    }
    It 'zusammengesetztes SYSTEM-Skript ist fehlerfrei' {
        $t = Get-HMNotifyRelayText
        $e = $null; [void][System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)
        @($e).Count | Should -Be 0
        $t | Should -Match 'function Invoke-HMNotifyRelay'
        $t | Should -Match 'function Send-HMTeamsMessage'
    }
}

Describe 'VM-Export (Hyper-V Export-VM) und Teams-Ziele je Server-Backup-Profil' {
    BeforeAll { . (Join-Path $script:Root 'Functions\Core-Notify.ps1') }
    It 'Ziel: Platte (Ordner HUMig-Export) oder eigener Ordner' {
        Get-HMSbExportBase '' 'e' | Should -Be 'E:\HUMig-Export'
        Get-HMSbExportBase '' 'F:\' | Should -Be 'F:\HUMig-Export'
        Get-HMSbExportBase '\\nas\vm\' 'E' | Should -Be '\\nas\vm'
        Get-HMSbExportBase '' '' | Should -Be ''
        Get-HMSbFreeBytes '\\nas\vm' | Should -Be -1
    }
    It 'vorhandene Exporte: nur fertige Ordner mit Kennung dieser VM, aeltester zuerst' {
        $b = Join-Path $TestDrive 'Exp'
        $d = Get-HMSbExportVmDir $b 'DC 1'
        $mk = @{ '2026-10-02_2200' = 'id-1'; '2026-10-01_2200' = 'id-1'; '2026-10-02_2200.unvollstaendig' = 'id-1'; 'Notizen' = 'id-1'; '2026-10-03_220015' = 'id-1'; '2026-10-04_2200' = 'id-2'; '2026-10-05_2200' = '' }
        foreach ($n in $mk.Keys) {
            New-Item -ItemType Directory -Path (Join-Path $d $n) -Force | Out-Null
            if ($mk[$n]) { Set-Content -LiteralPath (Join-Path (Join-Path $d $n) '.humig-export') -Value @($mk[$n], 'DC 1') }
        }
        $l = @(Get-HMSbExports $b 'DC 1' 'id-1')
        $l.Count | Should -Be 3
        $l[0].Name | Should -Be '2026-10-01_2200'
        $l[2].Name | Should -Be '2026-10-03_220015'
        @(Get-HMSbExports $b 'DC 1').Count | Should -Be 4
        @(Get-HMSbExports $b 'DC 1' 'id-1' -Temp).Name | Should -Be '2026-10-02_2200.unvollstaendig'
        @(Get-HMSbExports $b 'GibtEsNicht').Count | Should -Be 0
    }
    It 'Loeschen eines Export-Ordners entfernt nur den Ordner' {
        $x = Join-Path $TestDrive 'Del\2026-10-01_2200'
        New-Item -ItemType Directory -Path (Join-Path $x 'VM\Virtual Hard Disks') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $x 'VM\Virtual Hard Disks\a.vhdx') -Value 'x'
        Remove-HMSbExportDir $x | Should -BeNullOrEmpty
        Test-Path -LiteralPath $x | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $TestDrive 'Del') | Should -BeTrue
        Remove-HMSbExportDir (Join-Path $TestDrive 'GibtEsNicht') | Should -BeNullOrEmpty
    }
    It 'Profil: Export-Einstellungen mit Standardwerten, nach der Sicherung nur mit VMs' {
        $p = ConvertTo-HMSbProfile ([pscustomobject]@{ Name = 'Gym' })
        $p.ExportAfter | Should -BeFalse
        $p.ExportKeep | Should -Be 1
        @($p.ExportVMs).Count | Should -Be 0
        Get-HMSbExportOptions $p | Should -BeNullOrEmpty
        $p2 = ConvertTo-HMSbProfile ([pscustomobject]@{ Name = 'Gym'; ExportAfter = $true; ExportVMs = @('DC1', ' ', 'FS1'); ExportKeep = 25; ExportFolder = ' \\nas\vm ' })
        $o = Get-HMSbExportOptions $p2
        @($o.VMs) -join ',' | Should -Be 'DC1,FS1'
        $o.Keep | Should -Be 1
        $o.Folder | Should -Be '\\nas\vm'
        Get-HMSbExportOptions (ConvertTo-HMSbProfile ([pscustomobject]@{ Name = 'X'; ExportAfter = $true })) | Should -BeNullOrEmpty
    }
    It 'Teams-Meldung: Export-Fehler ueber eigene Kategorie, Sicherung selbst bleibt OK' {
        $r = [pscustomobject]@{ Status = 'Warning'; Notes = @('Export: DC1 fehlgeschlagen'); Health = 'OK'; HealthText = 'OK'; Report = 'E:\HUMig-ServerBackup\x'
            Minutes = 10; SizeBytes = [long]10GB; FreeBytes = [long]900GB; TotalBytes = [long]1000GB; LowSpace = $false; VersionCount = 2; OldestVersion = 'a'; NewestVersion = 'b'
            VMs = 'DC1'; Volumes = ''; HostSystem = ''; Export = 'DC1 -> E:\HUMig-Export (FEHLER)'; ExportStatus = 'Error' }
        $c = Get-HMNotifyDefaultCats
        $m = New-HMSbNotifyMessage -Result $r -ProfileName 'Gym' -Disk 'D1' -Cats $c
        $m.Level | Should -Be 'Error'
        ($m.Lines -join '|') | Should -Match 'VM-Export FEHLGESCHLAGEN'
        ($m.Lines -join '|') | Should -Match 'Hinweis: DC1 fehlgeschlagen'
        $c['SbExport'] = $false
        New-HMSbNotifyMessage -Result $r -ProfileName 'Gym' -Disk 'D1' -Cats $c | Should -BeNullOrEmpty
        $c['SbExport'] = $true; $c['SbOK'] = $true
        $ok = $r.PSObject.Copy(); $ok.Status = 'OK'; $ok.Notes = @(); $ok.ExportStatus = 'OK'; $ok.Export = 'DC1 -> E:\HUMig-Export'
        $m2 = New-HMSbNotifyMessage -Result $ok -ProfileName 'Gym' -Disk 'D1' -Cats $c
        $m2.Level | Should -Be 'OK'
        ($m2.Lines -join '|') | Should -Match 'VM-Export: DC1'
    }
    It 'Ziel gilt fuer alle oder ausgewaehlte Server-Backup-Profile' {
        $all = [pscustomobject]@{ Name = 'A'; SbProfiles = @() }
        $gym = [pscustomobject]@{ Name = 'B'; SbProfiles = @('Gym', ' gym ', '') }
        Test-HMNotifySbProfile $all 'EUGym' | Should -BeTrue
        Test-HMNotifySbProfile ([pscustomobject]@{ Name = 'alt' }) 'EUGym' | Should -BeTrue
        Test-HMNotifySbProfile $gym 'GYM' | Should -BeTrue
        Test-HMNotifySbProfile $gym 'EUGym' | Should -BeFalse
        Test-HMNotifySbProfile $gym '' | Should -BeTrue
        @(ConvertTo-HMNotifySbProfiles $gym.SbProfiles).Count | Should -Be 1
    }
    It 'Send-HMNotify -SbProfile: nur an Ziele dieses Profils' {
        $a = Get-HMNotifyDefaultCats
        Mock Get-HMNotifyConfig { [pscustomobject]@{ Configured = $true; Error = ''; Url = 'https://x.logic.azure.com/a'; Cats = $a
            Targets = @([pscustomobject]@{ Id = 'a'; Name = 'Gym-Kanal'; Url = 'https://x.logic.azure.com/a'; Cats = $a; SbProfiles = @('Gym') }, [pscustomobject]@{ Id = 'b'; Name = 'alle'; Url = 'https://x.logic.azure.com/b'; Cats = $a; SbProfiles = @() }) } }
        Mock Send-HMTeamsMessage { '' }
        Send-HMNotify -Title 't' -Level 'Error' -Category 'SbError' -SbProfile 'EUGym' | Should -Be 'Teams-Benachrichtigung: alle: gesendet'
        Send-HMNotify -Title 't' -Level 'Error' -Category 'SbError' -SbProfile 'Gym' | Should -Match 'Gym-Kanal: gesendet; alle: gesendet'
        Send-HMNotify -Title 't' -Level 'Error' -Category 'SbError' | Should -Match 'Gym-Kanal: gesendet; alle: gesendet'
    }
    It 'Einstellungsfenster erkennt Aenderung der Profil-Auswahl' {
        . (Join-Path $script:Root 'Functions\UI-Settings.ps1')
        $l = @(@{ Id = 'a'; Name = 'K'; Url = 'https://x/a'; Cats = (Get-HMNotifyDefaultCats); SbProfiles = @() })
        $k = Get-HMTeamsListKey $l
        $l[0].SbProfiles = @('Gym')
        Get-HMTeamsListKey $l | Should -Not -Be $k
    }
}

Describe 'HUPilot: Ordner finden und Hashes uebergeben' {
    BeforeAll {
        function Out-Console { param($m, $l) }
        function Confirm-Action { param($m, $t) $false }
        function Read-JsonFile([string]$Path) { if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json } }
        . (Join-Path $script:Root 'Functions\Tools-School.ps1')
        $script:HP = Join-Path $TestDrive 'Stick'
        New-Item -ItemType Directory -Path (Join-Path $script:HP 'HUPilot\Setup') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:HP 'HUPilot\Setup\HUPilot-Setup.ps1') -Value '#'
        Set-Content -LiteralPath (Join-Path $script:HP 'HUPilot-Setup.cmd') -Value '@echo off'
    }
    It 'findet den HUPilot-Ordner ueber Stick-Ordner, cmd, ps1 und HUPilot-Ordner' {
        $want = (Resolve-Path -LiteralPath (Join-Path $script:HP 'HUPilot')).ProviderPath
        Resolve-HMHUPilotDir $script:HP | Should -Be $want
        Resolve-HMHUPilotDir (Join-Path $script:HP 'HUPilot-Setup.cmd') | Should -Be $want
        Resolve-HMHUPilotDir (Join-Path $script:HP 'HUPilot\Setup\HUPilot-Setup.ps1') | Should -Be $want
        Resolve-HMHUPilotDir (Join-Path $script:HP 'HUPilot') | Should -Be $want
        Resolve-HMHUPilotDir (Join-Path $TestDrive 'GibtEsNicht') | Should -Be ''
        Resolve-HMHUPilotDir '' | Should -Be ''
    }
    It 'ohne eingetragenes HUPilot wird nichts geschrieben' {
        $script:ConfigDir = Join-Path $TestDrive 'CfgLeer'
        Add-HMHUPilotHashes @([pscustomobject]@{ Serial = 'SN1'; Hash = 'AAA'; Tag = '' })
        Test-Path -LiteralPath (Join-Path $script:HP 'HUPilot\logs\hashes.csv') | Should -BeFalse
    }
    It 'warnt vor dem Start als Administrator, wenn normale Benutzer die Datei aendern duerfen' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        $f = Join-Path $TestDrive 'Risk\HUPilot\Setup\HUPilot-Setup.ps1'
        New-Item -ItemType Directory -Path (Split-Path $f -Parent) -Force | Out-Null
        Set-Content -LiteralPath $f -Value '#'
        # Rechte direkt ueber .NET setzen: Set-Acl verlangt bei geschuetzten Rechten ohne Adminrechte SeSecurityPrivilege und
        # scheitert dann ohne Abbruch (Test liefe mit falschen Rechten weiter). PowerShell 7 hat dafuer nur die Erweiterungsmethode
        $put = { param($p, $a) $i = Get-Item -LiteralPath $p; if ($i.PSObject.Methods['SetAccessControl']) { $i.SetAccessControl($a) } else { [System.IO.FileSystemAclExtensions]::SetAccessControl($i, $a) } }
        # nur eigenes Konto, SYSTEM und Administratoren (Vererbung aus)
        $acl = Get-Acl -LiteralPath $f
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($sid in @('S-1-5-18', 'S-1-5-32-544', ([System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value))) {
            $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'Allow')))
        }
        & $put $f $acl
        $d = Get-Acl -LiteralPath (Split-Path $f -Parent)
        $d.SetAccessRuleProtection($true, $false)
        foreach ($sid in @('S-1-5-18', 'S-1-5-32-544', ([System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value))) {
            $d.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier($sid)), 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
        }
        & $put (Split-Path $f -Parent) $d
        $rk = Get-HMHUPilotRisk $f
        # nur Datei und Ordner bewerten: die Rechte der Ordner darueber (Profil, TEMP) haengen vom PC ab
        @($rk | Where-Object { $_ -match 'duerfen (die Datei|den Ordner) aendern|nicht lesbar' }).Count | Should -Be 0
        foreach ($x in $rk) { $x | Should -BeOfType [string] }
        # Benutzer duerfen lesen: keine Warnung
        $acl = Get-Acl -LiteralPath $f
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'ReadAndExecute', 'Allow')))
        & $put $f $acl
        $rk = Get-HMHUPilotRisk $f
        @($rk | Where-Object { $_ -match 'normale Benutzer' }).Count | Should -Be 0
        # Benutzer duerfen aendern: Warnung
        $acl = Get-Acl -LiteralPath $f
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'Modify', 'Allow')))
        & $put $f $acl
        $rk = Get-HMHUPilotRisk $f
        @($rk | Where-Object { $_ -match 'normale Benutzer duerfen die Datei' }).Count | Should -Be 1
        # anderes einzelnes Konto mit Schreibrecht (z. B. Ordner im Profil eines Standardbenutzers): ebenfalls Warnung
        $f2 = Join-Path (Split-Path $f -Parent) 'B.ps1'; Set-Content -LiteralPath $f2 -Value '#'
        $a2 = Get-Acl -LiteralPath $f2
        $a2.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier('S-1-5-21-1-2-3-1001')), 'Modify', 'Allow')))
        & $put $f2 $a2
        $rk = Get-HMHUPilotRisk $f2
        @($rk | Where-Object { $_ -match 'duerfen die Datei' }).Count | Should -Be 1
    }
}

Describe 'Testinstallation (Sandbox): Installation ins Benutzerprofil erkennen' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Tools-Sandbox.ps1')
        function New-HMSbxRes($Entries, $UserFolders) {
            [pscustomobject]@{ ExitCode = 0; InstallStatus = 'OK'; InstallText = 'installiert'; Seconds = 10; NewEntries = @($Entries); NewFolders = @(); UserFolders = @($UserFolders); SelectedKey = ''
                DesktopLinks = @(); DesktopLinksLeft = @(); InstallWindows = @(); UninstallWindows = @(); Deps = @(); UninstallTested = $false; InstallLog = ''; UninstallLog = ''; Error = '' }
        }
    }
    It 'Programme-Ordner fuer alle Benutzer (HKLM) + AppData\Local\Programs\Common: kein Benutzerprofil-Hinweis (Greenshot)' {
        $e = [pscustomobject]@{ Key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Greenshot_is1'; DisplayName = 'Greenshot 1.3.323'; DisplayVersion = '1.3.323'; Publisher = 'Greenshot'
            UninstallString = '"C:\Program Files\Greenshot\unins000.exe"'; QuietUninstallString = '"C:\Program Files\Greenshot\unins000.exe" /SILENT'; InstallLocation = 'C:\Program Files\Greenshot\'; DisplayIcon = 'C:\Program Files\Greenshot\Greenshot.exe' }
        $uf = @('C:\Users\WDAGUtilityAccount\AppData\Local\Programs\Common', 'C:\Users\WDAGUtilityAccount\AppData\Roaming\Greenshot', 'C:\Users\WDAGUtilityAccount\AppData\Local\Greenshot')
        $s = Get-HMSandboxSummary -Result (New-HMSbxRes @($e) $uf) -Settings ([pscustomobject]@{ Name = 'Greenshot 1.3.323' })
        $s.Proposal.RunAsUser | Should -BeFalse
        $s.SandboxInfo.UserProfile | Should -BeFalse
        @($s.Proposal.Warnings | Where-Object { $_ -match 'Benutzerprofil' }).Count | Should -Be 0
        $s.Proposal.DetectName | Should -Be 'Greenshot*'
    }
    It 'Eintrag in HKCU bzw. nur neuer Ordner in AppData\Local\Programs: Benutzerprofil' {
        $e = [pscustomobject]@{ Key = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Uninstall\App_is1'; DisplayName = 'App 1.0'; DisplayVersion = '1.0'; Publisher = 'X'
            UninstallString = '"C:\Users\WDAGUtilityAccount\AppData\Local\Programs\App\unins000.exe"'; QuietUninstallString = ''; InstallLocation = 'C:\Users\WDAGUtilityAccount\AppData\Local\Programs\App\'; DisplayIcon = '' }
        (Get-HMSandboxSummary -Result (New-HMSbxRes @($e) @()) -Settings ([pscustomobject]@{ Name = 'App' })).Proposal.RunAsUser | Should -BeTrue
        (Get-HMSandboxSummary -Result (New-HMSbxRes @() @('C:\Users\WDAGUtilityAccount\AppData\Local\Programs\App')) -Settings ([pscustomobject]@{ Name = 'App' })).Proposal.RunAsUser | Should -BeTrue
    }
}

Describe 'Handy-Fernbedienung: QR-Code, Kopplung, Anfragen' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
        function New-HMRemTestState {
            $S = New-HMRemoteState
            $S.Pc = 'TESTPC'; $S.Version = '9.9.9'
            $S.Static = Get-HMRemoteWebFiles -Version '9.9.9' -Pc 'TESTPC' -Icon192 ([byte[]](1, 2)) -Icon512 ([byte[]](3, 4)) -Ca ([byte[]](48, 1, 0))
            return $S
        }
        function Invoke-HMRemTest($S, [string]$Method, [string]$Path, $Body = $null, [string]$Token = '', [string]$Ip = '10.0.0.9', [string]$Origin = '', [hashtable]$Query = @{}) {
            $b = if ($null -ne $Body) { $Body | ConvertTo-Json -Compress } else { '' }
            $a = if ($Token) { "Bearer $Token" } else { '' }
            return (Get-HMRemoteResponse $S @{ Method = $Method; Path = $Path; Query = $Query; Auth = $a; Origin = $Origin; Host = '10.0.0.5:8443'; Body = $b; Ip = $Ip; Now = (Get-Date) })
        }
        function Get-HMRemTestMd5([string]$s) {
            $m = [System.Security.Cryptography.MD5]::Create()
            try { return ([BitConverter]::ToString($m.ComputeHash([Text.Encoding]::ASCII.GetBytes($s))) -replace '-', '') } finally { $m.Dispose() }
        }
    }
    It 'QR-Code: Version, Groesse und Module wie die Referenz (Python qrcode, Byte-Modus, Fehlerkorrektur M)' {
        $q = ConvertTo-HMQrMatrix 'https://10.1.1.5:8443/#c=123456' -Mask 2
        $q.Version | Should -Be 3; $q.Size | Should -Be 29
        Get-HMRemTestMd5 (-join $q.Modules) | Should -Be '29844F505C3044CEB3D5A597B7FE6CBB'
        $q = ConvertTo-HMQrMatrix 'https://192.168.178.200:65535/#c=987654' -Mask 5
        Get-HMRemTestMd5 (-join $q.Modules) | Should -Be 'C4A16335056A9538C86C93805DEE6648'
        (ConvertTo-HMQrMatrix ('x' * 200)).Version | Should -Be 10
        { ConvertTo-HMQrMatrix ('x' * 300) } | Should -Throw
    }
    It 'Token und Code: zufaellig, Format, nur Hash vergleichbar' {
        $t1 = New-HMRemoteToken; $t2 = New-HMRemoteToken
        $t1 | Should -Match '^[A-Za-z0-9_-]{43}$'; $t1 | Should -Not -Be $t2
        New-HMRemotePairCode | Should -Match '^\d{6}$'
        Test-HMRemoteEqual '123456' '123456' | Should -BeTrue
        Test-HMRemoteEqual '123456' '123457' | Should -BeFalse
        ConvertTo-HMRemoteDeviceName "<b>Max</b>`n" | Should -Be 'bMax/b'
        ConvertTo-HMRemoteDeviceName '' | Should -Be 'Handy'
        (ConvertTo-HMRemoteDeviceName ('a' * 80)).Length | Should -Be 40
    }
    It 'Seite: statische Dateien, keine Inline-Skripte, kein innerHTML' {
        $S = New-HMRemTestState
        $r = Invoke-HMRemTest $S 'GET' '/'
        $r.Code | Should -Be 200; $r.Type | Should -Match 'text/html'
        $html = [Text.Encoding]::UTF8.GetString($r.Bytes)
        $html | Should -Match '<script src="/app.js" defer></script>'
        $html | Should -Not -Match '<script>'
        $html | Should -Not -Match '\son[a-z]+='
        $html | Should -Not -Match '\sstyle='
        [Text.Encoding]::UTF8.GetString($S.Static['/app.js'].Bytes) | Should -Not -Match 'innerHTML|outerHTML|insertAdjacentHTML|eval\('
        [Text.Encoding]::UTF8.GetString($S.Static['/sw.js'].Bytes) | Should -Match "humig-9\.9\.9"
        ([Text.Encoding]::UTF8.GetString($S.Static['/manifest.webmanifest'].Bytes) | ConvertFrom-Json).name | Should -Be 'HUMig TESTPC'
        (Invoke-HMRemTest $S 'GET' '/ca.cer').Headers['Content-Disposition'] | Should -Match 'HUMig-CA.cer'
        (Invoke-HMRemTest $S 'GET' '/gibtsnicht').Code | Should -Be 404
        (Invoke-HMRemTest $S 'POST' '/').Code | Should -Be 405
        $script:HMRemoteHeaders['Content-Security-Policy'] | Should -Match "script-src 'self'"
        $script:HMRemoteHeaders['Content-Security-Policy'] | Should -Match "frame-ancestors 'none'"
    }
    It 'Koppeln: nur offen, falscher Code zaehlt, nach 5 Fehlversuchen gesperrt' {
        $S = New-HMRemTestState
        (Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = '123456'; name = 'A' }).Code | Should -Be 409
        $code = Open-HMRemotePairing $S
        $bad = if ($code -eq '000000') { '111111' } else { '000000' }
        for ($i = 1; $i -le 5; $i++) { (Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $bad } -Ip "10.0.0.$i").Code | Should -Be 403 }
        $S.Pair.Locked | Should -BeTrue
        (Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $code } -Ip '10.0.0.50').Code | Should -Be 409
        $S.Devices.Count | Should -Be 0
    }
    It 'Koppeln: richtiger Code -> Token, gespeichert wird nur der Hash; danach Zugriff, Entfernen wirkt sofort' {
        $S = New-HMRemTestState
        $code = Open-HMRemotePairing $S
        $r = Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $code; name = 'Pixel' }
        $r.Code | Should -Be 200
        $j = $r.Text | ConvertFrom-Json
        $j.token | Should -Match '^[A-Za-z0-9_-]{43}$'
        $S.Devices.ContainsKey($j.token) | Should -BeFalse
        $S.Devices.ContainsKey((Get-HMRemoteHash $j.token)) | Should -BeTrue
        $r.Log | Should -Not -Match ([regex]::Escape($j.token))
        $S.Events.Dequeue().Kind | Should -Be 'Paired'
        # Code gilt nur einmal - fuer das naechste Handy gibt es einen neuen
        $S.Pair.Code | Should -Not -Be $code
        $S.Pair.Code | Should -Match '^\d{6}$'
        (Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $code; name = 'Zweit' } -Ip '10.0.0.77').Code | Should -Be 403
        (Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $S.Pair.Code; name = 'Zweit' } -Ip '10.0.0.78').Code | Should -Be 200
        (Invoke-HMRemTest $S 'GET' '/api/state' -Token $j.token).Code | Should -Be 200
        $S.Devices.Clear()
        (Invoke-HMRemTest $S 'GET' '/api/state' -Token $j.token).Code | Should -Be 401
    }
    It 'Ohne gueltiges Token: 401, nach 10 Fehlversuchen von einer Adresse 429' {
        $S = New-HMRemTestState
        for ($i = 0; $i -lt 10; $i++) { (Invoke-HMRemTest $S 'GET' '/api/state' -Token ('x' * 43) -Ip '10.9.9.9').Code | Should -Be 401 }
        (Invoke-HMRemTest $S 'GET' '/api/state' -Token ('x' * 43) -Ip '10.9.9.9').Code | Should -Be 429
        (Invoke-HMRemTest $S 'GET' '/api/state' -Ip '10.9.9.8').Code | Should -Be 401
    }
    It 'Status: gueltiges JSON mit Startseite, Vorgang und neuen Konsolenzeilen' {
        $S = New-HMRemTestState
        $code = Open-HMRemotePairing $S
        $tok = ((Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $code; name = 'P' }).Text | ConvertFrom-Json).token
        $data = [pscustomobject]@{ Time = (Get-Date '2026-10-13 08:00'); Warnings = @([pscustomobject]@{ Level = 'Error'; Area = 'Zeitplan'; Text = 'Plan <x> "1"' }); Schedules = @(); Backups = @(); Server = @(); Apps = @() }
        $S.StatusJson = ConvertTo-HMRemoteStatusJson $data
        $job = @{ Started = (Get-Date).AddSeconds(-65); Progress = 42; Status = 'kopiere'; Cancel = $false }
        $S.JobJson = ConvertTo-HMRemoteJobJson $job 'Backup PC1'
        Add-HMRemoteLineTo $S 'eins' 'Info'; Add-HMRemoteLineTo $S 'zwei' 'Error'
        $j = (Invoke-HMRemTest $S 'GET' '/api/state' -Token $tok -Query @{ since = '1' }).Text | ConvertFrom-Json
        $j.ok | Should -BeTrue; $j.pc | Should -Be 'TESTPC'; $j.device | Should -Be 'P'
        $j.status.warnings[0].text | Should -Be 'Plan <x> "1"'
        $j.job.running | Should -BeTrue; $j.job.progress | Should -Be 42; $j.job.title | Should -Be 'Backup PC1'
        @($j.lines).Count | Should -Be 1; $j.lines[0].t | Should -Be 'zwei'; $j.seq | Should -Be 2
        (ConvertTo-HMRemoteJobJson $null '' @{ Title = 'X'; Result = 'erfolgreich'; Time = '13.10. 08:00' } | ConvertFrom-Json).lastTitle | Should -Be 'X'
        for ($i = 0; $i -lt 350; $i++) { Add-HMRemoteLineTo $S "z$i" 'Info' }
        $S.Lines.Count | Should -Be 300
    }
    It 'Live-Anzeige (Durchsatz, CPU, RAM) im Vorgang: Texte und Verlauf, Werte gerundet, ohne Anzeige kein Feld' {
        function Format-HMSize($b) { "$b" }; function Format-HMDuration($d) { 'x' }
        . (Join-Path $script:Root 'Functions\UI-Monitor.ps1')
        $h = @{ Wr = New-Object System.Collections.Generic.List[double]; Rd = New-Object System.Collections.Generic.List[double]; Cpu = New-Object System.Collections.Generic.List[double]; Ram = New-Object System.Collections.Generic.List[double] }
        $h.Wr.Add(3MB); $h.Wr.Add(1572864.0); $h.Cpu.Add(12.345)
        $m = New-HMMonSnap $h '1,0 MB/s  /  3,0 MB/s' 'Durchschnitt' '12 %' '8 logische Prozessoren' '86 %' '13,5 von 15,7 GB belegt' $false
        $job = @{ Started = (Get-Date).AddSeconds(-5); Progress = 10; Status = 'kopiere'; Cancel = $false }
        $j = ConvertTo-HMRemoteJobJson $job 'Backup' -Mon $m | ConvertFrom-Json
        $j.mon.cpu | Should -Be '12 %'; $j.mon.ram | Should -Be '86 %'
        @($j.mon.wr) | Should -Be @(3, 1.5); @($j.mon.cpuH) | Should -Be @(12.3); @($j.mon.rd).Count | Should -Be 0
        $j.mon.done | Should -BeFalse
        (ConvertTo-HMRemoteJobJson $null '' -Mon $m | ConvertFrom-Json).mon.io | Should -Be '1,0 MB/s  /  3,0 MB/s'
        (ConvertTo-HMRemoteJobJson $job 'Backup' | ConvertFrom-Json).PSObject.Properties.Name | Should -Not -Contain 'mon'
        $f = Get-HMRemoteWebFiles -Version '1' -Pc 'PC'
        $html = [Text.Encoding]::UTF8.GetString($f['/index.html'].Bytes); $js = [Text.Encoding]::UTF8.GetString($f['/app.js'].Bytes)
        $html | Should -Match 'id="jMon"'; $js | Should -Match 'function renderMon'
        $js | Should -Not -Match 'innerHTML'
    }
    It 'Abbrechen nur mit Bestaetigung und Token, fremde Herkunft abgelehnt; Entkoppeln' {
        $S = New-HMRemTestState
        $code = Open-HMRemotePairing $S
        $tok = ((Invoke-HMRemTest $S 'POST' '/api/pair' @{ code = $code; name = 'P' }).Text | ConvertFrom-Json).token
        (Invoke-HMRemTest $S 'POST' '/api/cancel' @{ } -Token $tok).Code | Should -Be 400
        $S.CancelReq | Should -BeNullOrEmpty
        (Invoke-HMRemTest $S 'POST' '/api/cancel' @{ confirm = $true } -Token $tok -Origin 'https://boese.example').Code | Should -Be 403
        (Invoke-HMRemTest $S 'POST' '/api/cancel' @{ confirm = $true } -Token $tok -Origin 'https://10.0.0.5:8443').Code | Should -Be 202
        $S.CancelReq.By | Should -Be 'P'
        (Invoke-HMRemTest $S 'POST' '/api/cancel' @{ confirm = $true }).Code | Should -Be 401
        (Invoke-HMRemTest $S 'POST' '/api/unpair' @{ } -Token $tok).Code | Should -Be 200
        $S.Devices.Count | Should -Be 0
    }
    It 'Geraete-Datei: speichern und lesen (nur Hashes), kaputte Eintraege ignoriert' {
        $f = Join-Path $TestDrive 'dev.json'
        $d = [hashtable]::Synchronized(@{}); $d[(Get-HMRemoteHash 'abc')] = @{ Id = '1'; Name = 'A'; Created = 'x'; LastSeen = 'y'; LastIp = '10.0.0.1' }
        Save-HMRemoteDevices $d $f
        (Get-Content $f -Raw) | Should -Not -Match '"abc"'
        $r = Read-HMRemoteDevices $f
        $r.Count | Should -Be 1; $r[(Get-HMRemoteHash 'abc')].Name | Should -Be 'A'
        Set-Content $f '{"Devices":[{"Hash":"kaputt","Name":"X"}]}'
        (Read-HMRemoteDevices $f).Count | Should -Be 0
    }
    It 'Netz: private Adressen, Firewall-Gegenstellen, Reihenfolge der Adressen' {
        Test-HMRemotePrivateIp '10.1.1.5' | Should -BeTrue
        Test-HMRemotePrivateIp '172.31.0.1' | Should -BeTrue
        Test-HMRemotePrivateIp '172.32.0.1' | Should -BeFalse
        Test-HMRemotePrivateIp '203.0.113.50' | Should -BeFalse
        @(Get-HMRemoteFirewallRemote @('10.20.0.0/16', 'quatsch', '300.1.1.1', '192.168.1.7')) | Should -Be @('LocalSubnet', '10.20.0.0/16', '192.168.1.7')
        $l = Select-HMRemoteIPs @([pscustomobject]@{ IP = '172.20.1.1'; Gateway = $false; Private = $true }, [pscustomobject]@{ IP = '10.1.1.5'; Gateway = $true; Private = $true }, [pscustomobject]@{ IP = '193.1.1.1'; Gateway = $true; Private = $false })
        $l[0].IP | Should -Be '10.1.1.5'; $l[1].IP | Should -Be '193.1.1.1'
    }
    It 'Zertifikat: Namensbeschraenkung, SAN lesen, Bindung erkennen' {
        $t = Get-HMRemoteNameConstraintText @('pc1', 'pc1.schule.local')
        $t | Should -Match '^2\.5\.29\.30=\{critical\}\{text\}subtree=include&DNS=pc1&DNS=pc1\.schule\.local&IPAddress=10\.0\.0\.0,255\.0\.0\.0&IPAddress=172\.16\.0\.0,255\.240\.0\.0&IPAddress=192\.168\.0\.0,255\.255\.0\.0$'
        # SEQUENCE { dNSName "pc1", iPAddress 10.1.1.5 }
        $raw = [byte[]](0x30, 0x0B, 0x82, 0x03, 0x70, 0x63, 0x31, 0x87, 0x04, 10, 1, 1, 5)
        $s = Get-HMRemoteSan $raw
        $s.Dns | Should -Be @('pc1'); $s.IPs | Should -Be @('10.1.1.5')
        $g = $script:HMRemoteAppId.Trim('{}')
        (ConvertFrom-HMRemoteSslShow "IP:port : 0.0.0.0:8443`n Certificate Hash : 0123456789abcdef0123456789abcdef01234567`n Application ID : {$g}").State | Should -Be 'Ours'
        (ConvertFrom-HMRemoteSslShow "IP:port : 0.0.0.0:8443`n Certificate Hash : 0123456789abcdef0123456789abcdef01234567`n Application ID : {11111111-2222-3333-4444-555555555555}").State | Should -Be 'Foreign'
        (ConvertFrom-HMRemoteSslShow 'Das System kann die angegebene Datei nicht finden.').State | Should -Be 'None'
    }
}

Describe 'Handy-Fernbedienung: Push-Meldungen (ohne Inhalt)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
        function New-HMPushTestState {
            $S = New-HMRemoteState
            $S.Pc = 'TESTPC'; $S.Version = '9.9.9'; $S.PushKey = 'BPUBKEY'
            return $S
        }
        function Invoke-HMPushTest($S, [string]$Method, [string]$Path, $Body = $null, [string]$Token = '') {
            $b = if ($null -ne $Body) { $Body | ConvertTo-Json -Compress } else { '' }
            return (Get-HMRemoteResponse $S @{ Method = $Method; Path = $Path; Query = @{}; Auth = $(if ($Token) { "Bearer $Token" } else { '' }); Origin = ''; Host = '10.0.0.5:8443'; Body = $b; Ip = '10.0.0.9'; Now = (Get-Date) })
        }
    }
    It 'nimmt nur Adressen der Push-Dienste an (kein Senden an beliebige Adressen)' {
        foreach ($ok in @('https://fcm.googleapis.com/fcm/send/abc:def', 'https://web.push.apple.com/QGx', 'https://updates.push.services.mozilla.com/wpush/v2/x', 'https://db5p.notify.windows.com/w/?token=x', 'https://api.push.apple.com/3/x')) {
            Test-HMRemotePushEndpoint $ok | Should -BeTrue -Because $ok
        }
        foreach ($bad in @('', 'http://fcm.googleapis.com/x', 'https://fcm.googleapis.com:8443/x', 'https://fcm.googleapis.com.evil.example/x', 'https://evil.example/fcm.googleapis.com',
                'https://10.0.0.1/x', 'https://localhost/x', 'https://user:pw@fcm.googleapis.com/x', 'https://notify.windows.com/x', 'https://push.apple.com/x', 'file:///c:/x', ('https://fcm.googleapis.com/' + ('a' * 1100)))) {
            Test-HMRemotePushEndpoint $bad | Should -BeFalse -Because $bad
        }
    }
    It 'Ein/Aus nur mit Token; Adresse wird geprueft und mit dem Handy gespeichert' {
        $S = New-HMPushTestState
        $code = Open-HMRemotePairing $S
        $tok = ((Invoke-HMPushTest $S 'POST' '/api/pair' @{ code = $code; name = 'P' }).Text | ConvertFrom-Json).token
        (Invoke-HMPushTest $S 'GET' '/api/push').Code | Should -Be 401
        $j = (Invoke-HMPushTest $S 'GET' '/api/push' -Token $tok).Text | ConvertFrom-Json
        $j.key | Should -Be 'BPUBKEY'; $j.on | Should -BeFalse
        (Invoke-HMPushTest $S 'POST' '/api/push' @{ endpoint = 'https://192.168.1.10/hook' } -Token $tok).Code | Should -Be 400
        (Invoke-HMPushTest $S 'POST' '/api/push' @{ endpoint = 'https://fcm.googleapis.com/fcm/send/xyz' } -Token $tok).Code | Should -Be 200
        ((Invoke-HMPushTest $S 'GET' '/api/push' -Token $tok).Text | ConvertFrom-Json).on | Should -BeTrue
        $S.Devices[(Get-HMRemoteHash $tok)].PushEndpoint | Should -Be 'https://fcm.googleapis.com/fcm/send/xyz'
        $f = Join-Path $TestDrive 'dev.json'
        Save-HMRemoteDevices $S.Devices $f
        (Read-HMRemoteDevices $f)[(Get-HMRemoteHash $tok)].PushEndpoint | Should -Be 'https://fcm.googleapis.com/fcm/send/xyz'
        # manipulierte Datei: fremde Adresse wird beim Lesen verworfen
        (Get-Content -LiteralPath $f -Raw) -replace 'https://fcm.googleapis.com/fcm/send/xyz', 'https://10.0.0.1/x' | Set-Content -LiteralPath $f -Encoding UTF8
        (Read-HMRemoteDevices $f)[(Get-HMRemoteHash $tok)].PushEndpoint | Should -Be ''
        (Invoke-HMPushTest $S 'POST' '/api/push/off' @{} -Token $tok).Code | Should -Be 200
        $S.Devices[(Get-HMRemoteHash $tok)].PushEndpoint | Should -Be ''
        # ohne Schluessel am PC: Einschalten abgelehnt
        $S.PushKey = ''
        (Invoke-HMPushTest $S 'POST' '/api/push' @{ endpoint = 'https://fcm.googleapis.com/fcm/send/xyz' } -Token $tok).Code | Should -Be 409
    }
    It 'Seite und Service Worker: Ein/Aus im Reiter Mehr, Meldung ohne Inhalt, Klick oeffnet die App' {
        $f = Get-HMRemoteWebFiles -Version '1' -Pc 'PC'
        $js = [Text.Encoding]::UTF8.GetString($f['/app.js'].Bytes); $sw = [Text.Encoding]::UTF8.GetString($f['/sw.js'].Bytes)
        [Text.Encoding]::UTF8.GetString($f['/index.html'].Bytes) | Should -Match 'id="nBtn"'
        $js | Should -Match 'function pushToggle'; $js | Should -Match 'userVisibleOnly: true'
        $sw | Should -Match "addEventListener\('push'"; $sw | Should -Match "addEventListener\('notificationclick'"
        $sw | Should -Match 'showNotification'
        $sw | Should -Not -Match 'e\.data'   # kein Inhalt aus der Push-Nachricht
    }
    It 'VAPID: Schluessel DPAPI-geschuetzt, gleich nach Neuladen, JWT ES256 pruefbar (Windows)' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        $p = Join-Path $TestDrive 'push.json'
        $v = Get-HMRemoteVapid $p
        $v.Public | Should -Match '^[A-Za-z0-9_-]{87}$'   # 65 Byte b64url
        (Get-Content -LiteralPath $p -Raw) | Should -Not -Match ([regex]::Escape($v.Public))
        (Get-HMRemoteVapid $p).Public | Should -Be $v.Public
        $jwt = New-HMRemoteVapidJwt $v 'https://fcm.googleapis.com' (Get-Date '2026-10-13 12:00')
        $parts = $jwt.Split('.'); $parts.Count | Should -Be 3
        $dec = { param($s) $s = $s.Replace('-', '+').Replace('_', '/'); while ($s.Length % 4) { $s += '=' }; [Convert]::FromBase64String($s) }
        $claims = [Text.Encoding]::UTF8.GetString((& $dec $parts[1])) | ConvertFrom-Json
        $claims.aud | Should -Be 'https://fcm.googleapis.com'; $claims.sub | Should -Match '^https://'
        $claims.exp | Should -Be ([int64]((Get-Date '2026-10-13 12:00').ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds + 43200)
        $sig = & $dec $parts[2]; $sig.Length | Should -Be 64
        $ec = New-Object System.Security.Cryptography.ECDsaCng($v.Key); $ec.HashAlgorithm = [System.Security.Cryptography.CngAlgorithm]::Sha256
        $ec.VerifyData([Text.Encoding]::UTF8.GetBytes("$($parts[0]).$($parts[1])"), $sig) | Should -BeTrue
        $d = [hashtable]::Synchronized(@{}); $d[('a' * 64)] = @{ Name = 'P'; PushEndpoint = 'https://web.push.apple.com/abc' }; $d[('b' * 64)] = @{ Name = 'Q'; PushEndpoint = '' }
        $d[('c' * 64)] = @{ Name = 'R'; PushEndpoint = 'https://fcm.googleapis.com/fcm/send/x' }
        $rq = Get-HMRemotePushRequests $d $v   # wie in UI-Remote: direkt zuweisen
        $rq.Count | Should -Be 2
        foreach ($q in $rq) { $q.Url | Should -BeOfType [string]; $q.Auth | Should -Match ('^vapid t=[^,]+, k=' + [regex]::Escape($v.Public) + '$') }
        # Anmeldung je Dienst zwischengespeichert (Apple: hoechstens stuendlich neu)
        $rq2 = Get-HMRemotePushRequests $d $v
        (@($rq2 | Where-Object { $_.Url -like '*apple*' })[0].Auth) | Should -Be (@($rq | Where-Object { $_.Url -like '*apple*' })[0].Auth)
        $none = Get-HMRemotePushRequests ([hashtable]::Synchronized(@{})) $v
        $none.Count | Should -Be 0
    }
    It 'VAPID: neuer Schluessel ist fluechtig, mehrfach anlegbar, nichts im Schluesselspeicher des Kontos (Windows)' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        # ein gespeicherter Schluessel ohne Namen im Konto liess jedes weitere Anlegen scheitern ("Das Objekt ist bereits vorhanden")
        $kd = Join-Path $env:APPDATA 'Microsoft\Crypto\Keys'
        $list = { @(if (Test-Path -LiteralPath $kd) { Get-ChildItem -LiteralPath $kd -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name } }) }
        $before = & $list
        $hadEmpty = [System.Security.Cryptography.CngKey]::Exists('')
        $p1 = Join-Path $TestDrive 'vapid1\push.json'; $p2 = Join-Path $TestDrive 'vapid2\push.json'
        $v1 = Get-HMRemoteVapid $p1
        $v2 = Get-HMRemoteVapid $p2
        $v1.Key.IsEphemeral | Should -BeTrue
        $v2.Key.IsEphemeral | Should -BeTrue
        $v2.Public | Should -Not -Be $v1.Public
        (Get-HMRemoteVapid $p2).Public | Should -Be $v2.Public
        [System.Security.Cryptography.CngKey]::Exists('') | Should -Be $hadEmpty
        @(& $list | Where-Object { $before -notcontains $_ }) | Should -BeNullOrEmpty
    }
}

Describe 'Handy-Fernbedienung: Restzeit, Verlauf mit Bericht, Zusatzanzeigen' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
        . (Join-Path $script:Root 'Functions\UI-Status.ps1')    # Get-HMAuOpenFailures
        . (Join-Path $script:Root 'Functions\UI-Remote.ps1')
        function Invoke-HMHistTest($S, [string]$Method, [string]$Path, $Body = $null, [string]$Token = '') {
            $b = if ($null -ne $Body) { $Body | ConvertTo-Json -Compress } else { '' }
            return (Get-HMRemoteResponse $S @{ Method = $Method; Path = $Path; Query = @{}; Auth = $(if ($Token) { "Bearer $Token" } else { '' }); Origin = ''; Host = '10.0.0.5:8443'; Body = $b; Ip = '10.0.0.9'; Now = (Get-Date) })
        }
    }
    It 'Pruefung v2.1.1: Verlauf tolerant, Meldungsalter vom PC, Netzpfad, Datentraeger aus dem Hintergrund' {
        # N-4: ein defekter Eintrag leert nicht den ganzen Verlauf
        $S = New-HMRemoteState
        Set-HMRemoteHistory $S @([pscustomobject]@{ Id = 'abcdef01'; Title = 'A'; Result = 'ok'; Level = 'OK'; Time = 't'; Seconds = 'abc'; Bytes = 1e30; Report = '' }, [pscustomobject]@{ Id = 'abcdef02'; Title = 'B'; Result = 'ok'; Level = 'OK'; Time = 't'; Seconds = 5; Bytes = 10; Report = '' })
        $h = @($S.HistJson | ConvertFrom-Json | ForEach-Object { $_ })   # 5.1: Array aus ConvertFrom-Json erst entpacken
        $h.Count | Should -Be 2; $h[1].sec | Should -Be 5
        # N-3: Alter nach der Uhr des PCs
        $S.Notice = @{ Json = '{"t":1,"text":"x"}'; At = [datetime]::UtcNow.AddSeconds(-30); Text = 'x' }
        $n = Get-HMRemoteNoticeJson $S | ConvertFrom-Json
        $n.text | Should -Be 'x'; $n.age | Should -BeGreaterOrEqual 29; $n.age | Should -BeLessThan 40
        $S.Notice = $null; Get-HMRemoteNoticeJson $S | Should -Be 'null'
        # B5: Netzpfade (z. B. aus altem Verlauf) gehen nie an den Webserver
        Set-HMRemoteHistory $S @([pscustomobject]@{ Id = 'abcdef03'; Title = 'A'; Result = 'ok'; Level = 'OK'; Time = 't'; Seconds = 1; Bytes = 1; Report = '\\srv\s\Bericht.html' })
        $S.Reports.ContainsKey('abcdef03') | Should -BeFalse
        @($S.HistJson | ConvertFrom-Json | ForEach-Object { $_ })[0].report | Should -BeFalse
        # N-2: Netzpfad erkennen
        Test-HMRemoteNetPath '\\srv\share\Bericht.html' | Should -BeTrue
        Test-HMRemoteNetPath '' | Should -BeFalse
        # N-5: Datentraeger aus dem letzten Hintergrund-Lauf, ohne neue Abfrage
        $script:StatusData = [pscustomobject]@{ Server = @([pscustomobject]@{ Name = 'Gym'; ArchiveAge = 1; Disks = @([pscustomobject]@{ Label = 'H-1'; Age = 0 }) }) }
        $script:HMRemoteVols = @([pscustomobject]@{ FileSystemLabel = 'H-1'; DriveLetter = 'E'; SizeRemaining = [long]5; Size = [long]10 })
        $x = Get-HMRemoteExtra -NoQuery
        $x.sb[0].conn[0].drive | Should -Be 'E:'; [long]$x.sb[0].conn[0].free | Should -Be 5
        $script:HMRemoteVols = $null; $script:StatusData = $null
    }
    It 'Hintergrund-Arbeiten: Ergebnis abholen, haengende abbrechen ohne neue zu starten, Kopien aufraeumen nur eigene Namen' {
        $script:HMRemoteBg.Clear()
        [void](Start-HMRemoteBg 'Vol' { @([pscustomobject]@{ FileSystemLabel = 'X'; DriveLetter = 'E'; SizeRemaining = [long]1; Size = [long]2 }) } @() @{} 60)
        for ($i = 0; $i -lt 50 -and -not $script:HMRemoteBg[0].Handle.IsCompleted; $i++) { Start-Sleep -Milliseconds 100 }
        Receive-HMRemoteBg | Should -BeTrue
        $script:HMRemoteVols[0].DriveLetter | Should -Be 'E'
        $script:HMRemoteBg.Count | Should -Be 0
        # haengt: nach Zeitlimit Abbruch, solange er laeuft gilt die Art als belegt (keine weitere Abfrage -> kein Leck)
        [void](Start-HMRemoteBg 'Vol' { Start-Sleep -Seconds 30 } @() @{} 0)
        Start-Sleep -Milliseconds 200
        Receive-HMRemoteBg | Should -BeFalse
        Test-HMRemoteBgBusy 'Vol' | Should -BeTrue
        for ($i = 0; $i -lt 50 -and $script:HMRemoteBg.Count; $i++) { Start-Sleep -Milliseconds 100; [void](Receive-HMRemoteBg) }
        $script:HMRemoteBg.Count | Should -Be 0
        # B7: Abfrage scheitert -> zuletzt bekannte Platten bleiben
        $script:HMRemoteVols = @([pscustomobject]@{ FileSystemLabel = 'H-1'; DriveLetter = 'E'; SizeRemaining = [long]1; Size = [long]2 })
        [void](Start-HMRemoteBg 'Vol' { throw 'Zeitlimit' } @() @{} 60)
        for ($i = 0; $i -lt 50 -and -not $script:HMRemoteBg[0].Handle.IsCompleted; $i++) { Start-Sleep -Milliseconds 100 }
        Receive-HMRemoteBg | Should -BeFalse
        @($script:HMRemoteVols).Count | Should -Be 1
        [void](Start-HMRemoteBg 'Vol' { Write-Error 'Speicherdienst'; @() } @() @{} 60)
        for ($i = 0; $i -lt 50 -and -not $script:HMRemoteBg[0].Handle.IsCompleted; $i++) { Start-Sleep -Milliseconds 100 }
        Receive-HMRemoteBg | Should -BeFalse
        @($script:HMRemoteVols).Count | Should -Be 1
        $script:HMRemoteVols = $null
        # Aufraeumen: nur <8 hex>.html, die nicht mehr im Verlauf stehen
        $old = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = Join-Path $TestDrive 'lad'
            $d = Get-HMRemoteReportDir -Create
            $d | Should -Not -BeNullOrEmpty
            foreach ($n in 'aaaaaaaa.html', 'bbbbbbbb.html', 'fremd.html') { Set-Content -LiteralPath (Join-Path $d $n) -Value 'x' }
            Clear-HMRemoteReportCopies @([pscustomobject]@{ Id = 'aaaaaaaa' })
            (Test-Path (Join-Path $d 'aaaaaaaa.html')) | Should -BeTrue
            (Test-Path (Join-Path $d 'bbbbbbbb.html')) | Should -BeFalse
            (Test-Path (Join-Path $d 'fremd.html')) | Should -BeTrue
        } finally { $env:LOCALAPPDATA = $old }
    }
    It 'Zeitplaene vom Handy: nur mit Einmal-Bestaetigung (Geraet, Kennung, 30 s), eine Anfrage zur Zeit' {
        $S = New-HMRemoteState; $S.Pc = 'PC'; $S.Version = '1'
        $code = Open-HMRemotePairing $S
        $tok = ((Invoke-HMHistTest $S 'POST' '/api/pair' @{ code = $code; name = 'A' }).Text | ConvertFrom-Json).token
        $code2 = $S.Pair.Code
        $tok2 = ((Invoke-HMHistTest $S 'POST' '/api/pair' @{ code = $code2; name = 'B' }).Text | ConvertFrom-Json).token
        $S.SchedMap['0123456789abcdef'] = @{ Key = 'S|\HUMig\|Server-Backup - X'; Kind = 'Server'; Title = 'X'; Confirm = 'Server-Backup X starten?' }
        # unbekannte/ungueltige Kennung
        (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '../x' } -Token $tok).Code | Should -Be 404
        (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = 'ffffffffffffffff' } -Token $tok).Code | Should -Be 404
        # ohne Bestaetigung kein Start
        (Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = ('a' * 32) } -Token $tok).Code | Should -Be 403
        $p = (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Text | ConvertFrom-Json
        $p.ok | Should -BeTrue; $p.nonce | Should -Match '^[0-9a-f]{32}$'; $p.text | Should -Be 'Server-Backup X starten?'
        # Bestaetigung gilt nur fuer dieses Geraet
        (Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = $p.nonce } -Token $tok2).Code | Should -Be 403
        $p = (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Text | ConvertFrom-Json
        $r = Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = $p.nonce } -Token $tok
        $r.Code | Should -Be 202
        $S.SchedReq.Entry.Key | Should -Be 'S|\HUMig\|Server-Backup - X'; $S.SchedReq.By | Should -Be 'A'
        # einmalig verbraucht
        (Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = $p.nonce } -Token $tok).Code | Should -Be 403
        # solange eine Anfrage offen ist, keine zweite
        $p = (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Text | ConvertFrom-Json
        (Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = $p.nonce } -Token $tok).Code | Should -Be 409
        # abgelaufen
        $S.SchedReq = $null
        $p = (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Text | ConvertFrom-Json
        $S.SchedNonce[$p.nonce].Exp = (Get-Date).AddSeconds(-1)
        (Invoke-HMHistTest $S 'POST' '/api/schedule/run' @{ id = '0123456789abcdef'; nonce = $p.nonce } -Token $tok).Code | Should -Be 403
        # je Handy hoechstens 3 offene Bestaetigungen - ein anderes Handy ist davon nicht betroffen
        $S.SchedNonce.Clear()
        1..3 | ForEach-Object { (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Code | Should -Be 200 }
        (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok).Code | Should -Be 429
        (Invoke-HMHistTest $S 'POST' '/api/schedule/prepare' @{ id = '0123456789abcdef' } -Token $tok2).Code | Should -Be 200
        $S.SchedNonce.Clear()
        # Liste fuer das Handy: nur Kennung und Text, keine Pfade; nicht startbare ohne Kennung
        Set-HMRemoteSchedList $S @{ Wb = $false; Items = @(
                @{ Kind = 'Server'; Title = 'Gym - taeglich'; TaskPath = '\HUMig\'; TaskName = 'Server-Backup - Gym'; Problem = ''; As = 'SYSTEM'; Key = 'S|\HUMig\|Server-Backup - Gym'; Info = @{ Running = $false; Disabled = $false; Next = '15.10. 22:00'; Last = '14.10. 22:00'; Result = 0 } },
                @{ Kind = 'Au'; Title = 'App-Updates dieses PCs'; TaskPath = '\HUMig\'; TaskName = 'HUMig App-Updates'; Problem = 'Aufgabe veraendert - am PC pruefen'; As = 'SYSTEM'; Key = 'A|\HUMig\|HUMig App-Updates'; Info = $null }) }
        $l = @($S.SchedJson | ConvertFrom-Json | ForEach-Object { $_ })
        $l.Count | Should -Be 2
        $l[0].id | Should -Match '^[0-9a-f]{16}$'; $l[0].ok | Should -BeTrue; $l[0].sub | Should -Match 'erfolgreich'
        $l[1].id | Should -Be ''; $l[1].ok | Should -BeFalse; $l[1].note | Should -Match 'veraendert'
        $S.SchedJson | Should -Not -Match 'HUMig\\\\|Server-Backup - Gym'
        $S.SchedMap.Count | Should -Be 1
        $S.SchedMap[$l[0].id].Key | Should -Be 'S|\HUMig\|Server-Backup - Gym'
        # Kennung bleibt bei neuem Listenaufbau gleich (laufende Bestaetigung scheitert nicht)
        $id1 = $l[0].id
        Set-HMRemoteSchedList $S @{ Wb = $false; Items = @(@{ Kind = 'Server'; Title = 'Gym - taeglich'; TaskPath = '\HUMig\'; TaskName = 'Server-Backup - Gym'; Problem = ''; As = 'SYSTEM'; Key = 'S|\HUMig\|Server-Backup - Gym'; Info = @{ Running = $false; Disabled = $false; Next = ''; Last = ''; Result = $null } }) }
        @($S.SchedJson | ConvertFrom-Json | ForEach-Object { $_ })[0].id | Should -Be $id1
        (Invoke-HMHistTest $S 'GET' '/api/state' -Token $tok).Text | ConvertFrom-Json | ForEach-Object { @($_.sched).Count } | Should -Be 1
    }
    It 'Zeitplaene vom Handy: Grenzen im UI (ausgeschaltet, 1/min je Aufgabe, 5 in 10 min), Ende erst nach dem Lauf' {
        $S = New-HMRemoteState
        $script:HMSchedRate.Clear(); $script:HMSchedWatch.Clear(); $script:HMRemoteBg.Clear()
        $script:UserMode = $false
        $script:Settings = [pscustomobject]@{ Remote = [pscustomobject]@{ SchedServer = $false } }
        function Start-HMRemoteBg { param($Kind, $Script, $Arguments, $Data, $LimitSec) $script:BgStarts += , @($Kind, $Arguments[4]); return $true }
        function Out-Console { param($t, $l) }
        $script:BgStarts = @()
        $e = @{ Key = 'S|\HUMig\|Server-Backup - X'; Kind = 'Server'; Title = 'X' }
        $S.SchedReq = @{ Entry = $e; By = 'A'; DevId = 'd1'; Ip = '10.0.0.9'; At = (Get-Date) }
        Invoke-HMRemoteSchedReq $S
        $script:BgStarts.Count | Should -Be 0
        ($S.SchedMsg | ConvertFrom-Json).text | Should -Match 'ausgeschaltet'
        $script:Settings.Remote.SchedServer = $true
        $S.SchedReq = @{ Entry = $e; By = 'A'; DevId = 'd1'; Ip = '10.0.0.9'; At = (Get-Date) }
        Invoke-HMRemoteSchedReq $S
        $script:BgStarts.Count | Should -Be 1; $script:BgStarts[0][1] | Should -Be 'S|\HUMig\|Server-Backup - X'
        $S.SchedReq = @{ Entry = $e; By = 'A'; DevId = 'd1'; Ip = '10.0.0.9'; At = (Get-Date) }
        Invoke-HMRemoteSchedReq $S
        $script:BgStarts.Count | Should -Be 1
        ($S.SchedMsg | ConvertFrom-Json).text | Should -Match 'einmal pro Minute'
        foreach ($i in 2..6) { $S.SchedReq = @{ Entry = @{ Key = "K$i"; Kind = 'Server'; Title = "T$i" }; By = 'A'; DevId = 'd1'; Ip = '10.0.0.9'; At = (Get-Date) }; Invoke-HMRemoteSchedReq $S }
        $script:BgStarts.Count | Should -Be 5
        ($S.SchedMsg | ConvertFrom-Json).text | Should -Match '5 Starts'
        # Benutzer-Modus: Server-Backup und App-Updates nie
        $script:UserMode = $true
        (Get-HMRemoteSchedKinds).Server | Should -BeFalse
        $script:UserMode = $false
        # Ende: erst wenn LastRunTime >= Start und nicht mehr laufend; 267009 (laeuft) zaehlt nicht
        Remove-Item function:\Start-HMRemoteBg; Remove-Item function:\Out-Console
        $script:Pushes = @()
        function Send-HMRemotePush { param($Text) $script:Pushes += $Text }
        $at = (Get-Date).AddSeconds(-30)
        [void]$script:HMSchedWatch.Add(@{ Key = 'K'; Kind = 'Server'; What = "Server-Backup 'X'"; At = $at })
        function Out-Console { param($t, $l) }
        Update-HMRemoteSchedWatch @{ Items = @(@{ Key = 'K'; Info = @{ Running = $true; LastRun = $at.AddSeconds(2); Result = 267009 } }) }
        $script:Pushes.Count | Should -Be 0
        Update-HMRemoteSchedWatch @{ Items = @(@{ Key = 'K'; Info = @{ Running = $false; LastRun = $at.AddMinutes(-60); Result = 0 } }) }
        $script:Pushes.Count | Should -Be 0
        Update-HMRemoteSchedWatch @{ Items = @(@{ Key = 'K'; Info = @{ Running = $false; LastRun = $at.AddSeconds(2); Result = 1 } }) }
        $script:Pushes.Count | Should -Be 1; $script:Pushes[0] | Should -Match 'mit Warnungen'
        $script:HMSchedWatch.Count | Should -Be 0
        # nicht angefangen: nach 2 Minuten Meldung statt stundenlang zu warten
        $at2 = (Get-Date).AddMinutes(-3)
        [void]$script:HMSchedWatch.Add(@{ Key = 'K'; Kind = 'Server'; What = "Server-Backup 'X'"; At = $at2 })
        Update-HMRemoteSchedWatch @{ Items = @(@{ Key = 'K'; Info = @{ Running = $false; LastRun = $at2.AddHours(-20); Result = 0 } }) }
        $script:Pushes.Count | Should -Be 2; $script:Pushes[1] | Should -Match 'nicht gelaufen'
        $script:HMSchedWatch.Count | Should -Be 0
        Remove-Item function:\Send-HMRemotePush; Remove-Item function:\Out-Console
        $script:HMSchedRate.Clear(); $script:Settings = $null
    }
    It 'Push-Meldung: Kurzform mit Menge und Dauer' {
        if (-not (Get-Command Format-HMSize -ErrorAction SilentlyContinue)) { . (Join-Path $script:Root 'Functions\Migration-Engine.ps1') }
        $d = [char]0x00B7
        New-HMRemotePushText 'Backup' 'erfolgreich' 312 8600000000 | Should -Match ('^Backup - erfolgreich ' + $d + ' 8[.,]01 GB ' + $d + ' 5 min 12 s$')
        New-HMRemotePushText 'App-Updates' 'mit Fehlern' 420 0 | Should -Be ('App-Updates - mit Fehlern ' + $d + ' 7 min')
        New-HMRemotePushText 'Backup' 'abgebrochen' $null $null | Should -Be 'Backup - abgebrochen'
    }
    It 'Vorgang: Menge (geplant/geschrieben) und geschaetzte Restzeit' {
        $job = @{ Started = (Get-Date).AddSeconds(-60); Progress = 25; Status = 'x'; Cancel = $false; PlanTotal = [long]4GB; DoneBytes = [long]1GB; CurBytes = [long]512MB }
        $j = ConvertTo-HMRemoteJobJson $job 'Backup' | ConvertFrom-Json
        [long]$j.bytesTotal | Should -Be ([long]4GB); [long]$j.bytesDone | Should -Be ([long]1.5GB)
        $j.eta | Should -BeGreaterThan 170; $j.eta | Should -BeLessThan 190   # 60 s fuer 25 % -> ca. 180 s
        $job2 = @{ Started = (Get-Date).AddSeconds(-5); Progress = 1; Status = 'x'; Cancel = $false }
        $j2 = ConvertTo-HMRemoteJobJson $job2 'Backup' | ConvertFrom-Json
        $j2.PSObject.Properties.Name | Should -Not -Contain 'eta'
        $j2.PSObject.Properties.Name | Should -Not -Contain 'bytesTotal'
    }
    It 'Verlauf: hoechstens 10, Anzeige ohne Pfade; Bericht nur ueber Einmal-Adresse (60 s), mit eigener Richtlinie' {
        $oldAppData = $env:APPDATA; $oldLocal = $env:LOCALAPPDATA
        $env:APPDATA = Join-Path $TestDrive 'appdata'; $env:LOCALAPPDATA = Join-Path $TestDrive 'localappdata'   # echte Berichtskopien nie anfassen
        try {
        $S = New-HMRemoteState; $S.Pc = 'PC'; $S.Version = '1'
        $code = Open-HMRemotePairing $S
        $tok = ((Invoke-HMHistTest $S 'POST' '/api/pair' @{ code = $code; name = 'P' }).Text | ConvertFrom-Json).token
        $script:HMRemote = @{ S = $S }
        $rep = Join-Path $TestDrive 'Bericht_Backup.html'; Set-Content -LiteralPath $rep -Value '<html><body><h1>Bericht</h1><script>alert(1)</script></body></html>' -Encoding UTF8
        $script:JobReport = $rep
        for ($i = 0; $i -lt 12; $i++) { Add-HMRemoteHistory @{ Started = (Get-Date).AddSeconds(-90); DoneBytes = [long]0 } "Backup $i" 'erfolgreich' 'OK' ([pscustomobject]@{ SizeBytes = [long]2GB }) }
        $h = $S.HistJson | ConvertFrom-Json
        @($h).Count | Should -Be 10
        $h[0].title | Should -Be 'Backup 11'; $h[0].report | Should -BeTrue; [long]$h[0].bytes | Should -Be ([long]2GB)
        $S.HistJson | Should -Not -Match ([regex]::Escape('Bericht_Backup.html'))
        $st = (Invoke-HMHistTest $S 'GET' '/api/state' -Token $tok).Text | ConvertFrom-Json
        @($st.hist).Count | Should -Be 10
        (Invoke-HMHistTest $S 'POST' '/api/report' @{ id = $h[0].id }).Code | Should -Be 401
        (Invoke-HMHistTest $S 'POST' '/api/report' @{ id = 'deadbeef' } -Token $tok).Code | Should -Be 404
        (Invoke-HMHistTest $S 'POST' '/api/report' @{ id = '../../x' } -Token $tok).Code | Should -Be 404
        $r = (Invoke-HMHistTest $S 'POST' '/api/report' @{ id = $h[0].id } -Token $tok).Text | ConvertFrom-Json
        $r.url | Should -Match '^/report/[A-Za-z0-9_-]{43}$'
        $g = Invoke-HMHistTest $S 'GET' $r.url
        $g.Code | Should -Be 200
        [Text.Encoding]::UTF8.GetString($g.Bytes) | Should -Match 'Bericht'
        $g.Headers['Content-Security-Policy'] | Should -Match 'sandbox'
        $g.Headers['Content-Security-Policy'] | Should -Not -Match 'script-src'
        (Invoke-HMHistTest $S 'GET' $r.url).Code | Should -Be 200   # zweites Laden derselben IP kurz danach (Handy-Browser)
        $tkk = $r.url.Substring(8)
        $S.Tickets[$tkk].Until | Should -BeLessOrEqual ((Get-Date).AddSeconds(16))
        (Get-HMRemoteResponse $S @{ Method = 'GET'; Path = $r.url; Query = @{}; Auth = ''; Origin = ''; Host = '10.0.0.5:8443'; Body = ''; Ip = '10.0.0.77'; Now = (Get-Date) }).Code | Should -Be 404   # andere IP nie
        (Get-HMRemoteResponse $S @{ Method = 'GET'; Path = $r.url; Query = @{}; Auth = ''; Origin = ''; Host = '10.0.0.5:8443'; Body = ''; Ip = '10.0.0.9'; Now = (Get-Date).AddSeconds(20) }).Code | Should -Be 404   # nach der Frist nicht mehr
        $S.Tickets.ContainsKey($tkk) | Should -BeFalse
        $script:HMRemoteSw | Should -Match ([regex]::Escape("u.pathname.indexOf('/report/') === 0"))
        # Bericht ist keine HTML-Datei: nicht ausliefern
        $S.Reports['abcdef01'] = (Join-Path $TestDrive 'x.txt'); Set-Content -LiteralPath (Join-Path $TestDrive 'x.txt') -Value 'geheim'
        $r2 = (Invoke-HMHistTest $S 'POST' '/api/report' @{ id = 'abcdef01' } -Token $tok).Text | ConvertFrom-Json
        (Invoke-HMHistTest $S 'GET' $r2.url).Code | Should -Be 404
        } finally { $env:APPDATA = $oldAppData; $env:LOCALAPPDATA = $oldLocal; $script:HMRemote = $null; $script:JobReport = $null }
    }
    It 'App-Updates am Handy: Zeitplan-Verlauf dieses PCs dabei, erledigte Fehler fallen weg' {
        $script:UserMode = $false
        $oldPd = $env:ProgramData
        try {
            $env:ProgramData = Join-Path $TestDrive 'PD'
            $d = Join-Path $env:ProgramData 'HUMig\AppUpdates\auto'; New-Item -ItemType Directory -Path $d -Force | Out-Null
            $now = (Get-Date).ToString('yyyy-MM-dd HH:mm'); $vor = (Get-Date).AddHours(-2).ToString('yyyy-MM-dd HH:mm')
            $pc = "$env:COMPUTERNAME".ToUpper()
            ConvertTo-Json -InputObject @(@{ Date = $now; Computer = $pc; Id = 'X.Y'; Name = 'App X'; Status = 'OK'; Text = 'aktualisiert (Zeitplan)' }, @{ Date = $now; Computer = $pc; Id = 'Z.Z'; Name = 'App Z'; Status = 'Error'; Text = 'Fehler (Zeitplan)' }) | Set-Content -LiteralPath (Join-Path $d 'history.json') -Encoding UTF8
            $script:AuHistFile = Join-Path $TestDrive 'auhist2.json'
            ConvertTo-Json -InputObject @(@{ Date = $vor; Computer = $pc; Id = 'X.Y'; Name = 'App X'; Status = 'Error'; Text = 'Installer 1603' }, @{ Date = $now; Computer = $pc; Id = 'Z.Z'; Name = 'App Z'; Status = 'Error'; Text = 'Fehler (Zeitplan)' }) | Set-Content -LiteralPath $script:AuHistFile -Encoding UTF8
            $script:AuLastSearch = $null; $script:AuSchedData = @{}; $script:StatusData = $null
            $e = @((Get-HMRemoteExtra -NoQuery).apps | Where-Object { $_.pc -eq $pc })[0]
            $e.ok | Should -Be 1          # Erfolg aus dem Zeitplan-Verlauf des PCs
            $e.failed | Should -Be 1      # App X danach erfolgreich -> weg; App Z nur einmal (doppelter Eintrag ausgelassen)
            $e.fails[0].name | Should -Be 'App Z'
        } finally { $env:ProgramData = $oldPd; $script:AuHistFile = $null }
    }
    It 'Bericht-Pfad: Restore-Datei bzw. Server-Backup-Ordner (Bericht.html)' {
        $script:JobReport = $null
        Get-HMRemoteReportPath @{ Result = [pscustomobject]@{ Report = 'E:\B\Bericht_Restore_PC_1.html' } } | Should -Be 'E:\B\Bericht_Restore_PC_1.html'
        Get-HMRemoteReportPath @{ Result = [pscustomobject]@{ Report = 'G:\HUMig-ServerBackup\2026-10-13_1302_EUGym' } } | Should -Match 'Bericht\.html$'
        Get-HMRemoteReportPath @{ Result = [pscustomobject]@{ Status = 'OK' } } | Should -Be ''
    }
    It 'Zusatzanzeigen: naechste Platte laut Rotation, App-Updates je PC mit Fehlern; Push-Text nur vom PC' {
        $script:UserMode = $false
        $script:AuHistFile = Join-Path $TestDrive 'auhist.json'
        $now = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        ConvertTo-Json -InputObject @(@{ Date = $now; Computer = 'PC1'; Name = 'App A'; Status = 'OK'; Text = '' }, @{ Date = $now; Computer = 'PC1'; Name = 'App B'; Status = 'Error'; Text = 'Installer 1603' }) | Set-Content -LiteralPath $script:AuHistFile -Encoding UTF8
        $script:AuLastSearch = @{ Time = '13.10. 10:00'; ByPc = @{ 'PC1' = 3 } }
        $script:AuSchedData = @{}
        $script:StatusData = [pscustomobject]@{ Server = @([pscustomobject]@{ Name = 'Gym'; ArchiveAge = 40; Disks = @([pscustomobject]@{ Label = 'H-1'; Age = 0 }, [pscustomobject]@{ Label = 'H-2'; Age = 9 }, [pscustomobject]@{ Label = 'H-3'; Age = 4 }, [pscustomobject]@{ Label = 'H-A1'; Age = 50; Archive = $true }) }) }
        $x = Get-HMRemoteExtra
        $pc1 = @($x.apps | Where-Object { $_.pc -eq 'PC1' })[0]
        $pc1.ok | Should -Be 1; $pc1.failed | Should -Be 1; $pc1.found | Should -Be 3
        $pc1.fails[0].name | Should -Be 'App B'; $pc1.fails[0].text | Should -Be 'Installer 1603'
        $x.sb[0].next | Should -Be 'H-2'
        $script:StatusData.Server[0].Disks[2].Age = $null
        (Get-HMRemoteExtra).sb[0].next | Should -Be 'H-3'   # nie gesichert zuerst
        $j = ConvertTo-Json -Compress -Depth 6 -InputObject $x
        { $j | ConvertFrom-Json } | Should -Not -Throw
        $f = Get-HMRemoteWebFiles -Version '1' -Pc 'PC'
        $sw = [Text.Encoding]::UTF8.GetString($f['/sw.js'].Bytes)
        $sw | Should -Match 'nt\.text'; $sw | Should -Not -Match 'e\.data'
        $js = [Text.Encoding]::UTF8.GetString($f['/app.js'].Bytes)
        $js | Should -Match 'function renderHist'; $js | Should -Match 'function openReport'; $js | Should -Not -Match 'innerHTML'
    }
}

Describe 'Handy-Fernbedienung: Zeitplaene vom Handy - echte Aufgabenplanung (Windows, Administrator)' {
    It 'Zeitplaene vom Handy: echte Aufgaben pruefen - unveraendert startbar, veraendert/fremd gesperrt' -Skip:(-not (([Environment]::OSVersion.Platform -eq 'Win32NT') -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))) {
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
        . (Join-Path $script:Root 'Functions\UI-Remote.ps1')
        $app = Join-Path $TestDrive 'app'
        New-Item -ItemType Directory -Path (Join-Path $app 'Functions'), (Join-Path $app 'Config') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $app 'Functions\ServerBackup-Task.ps1') -Value '# Test'
        '{"Profiles":[{"Name":"CITest"}],"Renames":[]}' | Set-Content -LiteralPath (Join-Path $app 'Config\serverbackup.json')
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $pr = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        $trg = New-ScheduledTaskTrigger -Once -At (Get-Date).AddYears(5)
        $good = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$app\Functions\ServerBackup-Task.ps1`" -ProfileName `"CITest`" -Explicit"
        $more = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$app\Functions\ServerBackup-Task.ps1`" -ProfileName `"CITest`" -Command `"x`""
        $evil = New-ScheduledTaskAction -Execute 'C:\Windows\System32\cmd.exe' -Argument '/c echo x'
        try {
            Register-ScheduledTask -TaskPath '\HUMig\' -TaskName 'Server-Backup - CITest - ok' -Action $good -Principal $pr -Trigger $trg -Force | Out-Null
            Register-ScheduledTask -TaskPath '\HUMig\' -TaskName 'Server-Backup - CITest - zwei' -Action @($good, $evil) -Principal $pr -Trigger $trg -Force | Out-Null
            Register-ScheduledTask -TaskPath '\HUMig\' -TaskName 'Server-Backup - CITest - fremd' -Action $evil -Principal $pr -Trigger $trg -Force | Out-Null
            Register-ScheduledTask -TaskPath '\HUMig\' -TaskName 'Server-Backup - CITest - mehr' -Action $more -Principal $pr -Trigger $trg -Force | Out-Null
            $adm = @(); try { $adm = @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object { "$($_.SID)" }) } catch { }
            $res = & $script:HMSchedScript 'List' @{ Backup = $false; Server = $true; Au = $false } $app $true '' ([string[]]$adm)
            $mine = @($res.Items | Where-Object { $_.TaskName -like 'Server-Backup - CITest*' })
            $mine.Count | Should -Be 4
            (@($mine | Where-Object { $_.TaskName -like '*mehr' })[0]).Problem | Should -Match 'veraendert'
            (@($mine | Where-Object { $_.TaskName -like '*ok' })[0]).Problem | Should -BeIn @('', 'Programmordner fuer Benutzer beschreibbar - Start vom Handy gesperrt')
            (@($mine | Where-Object { $_.TaskName -like '*zwei' })[0]).Problem | Should -Match 'veraendert'
            (@($mine | Where-Object { $_.TaskName -like '*fremd' })[0]).Problem | Should -Match 'veraendert'
            # Start einer veraenderten Aufgabe wird abgelehnt (vor Start-ScheduledTask)
            $r = & $script:HMSchedScript 'Run' @{ Backup = $false; Server = $true; Au = $false } $app $true 'S|\HUMig\|Server-Backup - CITest - zwei'
            $r.Ok | Should -BeFalse; $r.Text | Should -Match 'veraendert'
            # Benutzer-Modus: keine SYSTEM-Aufgaben
            $res2 = & $script:HMSchedScript 'List' @{ Backup = $false; Server = $true; Au = $false } $app $false ''
            @($res2.Items).Count | Should -Be 0
            # abgesicherter Programmordner, aber im uebergeordneten Ordner duerfen Benutzer aendern (umbenennen) -> gesperrt
            $open = Join-Path $TestDrive 'offen'; $app2 = Join-Path $open 'app'
            New-Item -ItemType Directory -Path (Join-Path $app2 'Functions'), (Join-Path $app2 'Config') -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $app2 'Functions\ServerBackup-Task.ps1') -Value '# Test'
            '{"Profiles":[{"Name":"CITest"}],"Renames":[]}' | Set-Content -LiteralPath (Join-Path $app2 'Config\serverbackup.json')
            & icacls.exe $app2 /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q | Out-Null
            & icacls.exe $app2 /setowner '*S-1-5-32-544' /T /Q | Out-Null
            & icacls.exe $open /grant '*S-1-5-32-545:(OI)(CI)M' /Q | Out-Null
            $a2 = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$app2\Functions\ServerBackup-Task.ps1`" -ProfileName `"CITest`""
            Register-ScheduledTask -TaskPath '\HUMig\' -TaskName 'Server-Backup - CITest - offen' -Action $a2 -Principal $pr -Trigger $trg -Force | Out-Null
            $res3 = & $script:HMSchedScript 'List' @{ Backup = $false; Server = $true; Au = $false } $app2 $true '' ([string[]]$adm)
            (@($res3.Items | Where-Object { $_.TaskName -eq 'Server-Backup - CITest - offen' })[0]).Problem | Should -Match 'Programmordner'
        } finally {
            foreach ($n in 'ok', 'zwei', 'fremd', 'mehr', 'offen') { Unregister-ScheduledTask -TaskPath '\HUMig\' -TaskName "Server-Backup - CITest - $n" -Confirm:$false -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Handy-Fernbedienung: echtes HTTPS mit eigener CA (Windows, Administrator)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
        $script:RemOk = ([Environment]::OSVersion.Platform -eq 'Win32NT') -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    It 'CA mit Namensbeschraenkung, Server-Zertifikat, Bindung, Webserver: Seite laden und koppeln' -Skip:(-not (([Environment]::OSVersion.Platform -eq 'Win32NT') -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))) {
        $port = Get-HMRemoteFreePort 18442
        $port | Should -BeGreaterThan 0
        $ca = $null; $cert = $null; $S = $null; $ps = $null; $rs = $null
        try {
            $ca = New-HMRemoteCa
            $ca.HasPrivateKey | Should -BeTrue
            @($ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' -and $_.Critical }).Count | Should -Be 1
            @($ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.19' }).Count | Should -Be 1
            (Get-HMRemoteCa).Thumbprint | Should -Be $ca.Thumbprint
            # Inhalt der Namensbeschraenkung: Hostname + private Bereiche
            $nc = (@($ca.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.30' })[0]).Format($true)
            $nc | Should -Match ([regex]::Escape((Get-HMRemoteHostNames)[0]))
            $nc | Should -Match '10\.0\.0\.0'
            $nc | Should -Match '192\.168\.0\.0'
            # Firewall-Regel nur fuer http.sys (Programm System)
            Set-HMRemoteFirewall 'HUMig-Remote-CI' $port @('LocalSubnet')
            try { "$((Get-NetFirewallRule -Name 'HUMig-Remote-CI' | Get-NetFirewallApplicationFilter).Program)" | Should -Be 'System' }
            finally { Remove-HMRemoteFirewall 'HUMig-Remote-CI' }
            $cert = New-HMRemoteServerCert $ca @('127.0.0.1', '10.1.1.5')
            Test-HMRemoteServerCert $cert $ca @('10.1.1.5') | Should -BeTrue
            Test-HMRemoteServerCert $cert $ca @('10.1.1.6') | Should -BeFalse
            (Get-HMRemoteCertSan $cert).IPs | Should -Contain '10.1.1.5'
            # Kette baut nur mit der eigenen CA (als vertrauenswuerdig behandelt)
            $ch = New-Object System.Security.Cryptography.X509Certificates.X509Chain
            $ch.ChainPolicy.RevocationMode = 'NoCheck'
            $ch.ChainPolicy.VerificationFlags = 'AllowUnknownCertificateAuthority'
            [void]$ch.ChainPolicy.ExtraStore.Add($ca)
            [void]$ch.Build($cert)
            $ch.ChainElements.Count | Should -Be 2
            $ch.ChainElements[1].Certificate.Thumbprint | Should -Be $ca.Thumbprint
            # Webserver (127.0.0.1 ist kein privater Bereich der Namensbeschraenkung - daher eigene Pruefung ohne Namensabgleich)
            Set-HMRemoteBinding $port $cert.Thumbprint
            (Get-HMRemoteBinding $port).State | Should -Be 'Ours'
            $S = New-HMRemoteState
            $S.Port = $port; $S.Pc = 'CI'; $S.Version = '9.9.9'
            $S.Static = Get-HMRemoteWebFiles -Version '9.9.9' -Pc 'CI' -Icon192 ([byte[]](1)) -Icon512 ([byte[]](2)) -Ca $ca.RawData
            $code = Open-HMRemotePairing $S
            $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace(); $rs.Open()
            $rs.SessionStateProxy.SetVariable('S', $S)
            $ps = [PowerShell]::Create(); $ps.Runspace = $rs
            $core = (Join-Path $script:Root 'Functions\Remote-Core.ps1') -replace "'", "''"
            [void]$ps.AddScript(". '$core'`nStart-HMRemoteListenerLoop `$S")
            $h = $ps.BeginInvoke()
            for ($i = 0; $i -lt 50 -and -not $S.Listening -and -not $S.Error; $i++) { Start-Sleep -Milliseconds 100 }
            $S.Error | Should -BeNullOrEmpty
            $S.Listening | Should -BeTrue
            $caTp = $ca.Thumbprint
            $old = [Net.ServicePointManager]::ServerCertificateValidationCallback
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $caObj = $ca
            # Kette selbst mit der eigenen CA bauen (nicht im Speicher 'Vertrauenswuerdige Stammzertifizierungsstellen')
            [Net.ServicePointManager]::ServerCertificateValidationCallback = {
                param($s, $c, $chain, $err)
                $x = New-Object System.Security.Cryptography.X509Certificates.X509Chain
                $x.ChainPolicy.RevocationMode = 'NoCheck'
                $x.ChainPolicy.VerificationFlags = 'AllowUnknownCertificateAuthority'
                [void]$x.ChainPolicy.ExtraStore.Add($caObj)
                [void]$x.Build((New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 $c))
                return ($x.ChainElements.Count -ge 2 -and $x.ChainElements[1].Certificate.Thumbprint -eq $caTp)
            }.GetNewClosure()
            try {
                $wc = New-Object System.Net.WebClient
                $html = $wc.DownloadString("https://127.0.0.1:$port/")
                $html | Should -Match 'Mit HUMig koppeln'
                $wc.ResponseHeaders['Content-Security-Policy'] | Should -Match "default-src 'none'"
                $wc.ResponseHeaders['X-Frame-Options'] | Should -Be 'DENY'
                $wc2 = New-Object System.Net.WebClient
                $wc2.Headers['Content-Type'] = 'application/json'
                $res = $wc2.UploadString("https://127.0.0.1:$port/api/pair", 'POST', (@{ code = $code; name = 'CI' } | ConvertTo-Json -Compress)) | ConvertFrom-Json
                $res.ok | Should -BeTrue
                $wc3 = New-Object System.Net.WebClient
                $wc3.Headers['Authorization'] = "Bearer $($res.token)"
                ($wc3.DownloadString("https://127.0.0.1:$port/api/state") | ConvertFrom-Json).pc | Should -Be 'CI'
                $wc4 = New-Object System.Net.WebClient
                $e = $null; try { [void]$wc4.DownloadString("https://127.0.0.1:$port/api/state") } catch { $e = $_ }
                "$e" | Should -Match '401'
            } finally { [Net.ServicePointManager]::ServerCertificateValidationCallback = $old }
        } finally {
            if ($S) { $S.Run = $false; for ($i = 0; $i -lt 30 -and $S.Listening; $i++) { Start-Sleep -Milliseconds 100 } }
            try { if ($ps) { $ps.Dispose() }; if ($rs) { $rs.Dispose() } } catch { }
            Remove-HMRemoteBinding $port
            foreach ($c in @($cert, $ca)) { if ($c) { Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($c.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue } }
        }
        (Get-HMRemoteBinding $port).State | Should -Be 'None'
    }
    It 'Namensbeschraenkung greift: Zertifikat fuer eine oeffentliche Adresse wird abgelehnt' -Skip:(-not (([Environment]::OSVersion.Platform -eq 'Win32NT') -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))) {
        $ca = $null; $bad = $null; $good = $null; $root = $null; $res = ''
        try {
            $ca = New-HMRemoteCa
            # Die Kette wird nur bei vertrauter Stammstelle vollstaendig geprueft - CA voruebergehend vertrauen (nur auf dem CI-Rechner)
            $root = New-Object System.Security.Cryptography.X509Certificates.X509Store('Root', 'LocalMachine')
            $root.Open('ReadWrite'); $root.Add((New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, $ca.RawData)))
            $bad = New-SelfSignedCertificate -Type Custom -Subject 'CN=HUMig Test' -Signer $ca -KeyExportPolicy NonExportable -CertStoreLocation 'Cert:\LocalMachine\My' -TextExtension @('2.5.29.17={text}IPAddress=8.8.8.8', '2.5.29.37={text}1.3.6.1.5.5.7.3.1')
            $good = New-HMRemoteServerCert $ca @('10.1.1.5')
            $st = {
                param($c)
                $ch = New-Object System.Security.Cryptography.X509Certificates.X509Chain
                $ch.ChainPolicy.RevocationMode = 'NoCheck'
                [void]$ch.Build($c)
                @($ch.ChainStatus | ForEach-Object { "$($_.Status)" }) -join ','
            }
            $res = & $st $bad
            (& $st $good) | Should -Not -Match 'NameConstraint|UntrustedRoot'
        } finally {
            if ($root) { try { $root.Remove((New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(, $ca.RawData))) } catch { }; $root.Close() }
            foreach ($c in @($bad, $good, $ca)) { if ($c) { Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($c.Thumbprint)" -DeleteKey -ErrorAction SilentlyContinue } }
        }
        Write-Host "Kettenstatus 8.8.8.8: '$res'"
        $res | Should -Match 'NotPermittedNameConstraint|HasNotPermittedNameConstraint|InvalidNameConstraints'
    }
}

Describe 'Update: GitHub-Abfragegrenze erkennen' {
    It 'erkennt "rate limit" in der Antwort, sonst leer; ohne Kopfzeile eine Stunde' {
        $e = [System.Management.Automation.ErrorRecord]::new([Exception]::new('Der Remoteserver hat einen Fehler zurueckgegeben: (403) Unzulaessig.'), 'x', 'NotSpecified', $null)
        $e.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"message":"API rate limit exceeded for 203.0.113.10."}')
        $r = Get-HMGitHubRateLimit $e
        $r | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$'
        ([datetime]$r - (Get-Date)).TotalMinutes | Should -BeGreaterThan 50
        $n = [System.Management.Automation.ErrorRecord]::new([Exception]::new('Not Found'), 'x', 'NotSpecified', $null)
        Get-HMGitHubRateLimit $n | Should -BeNullOrEmpty
    }
    It 'Pull.ps1 Zielordner: Update in einer Installation, Erstinstallation im leeren Ordner, sonst Desktop' {
        $code = [regex]::Match((Get-Content (Join-Path $script:Root 'Pull.ps1') -Raw -Encoding UTF8), '(?s)function Resolve-HMPullTarget\(\[string\]\$Here\) \{.*?\r?\n\}').Value
        $code | Should -Not -BeNullOrEmpty
        . ([scriptblock]::Create($code))
        $oldUp = $env:USERPROFILE
        try {
            $env:USERPROFILE = Join-Path $TestDrive 'profil'
            $desk = Join-Path $env:USERPROFILE 'Desktop\HUMig'
            # leer bis auf Pull.ps1 -> genau dort
            $e = Join-Path $TestDrive 'leer'; New-Item -ItemType Directory -Path $e -Force | Out-Null; Set-Content -LiteralPath (Join-Path $e 'Pull.ps1') -Value '#'
            (Resolve-HMPullTarget $e).Target | Should -Be ([IO.Path]::GetFullPath($e).TrimEnd('\'))
            # weitere Dateien daneben (z.B. Downloads) -> Desktop
            Set-Content -LiteralPath (Join-Path $e 'anderes.txt') -Value 'x'
            (Resolve-HMPullTarget $e).Target | Should -Be $desk
            # HUMig-Installation -> Update dort
            $i = Join-Path $TestDrive 'inst'; New-Item -ItemType Directory -Path (Join-Path $i 'Functions') -Force | Out-Null
            $r = Resolve-HMPullTarget $i
            $r.Target | Should -Be $i; $r.Mode | Should -Match 'Update'
            # Downloads-Ordner selbst nie, auch wenn leer
            $dl = Join-Path $env:USERPROFILE 'Downloads'; New-Item -ItemType Directory -Path $dl -Force | Out-Null; Set-Content -LiteralPath (Join-Path $dl 'Pull.ps1') -Value '#'
            (Resolve-HMPullTarget $dl).Target | Should -Be $desk
            # ohne Ordner -> Desktop
            (Resolve-HMPullTarget '').Target | Should -Be $desk
        } finally { $env:USERPROFILE = $oldUp }
    }
    It 'Install.ps1: nur ASCII, laedt Pull.ps1 aus dem freigegebenen Release und prueft die Pruefsumme' {
        $f = Join-Path $script:Root 'Install.ps1'
        $b = [IO.File]::ReadAllBytes($f)
        @($b[3..($b.Length - 1)] | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        $t = Get-Content -LiteralPath $f -Raw -Encoding UTF8
        $t | Should -Match 'releases/latest/download'
        $t | Should -Match 'Get-FileHash'
        $t | Should -Match '-Target \$t'
        $t | Should -Not -Match '(?m)^#Requires'
    }
    It 'Pull.ps1 erkennt die Abfragegrenze genauso (gleiche Funktion wie Core-Update.ps1)' {
        $re = '(?s)function Get-HMGitHubRateLimit\(\$Err\) \{.*?\r?\n\}'
        $a = [regex]::Match((Get-Content (Join-Path $script:Root 'Pull.ps1') -Raw -Encoding UTF8), $re).Value -replace "`r`n", "`n"
        $b = [regex]::Match((Get-Content (Join-Path $script:Root 'Functions\Core-Update.ps1') -Raw -Encoding UTF8), $re).Value -replace "`r`n", "`n"
        $a | Should -Not -BeNullOrEmpty
        $a | Should -Be $b
    }
}

Describe 'Pruefung 2.0.137: Formatierung, Quelle, Ausnahmen, Profil, Port-Freigabe' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1')
        . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
        . (Join-Path $script:Root 'Functions\Tools-Sandbox.ps1')
    }
    It 'kein "-f" mit zu wenigen Argumenten (z.B. "+" mitten in der Argumentliste) in allen Skripten' {
        $bad = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $script:Root -Recurse -Filter *.ps1 | Where-Object { $_.FullName -notmatch '[\\/]\.github[\\/]' })) {
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
            foreach ($h in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.BinaryExpressionAst] -and $a.Operator -eq 'Format' -and ($a.Left -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $a.Left -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) }, $true)) {
                $idx = @([regex]::Matches($h.Left.Value, '(?<!\{)\{(\d+)(,[-\d]+)?(:[^}]*)?\}') | ForEach-Object { [int]$_.Groups[1].Value })
                if (-not $idx.Count) { continue }
                $max = ($idx | Measure-Object -Maximum).Maximum
                $r = $h.Right
                if ($r -is [System.Management.Automation.Language.VariableExpressionAst] -or $r -is [System.Management.Automation.Language.SubExpressionAst] -or $r -is [System.Management.Automation.Language.ParenExpressionAst] -or $r -is [System.Management.Automation.Language.ArrayExpressionAst]) { continue }
                $n = if ($r -is [System.Management.Automation.Language.ArrayLiteralAst]) { $r.Elements.Count } else { 1 }
                if ($n -le $max) { $bad += "$($f.Name):$($h.Extent.StartLineNumber) braucht $($max + 1), hat $n" }
            }
            foreach ($h in $ast.FindAll({ param($a) $a -is [System.Management.Automation.Language.BinaryExpressionAst] -and $a.Operator -in 'Plus', 'Minus' -and $a.Left -is [System.Management.Automation.Language.BinaryExpressionAst] -and $a.Left.Operator -eq 'Format' -and $a.Right -is [System.Management.Automation.Language.ArrayLiteralAst] }, $true)) { $bad += "$($f.Name):$($h.Extent.StartLineNumber) '+' trennt die Argumentliste von -f" }
        }
        $bad | Should -BeNullOrEmpty
    }
    It 'Ereignistext der Server-Sicherung laesst sich formatieren (mit und ohne VM-Export)' {
        $eng = Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($eng, '(?m)^\s*Write-HMSbEvent \$status (\(.+\))\s*$')
        $m.Success | Should -BeTrue
        $Ctx = @{ Profile = 'P'; DiskLabel = 'HV-1'; HostSystem = $true; Version = '9' }; $status = 'OK'; $vms = @('DC1'); $vols = @(); $hostSysOk = $true; $notes = @(); $rep = 'C:\R'; $dur = [TimeSpan]::FromMinutes(5)
        function Format-HMDuration($d) { '5 min' }
        foreach ($exp in @('', '1 VM exportiert')) {
            $res = @{ Export = $exp }
            $txt = Invoke-Expression $m.Groups[1].Value
            $txt | Should -Match 'Dauer: 5 min'
            if ($exp) { $txt | Should -Match 'VM-Export: 1 VM exportiert' }
        }
    }
    It 'Ausnahme mit ungueltigem Platzhalter bricht nicht ab' {
        { Find-HMAuExclusion ([pscustomobject]@{ Id = 'X.Y'; Name = 'Tool' }) @([pscustomobject]@{ Pattern = 'Tool [Beta' }) } | Should -Not -Throw
        (Find-HMAuExclusion ([pscustomobject]@{ Id = 'X.Y'; Name = 'Tool [Beta' }) @([pscustomobject]@{ Pattern = 'Tool [Beta' })).Pattern | Should -Be 'Tool [Beta'
    }
    It 'Paket-ID und Quelle an winget.exe: nur unauffaellige Zeichen (Ziel, Worker, Zeitplan)' {
        foreach ($f in 'AppUpdates-Target.ps1', 'AppUpdates-Worker.ps1', 'AppUpdates-Auto.ps1') {
            (Get-Content (Join-Path $script:Root "Functions\$f") -Raw -Encoding UTF8) | Should -Match ([regex]::Escape("-notmatch '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z'"))
        }
        'winget' -match '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z' | Should -BeTrue
        'winget" --override "x' -match '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z' | Should -BeFalse
        # Leerzeichen im Namen erlaubt (eigene Quellen wie "Firma Intern"), aber kein fuehrendes - / Leerzeichen, kein \ oder "
        foreach ($ok in 'Firma Intern', 'msstore', 'a.b_c-d') { $ok -match '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z' | Should -BeTrue -Because $ok }
        foreach ($bad in '-x', ' x', 'x ', 'x\', 'a"b', ('a' * 65), '', "winget`n") { $bad -match '^(?=.{1,64}\z)[A-Za-z0-9._](?:[A-Za-z0-9._ -]*[A-Za-z0-9._-])?\z' | Should -BeFalse -Because $bad }
        '7zip.7zip' -match '^[^\s\-"][^\s"]{0,254}\z' | Should -BeTrue
        'a"b' -match '^[^\s\-"][^\s"]{0,254}\z' | Should -BeFalse
        "7zip.7zip`n" -match '^[^\s\-"][^\s"]{0,254}\z' | Should -BeFalse
    }
    It 'Testinstallation: C:\Users\Public ist kein Benutzerprofil' {
        $e = [pscustomobject]@{ Key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\X'; DisplayName = 'X 1.0'; DisplayVersion = '1.0'; Publisher = 'P'; UninstallString = '"C:\Users\Public\X\unins000.exe"'; QuietUninstallString = ''; InstallLocation = 'C:\Users\Public\X\'; DisplayIcon = '' }
        $r = [pscustomobject]@{ ExitCode = 0; InstallStatus = 'OK'; InstallText = 'ok'; Seconds = 1; NewEntries = @($e); NewFolders = @(); UserFolders = @(); SelectedKey = ''; DesktopLinks = @(); DesktopLinksLeft = @(); InstallWindows = @(); UninstallWindows = @(); Deps = @(); UninstallTested = $false; InstallLog = ''; UninstallLog = ''; Error = '' }
        (Get-HMSandboxSummary -Result $r -Settings ([pscustomobject]@{ Name = 'X' })).Proposal.RunAsUser | Should -BeFalse
    }
    It 'Fernbedienung: fremde Port-Freigabe wird erkannt, Fingerabdruck in Vierergruppen' {
        $sid = 'S-1-5-21-1-2-3-1001'
        Test-HMRemoteUrlAclOurs 'Die Datei wurde nicht gefunden.' 8443 $sid | Should -BeTrue
        Test-HMRemoteUrlAclOurs "Reservierte URL : https://+:8443/`n SDDL: D:(A;;GX;;;$sid)(A;;GX;;;BA)" 8443 $sid | Should -BeTrue
        Test-HMRemoteUrlAclOurs "Reserved URL : https://+:8443/`n SDDL: D:(A;;GX;;;S-1-5-20)" 8443 $sid | Should -BeFalse
        $c = [pscustomobject]@{ RawData = [byte[]](1, 2, 3) }
        Get-HMRemoteFingerprint $c | Should -Match '^([0-9A-F]{4} ){15}[0-9A-F]{4}$'
    }
}

Describe 'Ordnerrechte: Ordner ueber dem HUMig-Ordner (Windows, Administrator)' {
    It 'Ordner darueber mit Standardrechten von C:\ wird erkannt, ein Benutzer kann ihn umbenennen; nach dem Absichern nicht mehr, Unterordner unveraendert' -Skip:(-not (([Environment]::OSVersion.Platform -eq 'Win32NT') -and ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))) {
        $code = [regex]::Match((Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw -Encoding UTF8), '(?s)#region HMAppAcl.*?#endregion HMAppAcl').Value
        . ([scriptblock]::Create($code))
        if (-not ('HMCiLogon' -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class HMCiLogon { [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool LogonUser(string u, string d, string p, int t, int v, out IntPtr h); [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h); }'
        }
        $rnd = -join ((48..57) + (97..102) | Get-Random -Count 6 | ForEach-Object { [char]$_ })
        $top = "C:\HMCi_$rnd"; $tools = Join-Path $top 'Tools'; $app = Join-Path $tools 'HUMig'; $other = Join-Path $tools 'Anderes'
        $user = "hmci_$rnd"; $pwPlain = 'Ci!' + [guid]::NewGuid().ToString('N').Substring(0, 16) + 'aA9'
        $tok = [IntPtr]::Zero
        # als Testbenutzer versuchen, $From in $To umzubenennen (und zurueck); Rueckgabe: $true = ging
        $tryRename = {
            param($From, $To)
            $ctx = [Security.Principal.WindowsIdentity]::Impersonate($tok)
            $ok = $false
            try { [IO.Directory]::Move($From, $To); $ok = $true } catch { $ok = $false } finally { $ctx.Undo() }
            if ($ok) { [IO.Directory]::Move($To, $From) }
            return $ok
        }
        # als Testbenutzer eine Datei in $Dir anlegen und wieder loeschen; Rueckgabe: $true = ging
        $tryWrite = {
            param($Dir, $Name)
            $ctx = [Security.Principal.WindowsIdentity]::Impersonate($tok)
            $ok = $false
            try { $fp = Join-Path $Dir $Name; [IO.File]::WriteAllText($fp, 'x'); [IO.File]::Delete($fp); $ok = $true } catch { $ok = $false } finally { $ctx.Undo() }
            return $ok
        }
        try {
            New-Item -ItemType Directory -Path (Join-Path $app 'Functions'), $other -Force | Out-Null
            & icacls.exe $app /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /Q | Out-Null
            & icacls.exe $app /setowner '*S-1-5-32-544' /T /Q | Out-Null
            # wie C:\Tools mit den Standardrechten von C:\ (unabhaengig von den Rechten auf C:\ des Testrechners)
            & icacls.exe $top /grant '*S-1-5-11:(OI)(CI)M' /Q | Out-Null
            $pw = New-Object System.Security.SecureString
            foreach ($ch in $pwPlain.ToCharArray()) { $pw.AppendChar($ch) }
            New-LocalUser -Name $user -Password $pw -AccountNeverExpires -PasswordNeverExpires | Out-Null
            Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
            $ok = [HMCiLogon]::LogonUser($user, '.', $pwPlain, 2, 0, [ref]$tok)
            if (-not $ok) { $ok = [HMCiLogon]::LogonUser($user, '.', $pwPlain, 3, 0, [ref]$tok) }
            $ok | Should -BeTrue
            # vorher: beide Ordner darueber gemeldet, Benutzer kann Tools umbenennen
            $f = @(Get-HMAppParentFindings $app | Where-Object { $_.Path -eq $tools -or $_.Path -eq $top })
            @($f | Where-Object { $_.Path -eq $tools -and -not $_.Profile }).Count | Should -Be 1
            @($f | Where-Object { $_.Path -eq $top -and -not $_.Profile }).Count | Should -Be 1
            (& $tryRename $tools "$tools-weg") | Should -BeTrue
            (& $tryWrite $other 'a.txt') | Should -BeTrue
            (& $tryWrite (Join-Path $app 'Functions') 'a.txt') | Should -BeFalse
            $sddlOther = (Get-Acl -LiteralPath $other).Sddl
            # absichern (nur die beiden Testordner, nie C:\ des Testrechners)
            foreach ($x in $f) { Protect-HMAppParent $x.Path | Should -Be '' }
            @(Get-HMAppParentFindings $app | Where-Object { $_.Path -eq $tools -or $_.Path -eq $top }).Count | Should -Be 0
            (& $tryRename $tools "$tools-weg") | Should -BeFalse
            (& $tryRename $top "$top-weg") | Should -BeFalse
            # Unterordner anderer Programme: Benutzer duerfen dort weiter schreiben wie vorher
            (& $tryWrite $other 'b.txt') | Should -BeTrue
            (& $tryWrite $tools 'c.txt') | Should -BeTrue
            # nur die Rechteliste des Ordners selbst geschrieben - Unterordner nicht angefasst
            (Get-Acl -LiteralPath $other).Sddl | Should -Be $sddlOther
            # Eintrag mit allgemeinen Rechten (GENERIC_ALL, vererbbar) wird umgerechnet statt abzubrechen
            $g = Join-Path $top 'Gen'; New-Item -ItemType Directory -Path (Join-Path $g 'HUMig') -Force | Out-Null
            & icacls.exe $g /grant '*S-1-5-11:(OI)(CI)(GA)' /Q | Out-Null
            @(Get-HMAppParentFindings (Join-Path $g 'HUMig') | Where-Object { $_.Path -eq $g }).Count | Should -Be 1
            Protect-HMAppParent $g | Should -Be ''
            @(Get-HMAppParentFindings (Join-Path $g 'HUMig') | Where-Object { $_.Path -eq $g }).Count | Should -Be 0
            (& $tryWrite $g 'd.txt') | Should -BeTrue
            (& $tryRename $g "$g-weg") | Should -BeFalse
            # Verknuepfung im Pfad: gemeldet, nie geaendert
            $j = Join-Path $top 'Link'
            cmd.exe /c "mklink /J `"$j`" `"$tools`" >nul 2>&1"
            @(Get-HMAppParentFindings (Join-Path $j 'HUMig') | Where-Object { $_.Link }).Count | Should -BeGreaterThan 0
            Protect-HMAppParent $j | Should -Match 'Verknuepfung'
            cmd.exe /c "rmdir `"$j`""
            # Laufwerkswurzel: Loeschen zaehlt nicht (Standard eines Datenlaufwerks: Authentifizierte Benutzer Aendern)
            $ds = New-Object System.Security.AccessControl.DirectorySecurity
            $ds.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-11'), 'Modify, Synchronize', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
            @(Get-HMAppParentRisk $ds (Get-HMAppParentMask -DriveRoot)).Count | Should -Be 0
            @(Get-HMAppParentRisk $ds (Get-HMAppParentMask)).Count | Should -Be 1
            # Ordner unter C:\Users werden nie geaendert
            Test-HMAppInProfile (Join-Path $env:PUBLIC 'x') | Should -BeTrue
            Protect-HMAppParent $env:PUBLIC | Should -Match 'Benutzerprofil'
        } finally {
            if ($tok -ne [IntPtr]::Zero) { [void][HMCiLogon]::CloseHandle($tok) }
            Remove-LocalUser -Name $user -ErrorAction SilentlyContinue
            foreach ($p in $top, "$top-weg") { if (Test-Path -LiteralPath $p) { cmd.exe /c "icacls `"$p`" /reset /T /C /Q >nul 2>&1"; Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue } }
        }
    }
}

Describe 'Browser: Lesezeichen zusammenfuehren (Chromium)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        function New-HMTestBm([string]$Prefix, [int]$Count, [int]$StartId = 5) {
            $kids = @(for ($i = 0; $i -lt $Count; $i++) { @{ id = [string]($StartId + $i); guid = [guid]::NewGuid().ToString(); name = "$Prefix $i"; type = 'url'; url = "https://example.org/$Prefix/$i"; date_added = '13300000000000000'; meta_info = @{ x = '1' } } })
            return @{ checksum = 'abc'; version = 1; sync_metadata = 'xyz'
                roots = @{ bookmark_bar = @{ id = '1'; name = 'Lesezeichenleiste'; type = 'folder'; children = $kids }
                    other = @{ id = '2'; name = 'Weitere'; type = 'folder'; children = @(@{ id = '90'; name = "$Prefix weitere"; type = 'url'; url = 'https://example.org/o' }) }
                    synced = @{ id = '3'; name = 'Mobil'; type = 'folder'; children = @() } } }
        }
        function Get-HMTestIds($Node) {
            $out = @()
            if ($Node -is [System.Collections.IDictionary]) {
                if (@($Node.Keys) -contains 'id') { $out += "$($Node['id'])" }
                foreach ($c in @($Node['children'])) { if ($c) { $out += @(Get-HMTestIds $c) } }
            }
            return $out
        }
        $script:Mf = [pscustomobject]@{ MachineGuid = 'AAAA-1'; SourceComputer = 'PC01'; UserSid = 'S-1-5-21-1' }
    }
    It 'Gleicher PC nur, wenn Computer-ID, Computername und SID stimmen' {
        Test-HMSameMachine $script:Mf 'aaaa-1' 'pc01.schule.local' 'S-1-5-21-1' | Should -BeTrue
        Test-HMSameMachine $script:Mf 'BBBB-2' 'PC01' 'S-1-5-21-1' | Should -BeFalse
        Test-HMSameMachine $script:Mf 'AAAA-1' 'PC02' 'S-1-5-21-1' | Should -BeFalse
        Test-HMSameMachine $script:Mf 'AAAA-1' 'PC01' 'S-1-5-21-2' | Should -BeFalse
        Test-HMSameMachine $script:Mf '' 'PC01' 'S-1-5-21-1' | Should -BeFalse
        Test-HMSameMachine $null 'AAAA-1' 'PC01' 'S-1-5-21-1' | Should -BeFalse
    }
    It 'Alte Backups ohne Computer-ID zaehlen als neuer PC; Bericht nennt den Grund' {
        $old = [pscustomobject]@{ SourceComputer = 'PC01'; UserSid = 'S-1-5-21-1' }
        Test-HMSameMachine $old 'AAAA-1' 'PC01' 'S-1-5-21-1' | Should -BeFalse
        Get-HMSameMachineText $old 'AAAA-1' 'PC01' 'S-1-5-21-1' | Should -Match 'ohne Computer-ID'
        Get-HMSameMachineText $script:Mf 'BBBB-2' 'PC01' 'S-1-5-21-1' | Should -Match 'neu installiert'
        Get-HMSameMachineText $script:Mf 'AAAA-1' 'PC01' 'S-1-5-21-1' | Should -Match '^gleicher PC'
    }
    It 'Profil-Zuordnung: gleiches Konto, Name, einziges Profil, Ziel ohne Profil' {
        $s = @([pscustomobject]@{ Folder = 'Default'; Name = 'Person 1'; Gaia = 'g1'; User = 'a@x.at' }, [pscustomobject]@{ Folder = 'Profile 2'; Name = 'Arbeit'; Gaia = ''; User = '' })
        $t = @([pscustomobject]@{ Folder = 'Default'; Name = 'Person 1'; Gaia = 'g1'; User = 'a@x.at' }, [pscustomobject]@{ Folder = 'Profile 1'; Name = 'Arbeit'; Gaia = 'g9'; User = 'b@x.at' })
        $m = @(Resolve-HMChromiumMap $s 'Default' $t 'Default')
        $m[0].Mode | Should -Be 'SameAccount'
        $m[1].Mode | Should -Be 'Merge'; $m[1].Dst | Should -Be 'Profile 1'
        $one = @(Resolve-HMChromiumMap @($s[1]) '' @([pscustomobject]@{ Folder = 'Default'; Name = 'X'; Gaia = ''; User = '' }) '')
        $one[0].Dst | Should -Be 'Default'; $one[0].Mode | Should -Be 'Merge'
        $new = @(Resolve-HMChromiumMap $s 'Profile 2' @() '')
        @($new | Where-Object { $_.Mode -eq 'Copy' }).Count | Should -Be 1
        @($new | Where-Object { $_.Mode -eq 'Copy' })[0].Src.Folder | Should -Be 'Profile 2'
        @($new | Where-Object { $_.Mode -eq 'None' }).Count | Should -Be 1
    }
    It 'Zusammenfuehren: eigener Ordner, eindeutige neue ids, keine Sync-Daten, kein zweites Mal' {
        $tgt = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'neu' 2 5))
        $src = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'alt' 3 5))
        $r = Merge-HMChromiumBookmarks $tgt $src 'Uebernommen von PC01 (01.10.2026)'
        $r.Added | Should -Be 4
        $j = ConvertTo-HMJsonText $r.Result
        $j | Should -Not -Match 'checksum'
        $back = ConvertFrom-HMJsonText $j
        $bar = (Get-HMJ (Get-HMJ $back 'roots') 'bookmark_bar')
        @($bar['children']).Count | Should -Be 3
        $f = @($bar['children'])[2]
        $f['name'] | Should -Be 'Uebernommen von PC01 (01.10.2026)'
        @($f['children'] | Where-Object { $_['name'] -eq 'Weitere Lesezeichen' }).Count | Should -Be 1
        @($f['children'] | Where-Object { $_['name'] -eq 'Mobile Lesezeichen' }).Count | Should -Be 0
        (ConvertTo-HMJsonText $f) | Should -Not -Match 'meta_info|sync_metadata'
        $ids = @(foreach ($k in @('bookmark_bar', 'other', 'synced')) { Get-HMTestIds (Get-HMJ (Get-HMJ $back 'roots') $k) })
        @($ids | Select-Object -Unique).Count | Should -Be $ids.Count
        $r2 = Merge-HMChromiumBookmarks $back $src 'Uebernommen von PC01 (01.10.2026)'
        $r2.Result | Should -BeNullOrEmpty
        $r2.Note | Should -Match 'schon vorhanden'
    }
    It 'JSON-Schreiber: Sonderzeichen, Zahlen, leere Listen, PowerShell-Huellen' {
        $l = New-Object System.Collections.Generic.List[object]
        $l.Add((Write-Output ([ordered]@{ n = 'a' })))
        $h = [ordered]@{ a = "x`"y\z"; b = @(1, 2.5, $true, $null, "t`tab"); c = [ordered]@{ d = 'Grüße' }; e = @(); f = [long]13300000000000000; g = $l.ToArray() }
        $j = ConvertTo-HMJsonText $h
        $j | Should -Be ('{"a":"x\"y\\z","b":[1,2.5,true,null,"t\u0009ab"],"c":{"d":"Grüße"},"e":[],"f":13300000000000000,"g":[{"n":"a"}]}')
        $back = ConvertFrom-HMJsonText $j
        (Get-HMJ $back 'a') | Should -Be "x`"y\z"
    }
    It 'Grenzfaelle: Tiefe 25, einelementige Ordner, Emoji/Umlaute, Datei ueber 2 MB' {
        $leaf = @{ id = '900'; name = "Tief 😀 Größe"; type = 'url'; url = 'https://example.org/tief' }
        $n = $leaf
        for ($i = 0; $i -lt 25; $i++) { $n = @{ id = [string](800 - $i); name = "Ebene $i"; type = 'folder'; children = @($n) } }
        $big = @(for ($i = 0; $i -lt 12000; $i++) { @{ id = [string](1000 + $i); name = "Eintrag $i mit etwas laengerem Titel fuer die Groesse"; type = 'url'; url = "https://example.org/seite/$i/" + ('x' * 100) } })
        $src = @{ version = 1; roots = @{ bookmark_bar = @{ id = '1'; name = 'Leiste'; type = 'folder'; children = @($n) + $big }; other = @{ id = '2'; type = 'folder'; children = @() }; synced = @{ id = '3'; type = 'folder'; children = @() } } }
        $txt = ConvertTo-HMJsonText $src
        $txt.Length | Should -BeGreaterThan 2MB
        $srcJ = ConvertFrom-HMJsonText $txt
        $tgt = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'neu' 1))
        $r = Merge-HMChromiumBookmarks $tgt $srcJ 'Uebernommen von PC01 (01.10.2026)'
        $r.Added | Should -Be 12001
        $back = ConvertFrom-HMJsonText (ConvertTo-HMJsonText $r.Result)
        $f = @((Get-HMJ (Get-HMJ $back 'roots') 'bookmark_bar')['children'])[-1]
        $x = @($f['children'])[0]
        for ($i = 0; $i -lt 25; $i++) { @($x['children']).Count | Should -Be 1; $x = @($x['children'])[0] }
        $x['name'] | Should -Be "Tief 😀 Größe"
        $x['type'] | Should -Be 'url'
    }
    It 'Ziel ohne Lesezeichen: Backup wird uebernommen (ohne Pruefsumme/Sync)' {
        $src = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2))
        $r = Merge-HMChromiumBookmarks $null $src 'X'
        $r.Added | Should -Be 3
        (ConvertTo-HMJsonText $r.Result) | Should -Not -Match 'sync_metadata|checksum'
    }
    It 'HTML-Export (Netscape-Format) mit maskierten Zeichen' {
        $b = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'a<b>&' 1))
        $h = ConvertTo-HMBookmarkHtml $b 'Edge - Default'
        $h | Should -Match 'NETSCAPE-Bookmark-file-1'
        $h | Should -Match 'HREF="https://example.org/a&lt;b&gt;&amp;/0"'
        $h | Should -Match 'PERSONAL_TOOLBAR_FOLDER'
    }
    It 'Restore an anderem PC: Ordner eingefuegt, vorheriger Stand gesichert, Fall im Bericht' {
        $bk = Join-Path $TestDrive 'bk'; $ud = Join-Path $bk 'User Data'; $tg = Join-Path $TestDrive 'ziel'; $tud = Join-Path $tg 'User Data'
        foreach ($d in @((Join-Path $ud 'Default'), (Join-Path $tud 'Default'))) { [void][System.IO.Directory]::CreateDirectory($d) }
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $ud 'Default') 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2)))
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $tud 'Default') 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'neu' 1)))
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $ud 'Default') 'Login Data'), 'geheim')
        $ctx = @{ IsRemote = $false; BrowserSameMachine = $false; BrowserCase = 'anderer PC angenommen: Test'; RestoredUserDirs = (New-Object System.Collections.Generic.List[string])
            Backup = [pscustomobject]@{ Computer = 'ALTPC'; Created = '2026-10-01 10:00:00'; Manifest = $null } }
        $mod = [pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil'; CloseProcess = @() }
        $it = [pscustomobject]@{ Type = 'Folder'; Name = 'EDGE'; Chromium = 'User Data' }
        $r = Restore-HMChromiumItem -Ctx $ctx -Job $null -Module $mod -Item $it -Src $bk -DstLocal $tg
        $r.Msg | Should -Match 'Ordner .Uebernommen von ALTPC \(01\.10\.2026\). mit 3 Lesezeichen'
        $r.Status | Should -Be 'OK'
        $r.Msg | Should -Match 'Erkannter Fall: anderer PC'
        $r.Msg | Should -Match 'Nicht uebertragbar'
        $res = ConvertFrom-HMJsonText ([System.IO.File]::ReadAllText((Join-Path (Join-Path $tud 'Default') 'Bookmarks')))
        @((Get-HMJ (Get-HMJ $res 'roots') 'bookmark_bar')['children'] | ForEach-Object { $_['name'] }) | Should -Contain 'Uebernommen von ALTPC (01.10.2026)'
        Test-Path -LiteralPath (Join-Path (Join-Path $tud 'Default') 'Bookmarks.humig-vorher') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path (Join-Path $tud 'Default') 'Login Data') | Should -BeFalse
        $r2 = Restore-HMChromiumItem -Ctx $ctx -Job $null -Module $mod -Item $it -Src $bk -DstLocal $tg
        $r2.Msg | Should -Match 'schon uebernommen'
    }
    It 'Backup: Lesezeichen als HTML und Erweiterungsliste' {
        $bp = Join-Path $TestDrive 'bk2'; $pd = Join-Path (Join-Path (Join-Path $bp 'Edge') 'EDGE') 'User Data'; $pd = Join-Path $pd 'Default'
        $ext = Join-Path (Join-Path (Join-Path $pd 'Extensions') ('a' * 32)) '1.0_0'
        [void][System.IO.Directory]::CreateDirectory($ext)
        [System.IO.File]::WriteAllText((Join-Path $pd 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2)))
        [System.IO.File]::WriteAllText((Join-Path $ext 'manifest.json'), '{"name":"Testerweiterung","version":"1.0"}')
        $lines = @(Save-HMBrowserExtras @{ BackupPath = $bp } ([pscustomobject]@{ Id = 'Edge'; Name = 'Edge-Profil' }) ([pscustomobject]@{ Type = 'Folder'; Name = 'EDGE'; Path = '{LOCALAPPDATA}\Microsoft\Edge'; Chromium = 'User Data' }))
        $lines.Count | Should -Be 2
        $out = Join-Path $bp 'Browser-Lesezeichen'
        Test-Path -LiteralPath (Join-Path $out 'Edge_Default.html') | Should -BeTrue
        [System.IO.File]::ReadAllText((Join-Path $out 'Edge_Default_Erweiterungen.html')) | Should -Match 'microsoftedge\.microsoft\.com/addons/detail/a{32}'
    }
    It 'Wiederholter Restore: Kennung verhindert doppeltes Einfuegen, auch wenn das Ziel anfangs leer war' {
        $src = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2))
        $empty = ConvertFrom-HMJsonText '{"version":1,"roots":{"bookmark_bar":{"id":"1","type":"folder","children":[]},"other":{"id":"2","type":"folder","children":[]},"synced":{"id":"3","type":"folder","children":[]}}}'
        $r = Merge-HMChromiumBookmarks $empty $src 'Uebernommen von PC01 (01.10.2026)' $null 'abc123'
        $r.Note | Should -Match 'noch keine Lesezeichen'
        $again = ConvertFrom-HMJsonText (ConvertTo-HMJsonText $r.Result)
        $r2 = Merge-HMChromiumBookmarks $again $src 'Uebernommen von PC01 (01.10.2026)' $null 'abc123'
        $r2.Result | Should -BeNullOrEmpty
        $r2.Note | Should -Match 'schon uebernommen'
        # Ordner umbenannt: Kennung am Ordner reicht
        $tgt = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'neu' 1))
        $m = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (Merge-HMChromiumBookmarks $tgt $src 'Ordner A' $null 'k1').Result)
        @((Get-HMJ (Get-HMJ $m 'roots') 'bookmark_bar')['children'])[-1]['name'] = 'umbenannt'
        (Merge-HMChromiumBookmarks $m $src 'Ordner A' $null 'k1').Result | Should -BeNullOrEmpty
        # andere Kennung (anderes Backup) wird eingefuegt
        (Merge-HMChromiumBookmarks $m $src 'Ordner B' $null 'k2').Added | Should -Be 3
    }
    It 'Ziel mit leeren eigenen Ordnern wird nicht ersetzt (Ordner bleiben)' {
        $tgt = ConvertFrom-HMJsonText '{"version":1,"roots":{"bookmark_bar":{"id":"1","type":"folder","children":[{"id":"4","type":"folder","name":"Mein Ordner","children":[]}]},"other":{"id":"2","type":"folder","children":[]},"synced":{"id":"3","type":"folder","children":[]}}}'
        $src = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'alt' 1))
        $r = Merge-HMChromiumBookmarks $tgt $src 'X' $null 'm'
        @((Get-HMJ (Get-HMJ $r.Result 'roots') 'bookmark_bar')['children'] | ForEach-Object { $_['name'] }) | Should -Be @('Mein Ordner', 'X')
    }
    It 'Konto-Lesezeichen (AccountBookmarks) werden mit uebernommen' {
        $tgt = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'neu' 1))
        $src = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'lokal' 1))
        $acc = ConvertFrom-HMJsonText (ConvertTo-HMJsonText (New-HMTestBm 'konto' 2))
        $r = Merge-HMChromiumBookmarks $tgt $src 'Uebernommen' $acc 'a1'
        $r.Added | Should -Be 5
        $f = @((Get-HMJ (Get-HMJ $r.Result 'roots') 'bookmark_bar')['children'])[-1]
        @($f['children'] | Where-Object { $_['name'] -eq 'Konto-Lesezeichen' }).Count | Should -Be 1
        # nur Konto-Lesezeichen, Ziel leer: Kontodatei ist die Grundlage
        $only = Merge-HMChromiumBookmarks $null $null 'Uebernommen' $acc 'a2'
        $only.Added | Should -Be 3
        (ConvertTo-HMJsonText $only.Result) | Should -Not -Match 'sync_metadata|checksum'
    }
    It 'Gleiches Konto: sind beide Konto-IDs gesetzt, entscheiden nur diese' {
        $s = @([pscustomobject]@{ Folder = 'Default'; Name = 'A'; Gaia = 'g1'; User = 'a@x.at' })
        $t = @([pscustomobject]@{ Folder = 'Default'; Name = 'A'; Gaia = 'g2'; User = 'a@x.at' })
        @(Resolve-HMChromiumMap $s '' $t '')[0].Mode | Should -Be 'Merge'
        $t2 = @([pscustomobject]@{ Folder = 'Default'; Name = 'A'; Gaia = ''; User = 'A@X.at' })
        @(Resolve-HMChromiumMap $s '' $t2 '')[0].Mode | Should -Be 'SameAccount'
    }
    It 'JSON-Schreiber: einzelnes Surrogat, grosse Zahl, NaN' {
        ConvertTo-HMJsonText "a$([char]0xD800)b" | Should -Be '"a\ud800b"'
        ConvertTo-HMJsonText ([double]::NaN) | Should -Be 'null'
        try { Add-Type -AssemblyName System.Numerics -ErrorAction Stop } catch { }
        ConvertTo-HMJsonText ([System.Numerics.BigInteger]::Parse('123456789012345678901234567890')) | Should -Be '123456789012345678901234567890'
    }
    It 'Verknuepfung im Zielpfad: nichts wird geschrieben' {
        $win = -not ($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows)
        $bk = Join-Path $TestDrive 'bkj'; $ud = Join-Path $bk 'User Data'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $ud 'Default'))
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $ud 'Default') 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2)))
        $fremd = Join-Path $TestDrive 'fremd'; [void][System.IO.Directory]::CreateDirectory((Join-Path $fremd 'Default'))
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $fremd 'Default') 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'neu' 1)))
        $tg = Join-Path $TestDrive 'zielj'; [void][System.IO.Directory]::CreateDirectory($tg)
        $link = Join-Path $tg 'User Data'
        if ($win) { New-Item -ItemType Junction -Path $link -Target $fremd | Out-Null } else { New-Item -ItemType SymbolicLink -Path $link -Target $fremd | Out-Null }
        Test-HMSafePath (Join-Path $link 'Default') $tg | Should -BeFalse
        Test-HMSafePath (Join-Path $bk 'User Data') '' | Should -BeTrue
        Find-HMReparseUnder $tg | Should -Not -BeNullOrEmpty
        $before = [System.IO.File]::ReadAllText((Join-Path (Join-Path $fremd 'Default') 'Bookmarks'))
        $ctx = @{ IsRemote = $false; BrowserSameMachine = $false; BrowserCase = 'Test'; ProfilePath = "$TestDrive"; RestoredUserDirs = (New-Object System.Collections.Generic.List[string])
            Backup = [pscustomobject]@{ Name = 'B'; Computer = 'ALTPC'; Created = '2026-10-01 10:00:00'; Manifest = $null } }
        $r = Restore-HMChromiumItem -Ctx $ctx -Job $null -Module ([pscustomobject]@{ Id = 'Edge'; CloseProcess = @() }) -Item ([pscustomobject]@{ Type = 'Folder'; Name = 'EDGE'; Chromium = 'User Data' }) -Src $bk -DstLocal $tg
        $r.Status | Should -Be 'Error'
        $r.Msg | Should -Match 'Verknuepfung'
        [System.IO.File]::ReadAllText((Join-Path (Join-Path $fremd 'Default') 'Bookmarks')) | Should -Be $before
        Test-Path -LiteralPath (Join-Path (Join-Path $fremd 'Default') 'Bookmarks.humig-vorher') | Should -BeFalse
        (Get-Item -LiteralPath $link).Delete()
    }
    It 'Harter Link: Lesezeichen-Datei mit zweitem Namen wird nicht ueberschrieben (Windows)' -Skip:($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
        $d = Join-Path $TestDrive 'hl'; [void][System.IO.Directory]::CreateDirectory($d)
        $fremd = Join-Path $TestDrive 'hl_fremd.txt'; [System.IO.File]::WriteAllText($fremd, 'fremd')
        $bp = Join-Path $d 'Bookmarks'
        New-Item -ItemType HardLink -Path $bp -Target $fremd | Out-Null
        Test-HMHardLinked $bp | Should -BeTrue
        $einzeln = Join-Path $d 'einzeln.txt'; [System.IO.File]::WriteAllText($einzeln, 'x')
        Test-HMHardLinked $einzeln | Should -BeFalse
        { Write-HMFileAtomic $bp '{}' 'Bookmarks.humig-vorher' '' } | Should -Throw '*harter Link*'
        [System.IO.File]::ReadAllText($fremd) | Should -Be 'fremd'
        Test-Path -LiteralPath (Join-Path $d 'Bookmarks.humig-vorher') | Should -BeFalse
    }
    It 'Restore in Ziel ohne Profil (Kopie), danach zweiter Restore: kein Doppel-Ordner (Windows)' -Skip:($PSVersionTable.PSVersion.Major -ge 6 -and -not $IsWindows) {
        $bk = Join-Path $TestDrive 'bkc'; $sd = Join-Path (Join-Path $bk 'User Data') 'Default'
        [void][System.IO.Directory]::CreateDirectory($sd)
        [System.IO.File]::WriteAllText((Join-Path $sd 'Bookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'alt' 2)))
        [System.IO.File]::WriteAllText((Join-Path $sd 'Preferences'), '{}')
        [System.IO.File]::WriteAllText((Join-Path $sd 'Login Data'), 'geheim')
        [System.IO.File]::WriteAllText((Join-Path $sd 'Bookmarks.bak'), '{}')
        [System.IO.File]::WriteAllText((Join-Path $sd 'AccountBookmarks'), (ConvertTo-HMJsonText (New-HMTestBm 'konto' 1)))
        $tg = Join-Path $TestDrive 'zielc'; [void][System.IO.Directory]::CreateDirectory($tg)
        $ctx = @{ IsRemote = $false; BrowserSameMachine = $false; BrowserCase = 'Test'; ProfilePath = "$TestDrive"; Threads = 2; RoboLog = (Join-Path $TestDrive 'robo.log'); RestoredUserDirs = (New-Object System.Collections.Generic.List[string])
            Backup = [pscustomobject]@{ Name = 'B'; Computer = 'ALTPC'; Created = '2026-10-01 10:00:00'; Manifest = $null } }
        $mod = [pscustomobject]@{ Id = 'Chrome'; CloseProcess = @() }; $it = [pscustomobject]@{ Type = 'Folder'; Name = 'CHROME'; Chromium = 'User Data' }
        $job = @{ Cancel = $false; Process = $null; Progress = 0; ItemDoneBytes = [long]0; CurBytes = [long]0; ItemBytes = [long]0 }
        $r = Restore-HMChromiumItem -Ctx $ctx -Job $job -Module $mod -Item $it -Src $bk -DstLocal $tg
        $r.Msg | Should -Not -Match 'FEHLER|Verknuepfung'
        $r.Status | Should -Not -Be 'Error'
        $td = Join-Path (Join-Path $tg 'User Data') 'Default'
        Test-Path -LiteralPath (Join-Path $td 'Login Data') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $td 'AccountBookmarks') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $td 'Bookmarks.bak') | Should -BeFalse
        $n1 = (Get-HMBookmarkStats (ConvertFrom-HMJsonText ([System.IO.File]::ReadAllText((Join-Path $td 'Bookmarks'))))).Urls
        $n1 | Should -Be 5
        $r2 = Restore-HMChromiumItem -Ctx $ctx -Job $job -Module $mod -Item $it -Src $bk -DstLocal $tg
        $r2.Msg | Should -Match 'schon uebernommen'
        (Get-HMBookmarkStats (ConvertFrom-HMJsonText ([System.IO.File]::ReadAllText((Join-Path $td 'Bookmarks'))))).Urls | Should -Be $n1
    }
    It 'Katalog und Engine: Chromium-Eintraege, PreferenceMACs nur am gleichen PC, Browser beim Restore schliessen' {
        $mods = (Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Config\modules.default.json') | ConvertFrom-Json).Modules
        foreach ($id in @('Edge', 'Chrome')) {
            $m = @($mods | Where-Object { $_.Id -eq $id })[0]
            @($m.Items | Where-Object { $_.Type -eq 'Folder' })[0].Chromium | Should -Be 'User Data'
            @($m.Items | Where-Object { $_.Type -eq 'Reg' })[0].SameMachineOnly | Should -BeTrue
        }
        $apps = (Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Config\apps.default.json') -Encoding UTF8 | ConvertFrom-Json).Apps
        foreach ($id in @('App_Brave', 'App_Vivaldi')) { Test-HMChromiumItem (@($apps | Where-Object { $_.Id -eq $id })[0].Items[0]) | Should -BeTrue }
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match "Phase -eq 'Restore' -and \(Test-HMBrowserModule \`$Module\)\) \{ \`$dec = 'CloseForce' \}"
        $eng | Should -Match "RestoreClose -eq \`$true -and \`$dec -ne 'Skip'\) \{ \`$dec = 'CloseSoft' \}"
        $eng | Should -Match 'SameMachineOnly -and -not \(Test-HMBrowserSameMachine'
        $eng | Should -Match 'MachineGuid = \(Get-HMMachineGuid'
        $eng | Should -Match 'SourceComputerName = \(Get-HMTargetComputerName'
        $eng | Should -Match 'wurde waehrend des Restores wieder gestartet'
    }
}

Describe 'Server-Backup: Neustart ausstehend und abgebrochene Laeufe' {
    BeforeAll { . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') }
    It 'Hinweistext nur bei ausstehendem Neustart' {
        Format-HMSbPendingReboot @() '6-21 Uhr' | Should -BeNullOrEmpty
        $t = Format-HMSbPendingReboot @('Windows Update') '6-21 Uhr'
        $t | Should -Match 'Neustart ausstehend \(Windows Update\)'
        $t | Should -Match '6-21 Uhr'
    }
    It 'Ursache aus dem Systemprotokoll: Windows-Update-Neustart, Stromausfall, nichts' {
        $since = [datetime]'2026-10-14 07:43'
        $ev = @(
            [pscustomobject]@{ Id = 1074; TimeCreated = [datetime]'2026-10-15 01:00:02'; Properties = @(
                [pscustomobject]@{ Value = 'C:\WINDOWS\uus\packages\preview\AMD64\MoUsoCoreWorker.exe (SERVER01)' }, [pscustomobject]@{ Value = 'SERVER01' },
                [pscustomobject]@{ Value = 'Betriebssystem: Service Pack (geplant)' }, [pscustomobject]@{ Value = '0x80020010' }, [pscustomobject]@{ Value = 'neu starten' }) },
            [pscustomobject]@{ Id = 1074; TimeCreated = [datetime]'2026-10-13 01:00:00'; Properties = @() })
        $r = Get-HMSbAbortReason $since $ev
        $r | Should -Match '^neu starten am 15\.10\.2026 01:00 \(Windows Update\) - ausgeloest von MoUsoCoreWorker\.exe: Betriebssystem: Service Pack'
        Get-HMSbAbortReason $since @([pscustomobject]@{ Id = 41; TimeCreated = [datetime]'2026-10-14 09:00'; Properties = @() }) | Should -Match 'Stromausfall'
        Get-HMSbAbortReason $since @() | Should -Match 'HUMig wurde waehrend der Sicherung beendet'
        # manueller Neustart (explorer, Grund-Code Reconfiguration) ist kein Windows Update; svchost allein auch nicht
        $man = [pscustomobject]@{ Id = 1074; TimeCreated = [datetime]'2026-10-14 09:00'; Properties = @(
            [pscustomobject]@{ Value = 'C:\Windows\explorer.exe (SERVER01)' }, [pscustomobject]@{ Value = 'SERVER01' }, [pscustomobject]@{ Value = 'Operating System: Reconfiguration (Planned)' }, [pscustomobject]@{ Value = '0x80020004' }, [pscustomobject]@{ Value = 'restart' }) }
        Get-HMSbAbortReason $since @($man) | Should -Not -Match 'Windows Update'
        $svc = [pscustomobject]@{ Id = 1074; TimeCreated = [datetime]'2026-10-14 09:00'; Properties = @(
            [pscustomobject]@{ Value = 'C:\Windows\system32\svchost.exe (SERVER01)' }, [pscustomobject]@{ Value = 'SERVER01' }, [pscustomobject]@{ Value = 'Other (Planned)' }, [pscustomobject]@{ Value = '0x80000000' }, [pscustomobject]@{ Value = 'restart' }) }
        Get-HMSbAbortReason $since @($svc) | Should -Not -Match 'Windows Update'
        # Ereignisse nach dem neuen Systemstart zaehlen nicht
        Get-HMSbAbortReason $since @($man) -Until ([datetime]'2026-10-14 08:00') | Should -Match 'HUMig wurde'
    }
    It 'Laufend-Markierung: eigener Prozess laeuft noch, fremder/anderer Systemstart nicht' {
        $me = [pscustomobject]@{ Pid = $PID; ProcStart = (Get-Process -Id $PID).StartTime.ToString('o'); Boot = 'B1' }
        $me.Boot = '2026-10-14T06:00:00.0000000+02:00'
        Test-HMSbRunAlive $me '2026-10-14T06:00:00.0000000+02:00' | Should -BeTrue
        Test-HMSbRunAlive $me ([datetime]'2026-10-14T06:00:00+02:00') | Should -BeTrue
        # Zeitkorrektur: Systemstart verschiebt sich um Sekunden/Minuten - Prozess mit gleicher Startzeit laeuft weiter
        Test-HMSbRunAlive $me '2026-10-14T06:00:03.0000000+02:00' | Should -BeTrue
        Test-HMSbRunAlive $me '2026-10-14T06:01:00.0000000+02:00' | Should -BeTrue
        # ohne Prozess-Startzeit entscheidet der Systemstart mit 10 min Toleranz
        $np = [pscustomobject]@{ Pid = $PID; ProcStart = ''; Boot = '2026-10-14T06:00:00.0000000+02:00' }
        Test-HMSbRunAlive $np '2026-10-14T06:05:00.0000000+02:00' | Should -BeTrue
        Test-HMSbRunAlive $np '2026-10-15T03:45:00.0000000+02:00' | Should -BeFalse
        Test-HMSbRunAlive ([pscustomobject]@{ Pid = $PID; ProcStart = '2000-01-01T00:00:00.0000000Z'; Boot = '' }) '' | Should -BeFalse
        Test-HMSbRunAlive ([pscustomobject]@{ Pid = 999999; ProcStart = ''; Boot = '' }) '' | Should -BeFalse
    }
    It 'Abgebrochener Lauf: Verlauf (Tool-Ordner und Platte), Abbruch.txt, Markierung entfernt; laufender bleibt' {
        $cfg = Join-Path $TestDrive 'sbcfg'; [void][System.IO.Directory]::CreateDirectory($cfg)
        $hist = Join-Path $cfg 'history.json'
        $disk = Join-Path $TestDrive 'sbdisk'; $rep = Join-Path $disk '2026-10-14_0742_GYM'; [void][System.IO.Directory]::CreateDirectory($rep)
        $ctx = @{ LocalHistory = $hist; Profile = 'GYM'; DiskLabel = 'HUMIG-GYM-2'; DiskSerial = 'X'; VMs = @('VM1'); Volumes = @(); Version = '2.1.8' }
        Set-HMSbRunMarker $ctx $rep ([datetime]'2026-10-14 07:42')
        $mf = Get-HMSbRunMarkerPath $cfg 'GYM'
        Test-Path -LiteralPath $mf | Should -BeTrue
        $mf | Should -Match "laufend_GYM_$PID\.json$"
        # eigener Prozess: laeuft noch -> nichts melden
        @(Resolve-HMSbAbortedRuns $hist '2.1.8' -NoNotify).Count | Should -Be 0
        Test-Path -LiteralPath $mf | Should -BeTrue
        # Markierung eines beendeten Prozesses
        $j = Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
        $j.Pid = 999999; $j.ProcStart = ''
        Set-Content -LiteralPath $mf -Value ($j | ConvertTo-Json) -Encoding UTF8
        $r = @(Resolve-HMSbAbortedRuns $hist '2.1.8' -NoNotify)
        $r.Count | Should -Be 1
        $r[0].Text | Should -Match "Server-Backup 'GYM' .* ABGEBROCHEN"
        $r[0].Reason | Should -Match 'kein Neustart seither'
        Test-Path -LiteralPath $mf | Should -BeFalse
        Test-Path -LiteralPath "$mf.pruefe" | Should -BeFalse
        $h = Read-HMSbHistory $hist
        @($h).Count | Should -Be 1
        @($h)[0].Status | Should -Be 'Error'
        @($h)[0].Note | Should -Match '^ABGEBROCHEN: '
        @($h)[0].Date | Should -Be '2026-10-14 07:42'
        Test-Path -LiteralPath (Join-Path $disk 'history.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $rep 'Abbruch.txt') | Should -BeTrue
        Clear-HMSbRunMarker $ctx
    }
    It 'Engine und Zeitplan: Markierung setzen/entfernen, Neustart-Pruefung, Profil-Option' {
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        $eng | Should -Match 'Set-HMSbRunMarker \$Ctx \$rep \$t0'
        $eng | Should -Match 'Clear-HMSbRunMarker \$Ctx'
        $tsk = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Task.ps1')
        $tsk | Should -Match 'Resolve-HMSbAbortedRuns \$localHist \$version'
        $tsk | Should -Match 'RebootPendingSkip -eq \$true'
        $tsk | Should -Match 'Scheduled = \$true'
        $ui = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1')
        $ui | Should -Match 'function Invoke-HMSbAbortCheck'
        $ui | Should -Match 'RebootPendingSkip = \(\$p\.RebootPendingSkip -eq \$true\)'
    }
}

Describe 'Server-Backup im Hintergrund (einmalige SYSTEM-Aufgabe)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        $rmt = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-Remote.ps1')
        # Muster der Handy-Fernbedienung (UI-Remote) fuer Server-Backup-Aufgaben, mit Testpfad
        $null = $rmt -match "\(\`$hd \+ \[regex\]::Escape\(`"\`$AppRoot\\Functions\\ServerBackup-Task\.ps1`"\) \+ '([^']+)'\)"
        $script:RxTail = $Matches[1]
        $script:RxHd = '(?i)^-NoProfile -ExecutionPolicy Bypass (-WindowStyle Hidden )?-File "'
    }
    It 'Argumente passen genau zur Pruefung der Handy-Fernbedienung (mit und ohne Platte)' {
        $script:RxTail | Should -Match 'DiskLabel'
        $tf = 'C:\Program Files\HUMig\Functions\ServerBackup-Task.ps1'
        $rx = $script:RxHd + [regex]::Escape($tf) + $script:RxTail
        $a1 = Get-HMSbTaskArgument $tf 'GYM' @('DC1', 'FS1') @('D:') $true $false $true
        $a1 | Should -Be "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$tf`" -ProfileName `"GYM`" -VMs `"DC1|FS1`" -Volumes `"D:`" -HostConfig -Explicit"
        $a1 -match $rx | Should -BeTrue
        $a2 = Get-HMSbTaskArgument $tf 'GYM (Haus 2)' @('DC1') @() $false $true $false 'HUMIG-GYM-2'
        $a2 | Should -Match ' -HostSystem -NoVerify -Explicit -DiskLabel "HUMIG-GYM-2"$'
        $a2 -match $rx | Should -BeTrue
        ($a2 -replace 'HUMIG-GYM-2', 'X Y') -match $rx | Should -BeFalse
        ($a2 + ' -Command x') -match $rx | Should -BeFalse
    }
    It 'Profilnamen und Aufgabennamen: Sonderzeichen werden abgefangen' {
        Test-HMSbProfileName 'Schule Nord (Haus 2)' | Should -BeTrue
        Test-HMSbProfileName 'Schulzentrum_Ost-1.a' | Should -BeTrue
        Test-HMSbProfileName 'GYM "x"' | Should -BeFalse
        Test-HMSbProfileName '[Host]' | Should -BeFalse
        Test-HMSbProfileName ('A' * 41) | Should -BeFalse
        Test-HMSbTaskSafeName 'Gym & Co' | Should -BeTrue
        foreach ($n in @('a"b', 'a|b', 'a*b', 'a?b', '[a]', '')) { Test-HMSbTaskSafeName $n | Should -BeFalse }
        ConvertTo-HMSbTaskPart 'A[1]:B' | Should -Be 'A_1__B'
        Test-HMSbDiskLabel 'HUMIG-GYM-A1' | Should -BeTrue
        Test-HMSbDiskLabel 'HUMIG GYM' | Should -BeFalse
    }
    It 'Hintergrund-Aufgabe am Namen erkennen' {
        "$(Get-HMSbOnceTaskTime 'Server-Backup - GYM - sofort 15.10.2026 09-05')" | Should -Be "$([datetime]'2026-10-15 09:05')"
        Get-HMSbOnceTaskTime 'Server-Backup - GYM - sofort 15.10.2026 09-05 (2)' | Should -Not -BeNullOrEmpty
        Get-HMSbOnceTaskTime 'Server-Backup - GYM - taeglich 09-05' | Should -BeNullOrEmpty
        Get-HMSbOnceTaskTime 'Server-Backup - GYM - einmalig 15.10.2026 09-05' | Should -BeNullOrEmpty
    }
    It 'Aufraeumen: nur erledigte Hintergrund-Aufgaben ohne Ausloeser, nie laufende oder geplante' {
        if (-not (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) { function Get-ScheduledTask { param($TaskPath, $TaskName) }; function Unregister-ScheduledTask { param($TaskPath, $TaskName, [switch]$Confirm) } }
        $old = (Get-Date).AddHours(-2).ToString('dd.MM.yyyy HH-mm'); $new = (Get-Date).ToString('dd.MM.yyyy HH-mm')
        Mock Get-ScheduledTask { @(
                [pscustomobject]@{ TaskPath = '\HUMig\'; TaskName = "Server-Backup - GYM - sofort $old"; State = 'Ready'; Triggers = @() },
                [pscustomobject]@{ TaskPath = '\HUMig\'; TaskName = "Server-Backup - GYM - sofort $old (2)"; State = 'Running'; Triggers = @() },
                [pscustomobject]@{ TaskPath = '\HUMig\'; TaskName = "Server-Backup - GYM - sofort $new"; State = 'Ready'; Triggers = @() },
                [pscustomobject]@{ TaskPath = '\HUMig\'; TaskName = "Server-Backup - SCHULE2 - sofort $old"; State = 'Ready'; Triggers = @([pscustomobject]@{ StartBoundary = 'x' }) },
                [pscustomobject]@{ TaskPath = '\HUMig\'; TaskName = 'Server-Backup - GYM - taeglich 22-00'; State = 'Ready'; Triggers = @([pscustomobject]@{ StartBoundary = 'x' }) }) }
        Mock Unregister-ScheduledTask { }
        $r = @(Remove-HMSbStaleOnceTasks)
        $r | Should -Be @("Server-Backup - GYM - sofort $old")
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
        @(Remove-HMSbStaleOnceTasks -Except "Server-Backup - GYM - sofort $old").Count | Should -Be 0
    }
    It 'Laufende Markierungen anderer Prozesse finden (Profil-Filter)' {
        $dir = Join-Path $TestDrive 'sbalive'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $ps = (Get-Process -Id $PID).StartTime.ToString('o')
        $m = [ordered]@{ Profile = 'GYM'; Pid = $PID; ProcStart = $ps; Boot = ''; Started = (Get-Date).ToString('o'); Kind = 'Zeitplan'; Disk = 'HUMIG-GYM-1' }
        Set-Content -LiteralPath (Get-HMSbRunMarkerPath $dir 'GYM') -Value ($m | ConvertTo-Json) -Encoding UTF8
        $m.Profile = 'GYM X'; $m.Pid = 999999
        Set-Content -LiteralPath (Get-HMSbRunMarkerPath $dir 'GYM X' 999999) -Value ($m | ConvertTo-Json) -Encoding UTF8
        @(Get-HMSbAliveRuns $dir 'GYM').Count | Should -Be 1
        @(Get-HMSbAliveRuns $dir 'GYM X').Count | Should -Be 0
        @(Get-HMSbAliveRuns $dir).Count | Should -Be 1
        @(Get-HMSbAliveRuns (Join-Path $TestDrive 'fehlt')).Count | Should -Be 0
    }
    It 'Sperrgruende fuer den Hintergrund: Profil, Platte, Name, Freigabe, Neustart-Sperre' {
        $p = [pscustomobject]@{ Name = 'GYM'; DiskPrefix = 'HUMIG-GYM'; RebootPendingSkip = $false }
        $d = [pscustomobject]@{ Letter = 'E'; Label = 'HUMIG-GYM-1' }
        $keep = $script:AppRoot
        try {
            $script:AppRoot = 'C:\Program Files\HUMig'
            Get-HMSbBackgroundBlock $null $d $null '' | Should -Match 'kein Profil'
            Get-HMSbBackgroundBlock $p ([pscustomobject]@{ Letter = 'F'; Label = 'USB-STICK' }) $null '' | Should -Match 'gehoert nicht zum Profil'
            Get-HMSbBackgroundBlock ([pscustomobject]@{ Name = 'G[1]'; DiskPrefix = 'HUMIG-GYM' }) $d $null '' | Should -Match 'Profilname'
            Get-HMSbBackgroundBlock $p $d $null 'Neustart ausstehend' | Should -BeNullOrEmpty
            Get-HMSbBackgroundBlock $p $d $null '' @('VM "1"') | Should -Match 'Anfuehrungszeichen'
            $p.RebootPendingSkip = $true
            Get-HMSbBackgroundBlock $p $d $null 'Neustart ausstehend' | Should -Match 'NICHT gesichert'
            $p.RebootPendingSkip = $false
            $script:AppRoot = '\\nas\tools\HUMig'
            Get-HMSbBackgroundBlock $p $d $null '' | Should -Match 'Netzwerkfreigabe'
        } finally { $script:AppRoot = $keep }
    }
    It 'Aufgabe: ohne Ausloeser, ohne Nachhol-Start, 72 h; Zeitplan-Skript nimmt nur die gewaehlte Platte' {
        $ui = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1')
        $fn = [regex]::Match($ui, '(?s)function Start-HMSbBackgroundRun.*?\n}\r?\n').Value
        $fn | Should -Match 'Register-ScheduledTask -TaskName \$name -TaskPath \$script:SbTaskPath -Action \$a -Principal \$pr -Settings \$s'
        $fn | Should -Not -Match '-Trigger'
        $fn | Should -Not -Match '-StartWhenAvailable'
        $fn | Should -Match 'New-TimeSpan -Hours 72'
        $fn | Should -Match 'Confirm-HMAppFolderSafe'
        $fn | Should -Match 'Start-ScheduledTask'
        $ui | Should -Match 'Watch-HMSbBackgroundRun \$p\.Name \$name \$now'
        $tsk = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Task.ps1')
        $tsk | Should -Match '\[string\]\$DiskLabel = '''''
        $tsk | Should -Match '"\$\(\$_\.Label\)" -ieq \$DiskLabel'
        $tsk | Should -Match 'Remove-HMSbStaleOnceTasks'
        $tsk | Should -Match 'Uebersprungen: Profil laeuft bereits'
        $blk = [regex]::Match($tsk, '(?s)if \(\$live\.Count\) \{.*?exit 1').Value
        $blk | Should -Not -BeNullOrEmpty
        $blk | Should -Not -Match 'Add-HMSbTaskError|Add-HMSbHistory'
        $rmt = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-Remote.ps1')
        $rmt | Should -Match 'vom Handy nicht startbar'
        $main = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'HUMig.ps1')
        $main | Should -Match "(?s)if \(\`$root -like '\\\\\*'\) \{.*?return \`$false"
    }
}

Describe 'Restore: Ziel-Konto aus dem Backup vorschlagen, lokales Konto anlegen' {
    BeforeAll { . (Join-Path $script:Root 'Functions\UI-Quality.ps1') }
    It 'Konto-Art und Vorschlag: lokal, Domaene, Entra, vorhandenes Profil' {
        $pr = @([pscustomobject]@{ Account = 'SCHULE\admin'; Folder = 'admin' })
        $l = Get-HMRestoreAccountPlan 'PC01\Anna' 'Anna' 'PC01' 'SCHULE\admin' 'PC99' $pr
        $l.Kind | Should -Be 'Local'
        $l.Suggest | Should -Be 'PC99\Anna'
        $l.Differs | Should -BeTrue
        $l.Hit | Should -BeNullOrEmpty
        $d = Get-HMRestoreAccountPlan 'SCHULE\anna' 'anna' 'PC01.schule.local' 'anna' 'PC99' $pr
        $d.Kind | Should -Be 'Domain'
        $d.Suggest | Should -Be 'SCHULE\anna'
        $d.Differs | Should -BeFalse
        (Get-HMRestoreAccountPlan 'AzureAD\AnnaB' 'AnnaB' 'PC01' 'x' 'PC99').Kind | Should -Be 'Entra'
        $h = Get-HMRestoreAccountPlan 'PC01\admin' 'admin' 'PC01' 'PC99\x' 'PC99' $pr
        $h.Hit.Account | Should -Be 'SCHULE\admin'
        $h.Suggest | Should -Be 'SCHULE\admin'
        (Get-HMRestoreAccountPlan '' '' 'PC01' 'x' 'PC99').Kind | Should -Be ''
    }
    It 'Lokales Ziel-Konto erkennen' {
        Test-HMLocalTargetAccount 'Anna' 'PC99' | Should -BeTrue
        Test-HMLocalTargetAccount 'pc99\Anna' 'PC99.schule.local' | Should -BeTrue
        Test-HMLocalTargetAccount 'SCHULE\Anna' 'PC99' | Should -BeFalse
    }
    It 'Konto anlegen nur mit Kennwort aus dem Dialog, nie auf der Befehlszeile; USMT ohne /lac' {
        $q = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-Quality.ps1')
        $q | Should -Match 'New-LocalUser -Name \$n -Password \$pw'
        $q | Should -Match 'SecurePassword'
        $q | Should -Not -Match 'PtrToStringBSTR'
        $q | Should -Not -Match '/lac'
        $q | Should -Not -Match 'net(\.exe)? user'
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Not -Match "'/lac"
        $main = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'HUMig.ps1')
        $main | Should -Match 'Invoke-HMRestoreAccountCheck \$b \$p \$mods \$comp'
    }
}

Describe '2.1.10: Praxistest-Befunde und Verknuepfungen beim Restore' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        . (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1')
        . (Join-Path $script:Root 'Functions\UI-Apps.ps1')
        $script:IsWin = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows
    }
    It 'USMT Code 3 wird erklaert' {
        Get-HMUsmtCodeText 3 '' | Should -Match 'mindestens ein Fehler wurde uebersprungen'
    }
    It 'WLAN: ohne WLAN-Adapter nur Hinweis statt Fehler je Profil' {
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match 'NdisPhysicalMedium -eq 9'
        $eng | Should -Match "Name WlanSvc"
        $eng | Should -Match "\(& \`$res 'Skip' `"kein WLAN-Adapter"
    }
    It 'WinGet: bei Neuinstallation zaehlt "kein passendes Update" als bereits installiert, beim Update nicht' {
        $c = Format-HMAuCliResult -1978335189 ''
        (Convert-HMAuInstallResult $c $true).Ok | Should -BeTrue
        (Convert-HMAuInstallResult $c $true).Text | Should -Be 'bereits installiert'
        (Convert-HMAuInstallResult $c $false).Ok | Should -BeFalse
        (Convert-HMAuInstallResult @{ Ok = $false; Text = 'Download fehlgeschlagen' } $true).Ok | Should -BeFalse
        (Convert-HMAuInstallResult @{ Ok = $false; Text = (Format-HMAuResult 'NoApplicableUpgrade' 0 0 $false) } $true).Ok | Should -BeTrue
    }
    It 'Fehlende Programme: andere Schreibweise desselben Programms (Katalog-Erkennung) gilt als installiert' {
        $cat = @([pscustomobject]@{ Id = 'App_7Zip'; Name = '7-Zip'; Detect = '^7-Zip'; WingetId = '7zip.7zip' })
        $p = Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = '7-Zip 26.04 (x64)'; Version = '26.04' }) -Have @('7-Zip 26.04 (x64 edition)') -Packages @() -Catalog $cat -OnlyApps @('App_7Zip') -Restrict
        @($p.Rows).Count | Should -Be 0
        $q = Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = '7-Zip 26.04 (x64)'; Version = '26.04' }) -Have @('Notepad++') -Packages @() -Catalog $cat -OnlyApps @('App_7Zip') -Restrict
        @($q.Rows).Count | Should -Be 1
    }
    It 'B34: Familien-Muster im Katalog verdeckt kein fehlendes Programm' {
        $cat = @([pscustomobject]@{ Id = 'App_Autodesk'; Name = 'Autodesk'; Detect = '^Autodesk (AutoCAD|Inventor|Revit|Fusion|3ds Max|Maya)' },
            [pscustomobject]@{ Id = 'App_Python'; Name = 'Python'; Detect = '^Python 3\.\d+(?=\.\d+ \()' },
            [pscustomobject]@{ Id = 'App_Firefox'; Name = 'Firefox'; Detect = '^Mozilla Firefox' },
            [pscustomobject]@{ Id = 'App_Acro'; Name = 'Acrobat'; Detect = '^Adobe Acrobat'; DetectFamily = $true })
        $ids = @('App_Autodesk', 'App_Python', 'App_Firefox', 'App_Acro')
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Autodesk Revit 2025' }) -Have @('Autodesk AutoCAD 2025') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 1
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Autodesk Revit 2025' }) -Have @('Autodesk Revit 2024') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 0
        # B35: mit Katalog-Eintrag entscheidet nur der Katalog
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Python 3.12.1 (64-bit)' }) -Have @('Python 3.8.0 (64-bit)') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 1
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Python 3.12.1 (64-bit)' }) -Have @('Python Launcher') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 1
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Python 3.12.1 (64-bit)' }) -Have @('Python 3.12.4 (64-bit)') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 0
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Mozilla Firefox 120.0 (x64 de)' }) -Have @('Mozilla Firefox (x64 de)') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 0
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Adobe Acrobat DC (64-bit)' }) -Have @('Adobe Acrobat Reader DC') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 1
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Adobe Acrobat (64-bit)' }) -Have @('Adobe Acrobat Reader (64-bit)') -Catalog $cat -OnlyApps $ids -Restrict).Rows).Count | Should -Be 1
        # ohne Katalog-Eintrag: Namens-Regel wie bisher
        @((Get-HMMissingAppPlan -Src @([pscustomobject]@{ Name = 'Microsoft Visual C++ 2022 X64 Minimum Runtime' }) -Have @('Microsoft Visual C++ 2010 x64 Redistributable') -Catalog $cat).Rows).Count | Should -Be 0
    }
    It 'B21: liegengebliebene Uebernahme (.pruefe) wird nach 10 min wieder ausgewertet' {
        $cfg = Join-Path $TestDrive 'sb21'; [void][System.IO.Directory]::CreateDirectory($cfg)
        $hist = Join-Path $cfg 'history.json'
        $ctx = @{ LocalHistory = $hist; Profile = 'SCHULE'; DiskLabel = 'HUMIG-SCHULE-1'; DiskSerial = 'X'; VMs = @('VM1'); Volumes = @(); Version = '2.1.10' }
        Set-HMSbRunMarker $ctx '' ([datetime]'2026-10-14 07:42')
        $mf = Get-HMSbRunMarkerPath $cfg 'SCHULE'
        $j = Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json; $j.Pid = 999999; $j.ProcStart = ''
        Set-Content -LiteralPath "$mf.pruefe" -Value ($j | ConvertTo-Json) -Encoding UTF8
        Remove-Item -LiteralPath $mf -Force
        # frisch uebernommen (anderer Pruefer arbeitet noch): nicht anfassen
        @(Resolve-HMSbAbortedRuns $hist '2.1.10' -NoNotify).Count | Should -Be 0
        Test-Path -LiteralPath "$mf.pruefe" | Should -BeTrue
        # aelter als 10 min: zurueckholen und melden
        [System.IO.File]::SetLastWriteTime("$mf.pruefe", (Get-Date).AddMinutes(-11))
        $r = @(Resolve-HMSbAbortedRuns $hist '2.1.10' -NoNotify)
        $r.Count | Should -Be 1
        Test-Path -LiteralPath "$mf.pruefe" | Should -BeFalse
        Test-Path -LiteralPath $mf | Should -BeFalse
    }
    It 'B11: Browser-Restore prueft nach dem Kopieren noch einmal auf Verknuepfungen' {
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        ([regex]::Matches($eng, 'nach dem Kopieren Verknuepfung gefunden')).Count | Should -Be 2
    }
    It 'Write-HMFileAtomic: Ersatzweg ohne File.Replace (NAS) laesst nie eine fehlende Datei zurueck' {
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match 'catch \[System\.PlatformNotSupportedException\], \[System\.IO\.IOException\]'
        $eng | Should -Match 'try \{ \[System\.IO\.File\]::Move\(\$tmp, \$Path\) \} catch \{ \[System\.IO\.File\]::Move\(\$old, \$Path\); throw \}'
    }
    It 'Verknuepfung im Profil nach ausserhalb: wird erkannt, innerhalb des Profils nicht (Windows, Junction)' -Skip:(-not (($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows)) {
        Initialize-HMJson
        $base = [HMJ.PathCheck]::LongPath($TestDrive)   # CI-TEMP mit Kurznamen (RUNNER~1) -> langer Pfad wie im echten Profil
        $p = Join-Path $base 'Users\anna'; $o = Join-Path $base 'Fremd'
        foreach ($d in @("$p\AppData\Roaming\App", $o)) { [void][System.IO.Directory]::CreateDirectory($d) }
        New-Item -ItemType Junction -Path "$p\AppData\Roaming\Evil" -Target $o | Out-Null
        New-Item -ItemType Junction -Path "$p\Anwendungsdaten" -Target "$p\AppData\Roaming" | Out-Null
        # ohne Backup-Liste: jede Verknuepfung zaehlt (auch innerhalb des Profils, B32)
        $l = @(Find-HMUnsafeLinks @{ IsRemote = $false } $p $p $null)
        $l.Count | Should -Be 2
        @($l | Where-Object { $_.Path -eq "$p\AppData\Roaming\Evil" }).Count | Should -Be 1
        # Windows-eigene Verknuepfung ("Anwendungsdaten") ist nie im Backup -> kein Fund
        @(Find-HMUnsafeLinks @{ IsRemote = $false } $p $p @('AppData', 'AppData\Roaming', 'AppData\Roaming\App')).Count | Should -Be 0
        # B32 Kette: plugins -> Ordner im Profil -> der zeigt nach aussen
        New-Item -ItemType Junction -Path "$p\x" -Target $o | Out-Null
        New-Item -ItemType Junction -Path "$p\AppData\Roaming\App\plugins" -Target "$p\x" | Out-Null
        $k = @(Find-HMUnsafeLinks @{ IsRemote = $false } "$p\AppData\Roaming\App" $p @('plugins'))
        $k.Count | Should -Be 1
        $k[0].Path | Should -Be "$p\AppData\Roaming\App\plugins"
        $k[0].Target | Should -Be "$p\x"
        # nur Ordner, die es im Backup gibt: "Evil" nicht im Backup -> Robocopy schreibt dort nicht hinein
        @(Find-HMUnsafeLinks @{ IsRemote = $false } $p $p @('AppData', 'AppData\Roaming', 'AppData\Roaming\App')).Count | Should -Be 0
        @(Find-HMUnsafeLinks @{ IsRemote = $false } $p $p @('AppData', 'AppData\Roaming', 'AppData\Roaming\Evil')).Count | Should -Be 1
        # Zielordner selbst bzw. Ordner darueber ist die Verknuepfung
        $t = @(Find-HMUnsafeLinks @{ IsRemote = $false } "$p\AppData\Roaming\Evil\Sub" $p $null)
        $t.Count | Should -Be 1
        $t[0].Path | Should -Be "$p\AppData\Roaming\Evil"
        # Restore eines Ordners unter der Verknuepfung: Fehler, nichts in den fremden Ordner geschrieben
        $src = Join-Path $TestDrive 'bk\Sub'; [void][System.IO.Directory]::CreateDirectory($src); Set-Content -LiteralPath "$src\a.txt" -Value 'x'
        $ctx = @{ IsRemote = $false; ProfilePath = $p; UserMode = $false; Options = @{}; Threads = 2; RoboLog = (Join-Path $TestDrive 'r.log') }
        $job = @{ Log = [System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Cancel = $false; Process = $null; Progress = 0 }
        $it = [pscustomobject]@{ Name = 'SUB'; Type = 'Folder'; Path = '{PROFILE}\AppData\Roaming\Evil\Sub' }
        $r = Restore-HMFolderItem -Ctx $ctx -Job $job -Module ([pscustomobject]@{ Id = 'X' }) -Item $it -TEnv @{ PROFILE = $p } -SourceOverride $src -DestOverride "$p\AppData\Roaming\Evil\Sub"
        $r.Status | Should -Be 'Error'
        $r.Msg | Should -Match 'Verknuepfung im Zielpfad'
        Test-Path -LiteralPath "$o\Sub\a.txt" | Should -BeFalse
    }
}

Describe '2.1.11: Teams-Karte, Lebenszeichen, Rechte der Backup-Ordner' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Core-Notify.ps1')
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        $script:On = Get-HMNotifyDefaultCats; foreach ($k in @($script:On.Keys)) { $script:On[$k] = $true }
        function New-T21Res([string]$St = 'OK', [string[]]$Notes = @()) {
            [pscustomobject]@{ Status = $St; Notes = $Notes; Health = 'OK'; HealthText = ''; Report = ''; Minutes = 0; SizeBytes = [long]0; FreeBytes = [long]1500GB; TotalBytes = [long]2000GB; LowSpace = $false
                VersionCount = 0; OldestVersion = ''; NewestVersion = ''; VMs = ''; Volumes = ''; HostSystem = '' }
        }
    }
    It 'Hinweis-Notizen bekommen den Praefix nur einmal' {
        $m = New-HMSbNotifyMessage -Result (New-T21Res -Notes @('Hinweis: VM1 offline gesichert', 'Fehler: x')) -ProfileName 'P' -Disk 'D1' -Cats $script:On
        ($m.Lines -join '|') | Should -Match 'Hinweis: VM1 offline gesichert'
        ($m.Lines -join '|') | Should -Not -Match 'Hinweis: Hinweis:'
        ($m.Lines -join '|') | Should -Match 'Hinweis: Fehler: x'
    }
    It 'Rotations-/Archiv-Erinnerung: nur eine Zeile, Karte bleibt gruen' {
        $rem = @("Server-Backup 'P': Platte P-1 seit 16 Tagen nicht gesichert - Platte wechseln (Rotation)", "Server-Backup 'P': Archiv-Sicherung faellig (letzte vor 40 Tagen)")
        $m = New-HMSbNotifyMessage -Result (New-T21Res) -ProfileName 'P' -Disk 'D1' -Reminders $rem -Cats $script:On
        $m.Level | Should -Be 'OK'
        $m.Title | Should -Match 'erfolgreich'
        ($m.Lines -join '|') | Should -Match 'Erinnerung: .*Platte wechseln'
        $c = Get-HMNotifyDefaultCats
        $m2 = New-HMSbNotifyMessage -Result (New-T21Res) -ProfileName 'P' -Disk 'D1' -Reminders $rem -Cats $c
        if ($c['Reminder']) { $m2.Level | Should -Be 'OK'; @($m2.Lines).Count | Should -BeGreaterThan 0 }
    }
    It 'Muster der gruenen Erinnerungen passen zu den Texten der Statusseite (B39)' {
        $st = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\UI-Status.ps1')
        $st | Should -Match 'Platte wechseln \(Rotation\)'
        $st | Should -Match 'Archiv-Sicherung faellig'
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        $eng | Should -Match ([regex]::Escape("'Platte wechseln \(Rotation\)|Archiv-Sicherung faellig'"))
    }
    It 'auffaelliger Plattenzustand einer anderen Platte faerbt weiter orange' {
        $m = New-HMSbNotifyMessage -Result (New-T21Res) -ProfileName 'P' -Disk 'D1' -Reminders @("Server-Backup 'P': Platte P-2 - SMART meldet Fehler") -Cats $script:On
        $m.Level | Should -Be 'Warning'
    }
    It 'Lebenszeichen-Zeile bei langen wbadmin-Laeufen' {
        $script:HMSbAliveMinutes | Should -Be 30
        $t = Format-HMSbAliveLine -Phase 'VMs' -Elapsed ([TimeSpan]::FromMinutes(95)) -PctText '45 %' -UsedStart ([long]100GB) -UsedNow ([long]220GB)
        $t | Should -Match '^laeuft noch \(VMs\) - seit 1 h 35 min'
        $t | Should -Match 'zuletzt gemeldet 45 %'
        $t | Should -Match 'ca\. 120[,.]0 GB auf die Platte geschrieben'
        Format-HMSbAliveLine -Phase '' -Elapsed ([TimeSpan]::FromMinutes(30)) -UsedStart $null -UsedNow ([long]1GB) | Should -Be 'laeuft noch - seit 30 min'
        Format-HMSbAliveLine -Phase 'X' -Elapsed ([TimeSpan]::FromMinutes(30)) -UsedStart ([long]5GB) -UsedNow ([long]4GB) | Should -Not -Match 'geschrieben'
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        $eng | Should -Match 'ReadLineAsync\(\)'
        $eng | Should -Match '\$rl\.Wait\(5000\)'
    }
    It 'Backup-Ordner-Rechte: fehlender Ordner, Dateisystem, Einbindung' {
        $r = Set-HMBackupFolderAcl -Path (Join-Path $TestDrive 'gibtsnicht') -UserSid 'S-1-5-21-1-2-3-1001'
        $r.Ok | Should -BeFalse
        $r.Error | Should -Be 'Ordner fehlt'
        Get-HMPathFileSystem '\\srv\share\x' | Should -Be ''
        Test-HMNetworkPath '\\srv\share\BACKUPS' | Should -BeTrue
        Test-HMNetworkPath '//srv/share' | Should -BeTrue
        Test-HMNetworkPath 'relativ\x' | Should -BeFalse
        (Set-HMBackupFolderAcl -Path '\\srv\share\BACKUPS\x' -UserSid 'S-1-5-21-1-2-3-1001').Ok | Should -BeFalse
        Get-HMPathFileSystem '' | Should -Be ''
        $eng = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        $eng | Should -Match "/inheritance:r /grant:r @grants"
        $eng | Should -Match 'Set-HMBackupFolderAcl -Path \$Ctx\.BackupPath'
        $eng | Should -Match "Backup-Ordner-Rechte NICHT gesetzt"
        $def = Get-Content -Raw -LiteralPath (Join-Path $script:Root 'Config\settings.default.json') | ConvertFrom-Json
        $def.Backup.PSObject.Properties.Name | Should -Contain 'ExtraReadGroup'
    }
    It 'Backup-Ordner-Rechte unter Windows: nur SYSTEM, Administratoren, Benutzer' -Skip:(-not (($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows)) {
        $d = Join-Path $TestDrive 'acl1'; New-Item -ItemType Directory -Path $d | Out-Null
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $r = Set-HMBackupFolderAcl -Path $d -UserSid $me -UserMode -ExtraGroup 'S-1-5-32-545'
        $r.Ok | Should -BeTrue
        $a = Get-Acl -LiteralPath $d
        $a.AreAccessRulesProtected | Should -BeTrue
        $sids = @($a.Access | ForEach-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value } | Select-Object -Unique)
        $sids | Should -Contain 'S-1-5-18'
        $sids | Should -Contain 'S-1-5-32-544'
        $sids | Should -Contain $me
        $sids | Should -Contain 'S-1-5-32-545'
        $r2 = Set-HMBackupFolderAcl -Path $d -UserSid $me -ExtraGroup 'GibtEsNicht\KeineGruppe4711'
        $r2.Ok | Should -BeTrue
        @($r2.Notes).Count | Should -Be 1
        $r2.Unchanged | Should -BeFalse
        # fortlaufendes Backup: gleiche Rechte -> nichts schreiben; Abweichung -> neu setzen
        $r3 = Set-HMBackupFolderAcl -Path $d -UserSid $me
        $r3.Ok | Should -BeTrue
        $r3.Unchanged | Should -BeTrue
        # weiteres Konto (z. B. Explorer-ACE eines Admins ohne Erhoehung) wird geduldet - kein Neusetzen ueber den Baum
        $null = & icacls.exe "$d" /grant '*S-1-5-32-545:(OI)(CI)RX' 2>&1
        (Set-HMBackupFolderAcl -Path $d -UserSid $me).Unchanged | Should -BeTrue
        # fremdes Verweigern dagegen nicht; beim Neusetzen werden auch die weiteren Konten entfernt
        $null = & icacls.exe "$d" /deny '*S-1-5-32-545:(OI)(CI)W' 2>&1
        (Set-HMBackupFolderAcl -Path $d -UserSid $me).Unchanged | Should -BeFalse
        $left = @((Get-Acl -LiteralPath $d).GetAccessRules($true, $false, [System.Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value })
        $left | Should -Not -Contain 'S-1-5-32-545'
        (Set-HMBackupFolderAcl -Path $d -UserSid $me).Unchanged | Should -BeTrue
        $null = & icacls.exe "$d" /inheritance:e 2>&1
        (Set-HMBackupFolderAcl -Path $d -UserSid $me).Unchanged | Should -BeFalse
        Test-HMFolderAclMatch $d @{ 'S-1-5-18' = 'F'; 'S-1-5-32-544' = 'F'; $me = 'F' } | Should -BeTrue
        Test-HMFolderAclMatch $d @{ 'S-1-5-18' = 'F'; 'S-1-5-32-544' = 'F'; $me = 'RX' } | Should -BeFalse
    }
}

Describe '2.1.12: Versionen (UTC), Schattenkopie-Speicher, Schreibtempo, Protokolle, Web-Apps' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        . (Join-Path $script:Root 'Functions\Migration-Quality.ps1')
        . (Join-Path $script:Root 'Functions\UI-Apps.ps1')
        . (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1')
        . (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1')
        . (Join-Path $script:Root 'Functions\UI-Settings.ps1')
    }
    It 'wbadmin-Versions-ID wird als UTC gelesen (Anzeige in Ortszeit)' {
        $d = ConvertFrom-HMSbVersionId '10/15/2026-06:12'
        $d.ToUniversalTime().ToString('yyyy-MM-dd HH:mm') | Should -Be '2026-10-15 06:12'
        $d.Kind | Should -Be 'Local'
    }
    It 'Schattenkopie-Speicher: unbegrenzt / Groesse mit Prozent' {
        Format-HMSbShadowStorage $null | Should -Be ''
        Format-HMSbShadowStorage ([pscustomobject]@{ MaxBytes = [long]-1; Percent = -1 }) | Should -Be 'unbegrenzt'
        Format-HMSbShadowStorage ([pscustomobject]@{ MaxBytes = [long]500GB; Percent = 10 }) | Should -Match '500 GB \(10 %\)'
    }
    It 'verworfene Versionen erkennen, sonst nichts melden' {
        Get-HMSbVersionLossNote 1 2 1 $null 'F' | Should -Be ''
        Get-HMSbVersionLossNote -1 1 1 $null 'F' | Should -Be ''
        Get-HMSbVersionLossNote 3 3 0 $null 'F' | Should -Be ''
        $n = Get-HMSbVersionLossNote 2 2 2 ([pscustomobject]@{ MaxBytes = [long]100GB; Percent = 2 }) 'F:'
        $n | Should -Match '^Windows hat 2 aeltere'
        $n | Should -Match '/for=F: /on=F: /maxsize=50% '
        $n | Should -Not -Match '%%'
    }
    It 'Speicher fuer Versionen: nur erhoehen, nie verkleinern' {
        $s = [pscustomobject]@{ MaxBytes = [long]838GB; UsedBytes = [long]100GB; Percent = 15; CapacityBytes = [long]5589GB }
        $p = Get-HMSbShadowResizePlan $s ([long]5589GB) 50
        $p.Ok | Should -BeTrue
        $p.NewBytes | Should -Be ([long][math]::Floor(5589GB * 0.5))
        $p.OldBytes | Should -Be ([long]838GB)
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 10).Ok | Should -BeFalse
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 10).Reason | Should -Match 'verkleinert nie'
        (Get-HMSbShadowResizePlan ([pscustomobject]@{ MaxBytes = [long]-1; UsedBytes = 0 }) ([long]5589GB) 50).Reason | Should -Match 'unbegrenzt'
        (Get-HMSbShadowResizePlan $null ([long]5589GB) 50).Ok | Should -BeFalse
        (Get-HMSbShadowResizePlan $s 0 50).Ok | Should -BeFalse
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 95).Ok | Should -BeFalse
        (Get-HMSbShadowResizePlan ([pscustomobject]@{ MaxBytes = [long]100GB; UsedBytes = [long]3000GB }) ([long]5589GB) 50).Ok | Should -BeFalse
        Set-HMSbShadowStorage 'ab' | Should -Match '^FEHLER: ungueltiger'
        if ($env:SystemDrive) { Set-HMSbShadowStorage "$env:SystemDrive" | Should -Match 'Systemlaufwerk' }
    }
    It 'Versionszahl: gestoertes get versions gilt als unbekannt, nicht als 0 (B42)' {
        Get-HMSbVersionCount $null | Should -Be -1
        Get-HMSbVersionCount ([pscustomobject]@{ Versions = @(); ExitCode = -1; Text = 'Fehler: Der Vorgang ist ausgelastet' }) | Should -Be -1
        Get-HMSbVersionCount ([pscustomobject]@{ Versions = @(); ExitCode = 0; Text = '' }) | Should -Be 0
        Get-HMSbVersionCount ([pscustomobject]@{ Versions = @(1, 2); ExitCode = 5; Text = '' }) | Should -Be 2
        Get-HMSbVersionCount ([pscustomobject]@{ Versions = @(); ExitCode = 1; Text = 'There are no backups available at the specified location.' }) | Should -Be 0
        Get-HMSbVersionLossNote 5 (Get-HMSbVersionCount ([pscustomobject]@{ Versions = @(); ExitCode = -1; Text = 'x' })) 1 $null 'F' | Should -Be ''
    }
    It 'Speicher auf einem anderen Laufwerk: kein Plan, Anzeige sagt es (B43)' {
        $s = [pscustomobject]@{ MaxBytes = [long]100GB; UsedBytes = [long]10GB; Percent = -1; CapacityBytes = [long]5589GB; DiffSame = $false }
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 50).Ok | Should -BeFalse
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 50).Reason | Should -Match 'anderen Laufwerk'
        Format-HMSbShadowStorage $s | Should -Be 'auf einem anderen Laufwerk'
        $s.DiffSame = $true
        (Get-HMSbShadowResizePlan $s ([long]5589GB) 50).Ok | Should -BeTrue
    }
    It 'Schreibtempo in MB/s' {
        Get-HMSbRateMBs 60 10 | Should -Be 102.4
        Get-HMSbRateMBs 0 10 | Should -Be 0
        Get-HMSbRateMBs 5 0.5 | Should -Be 0
    }
    It 'langsame Platte: nur bei deutlich unter frueheren Laeufen desselben Profils' {
        $h = @(
            [pscustomobject]@{ Profile = 'P'; Status = 'OK'; Minutes = 60; MBs = 100 },
            [pscustomobject]@{ Profile = 'P'; Status = 'OK'; Minutes = 60; SizeGB = 351.6 },
            [pscustomobject]@{ Profile = 'P'; Status = 'Warning'; Minutes = 30; MBs = 90 },
            [pscustomobject]@{ Profile = 'P'; Status = 'Error'; Minutes = 60; MBs = 5 },
            [pscustomobject]@{ Profile = 'Q'; Status = 'OK'; Minutes = 60; MBs = 5 })
        Get-HMSbSlowDiskNote $h 'P' 'D-2' 30 | Should -Match 'Platte D-2 .*ca\. 30 MB/s.*USB 2\.0'
        Get-HMSbSlowDiskNote $h 'P' 'D-2' 60 | Should -Be ''
        Get-HMSbSlowDiskNote @($h[0], $h[1]) 'P' 'D-2' 10 | Should -Be ''
        Get-HMSbSlowDiskNote $h 'Q' 'D-2' 1 | Should -Be ''
    }
    It 'Protokollzeilen zerlegen (Datum+Zeit, nur Zeit, Folgezeilen)' {
        $r = @(ConvertFrom-HMSbLogLines @('2026-10-15 08:11:08 [INFO] Start', '08:12:00 [ERROR] kaputt', '   Fortsetzung', '', '2026-10-15 08:13:00 [SUCCESS] fertig', '2026-10-15 08:14:00 [WARNING] w', '2026-10-15 08:15:00 [HEADER] Teil'))
        @($r).Count | Should -Be 6
        $r[0][1] | Should -Be 'Info'; $r[0][2] | Should -Be 'Start'
        $r[1][0] | Should -Be '08:12:00'; $r[1][1] | Should -Be 'Fehler'
        $r[2][0] | Should -Be ''; $r[2][2] | Should -Be '   Fortsetzung'
        $r[3][1] | Should -Be 'OK'; $r[4][1] | Should -Be 'Warnung'; $r[5][1] | Should -Be 'Abschnitt'
        @(ConvertFrom-HMSbLogLines @()).Count | Should -Be 0; @(ConvertFrom-HMSbLogLines @('08:00:00 [INFO] x')).Count | Should -Be 1
    }
    It 'Protokolle finden: Art und Profil, neueste zuerst, passender Lauf zum Verlauf' {
        $d = Join-Path $TestDrive 'SbLogs'; $sub = Join-Path $d '2026-10-15_0811_GYM-Leoben'
        New-Item -ItemType Directory -Path $sub -Force | Out-Null
        Set-Content (Join-Path $d 'Aufgabe_2026-10-14_0300_GYM-Leoben.log') 'a'
        Set-Content (Join-Path $d 'Export_2026-10-13_0300_EUGym.log') 'b'
        Set-Content (Join-Path $sub 'wbadmin-VMs.log') 'c'
        (Get-Item (Join-Path $d 'Export_2026-10-13_0300_EUGym.log')).LastWriteTime = (Get-Date).AddDays(-3)
        (Get-Item (Join-Path $d 'Aufgabe_2026-10-14_0300_GYM-Leoben.log')).LastWriteTime = (Get-Date).AddDays(-2)
        $f = @(Get-HMSbLogFiles $d)
        $f.Count | Should -Be 3
        $f[0].Kind | Should -Be 'wbadmin-Ausgabe'; $f[0].Profile | Should -Be 'GYM-Leoben'
        $f[1].Kind | Should -Be 'Zeitplan/Hintergrund (SYSTEM)'; $f[1].Profile | Should -Be 'GYM-Leoben'
        $f[2].Kind | Should -Be 'VM-Export'; $f[2].Profile | Should -Be 'EUGym'
        @(Get-HMSbLogFiles (Join-Path $TestDrive 'gibtsnicht')).Count | Should -Be 0
        (Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:01'; Profile = 'GYM-Leoben' }) $f).Name | Should -Be 'Aufgabe_2026-10-14_0300_GYM-Leoben.log'
        # verzoegerter Start (Aufgabe wartet): das zuletzt vorher gestartete Protokoll, nicht spaeter als 2 min nach dem Lauf (B44)
        (Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:45'; Profile = 'GYM-Leoben' }) $f).Name | Should -Be 'Aufgabe_2026-10-14_0300_GYM-Leoben.log'
        Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 02:50'; Profile = 'GYM-Leoben' }) $f | Should -BeNullOrEmpty
        Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 16:00'; Profile = 'GYM-Leoben' }) $f | Should -BeNullOrEmpty
        $f2 = @($f) + [pscustomobject]@{ Name = 'Aufgabe_2026-10-14_0320_GYM-Leoben.log'; Kind = 'x'; Profile = 'GYM-Leoben'; Path = 'x' }
        (Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:21'; Profile = 'GYM-Leoben' }) $f2).Name | Should -Be 'Aufgabe_2026-10-14_0320_GYM-Leoben.log'
        (Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:21'; Profile = 'GYM-Leoben'; TaskLog = 'Aufgabe_2026-10-14_0300_GYM-Leoben.log' }) $f2).Name | Should -Be 'Aufgabe_2026-10-14_0300_GYM-Leoben.log'
        # B49: Eintrag ab 2.1.12 mit leerem TaskLog = in HUMig gestartet - kein Raten ueber die Zeit
        Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:21'; Profile = 'GYM-Leoben'; TaskLog = '' }) $f2 | Should -BeNullOrEmpty
        Find-HMSbRunLog ([pscustomobject]@{ Date = '2026-10-14 03:00'; Profile = 'EUGym' }) $f | Should -BeNullOrEmpty
    }
    It 'Fehlende Programme: Web-Apps getrennt, Add-ins installierter Programme ausgeblendet' {
        $src = @([pscustomobject]@{ Name = 'Outlook (PWA)'; Version = '1.0'; Scope = 'WebApp' }, [pscustomobject]@{ Name = 'LogiOptionsPlusExcelAddin'; Version = '1' }, [pscustomobject]@{ Name = 'Fremdes Word Add-in'; Version = '1' })
        $p = Get-HMMissingAppPlan -Src $src -Have @('Logi Options+') -Packages @() -Catalog @()
        $p.WebApps | Should -Be 1
        @($p.Rows | Where-Object { $_[1] -eq 'Outlook (PWA)' -and $_[4] -eq 'Browser-Web-App' }).Count | Should -Be 1
        @($p.Rows | Where-Object { $_[1] -eq 'LogiOptionsPlusExcelAddin' }).Count | Should -Be 0
        @($p.Rows | Where-Object { $_[1] -eq 'Fremdes Word Add-in' }).Count | Should -Be 1
        $q = Get-HMMissingAppPlan -Src $src -Have @() -Packages @() -Catalog @() -OnlyApps @() -Restrict
        @($q.Rows).Count | Should -Be 0
    }
    It 'Netzwerkpfad mit Praefix fuer lange Pfade, Freigabe-Wurzel' {
        Test-HMNetworkPath '\\?\UNC\srv\share\x' | Should -BeTrue
        Test-HMNetworkPath '\\srv\share' | Should -BeTrue
        Test-HMNetworkPath 'relativ\pfad' | Should -BeFalse
        Test-HMNetworkPath '\\?\Volume{0f1e2d3c-1111-2222-3333-444455556666}\x' | Should -BeFalse
        Get-HMShareRoot '\\srv\share\a\b' | Should -Be '\\srv\share'
        Get-HMShareRoot '\\srv' | Should -Be ''
        Get-HMShareRoot 'D:\Backup' | Should -Be ''
    }
}
Describe '2.1.13: laufende Programme bei App-Updates, WinGet-Codes, Fernsitzung' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1')
        $script:FnFrom = {
            param([string]$File, [string[]]$Names)
            $tk = $null; $er = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $File), [ref]$tk, [ref]$er)
            foreach ($n in $Names) {
                $f = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
                if ($f) { $f.Extent.Text }
            }
        }
    }
    It 'WinGet-Codes: 010C erklaert (Programm lief), weitere Codes auf Deutsch' {
        (Format-HMAuCliResult ([int64]0x8A15010C) '').Text | Should -Match 'abgebrochen.*lief das Programm noch.*0x8A15010C'
        (Format-HMAuCliResult ([int64]0x8A15010E) '').Text | Should -Match 'hoehere Version'
        (Format-HMAuCliResult ([int64]0x8A150105) '').Text | Should -Match 'voll'
        (Format-HMAuCliResult ([int64]0x8A150107) '').Text | Should -Match 'Internet'
    }
    It 'englische Modul-Meldungen verstaendlich, unbekannte unveraendert' {
        Format-HMAuExceptionText 'No packages matched the given input criteria.' | Should -Match 'kein installiertes Paket gefunden.*neu installieren'
        Format-HMAuExceptionText 'An error occurred while connecting to the catalog.' | Should -Match '^Quelle nicht erreichbar'
        Format-HMAuExceptionText 'Irgendwas anderes' | Should -Be 'Irgendwas anderes'
    }
    It 'Ziel-PC: Pruefung laufender Programme, Beenden und Neustart vorhanden; Fernsitzung mit Bypass nur fuer die Sitzung' {
        $txt = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $tk = $null; $er = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tk, [ref]$er)
        @($er).Count | Should -Be 0
        foreach ($n in @('Get-TRunning', 'Stop-TRunning', 'Restart-TStopped')) { $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true) | Should -Not -BeNullOrEmpty }
        $txt | Should -Match "'Running' \{"
        $txt | Should -Match 'if \(\$PSSenderInfo\) \{ try \{ Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass'
        $txt | Should -Match 'Proc\)" -eq ''Stop'''
    }
    It 'Programmordner: nie Windows-Ordner, Sammel-, Profil- und AppData-Wurzeln; Namen ohne Platzhalter (B50/B51)' {
        $old = @{}; foreach ($v in 'SystemRoot', 'windir', 'ProgramFiles', 'ProgramData', 'SystemDrive', 'CommonProgramFiles', 'PUBLIC') { $old[$v] = [Environment]::GetEnvironmentVariable($v) }
        try {
            $env:SystemRoot = 'C:\Windows'; $env:ProgramFiles = 'C:\Program Files'; $env:ProgramData = 'C:\ProgramData'; $env:SystemDrive = 'C:'; $env:CommonProgramFiles = 'C:\Program Files\Common Files'; $env:PUBLIC = 'C:\Users\Public'
            foreach ($bad in @('C:\Windows', 'C:\Windows\System32', 'c:\windows\system32\', 'C:\Program Files', 'C:\Program Files\Common Files', 'C:\ProgramData', 'C:\', 'C:\Users', 'C:\Users\birgit', 'C:\Users\birgit\AppData', 'C:\Users\birgit\AppData\Local', 'C:\Users\birgit\AppData\Roaming', 'C:\Users\birgit\AppData\Local\Programs', 'C:\Users\birgit\Downloads', 'C:\Users\birgit\Downloads\SetupRest', 'C:\Users\birgit\Desktop', 'C:\Users\birgit\Documents\Tool', 'C:\Users\birgit\OneDrive - Schule\Apps', 'C:\Program Files\WindowsApps', 'C:\Program Files\WindowsApps\Microsoft.DesktopAppInstaller_1.0_x64__8wekyb3d8bbwe', 'C:\Users\birgit\AppData\Local\Microsoft\WindowsApps', 'relativ', '')) {
                Test-HMAuAppDir $bad | Should -BeFalse -Because $bad
            }
            foreach ($ok in @('C:\Program Files\Greenshot', 'C:\Users\birgit\AppData\Local\Programs\Microsoft VS Code', 'D:\Tools\App', 'C:\Program Files\Common Files\Vendor')) { Test-HMAuAppDir $ok | Should -BeTrue -Because $ok }
            Test-HMAuWinPath 'C:\Windows\System32\svchost.exe' | Should -BeTrue
            Test-HMAuWinPath 'C:\Program Files\Greenshot\Greenshot.exe' | Should -BeFalse
            # B55: ohne SystemRoot greift windir
            $env:SystemRoot = ''; $env:windir = 'C:\Windows'
            Test-HMAuWinPath 'C:\Windows\System32\svchost.exe' | Should -BeTrue
            Test-HMAuAppDir 'C:\Windows\System32' | Should -BeFalse
        } finally { foreach ($v in $old.Keys) { [Environment]::SetEnvironmentVariable($v, $old[$v]) } }
        $tx = (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw) + (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Auto.ps1') -Raw) + (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1') -Raw)
        $tx | Should -Not -Match '-like "\$n \*"'
        ([regex]::Matches($tx, 'StartsWith\("\$n ", \[StringComparison\]::OrdinalIgnoreCase\)')).Count | Should -Be 3
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw) | Should -Match 'Where-Object \{ \$_ -and -not \(Test-TWinPath'
    }
    It 'Stop-TRunning: Protokollzeilen verfaelschen das Ergebnis nicht (Befund v2.1.13: "liess sich nicht beenden" trotz Erfolg)' {
        . ([scriptblock]::Create((@(& $script:FnFrom 'Functions\AppUpdates-Target.ps1' @('Stop-TRunning')) -join "`n")))
        function script:Out-L([string]$t) { [pscustomobject]@{ HMAu = 'L'; PC = 'T'; V = $t } }
        function script:Test-TWinPath([string]$p) { return $false }
        do { $fakePid = Get-Random -Minimum 400000 -Maximum 999999 } while (Get-Process -Id $fakePid -ErrorAction SilentlyContinue)
        $run = [pscustomobject]@{ Name = 'X'; Id = 'Pkg.X'; Procs = @([pscustomobject]@{ Name = 'fake'; Id = $fakePid; SessionId = 2; Kind = 'App'; Path = 'C:\x\y.exe'; Owner = 'A\b'; OwnerSid = 'S-1-5-21-1'; Services = @() }) }
        $out = @(Stop-TRunning $run @{ Services = @(); Apps = @() })
        # alles, was die Funktion ausgibt, sind Protokollzeilen - das Ergebnis steht in $script:TLeft
        @($out | Where-Object { -not $_.PSObject.Properties['HMAu'] }).Count | Should -Be 0
        @($script:TLeft).Count | Should -Be 0
        $tx = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $tx | Should -Not -Match '\$left = @\(Stop-TRunning'
        $tx | Should -Match 'Stop-TRunning \$rn \$rs'
        $tx | Should -Match '@\(\$script:TLeft\)\.Count'
    }
    It 'Zeitplan-Skript: Codes und Pruefung laufender Programme' {
        . ([scriptblock]::Create((@(& $script:FnFrom 'Functions\AppUpdates-Auto.ps1' @('Format-ACode', 'Get-ARunningText')) -join "`n")))
        (Format-ACode ([int64]0x8A15010C)).Text | Should -Match 'abgebrochen'
        (Format-ACode 0).Ok | Should -BeTrue
        Get-ARunningText '' | Should -Be ''
        Get-ARunningText 'Programm das es sicher nicht gibt 4711' | Should -Be ''
    }
}
Describe '2.1.14: Hotfix Beenden/Neustart, Store-Apps (B57), Neustart-Liste (B58)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1')
        $script:FnFrom14 = {
            param([string]$File, [string[]]$Names)
            $tk = $null; $er = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $File), [ref]$tk, [ref]$er)
            foreach ($n in $Names) {
                $f = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
                if ($f) { $f.Extent.Text }
            }
        }
    }
    It '.NET-Runtime wird dem Registry-Eintrag "Microsoft Windows Desktop Runtime" zugeordnet (B57)' {
        . ([scriptblock]::Create((@(& $script:FnFrom14 'Functions\AppUpdates-Worker.ps1' @('ConvertTo-WKey', 'Get-WScopeInfo', 'Get-WScope')) -join "`n")))
        $map = @{ Machine = @('Microsoft Windows Desktop Runtime - 8.0.16 (x64)'); User = @() }
        Get-WScope $map 'Microsoft .NET Windows Desktop Runtime 8.0' | Should -Be 'Machine'
        Get-WScope $map 'Windows Terminal' | Should -Be 'Machine'   # unbekannt: zuerst fuer alle Benutzer (ab 2.1.15)
        (ConvertTo-WKey 'ASP.NET Core Runtime') | Should -Match 'asp'
    }
    It 'B58: Neustart-Liste wird nicht mehr ueberschrieben; App Installer wird ausgelassen; SYSTEM-Wiederholung vorhanden' {
        $tx = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $tx | Should -Not -Match '\$rs = Get-TUserSid'
        $tx | Should -Match '\$rsid = Get-TUserSid'
        $tx | Should -Match "-ieq 'Microsoft.AppInstaller'"
        $tx | Should -Match ([regex]::Escape("-eq 'InternalError' -and"))
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Auto.ps1') -Raw) | Should -Match "Microsoft.AppInstaller"
    }
    It 'interner WinGet-Fehler nennt Store-Apps und den SYSTEM-Versuch' {
        Format-HMAuResult 'InternalError' 0 0 $false | Should -Match 'Store-App.*SYSTEM'
    }
}
Describe '2.1.15: Live-Ergebnisse, Lebenszeichen, Bereich unbekannter Pakete' {
    BeforeAll {
        $script:FnFrom15 = {
            param([string]$File, [string[]]$Names)
            $tk = $null; $er = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root $File), [ref]$tk, [ref]$er)
            foreach ($n in $Names) { $f = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true); if ($f) { $f.Extent.Text } }
        }
    }
    It 'unbekannte Pakete zuerst fuer alle Benutzer, Eintraege unter HKCU bleiben Benutzer' {
        . ([scriptblock]::Create((@(& $script:FnFrom15 'Functions\AppUpdates-Worker.ps1' @('ConvertTo-WKey', 'Get-WScopeInfo', 'Get-WScope')) -join "`n")))
        $map = @{ Machine = @('Microsoft Visual C++ 2015-2022 Redistributable (x64) - 14.44.35211'); User = @('Mozilla Firefox (x64 de)') }
        Get-WScope $map 'Microsoft Visual C++ v14 Redistributable (x64)' | Should -Be 'Machine'
        Get-WScope $map 'Mozilla Firefox (x64 de)' | Should -Be 'User'
        Get-WScope $map 'Windows Terminal' | Should -Be 'Machine'
        Get-WScope $map '' | Should -Be 'User'
    }
    It 'Engine haelt Live-Ergebnisse fest; Ziel-PC sendet Lebenszeichen und wiederholt SYSTEM-Umzuege nicht (B60)' {
        $e = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Engine.ps1') -Raw
        $e | Should -Match 'Live = @\{\}'
        $e | Should -Match '\$st\.Live\["\$pc\|\$\(\$p\[1\]\)"\] = @\{ Status = '
        $e | Should -Match '-not \$x -and \$st\.Live\.ContainsKey'
        $e | Should -Match '\$st\.Live\.Remove\('   # B65: zweiter Start verwirft das alte Live-Ergebnis
        $e | Should -Match 'Verbindung endete ohne Ergebnis \(Zustand'
        $t = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw
        $t | Should -Match 'Out-L "#WAIT\|'
        $t | Should -Match '\$fromSys -notcontains'
        $t | Should -Match "Store-App: fuer alle Benutzer nicht gefunden"
        $a = Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Auto.ps1') -Raw
        foreach ($c in @('0x8A15005C', '0x8A15005B', '0x8A15005E')) { $a | Should -Match ([regex]::Escape("'$c'")) }   # B66
    }
}

Describe '2.1.16: Online-Check uebernehmen' {
    It 'Set-HMMultiSelection vorhanden, Online-Check bietet Uebernahme an' {
        $m = Get-Content (Join-Path $script:Root 'Functions\Tools-Multi.ps1') -Raw
        $m | Should -Match 'function Set-HMMultiSelection\('
        $m | Should -Match ([regex]::Escape("Text = 'Online uebernehmen'; Color = '#FF89B4FA'; NoSelection = `$true"))
        $m | Should -Match "Text = 'Markierte uebernehmen'"
        $m | Should -Match '-ActionContext \$rows\.ToArray\(\)'
        $m | Should -Match '\$script:MultiHosts = \$names'   # geschlossener Dialog oeffnet mit dieser Auswahl
        foreach ($f in @('Functions\AppUpdates-Engine.ps1', 'Functions\AppUpdates-Auto.ps1')) { $c = Get-Content (Join-Path $script:Root $f) -Raw; foreach ($k in @('0x8A150030', '0x8A150049')) { $c | Should -Match ([regex]::Escape("'$k'")) } }
        (Get-Content (Join-Path $script:Root 'Functions\AppUpdates-Target.ps1') -Raw) | Should -Match 'schon beendet \(mit dem Dienst\)'
    }
}

Describe '2.1.18: Meldungen im HUMig-Design, Wartefenster Server-Backup' {
    It 'keine Windows-MessageBox mehr nach dem Start (nur Rueckfall in Show-HMDialogBox und Startphase in HUMig.ps1)' {
        $c = Get-Content (Join-Path $script:Root 'Functions\UI-Common.ps1') -Raw
        $c | Should -Match 'function Show-HMDialogBox'
        $c | Should -Match 'function Show-HMWaitBox'
        $c | Should -Match 'function Update-HMWaitBox'
        foreach ($f in @(Get-ChildItem (Join-Path $script:Root 'Functions') -Filter '*.ps1')) {
            $n = ([regex]::Matches((Get-Content $f.FullName -Raw), '\[System\.Windows\.MessageBox\]::Show\(')).Count
            $max = $(if ($f.Name -eq 'UI-Common.ps1') { 4 } else { 0 })
            $n | Should -BeLessOrEqual $max -Because "$($f.Name) soll Show-HMDialogBox verwenden"
        }
        # HUMig.ps1: nur vor dem Laden der Funktionsdateien (Zeile 558) und beim XAML-Fehler
        $lines = Get-Content (Join-Path $script:Root 'HUMig.ps1')
        $late = @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -ge 720 -and $lines[$i] -match '\[System\.Windows\.MessageBox\]::Show\(') { $i + 1 } })
        $late | Should -BeNullOrEmpty
    }
    It 'Show-HMDialogBox liefert Texte wie MessageBoxResult und kennt alle Modi' {
        $c = Get-Content (Join-Path $script:Root 'Functions\UI-Common.ps1') -Raw
        foreach ($m in @("'YesNo'", "'YesNoCancel'", "'OKCancel'")) { $c | Should -Match ([regex]::Escape($m)) }
        $c | Should -Match "if \(-not \`$o\) \{ return \(& \`$fallback\) \}"
        $c | Should -Match "\`$cancelKey = "
    }
    It 'Server-Backup im Hintergrund: Wartefenster wird gesetzt und auf Ergebnis gestellt' {
        $c = Get-Content (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1') -Raw
        $c | Should -Match "Show-HMWaitBox 'Server-Backup im Hintergrund'"
        ([regex]::Matches($c, 'Update-HMWaitBox \$s\.Box')).Count | Should -BeGreaterOrEqual 5
        $c | Should -Match 'du kannst dich jetzt abmelden'
    }
}

Describe '2.1.19: Restore - Ziele der Zusaetzlichen Ordner' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        if (-not (Get-Command Write-HMLog -ErrorAction SilentlyContinue)) { function global:Write-HMLog($Job, $Msg, $Lvl) { } }
        $script:XB = Join-Path $TestDrive 'XB'
        $xd = Join-Path $script:XB 'ExtraFolders'
        foreach ($n in 1, 2, 3) { New-Item -ItemType Directory -Path (Join-Path $xd "FOLDER$n") -Force | Out-Null }
        ConvertTo-Json -InputObject @(@{ Index = 1; Path = 'D:\Projekte' }, @{ Index = 2; Path = 'D:\Alt' }, @{ Index = 3; Path = 'E:\Fotos\' }) | Set-Content -LiteralPath (Join-Path $xd 'folders.json') -Encoding UTF8
    }
    It 'liest die Ordnerliste des Backups (gemeinsam fuer Engine und Oberflaeche)' {
        $e = @(Get-HMExtraFolderEntries $script:XB $false)
        $e.Count | Should -Be 3
        $e[0].Path | Should -Be 'D:\Projekte'
        $e[0].Key | Should -Be 'FOLDER1'
        @(Get-HMExtraFolderEntries (Join-Path $TestDrive 'gibtsnicht') $false).Count | Should -Be 0
    }
    It 'Schluessel ignoriert Gross-/Kleinschreibung und abschliessenden Backslash' {
        ConvertTo-HMExtraKey 'e:\fotos\' | Should -Be (ConvertTo-HMExtraKey 'E:\Fotos')
    }
    It 'prueft eingegebene Ziele' {
        Test-HMExtraTargetPath 'E:\Daten\Projekte' | Should -BeNullOrEmpty
        Test-HMExtraTargetPath 'Daten\Projekte' | Should -Not -BeNullOrEmpty
        Test-HMExtraTargetPath '\\server\freigabe' | Should -Not -BeNullOrEmpty
        Test-HMExtraTargetPath 'E:\' | Should -Not -BeNullOrEmpty
        Test-HMExtraTargetPath 'E:\a\..\Windows' | Should -Not -BeNullOrEmpty
        Test-HMExtraTargetPath 'E:\a*b' | Should -Not -BeNullOrEmpty
    }
    It 'Restore: neues Ziel wird verwendet, abgewaehlter Ordner ausgelassen, Rest wie gesichert' {
        Mock Get-HMRestoreSource { Join-Path $script:XB 'ExtraFolders' }
        Mock Get-HMSyncRoots { @() }
        Mock Get-HMProtectedTargetRoot { $null }
        $script:XDest = New-Object System.Collections.Generic.List[string]
        Mock Restore-HMFolderItem { $script:XDest.Add("$DestOverride"); [pscustomobject]@{ Name = 'x'; Status = 'OK'; Msg = 'kopiert' } }
        $ctx = @{ Backup = [pscustomobject]@{ Path = $script:XB; Legacy = $false; ProfilePath = 'C:\Users\max' }; ProfilePath = 'C:\Users\max'; UserSid = 'S-1-5-21-1'; IsRemote = $false; ToolRoot = ''
            ExtraTargets = @{ (ConvertTo-HMExtraKey 'D:\Projekte') = 'E:\Daten\Projekte'; (ConvertTo-HMExtraKey 'D:\Alt') = '' } }
        $r = Restore-HMBuiltin $ctx $null ([pscustomobject]@{ Id = 'ExtraFolders' }) ([pscustomobject]@{ Handler = 'ExtraFolders' }) @{}
        @($script:XDest) | Should -Be @('E:\Daten\Projekte', 'E:\Fotos')
        $r.Status | Should -Be 'OK'
        $r.Msg | Should -Match '1 ausgelassen'
        $r.Msg | Should -Match ([regex]::Escape('D:\Projekte -> neues Ziel E:\Daten\Projekte'))
        $r.Msg | Should -Match ([regex]::Escape('D:\Alt - ausgelassen'))
    }
    It 'Restore: ungueltiges Ziel aus dem Kontext wird nicht verwendet (Warnung, Daten bleiben im Backup)' {
        Mock Get-HMRestoreSource { Join-Path $script:XB 'ExtraFolders' }
        Mock Get-HMSyncRoots { @() }
        Mock Get-HMProtectedTargetRoot { $null }
        $script:XDest = New-Object System.Collections.Generic.List[string]
        Mock Restore-HMFolderItem { $script:XDest.Add("$DestOverride"); [pscustomobject]@{ Name = 'x'; Status = 'OK'; Msg = 'kopiert' } }
        $ctx = @{ Backup = [pscustomobject]@{ Path = $script:XB; Legacy = $false; ProfilePath = '' }; ProfilePath = ''; IsRemote = $false; ToolRoot = ''
            ExtraTargets = @{ (ConvertTo-HMExtraKey 'D:\Projekte') = 'relativ\pfad' } }
        $r = Restore-HMBuiltin $ctx $null ([pscustomobject]@{ Id = 'ExtraFolders' }) ([pscustomobject]@{ Handler = 'ExtraFolders' }) @{}
        @($script:XDest) | Should -Not -Contain 'relativ\pfad'
        $r.Status | Should -Be 'Warning'
    }
    It 'Restore: alle abgewaehlt = uebersprungen' {
        Mock Get-HMRestoreSource { Join-Path $script:XB 'ExtraFolders' }
        Mock Get-HMSyncRoots { @() }
        Mock Restore-HMFolderItem { throw 'darf nicht kopieren' }
        $all = @{}; foreach ($p in 'D:\Projekte', 'D:\Alt', 'E:\Fotos') { $all[(ConvertTo-HMExtraKey $p)] = '' }
        $ctx = @{ Backup = [pscustomobject]@{ Path = $script:XB; Legacy = $false; ProfilePath = '' }; ProfilePath = ''; IsRemote = $false; ToolRoot = ''; ExtraTargets = $all }
        (Restore-HMBuiltin $ctx $null ([pscustomobject]@{ Id = 'ExtraFolders' }) ([pscustomobject]@{ Handler = 'ExtraFolders' }) @{}).Status | Should -Be 'Skip'
    }
    It 'Oberflaeche: Knopf, Dialog und Uebergabe an den Restore vorhanden' {
        $q = Get-Content (Join-Path $script:Root 'Functions\UI-Quality.ps1') -Raw
        $q | Should -Match 'function Show-HMExtraTargetsDialog'
        $q | Should -Match '\$ctx\.ExtraTargets = Get-HMExtraTargetsFor \$b'
        $x = Get-Content (Join-Path $script:Root 'XAML\MainWindow.xaml') -Raw
        $x | Should -Match 'x:Name="btnExtraTargets"'
        $h = Get-Content (Join-Path $script:Root 'HUMig.ps1') -Raw
        $h | Should -Match "'btnExtraTargets', 'lblExtraTargets'"
        $h | Should -Match 'btnExtraTargets\.Add_Click'
    }
}

Describe '2.1.19: Server-Backup - Ergebnis je VM, Fehlerprotokoll, geschriebene Menge' {
    It 'erkennt gesicherte und fehlgeschlagene VMs aus der wbadmin-Zusammenfassung (Praxis R770)' {
        $lines = @('Die Dateien fuer "VM-iPData (Online)" werden kopiert... 9% abgeschlossen.', '"VM-iPData (Online)" wurde erfolgreich gesichert.',
            '"VM-iPLFS (Online)" wurde erfolgreich gesichert.', 'Fehler beim Sichern von "VM-iPWeb (Online)".', 'Fehler beim Sichern von "VM-Uniflow (Online)".',
            'Die Anwendungssicherung wurde mit Fehlern abgeschlossen.')
        $r = Get-HMSbVmResults $lines @('VM-iPData', 'VM-iPLFS', 'VM-iPWeb', 'VM-Uniflow', 'VM-Fehlt')
        @($r.Ok) | Should -Be @('VM-iPData', 'VM-iPLFS')
        @($r.Failed) | Should -Be @('VM-iPWeb', 'VM-Uniflow')
        @($r.Unknown) | Should -Be @('VM-Fehlt')
    }
    It 'Offline gesicherte VM zaehlt als gesichert, Name ohne Gross-/Kleinschreibung' {
        $r = Get-HMSbVmResults @('"vm-a (Offline)" wurde erfolgreich gesichert.') @('VM-A')
        @($r.Ok) | Should -Be @('VM-A')
    }
    It 'liest Gruende aus dem Fehlerprotokoll (nur *Error*-Dateien, ohne Dubletten, gekuerzt)' {
        $d = Join-Path $TestDrive 'wsb'; New-Item -ItemType Directory -Path $d -Force | Out-Null
        $ef = Join-Path $d 'Backup_Error-30-10-2026_07-28-50.log'; $of = Join-Path $d 'Backup-30-10-2026_07-28-50.log'
        # echtes Fehlerprotokoll (R770, 01.11.2026)
        Set-Content -LiteralPath $ef -Encoding Unicode -Value @(
            'Fehler beim Sichern von "D:\ipack\VM-iPWeb\Virtual Hard Disks\iPWebD.vhdx" waehrend des Lesevorgangs: [0x80070015] Das Geraet ist nicht bereit.',
            'Fehler beim Sichern von "D:\ipack\" waehrend der Aufzaehlung: [0x800701b1] Ein nicht vorhandenes Geraet wurde angegeben.',
            'Anwendungssicherung', 'Writer-ID: "{66841CD4-6DED-4F4B-8F17-FD23F8DDC3DE}"', '   Komponente: "3FCCC56A-3C6E-4798-84C1-1BD5FBD92499"',
            '   Beschreibung     : Online\VM-iPWeb', '   Logischer Pfad: ""', '   Fehler           : 8078010E', '   Fehlermeldung   : Fehler beim Kopieren der Dateien.',
            '   Detaillierter Fehler  : 80070015', '   Detaillierte Fehlermeldung : (null)', '*-----------------------------*', ('Fehler ' + ('x' * 400)))
        Set-Content -LiteralPath $of -Value 'Fehler: das ist kein Fehlerprotokoll' -Encoding Unicode
        $w = @(Get-HMSbErrorLogReasons @($ef, $of))
        $w.Count | Should -Be 5
        $w[0] | Should -Match '0x80070015'
        $w[2] | Should -Be 'VM Online\VM-iPWeb'
        $w[3] | Should -Be '  -> Fehler beim Kopieren der Dateien.'
        ($w -join ' ') | Should -Not -Match 'Writer-ID|Komponente|null|8078010E'
        $w[4].Length | Should -BeLessOrEqual 304
    }
    It 'Meldung nennt nicht gesicherte VMs; Verlauf zaehlt nur gesicherte' {
        $c = Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') -Raw
        $c | Should -Match 'NICHT gesichert: VMs:'
        $c | Should -Match 'VMs = \(\$vmsSaved -join'
        $c | Should -Match "VmsFailed = ''"
        $c | Should -Match 'Virtuelle Computer NICHT gesichert'
        $c | Should -Match '\$written \+= '
    }
}

Describe '2.1.19: Server-Backup - Sperrzeit, andere Sicherungen, fremde Schattenkopien' {
    It 'liest Sperrzeiten (Wochentag, taeglich, mehrere, Fehler)' {
        $r = ConvertFrom-HMSbBlockText 'Sa 23:45 - So 18:00 iPACK-Sicherung; taeglich 22:00 - 06:00'
        $r.Error | Should -BeNullOrEmpty
        @($r.Windows).Count | Should -Be 2
        $r.Windows[0].FromDay | Should -Be 6
        $r.Windows[0].ToDay | Should -Be 0
        $r.Windows[0].Note | Should -Be 'iPACK-Sicherung'
        $r.Windows[1].FromDay | Should -Be -1
        (ConvertFrom-HMSbBlockText 'Samstag abends').Error | Should -Not -BeNullOrEmpty
        (ConvertFrom-HMSbBlockText 'Sa 25:00 - So 01:00').Error | Should -Not -BeNullOrEmpty
        @((ConvertFrom-HMSbBlockText '').Windows).Count | Should -Be 0
        Format-HMSbBlockWindow $r.Windows[0] | Should -Be 'Sa 23:45 - So 18:00 (iPACK-Sicherung)'
    }
    It 'erkennt Ueberschneidung mit der Sperrzeit (Praxisfall R770: Fr 30.10. 08:26 + 44 h)' {
        $w = (ConvertFrom-HMSbBlockText 'Sa 23:45 - So 18:00').Windows
        $start = [datetime]'2026-10-30T08:26:00'   # Freitag
        Get-HMSbBlockOverlap $w $start $start.AddHours(24) | Should -BeNullOrEmpty
        $ov = Get-HMSbBlockOverlap $w $start $start.AddMinutes(2638)
        $ov.From | Should -Be ([datetime]'2026-10-31T23:45:00')
        $ov.To | Should -Be ([datetime]'2026-11-01T18:00:00')
        # Start mitten in der Sperrzeit
        (Get-HMSbBlockOverlap $w ([datetime]'2026-11-01T02:00:00') ([datetime]'2026-11-01T03:00:00')).From | Should -Be ([datetime]'2026-10-31T23:45:00')
        # taeglich ueber Mitternacht
        $d = (ConvertFrom-HMSbBlockText 'taeglich 22:00 - 06:00').Windows
        (Get-HMSbBlockOverlap $d ([datetime]'2026-11-03T05:00:00') ([datetime]'2026-11-03T05:30:00')).From | Should -Be ([datetime]'2026-11-02T22:00:00')
        Get-HMSbBlockOverlap $d ([datetime]'2026-11-03T07:00:00') ([datetime]'2026-11-03T21:00:00') | Should -BeNullOrEmpty
    }
    It 'schaetzt die Dauer vorsichtig (letzte Laeufe inkl. Fehllaeufe, langsamstes Tempo)' {
        $h = @([pscustomobject]@{ Profile = 'GYM'; Status = 'OK'; Minutes = 372; Date = '2026-09-29 11:48' }, [pscustomobject]@{ Profile = 'GYM'; Status = 'OK'; Minutes = 1476; Date = '2026-10-15 08:10' },
            [pscustomobject]@{ Profile = 'GYM'; Status = 'Error'; Minutes = 2638; Date = '2026-10-30 08:26' }, [pscustomobject]@{ Profile = 'EUGym'; Status = 'OK'; Minutes = 5000; Date = '2026-10-29 17:03' })
        # Fehllauf (2638 min) zaehlt als Untergrenze mit - sonst warnt der R770-Fall nicht (Codepruefung B1)
        Get-HMSbEstimateMinutes $h 'GYM' | Should -Be 2638
        # langsamstes gemessenes Tempo der letzten Laeufe: 2,15 TB mit 15 MB/s
        $h2 = @([pscustomobject]@{ Profile = 'GYM'; Status = 'OK'; Minutes = 372; MBs = 97; Date = '2026-09-29 11:48' }, [pscustomobject]@{ Profile = 'GYM'; Status = 'Error'; Minutes = 100; MBs = 15; Date = '2026-10-30 08:26' })
        Get-HMSbEstimateMinutes $h2 'GYM' (2150GB) | Should -Be ([Math]::Round(2150GB / 1MB / 15 / 60, 0))
        Get-HMSbEstimateMinutes @() 'GYM' (300GB) | Should -Be ([Math]::Round(300GB / 1MB / 30 / 60, 0))
        Get-HMSbEstimateMinutes @() 'GYM' | Should -Be 360
    }
    It 'Quelllaufwerke aus den VM-Pfaden, ohne Ziel' {
        $vi = @([pscustomobject]@{ Paths = @('D:\ipack\VM-iPWeb\Virtual Hard Disks\a.vhdx', 'E:\x.vhdx'); VmPath = 'C:\ProgramData\Microsoft\Windows\Hyper-V'; ConfigPath = '' })
        @(Get-HMSbSourceLetters $vi @('F:') 'E:') | Should -Be @('D', 'C', 'F')
    }
    It 'findet eingebundene fremde Schattenkopie und Schattenkopie-Speicher auf USB (Praxisfall R770: D: -> W:)' {
        $vols = @([pscustomobject]@{ DriveLetter = 'D:'; DeviceID = '\\?\Volume{d}\' }, [pscustomobject]@{ DriveLetter = 'W:'; DeviceID = '\\?\Volume{w}\' })
        $copies = @([pscustomobject]@{ VolumeName = '\\?\Volume{d}\'; ExposedName = 'S:\'; InstallDate = [datetime]'2026-10-31T23:45:00' }, [pscustomobject]@{ VolumeName = '\\?\Volume{d}\'; ExposedName = ''; InstallDate = $null })
        $stor = @([pscustomobject]@{ Volume = [pscustomobject]@{ DeviceID = '\\?\Volume{d}\' }; DiffVolume = [pscustomobject]@{ DeviceID = '\\?\Volume{w}\' } })
        $r = @(Get-HMSbShadowRisks @('D') $vols $copies $stor { param($L) [pscustomobject]@{ Bus = 'USB'; Removable = $false; Label = 'M5_Backup_Weekend'; Name = 'ST4000LM' } })
        $r.Count | Should -Be 2
        $r[0].Kind | Should -Be 'Exposed'
        $r[0].Text | Should -Match 'als S: eingebunden'
        $r[1].Kind | Should -Be 'UsbDiff'
        $r[1].Text | Should -Match 'W:.*M5_Backup_Weekend'
        # interner Speicher: kein Hinweis
        @(Get-HMSbShadowRisks @('D') $vols @() $stor { param($L) [pscustomobject]@{ Bus = 'RAID'; Removable = $false; Label = ''; Name = '' } }).Count | Should -Be 0
    }
    It 'findet andere geplante Sicherungen im Laufzeitraum (ohne HUMig-Aufgaben, ohne deaktivierte)' {
        $mk = { param($path, $name, $state, $exe, $days)
            [pscustomobject]@{ TaskPath = $path; TaskName = $name; State = $state; Description = ''; Actions = @([pscustomobject]@{ Execute = $exe; Arguments = 'sweekly - w:' })
                Triggers = @([pscustomobject]@{ Enabled = $true; StartBoundary = '2009-07-05T23:45:00'; DaysOfWeek = $days; CimClass = [pscustomobject]@{ CimClassName = 'MSFT_TaskWeeklyTrigger' } }) } }
        $tasks = @((& $mk '\' 'Backup der Server-VHDs (So)' 'Ready' 'D:\Backup\iPBackup.exe' 64), (& $mk '\' 'Backup der Server-VHDs (Di,Do)' 'Disabled' 'D:\Backup\iPBackup.exe' 20),
            (& $mk '\HUMig\' 'Server-Backup - EUGym - Sa 23-00' 'Ready' 'powershell.exe' 64), (& $mk '\' 'Defrag' 'Ready' 'defrag.exe' 64))
        $f = @(Find-HMSbForeignBackups ([datetime]'2026-10-29T08:26:00') ([datetime]'2026-11-01T04:25:00') $null $tasks)
        $f.Count | Should -Be 1
        $f[0].Task | Should -Be '\Backup der Server-VHDs (So)'
        $f[0].Start | Should -Be ([datetime]'2026-10-31T23:45:00')
    }
    It 'Profil, Start, Planen, Zeitplan-Task und Lauf verwenden die Pruefungen' {
        $u = Get-Content (Join-Path $script:Root 'Functions\UI-ServerBackup.ps1') -Raw
        $u | Should -Match 'BlockText = "\$\(\$p\.BlockText\)"\.Trim\(\)'
        $u | Should -Match "Show-TextInputDialog -Title 'Sperrzeit \(optional\)'"
        $u | Should -Match 'Get-HMSbPreflight \$p \$vi \$vols'
        $u | Should -Match 'in die Sperrzeit des Profils'
        (Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Task.ps1') -Raw) | Should -Match 'ConflictWords = '
        $e = Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') -Raw
        $e | Should -Match 'Vorab-Pruefung: '
        $e | Should -Match 'Der Lauf ueberschnitt die Sperrzeit'
        $e | Should -Match 'Waehrend des Laufs startete die geplante Aufgabe'
        $e | Should -Match 'Die Sperrzeit .* hat begonnen'
    }
}

Describe '2.1.19: Codepruefung 029 (B1-B13)' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        if (-not (Get-Command Write-HMLog -ErrorAction SilentlyContinue)) { function global:Write-HMLog($Job, $Msg, $Lvl) { } }
    }
    It 'B1: Start Fr 30.10. 08:26 mit echtem R770-Verlauf warnt vor der Sperrzeit Sa 23:45 (Vorab-Pruefung end-to-end)' {
        Mock Find-HMSbForeignBackups { @() }
        Mock Get-HMSbShadowRisks { @() }
        $h = @([pscustomobject]@{ Profile = 'GYM-Leoben'; Status = 'OK'; Minutes = 372; MBs = 97; Date = '2026-09-29 11:48' }, [pscustomobject]@{ Profile = 'GYM-Leoben'; Status = 'OK'; Minutes = 1476; MBs = 24; Date = '2026-10-15 08:10' }, [pscustomobject]@{ Profile = 'GYM-Leoben'; Status = 'Error'; Minutes = 2638; MBs = 15; Date = '2026-10-30 08:26' })
        $est = Get-HMSbEstimateMinutes $h 'GYM-Leoben' (2150GB)
        $pf = @(Get-HMSbPreflight ([pscustomobject]@{ BlockText = 'Sa 23:45 - So 18:00 iPACK' }) @() @() 'G:' ([datetime]'2026-10-30T08:26:00') $est)
        @($pf | Where-Object { $_.Kind -eq 'Block' -and $_.Lvl -eq 'Warning' }).Count | Should -Be 1
        $pf[0].Text | Should -Match 'Sa 31\.10\. 23:45'
    }
    It 'B2: Wochentag ohne Bis-Tag und Bis vor Von = naechster Tag' {
        $w = (ConvertFrom-HMSbBlockText 'Sa 22:00 - 06:00').Windows
        $w[0].ToDay | Should -Be 0
        Get-HMSbBlockOverlap $w ([datetime]'2026-11-04T10:00:00') ([datetime]'2026-11-04T11:00:00') | Should -BeNullOrEmpty   # Mittwoch frei
        (Get-HMSbBlockOverlap $w ([datetime]'2026-11-08T05:00:00') ([datetime]'2026-11-08T05:10:00')).From | Should -Be ([datetime]'2026-11-07T22:00:00')
        # So -> Mo ueber den Wochenwechsel
        $sm = (ConvertFrom-HMSbBlockText 'So 22:00 - Mo 06:00').Windows
        (Get-HMSbBlockOverlap $sm ([datetime]'2026-11-09T05:59:00') ([datetime]'2026-11-09T06:30:00')).From | Should -Be ([datetime]'2026-11-08T22:00:00')
        Get-HMSbBlockOverlap $sm ([datetime]'2026-11-09T06:00:00') ([datetime]'2026-11-09T07:00:00') | Should -BeNullOrEmpty
    }
    It 'B3: gesichert zaehlt erst nach Erfolg, Abbruch/Neustart = nicht gesichert' {
        $e = Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') -Raw
        $e | Should -Match '\$vmsSaved = @\(\); \$vmsFailed = @\(\); \$vmsUnknown = @\(\)'
        $e | Should -Match "VMs = ''; VmsFailed = `"\`$\(\`$m\.VMs\)`""
        $e | Should -Match 'if \(\$vms\.Count -and -not @\(\$vmsSaved\)\.Count'
    }
    It 'B4: Fortschritt und "0 Fehler" werten keine VM; nicht gefundene sind unklar, nicht fehlgeschlagen' {
        $l = @('Die Dateien fuer "VM-A (Online)" werden kopiert... 9% abgeschlossen.', '"VM-A (Online)": 0 Fehler', '"VM-A (Online)" wurde erfolgreich gesichert.', 'Failed to back up "VM-B (Online)".')
        $r = Get-HMSbVmResults $l @('VM-A', 'VM-B', 'VM-C')
        @($r.Ok) | Should -Be @('VM-A')
        @($r.Failed) | Should -Be @('VM-B')
        @($r.Unknown) | Should -Be @('VM-C')
        (Get-Content (Join-Path $script:Root 'Functions\ServerBackup-Engine.ps1') -Raw) | Should -Match 'Ergebnis unklar: VMs:'
    }
    It 'B5: Fehler der Pruefungen werden als "nicht pruefbar" gemeldet' {
        Mock Find-HMSbForeignBackups { throw 'Zugriff verweigert' }
        Mock Get-HMSbShadowRisks { throw 'CIM nicht erreichbar' }
        $pf = @(Get-HMSbPreflight $null @() @() 'G:' (Get-Date) 60)
        @($pf | Where-Object { $_.Kind -eq 'NotChecked' }).Count | Should -Be 2
        ($pf.Text -join ' ') | Should -Match 'nicht pruefbar: Zugriff verweigert'
    }
    It 'B5: Schattenkopie-Pruefung meldet unbekannte Platte als "nicht pruefbar"' {
        $r = @(Get-HMSbShadowRisks @('D') @([pscustomobject]@{ DriveLetter = 'D:'; DeviceID = 'd' }, [pscustomobject]@{ DriveLetter = 'W:'; DeviceID = 'w' }) @() @([pscustomobject]@{ Volume = [pscustomobject]@{ DeviceID = 'd' }; DiffVolume = [pscustomobject]@{ DeviceID = 'w' } }) { param($L) $null })
        $r[0].Kind | Should -Be 'NotChecked'
    }
    It 'B6: Ausloeser mit Wochenabstand und Wiederholung, Suchwoerter woertlich' {
        $cls = { param($n) [pscustomobject]@{ CimClassName = $n } }
        $w2 = [pscustomobject]@{ Triggers = @([pscustomobject]@{ Enabled = $true; StartBoundary = '2026-10-31T23:45:00'; DaysOfWeek = 64; WeeksInterval = 2; CimClass = (& $cls 'MSFT_TaskWeeklyTrigger') }) }
        @(Get-HMSbTaskStarts $w2 ([datetime]'2026-11-01') ([datetime]'2026-11-22')) | Should -Be @([datetime]'2026-11-14T23:45:00')
        $rp = [pscustomobject]@{ Triggers = @([pscustomobject]@{ Enabled = $true; StartBoundary = '2026-11-01T00:00:00'; DaysInterval = 1; Repetition = [pscustomobject]@{ Interval = 'PT4H'; Duration = 'P1D' }; CimClass = (& $cls 'MSFT_TaskDailyTrigger') }) }
        @(Get-HMSbTaskStarts $rp ([datetime]'2026-11-02T09:00:00') ([datetime]'2026-11-02T13:00:00')) | Should -Be @([datetime]'2026-11-02T12:00:00')
        $t = [pscustomobject]@{ TaskPath = '\'; TaskName = 'Backup [Monat]'; State = 'Ready'; Description = ''; Actions = @(); Triggers = @([pscustomobject]@{ Enabled = $true; StartBoundary = '2026-01-01T02:00:00'; CimClass = (& $cls 'MSFT_TaskMonthlyTrigger') }) }
        $f = @(Find-HMSbForeignBackups (Get-Date) (Get-Date).AddDays(2) @('backup [monat]') @($t))
        $f.Count | Should -Be 1
        $f[0].Unknown | Should -BeTrue
    }
    It 'B9d: Wochentage deutsch, unabhaengig von der Sprache' {
        Format-HMSbWhen ([datetime]'2026-10-31T23:45:00') | Should -Be 'Sa 31.10. 23:45'
    }
    It 'B11: Host-System zaehlt das Systemlaufwerk als Quelle' {
        $env:SystemDrive = $(if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' })
        @(Get-HMSbSourceLetters @() @() 'G:' -HostSystem) | Should -Contain ($env:SystemDrive.Substring(0, 1).ToUpper())
    }
    It 'B13: reservierte Namen und Punkt/Leerzeichen am Ende werden abgelehnt' {
        Test-HMExtraTargetPath 'E:\Daten\CON' | Should -Match 'reserviert'
        Test-HMExtraTargetPath 'E:\Daten\x.' | Should -Match 'Punkt'
        Test-HMExtraTargetPath 'E:\Daten\Projekte' | Should -BeNullOrEmpty
    }
}

Describe '2.1.21: Status von Backup und Restore stimmt' {
    BeforeAll {
        . (Join-Path $script:Root 'Functions\Migration-Engine.ps1')
        function New-TJob { @{ Log = (New-Object System.Collections.Queue); Cancel = $false; Progress = 0; Status = ''; LogFile = $null } }
        function Get-TLog($j) { (@($j.Log.ToArray() | ForEach-Object { "$($_.Msg)" }) -join "`n") }
        function New-TDir([string]$Name) { $d = Join-Path $TestDrive ($Name + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory -Path $d -Force | Out-Null; $d }
        function New-TMod([string]$Id, [string]$Name, [string]$Scope, [string]$Handler = 'Info') {
            [pscustomobject]@{ Id = $Id; Name = $Name; Scope = $Scope; Items = @([pscustomobject]@{ Name = $Handler; Type = 'Builtin'; Handler = $Handler }) }
        }
        function New-TRestoreCtx([object[]]$Modules, [string]$ProfilePath = '', [string]$Sid = '') {
            $bk = New-TDir 'BK'
            @{ Computer = $env:COMPUTERNAME; Modules = $Modules; Options = @{}; UserFolder = 'ziel'; Account = 'ziel'; ProfilePath = $ProfilePath; UserSid = $Sid
               ToolRoot = $TestDrive; Threads = 2; Settings = @{}
               Backup = [pscustomobject]@{ Path = $bk; Name = 'BK'; Legacy = $false; Manifest = $null; Account = 'quelle'; Computer = 'QPC'; User = 'quelle'; Created = '2026-11-01'; Sid = ''; ProfilePath = '' } }
        }
        $script:RoboOk = [pscustomobject]@{ ExitCode = 1; Level = 'OK'; FilesTotal = 1; FilesCopied = 1; FilesSkipped = 0; FilesFailed = 0; BytesTotal = 1; BytesCopied = 1; BytesSkipped = 0; FilesExtra = 0; DirsExtra = 0; HaveDirs = $true; FailedFiles = @(); ErrorCodes = @() }
    }

    Context 'Statusbildung (reine Funktion)' {
        It 'Abbruch geht vor, dann Fehler vor Warnung vor OK; Skip und leere Eintraege zaehlen nicht' {
            $ok = [pscustomobject]@{ Status = 'OK' }; $w = [pscustomobject]@{ Status = 'Warning' }; $e = [pscustomobject]@{ Status = 'Error' }; $s = [pscustomobject]@{ Status = 'Skip' }
            Get-HMOverallStatus @() $false | Should -Be 'OK'
            Get-HMOverallStatus $null $false | Should -Be 'OK'
            Get-HMOverallStatus @($ok, $s, $null) $false | Should -Be 'OK'
            Get-HMOverallStatus @($s) $false | Should -Be 'OK'
            Get-HMOverallStatus @($ok, $w) $false | Should -Be 'Warning'
            Get-HMOverallStatus @($w, $e, $ok) $false | Should -Be 'Error'
            Get-HMOverallStatus @($e) $false | Should -Be 'Error'
            Get-HMOverallStatus @($e, $w) $true | Should -Be 'Cancelled'
            Get-HMOverallStatus @() $true | Should -Be 'Cancelled'
            Get-HMOverallStatus @([pscustomobject]@{ Status = 'NoSpace' }) $false | Should -Be 'OK'
        }
        It 'Lauf-Eintrag hat die Form eines Modul-Ergebnisses und wird protokolliert' {
            $ctx = @{}; $j = New-TJob
            Add-HMRunResult -Ctx $ctx -Job $j -Id 'X' -Name 'Quelle' -Status 'Error' -Msg 'nicht erreichbar'
            $ctx.RunResults.Count | Should -Be 1
            $ctx.RunResults.ToArray()[0].Status | Should -Be 'Error'
            @($ctx.RunResults.ToArray()[0].Items)[0].Msg | Should -Be 'nicht erreichbar'
            $ctx.RunResults.ToArray()[0].PSObject.Properties.Name | Should -Contain 'Process'
            (Get-TLog $j) | Should -Match 'Quelle: nicht erreichbar'
            Get-HMOverallStatus $ctx.RunResults.ToArray() $false | Should -Be 'Error'
        }
        It 'LoadState-Code: 0 OK, 3 Warnung, sonst Fehler mit Erklaerung' {
            (ConvertFrom-HMLoadStateCode 0).Status | Should -Be 'OK'
            (ConvertFrom-HMLoadStateCode 3).Status | Should -Be 'Warning'
            (ConvertFrom-HMLoadStateCode 3).Msg | Should -Match 'uebersprungen'
            (ConvertFrom-HMLoadStateCode 14).Status | Should -Be 'Error'
            (ConvertFrom-HMLoadStateCode 14).Msg | Should -Match 'lokales Konto fehlt'
            (ConvertFrom-HMLoadStateCode 'kaputt').Status | Should -Be 'Error'
        }
        It 'USMT.MIG zaehlt nur, wenn es aus diesem Lauf stammt' {
            $t0 = [DateTime]::UtcNow
            $old = [pscustomobject]@{ Length = 10; WriteUtc = $t0.AddDays(-1) }
            (Test-HMUsmtMigFresh -Old $old -New $old -Remote $false).Fresh | Should -BeFalse
            (Test-HMUsmtMigFresh -Old $null -New $null -Remote $false).Fresh | Should -BeFalse
            (Test-HMUsmtMigFresh -Old $old -New ([pscustomobject]@{ Length = 12; WriteUtc = $t0.AddSeconds(5) }) -Remote $false).Fresh | Should -BeTrue
            (Test-HMUsmtMigFresh -Old $null -New ([pscustomobject]@{ Length = 12; WriteUtc = $t0.AddHours(-1) }) -Remote $false).Fresh | Should -BeTrue
            # anderer Stand mit aelterer Schreibzeit (Netzlaufwerk mit nachgehender Uhr): im Lauf geschrieben
            (Test-HMUsmtMigFresh -Old $old -New ([pscustomobject]@{ Length = 12; WriteUtc = $t0.AddHours(-1) }) -Remote $false).Fresh | Should -BeTrue
            # Fernzugriff: Uhr des Ziel-PCs zaehlt nicht, nur frischer Ordner am Ziel-PC und fehlerfreie Rueckkopie
            $n = [pscustomobject]@{ Length = 12; WriteUtc = $t0.AddHours(-3) }
            (Test-HMUsmtMigFresh -Old $old -New $n -Remote $true -RemoteMig $true -CopyBack $script:RoboOk).Fresh | Should -BeTrue
            (Test-HMUsmtMigFresh -Old $old -New $n -Remote $true -RemoteMig $false -CopyBack $script:RoboOk).Fresh | Should -BeFalse
            $bad = (Test-HMUsmtMigFresh -Old $old -New $n -Remote $true -RemoteMig $true -CopyBack ([pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesFailed = 0 }))
            $bad.Fresh | Should -BeFalse
            $bad.Why | Should -Match 'Rueckkopie'
        }
        It 'Treiber-Ergebnis: pnputil 0, 259 und 3010 OK, sonst Warnung; gescheiterte Kopie Warnung' {
            (Get-HMDriverRestoreResult $script:RoboOk ([pscustomobject]@{ Code = 0; Text = 'ok' })).Status | Should -Be 'OK'
            (Get-HMDriverRestoreResult $script:RoboOk ([pscustomobject]@{ Code = 3010; Text = 'ok' })).Status | Should -Be 'OK'
            (Get-HMDriverRestoreResult $script:RoboOk ([pscustomobject]@{ Code = 259; Text = 'kein Geraet' })).Status | Should -Be 'OK'
            (Get-HMDriverRestoreResult $script:RoboOk ([pscustomobject]@{ Code = 1; Text = 'x' })).Status | Should -Be 'Warning'
            (Get-HMDriverRestoreResult $script:RoboOk $null).Status | Should -Be 'Warning'
            (Get-HMDriverRestoreResult ([pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesFailed = 0 }) ([pscustomobject]@{ Code = 0; Text = 'ok' })).Status | Should -Be 'Warning'
        }
    }

    Context 'Restore-Ablauf (Start-HMRestore mit ersetzten Teilen)' {
        BeforeAll {
            Mock Invoke-HMTarget { throw 'Test: Invoke-HMTarget nicht ersetzt' }
            Mock Invoke-HMRobocopy { $script:RoboOk }
            Mock Get-HMTargetEnv { @{ WINDIR = (Join-Path $TestDrive 'win'); PROFILE = '' } }
            Mock Mount-HMHive { $true }
            Mock Dismount-HMHive { }
            Mock Repair-HMRestoredOwner { }
            Mock Register-HMLogonTask { $true }
            Mock Invoke-HMPostRestore { }
            Mock Get-HMUserProfiles { @() }
            Mock Restore-HMUsmt { [pscustomobject]@{ Status = 'OK'; Msg = 'LoadState OK' } }
            Mock Restore-HMBuiltin { [pscustomobject]@{ Name = "$($Item.Handler)"; Status = 'OK'; Msg = 'ok' } }
        }
        It 'Punkt 2: LoadState-Fehler kommt als eigenes Ergebnis in den Status' {
            Mock Restore-HMUsmt { [pscustomobject]@{ Status = 'Error'; Msg = 'LoadState Code 5' } }
            $ctx = New-TRestoreCtx @((New-TMod 'Usmt' 'Windows-Einstellungen (USMT)' 'User' 'Usmt'), (New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            $j.Result.Status | Should -Be 'Error'
            $u = @($j.Result.Modules | Where-Object { $_.Id -eq 'Usmt' })
            $u.Count | Should -Be 1
            $u[0].Name | Should -Be 'Windows-Einstellungen (USMT)'
            $u[0].Status | Should -Be 'Error'
        }
        It 'Punkt 2: Ausnahme in Restore-HMUsmt beendet den Restore nicht, uebrige Module laufen' {
            Mock Restore-HMUsmt { throw 'kaputt' }
            $ctx = New-TRestoreCtx @((New-TMod 'Usmt' 'Windows-Einstellungen (USMT)' 'User' 'Usmt'), (New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            { Start-HMRestore -Ctx $ctx -Job $j } | Should -Not -Throw
            $j.Result.Status | Should -Be 'Error'
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Drivers' -and $_.Status -eq 'OK' }).Count | Should -Be 1
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Usmt' })[0].Items[0].Msg | Should -Match 'kaputt'
        }
        It 'Punkt 3: Zielbenutzer ohne Profil - Fehler-Eintrag nennt die ausgelassenen Module, Computer-Module laufen' {
            $ctx = New-TRestoreCtx @((New-TMod 'Printers' 'Netzwerkdrucker' 'User' 'PrinterConnections'), (New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers'))
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            $j.Result.Status | Should -Be 'Error'
            $np = @($j.Result.Modules | Where-Object { $_.Status -eq 'Error' })
            $np.Count | Should -Be 1
            $np[0].Items[0].Msg | Should -Match 'Netzwerkdrucker'
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Drivers' -and $_.Status -eq 'OK' }).Count | Should -Be 1
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Printers' }).Count | Should -Be 0
        }
        It 'Punkt 4: Benutzer-Registry nicht bereit - Anmelde-Aktionen entfallen nicht still, Drucker nicht OK' {
            Mock Mount-HMHive { $false }
            Mock Restore-HMBuiltin { $Ctx.LogonDependents = @($Ctx.LogonDependents) + @("$($Module.Id)"); Add-HMLogonAction $Ctx '# Drucker'; [pscustomobject]@{ Name = 'PrinterConnections'; Status = 'OK'; Msg = '1 Drucker werden bei der Anmeldung verbunden' } }
            $ctx = New-TRestoreCtx @((New-TMod 'Printers' 'Netzwerkdrucker' 'User' 'PrinterConnections')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            $j.Result.Status | Should -Be 'Warning'
            @($j.Result.Modules | Where-Object { $_.Id -eq 'LogonActions' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
            @($j.Result.Modules | Where-Object { $_.Id -eq 'UserRegistry' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
            $p = @($j.Result.Modules | Where-Object { $_.Id -eq 'Printers' })[0]
            $p.Status | Should -Be 'Warning'
            $p.Items[0].Status | Should -Be 'Warning'
            $p.Items[0].Msg | Should -Match 'NICHT eingerichtet'
        }
        It 'Punkt 4: Benutzer-Registry nicht bereit, aber kein Modul braucht sie - keine Warnung' {
            Mock Mount-HMHive { $false }
            $ctx = New-TRestoreCtx @((New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            @($j.Result.Modules | Where-Object { $_.Id -eq 'UserRegistry' }).Count | Should -Be 0
            $j.Result.Status | Should -Be 'OK'
            # Nacharbeiten mit Benutzer-Registry (NumLock) brauchen sie: dann Warnung
            $ctx2 = New-TRestoreCtx @((New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $ctx2.PostOptions = @{ NumLockOn = $true }
            $j2 = New-TJob
            Start-HMRestore -Ctx $ctx2 -Job $j2
            @($j2.Result.Modules | Where-Object { $_.Id -eq 'UserRegistry' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
            # Pfad in AppData (umgeleitete AppData-Ordner kommen aus der Benutzer-Registry): ebenfalls Warnung
            $am = [pscustomobject]@{ Id = 'App_Test'; Name = 'Programm'; Scope = 'Machine'; Items = @([pscustomobject]@{ Name = 'Daten'; Type = 'Folder'; Path = '{APPDATA}\Programm' }) }
            $ctx3 = New-TRestoreCtx @($am) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j3 = New-TJob
            Start-HMRestore -Ctx $ctx3 -Job $j3
            @($j3.Result.Modules | Where-Object { $_.Id -eq 'UserRegistry' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
        }
        It 'Punkt 4: Anmelde-Aufgabe nicht registriert - Drucker auf Warnung' {
            Mock Register-HMLogonTask { $false }
            Mock Restore-HMBuiltin { $Ctx.LogonDependents = @($Ctx.LogonDependents) + @("$($Module.Id)"); Add-HMLogonAction $Ctx '# Drucker'; [pscustomobject]@{ Name = 'PrinterConnections'; Status = 'OK'; Msg = '1 Drucker werden bei der Anmeldung verbunden' } }
            $ctx = New-TRestoreCtx @((New-TMod 'Printers' 'Netzwerkdrucker' 'User' 'PrinterConnections')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Printers' })[0].Status | Should -Be 'Warning'
            $j.Result.Status | Should -Be 'Warning'
        }
        It 'Punkt 4: Ausnahme in den Nacharbeiten beendet den Restore nicht und steht im Ergebnis' {
            Mock Invoke-HMPostRestore { throw 'Nacharbeit kaputt' }
            $ctx = New-TRestoreCtx @((New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            { Start-HMRestore -Ctx $ctx -Job $j } | Should -Not -Throw
            $j.Result.Status | Should -Be 'Warning'
            @($j.Result.Modules | Where-Object { $_.Id -eq 'PostRestore' })[0].Items[0].Msg | Should -Match 'Nacharbeit kaputt'
        }
        It 'Punkt 7: Schlusstext der Kontrolle sagt nur, was kontrolliert wurde' {
            $ctx = New-TRestoreCtx @((New-TMod 'Drivers' 'Treiber' 'Computer' 'Drivers')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $ctx.Options = @{ VerifyAfter = $true }
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            $l = Get-TLog $j
            $l | Should -Not -Match 'alle Dateien aus dem Backup liegen am Ziel'
            $l | Should -Match 'kein Ordner kontrolliert'
        }
        It 'Punkt 8: nicht wieder gestarteter Dienst wird Warnung im Modul' {
            Mock Enter-HMModule { @{ Skip = $false; Warn = @(); Info = @(); LockedHint = $false; ProcAction = ''; ServiceAction = 'gestoppt'; Stopped = @('HMTestSvc'); SkipServiceItems = $false; SkipItems = @() } }
            Mock Invoke-HMTarget { [pscustomobject]@{ Name = 'HMTestSvc'; Ok = $false; Msg = 'Zugriff verweigert' } }
            $ctx = New-TRestoreCtx @((New-TMod 'Db' 'Datenbank' 'Computer' 'Info')) (New-TDir 'prof') 'S-1-5-21-1-2-3-1001'
            $j = New-TJob
            Start-HMRestore -Ctx $ctx -Job $j
            $m = @($j.Result.Modules | Where-Object { $_.Id -eq 'Db' })[0]
            $m.Status | Should -Be 'Warning'
            @($m.Items | Where-Object { $_.Msg -match 'HMTestSvc' }).Count | Should -Be 1
            $j.Result.Status | Should -Be 'Warning'
        }
    }

    Context 'Pruefung nach dem Backup mit echtem Robocopy (nur TestDrive)' {
        It 'Punkt 7 (Backup): vollstaendiges Backup bleibt OK ohne "Pruefung nicht moeglich" (Ordner und einzelne Dateien)' {
            $src = New-TDir 'echtQ'; $dst = New-TDir 'echtZ'
            New-Item -ItemType Directory -Path (Join-Path $src 'sub') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $src 'a.txt'), 'eins'); [System.IO.File]::WriteAllText((Join-Path $src 'sub\b.txt'), 'zwei')
            $null = robocopy.exe $src $dst /E /COPY:DAT /DCOPY:T /R:0 /W:0 /NP /NFL /NDL /NJH /NJS
            $map = @(
                [pscustomobject]@{ Module = 'M'; Name = 'Ordner'; Src = $src; Dst = $dst; Files = @(); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $false },
                [pscustomobject]@{ Module = 'M'; Name = 'Dateien'; Src = $src; Dst = $dst; Files = @('a.txt'); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $true })
            $v = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v.Problem | Should -BeNullOrEmpty
            $v.Status | Should -Be 'OK'
            $v.Sampled | Should -BeGreaterThan 0
            $v.DiffFiles | Should -Be 0
        }
    }

    Context 'Einzelne Schritte (mit ersetzten USMT-, Robocopy- und Ziel-PC-Aufrufen)' {
        BeforeAll {
            Mock Invoke-HMTarget { throw 'Test: Invoke-HMTarget nicht ersetzt' }
            Mock Invoke-HMRobocopy { $script:RoboOk }
        }
        It 'Punkt 2: Restore-HMUsmt meldet USMT nicht gefunden als Fehler' {
            Mock Find-HMUsmt { $null }
            $ctx = New-TRestoreCtx @()
            (Restore-HMUsmt $ctx (New-TJob)).Status | Should -Be 'Error'
        }
        It 'Punkt 2: Restore-HMUsmt wertet den LoadState-Code aus (Code 5 Fehler, 3 Warnung)' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            $ctx = New-TRestoreCtx @()
            $st = Join-Path $ctx.Backup.Path 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $st 'USMT.MIG'), 'x')
            Mock Invoke-HMTarget { 5 }
            (Restore-HMUsmt $ctx (New-TJob)).Status | Should -Be 'Error'
            Mock Invoke-HMTarget { 3 }
            (Restore-HMUsmt $ctx (New-TJob)).Status | Should -Be 'Warning'
        }
        It 'Punkt 5 (Restore): scheitert die Kopie zum Ziel-PC, startet LoadState nicht' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            Mock Remove-Item { }
            Mock Invoke-HMTarget { 'C:\Windows' } -ParameterFilter { "$Script" -match 'windir' }
            Mock Invoke-HMTarget { 0 } -ParameterFilter { "$Script" -match 'loadstate' }
            Mock Invoke-HMRobocopy { [pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesFailed = 0 } }
            $ctx = New-TRestoreCtx @()
            $ctx.IsRemote = $true; $ctx.Computer = 'HMTESTPC'
            $st = Join-Path $ctx.Backup.Path 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $st 'USMT.MIG'), 'x')
            $r = Restore-HMUsmt $ctx (New-TJob)
            $r.Status | Should -Be 'Error'
            $r.Msg | Should -Match 'nicht gestartet'
            Should -Invoke Invoke-HMTarget -ParameterFilter { "$Script" -match 'loadstate' } -Times 0 -Exactly
        }
        It 'Punkt 5 (Backup): nur ein alter USMT-Stand vorhanden - Warnung mit Datum statt OK, bleibt im Restore waehlbar' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            $bb = New-TDir 'BB'
            $st = Join-Path $bb 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null
            $mig = Join-Path $st 'USMT.MIG'; [System.IO.File]::WriteAllText($mig, 'alt'); (Get-Item -LiteralPath $mig).LastWriteTime = (Get-Date).AddDays(-2)
            Mock Invoke-HMTarget { 0 }
            $ctx = @{ BackupPath = $bb; Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $false; Settings = @{}; Threads = 2 }
            $r = Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'stammt vom'
            $r.Msg | Should -Match 'aelteren Stand ein'
            Test-Path -LiteralPath $mig | Should -BeTrue
            # im Backup gespeichert: das Modul bleibt in der Restore-Auswahl (Read-HMBackupInfo nimmt OK und Warning)
            $bk = New-TDir 'BKI'
            @{ Created = '2026-11-25 10:00:00'; SourceComputer = 'Q'; UserName = 'u'; Modules = @([pscustomobject]@{ Id = 'Usmt'; Name = 'Windows-Einstellungen (USMT)'; Status = $r.Status; Items = @($r) }); Status = 'Warning' } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $bk 'manifest.json') -Encoding UTF8
            @((Read-HMBackupInfo -Path $bk -Modules @()).Modules) | Should -Contain 'Usmt'
        }
        It 'Punkt 5 (Backup): Rueckkopie vom Ziel-PC gescheitert ohne alten Stand - halbes MIG ist Fehler, nicht waehlbar' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            # Pfade am Ziel-PC nach TestDrive umlenken (kein Netz, nichts unter C:\Windows)
            Mock Convert-HMPath { if ("$Path" -match '^[A-Za-z]:') { Join-Path $TestDrive ('ziel' + ("$Path" -replace '^[A-Za-z]:', '')) } else { "$Path" } }
            Mock Invoke-HMTarget { 'C:\Windows' } -ParameterFilter { "$Script" -match 'windir' }
            Mock Invoke-HMTarget { $d = Join-Path $TestDrive ('ziel' + ("$($ArgumentList[2])" -replace '^[A-Za-z]:', '') + '\USMT'); New-Item -ItemType Directory -Path $d -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $d 'USMT.MIG'), 'neu'); 0 } -ParameterFilter { "$Script" -match 'scanstate' }
            $bb = New-TDir 'BB'
            $script:TStoreDir = Join-Path $bb 'Usmt\STORE\USMT'
            Mock Invoke-HMRobocopy { New-Item -ItemType Directory -Path $script:TStoreDir -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $script:TStoreDir 'USMT.MIG'), 'hal'); [pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesFailed = 1 } } -ParameterFilter { "$Source" -like '*STORE' }
            $ctx = @{ BackupPath = $bb; Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $true; Computer = 'HMTESTPC'; Settings = @{}; Threads = 2 }
            $r = Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })
            $r.Status | Should -Be 'Error'
            $r.Msg | Should -Match 'nicht verwendbar'
        }
        It 'Punkt 5 (Backup): alter Stand aus einem Lauf mit USMT-Fehler gilt nicht als brauchbar' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            $bb = New-TDir 'BB'
            $st = Join-Path $bb 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $st 'USMT.MIG'), 'halb')
            Mock Invoke-HMTarget { 5 }
            $ctx = @{ BackupPath = $bb; Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $false; Settings = @{}; Threads = 2; PrevUsmtUsable = $false }
            $r = Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })
            $r.Status | Should -Be 'Error'
            $r.Msg | Should -Match 'nicht verwendbar'
        }
        It 'Punkt 5 (Backup): kein USMT-Stand und ScanState gescheitert bleibt Fehler' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            Mock Invoke-HMTarget { 5 }
            $ctx = @{ BackupPath = (New-TDir 'BB'); Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $false; Settings = @{}; Threads = 2 }
            (Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })).Status | Should -Be 'Error'
        }
        It 'Punkt 5 (Backup): neu geschriebenes USMT.MIG ist OK' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            $bb = New-TDir 'BB'
            $st = Join-Path $bb 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null
            $script:TMig = Join-Path $st 'USMT.MIG'; [System.IO.File]::WriteAllText($script:TMig, 'alt'); (Get-Item -LiteralPath $script:TMig).LastWriteTime = (Get-Date).AddDays(-2)
            Mock Invoke-HMTarget { [System.IO.File]::WriteAllText($script:TMig, 'neuer Stand'); 0 }
            # Die Abfrage des Windows-Builds laeuft auch ueber Invoke-HMTarget, darf hier aber nicht als ScanState zaehlen
            Mock Get-HMTargetOsVersion { '' }
            $ctx = @{ BackupPath = $bb; Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $false; Settings = @{}; Threads = 2 }
            (Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })).Status | Should -Be 'OK'
        }
        It 'Punkt 5 (Backup): scheitert die Kopie von USMT zum Ziel-PC, startet ScanState nicht' {
            Mock Find-HMUsmt { (Join-Path $TestDrive 'usmtbin') }; New-Item -ItemType Directory -Path (Join-Path $TestDrive 'usmtbin') -Force | Out-Null; Set-Content -LiteralPath (Join-Path $TestDrive 'usmtbin\scanstate.exe') -Value 'x'
            Mock Remove-Item { }
            Mock Invoke-HMTarget { 'C:\Windows' } -ParameterFilter { "$Script" -match 'windir' }
            Mock Invoke-HMTarget { 0 } -ParameterFilter { "$Script" -match 'scanstate' }
            Mock Invoke-HMRobocopy { [pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesFailed = 0 } }
            $bb = New-TDir 'BB'
            $st = Join-Path $bb 'Usmt\STORE\USMT'; New-Item -ItemType Directory -Path $st -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $st 'USMT.MIG'), 'alt')
            $ctx = @{ BackupPath = $bb; Account = 'DOM\u'; ToolRoot = $TestDrive; IsRemote = $true; Computer = 'HMTESTPC'; Settings = @{}; Threads = 2 }
            $r = Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })
            # alter Stand vorhanden: Warnung (bleibt waehlbar), ScanState nicht gestartet
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'aelteren Stand ein'
            Should -Invoke Invoke-HMTarget -ParameterFilter { "$Script" -match 'scanstate' } -Times 0 -Exactly
            # ohne alten Stand: Fehler
            $ctx.BackupPath = (New-TDir 'BB')
            (Backup-HMUsmt $ctx (New-TJob) ([pscustomobject]@{ Id = 'Usmt' })).Status | Should -Be 'Error'
        }
        It 'Punkt 6: Ordner unter nicht erreichbarer Quelle ist Fehler, nicht "nicht vorhanden"' {
            $prof = Join-Path $TestDrive 'profNichtDa'
            $ctx = @{ IsRemote = $false; SourceUnreachable = @($prof); Options = @{}; SyncRoots = @(); BackupPath = (New-TDir 'BF') }
            $it = [pscustomobject]@{ Name = 'Docs'; Type = 'Folder'; Path = (Join-Path $prof 'Documents') }
            $r = Backup-HMFolderItem $ctx (New-TJob) ([pscustomobject]@{ Id = 'Profile'; Name = 'Profil' }) $it @{}
            $r.Status | Should -Be 'Error'
            $r.Msg | Should -Match 'Quelle nicht erreichbar'
            $ctx.SourceUnreachable = @()
            $r2 = Backup-HMFolderItem $ctx (New-TJob) ([pscustomobject]@{ Id = 'Profile'; Name = 'Profil' }) $it @{}
            $r2.Status | Should -Be 'Skip'
            $r2.Msg | Should -Match 'nicht vorhanden'
        }
        It 'Punkt 6: Test-HMBackupSource meldet einen nicht lesbaren Profilordner einmal als Fehler' {
            $ctx = @{ IsRemote = $false; ProfilePath = (Join-Path $TestDrive 'gibtEsNicht') }
            Test-HMBackupSource $ctx (New-TJob)
            $ctx.RunResults.ToArray().Count | Should -Be 1
            $ctx.RunResults.ToArray()[0].Status | Should -Be 'Error'
            $ctx.RunResults.ToArray()[0].Items[0].Msg | Should -Match 'Quelle nicht erreichbar.*nicht gefunden'
            @($ctx.SourceUnreachable) | Should -Contain (Join-Path $TestDrive 'gibtEsNicht')
            $ok = @{ IsRemote = $false; ProfilePath = (New-TDir 'profDa') }
            Test-HMBackupSource $ok (New-TJob)
            @($ok.RunResults | Where-Object { $_ }).Count | Should -Be 0
            @($ok.SourceUnreachable | Where-Object { $_ }).Count | Should -Be 0
        }
        # Als Administrator nicht sicher belegt, dass die Verweigerung fuer das eigene Konto gleich wirkt -> dort uebersprungen
        It 'Punkt 6: Ordner in einem gesperrten Profil ist Warnung "nicht lesbar", nicht "nicht vorhanden" (echte Sperre in TestDrive)' -Skip:(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            $prof = New-TDir 'profZu'; New-Item -ItemType Directory -Path (Join-Path $prof 'Documents') -Force | Out-Null
            $me = '*' + [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            $null = & icacls.exe $prof /deny "${me}:(OI)(CI)F"
            try {
                $ctx = @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = (New-TDir 'BF') }
                $it = [pscustomobject]@{ Name = 'Docs'; Type = 'Folder'; Path = (Join-Path $prof 'Documents') }
                $r = Backup-HMFolderItem $ctx (New-TJob) ([pscustomobject]@{ Id = 'Profile'; Name = 'Profil' }) $it @{}
            } finally { $null = & icacls.exe $prof /remove:d $me }
            $r.Status | Should -Be 'Warning'
            $r.Unreadable | Should -BeTrue
            $r.Msg | Should -Match 'nicht lesbar'
            $r.Msg | Should -Not -Match 'nicht vorhanden'
        }
        It 'Punkt 6: Start-HMBackup - ein gesperrter Ordner neben gesicherten: Modul Warnung, im Restore waehlbar; ganzes Profil gesperrt: Fehler' -Skip:(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            Mock Get-HMTargetEnv { @{ WINDIR = (Join-Path $TestDrive 'win'); PROFILE = '' } }
            Mock Get-HMSyncRoots { @() }
            Mock Get-HMMachineGuid { '' }
            Mock Get-HMTargetComputerName { '' }
            Mock Dismount-HMHive { }
            Mock Set-HMBackupFolderAcl { [pscustomobject]@{ Ok = $true; Who = @('Test'); Extra = @(); Notes = @(); Unchanged = $true; Skipped = $false; Error = '' } }
            Mock Update-HMCatalogStats { 0 }
            $me = '*' + [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            $run = {
                param($prof)
                $root = New-TDir 'BKG'
                $mod = [pscustomobject]@{ Id = 'Daten'; Name = 'Daten'; Scope = 'User'; Items = @(
                    [pscustomobject]@{ Name = 'A'; Type = 'Folder'; Path = (Join-Path $prof 'A') },
                    [pscustomobject]@{ Name = 'B'; Type = 'Folder'; Path = (Join-Path $prof 'Zu\B') }) }
                $ctx = @{ Computer = $env:COMPUTERNAME; BackupPath = (Join-Path $root 'neu'); BackupRoot = $root; Options = @{ SkipSpaceCheck = $true }; Settings = @{}; Modules = @($mod)
                          ToolRoot = $TestDrive; ToolVersion = 'Test'; UserFolder = 'u'; Account = 'u'; UserSid = 'S-1-5-21-1-2-3-1001'; ProfilePath = $prof; Threads = 2 }
                $j = New-TJob
                Start-HMBackup -Ctx $ctx -Job $j
                [pscustomobject]@{ Result = $j.Result; Path = $ctx.BackupPath }
            }
            # (a) A lesbar, B liegt unter einem gesperrten Ordner: Modul Warnung, Backup Warnung, Modul im Restore waehlbar
            $p1 = New-TDir 'profA'; New-Item -ItemType Directory -Path (Join-Path $p1 'A'), (Join-Path $p1 'Zu\B') -Force | Out-Null; [System.IO.File]::WriteAllText((Join-Path $p1 'A\a.txt'), 'x')
            $null = & icacls.exe (Join-Path $p1 'Zu') /deny "${me}:(OI)(CI)F"
            try { $o1 = & $run $p1 } finally { $null = & icacls.exe (Join-Path $p1 'Zu') /remove:d $me }
            $m1 = @($o1.Result.Modules | Where-Object { $_.Id -eq 'Daten' })[0]
            $m1.Status | Should -Be 'Warning'
            $o1.Result.Status | Should -Be 'Warning'
            @((Read-HMBackupInfo -Path $o1.Path -Modules @()).Modules) | Should -Contain 'Daten'
            # (b) ganzes Profil gesperrt: alle Ordner nicht lesbar -> Modul Fehler, Backup Fehler
            $p2 = New-TDir 'profB'; New-Item -ItemType Directory -Path (Join-Path $p2 'A'), (Join-Path $p2 'Zu\B') -Force | Out-Null
            $null = & icacls.exe $p2 /deny "${me}:(OI)(CI)F"
            try { $o2 = & $run $p2 } finally { $null = & icacls.exe $p2 /remove:d $me }
            @($o2.Result.Modules | Where-Object { $_.Id -eq 'Daten' })[0].Status | Should -Be 'Error'
            $o2.Result.Status | Should -Be 'Error'
            @((Read-HMBackupInfo -Path $o2.Path -Modules @()).Modules) | Should -Not -Contain 'Daten'
        }
        It 'Punkt 6: fehlendes Laufwerk (z. B. abgesteckter Stick) bleibt "nicht vorhanden"' {
            Mock Get-HMPathUnreachableReason { 'Das Laufwerk wurde nicht gefunden.' }
            $ctx = @{ IsRemote = $false; SourceUnreachable = @(); Options = @{}; SyncRoots = @(); BackupPath = (New-TDir 'BF') }
            $it = [pscustomobject]@{ Name = 'FOLDER1'; Type = 'Folder'; Path = (Join-Path $TestDrive 'stickWeg\Daten') }
            $r = Backup-HMFolderItem $ctx (New-TJob) ([pscustomobject]@{ Id = 'ExtraFolders'; Name = 'Zusaetzliche Ordner' }) $it @{}
            $r.Status | Should -Be 'Skip'
            $r.Msg | Should -Match 'nicht vorhanden'
        }
        It 'Punkt 6: nur Computer-Module gewaehlt - Profilordner wird nicht geprueft' {
            $mods = @([pscustomobject]@{ Id = 'DataC'; Name = 'Daten auf C:'; Scope = 'Machine'; Items = @([pscustomobject]@{ Name = 'C'; Type = 'Folder'; Path = '{SYSTEMDRIVE}\' }) })
            $ctx = @{ IsRemote = $false; ProfilePath = (Join-Path $TestDrive 'gibtEsNicht2'); Modules = $mods; Options = @{} }
            Test-HMBackupSource $ctx (New-TJob)
            @($ctx.RunResults | Where-Object { $_ }).Count | Should -Be 0
            @($ctx.SourceUnreachable | Where-Object { $_ }).Count | Should -Be 0
            # Computer-Modul mit Profil-Pfad (z. B. Schriftarten des Benutzers) zaehlt als Benutzer-Daten
            $ctx.Modules = @([pscustomobject]@{ Id = 'Fonts'; Name = 'Schriftarten'; Scope = 'Machine'; Items = @([pscustomobject]@{ Name = 'F'; Type = 'Folder'; Path = '{LOCALAPPDATA}\Microsoft\Windows\Fonts' }) })
            Test-HMBackupSource $ctx (New-TJob)
            @($ctx.RunResults | Where-Object { $_.Status -eq 'Error' }).Count | Should -Be 1
        }
        It 'Punkt 6: Profilordner vorhanden, aber nicht auflistbar - Warnung, kein Gesamtfehler' {
            $prof = New-TDir 'profGesperrt'
            Mock Get-HMPathUnreachableReason { '' }
            Mock Get-HMPathUnreachableReason { 'Zugriff verweigert' } -ParameterFilter { $Path -eq $prof }
            $ctx = @{ IsRemote = $false; ProfilePath = $prof; Modules = @([pscustomobject]@{ Id = 'Profile'; Name = 'Profil'; Scope = 'User'; Items = @() }); Options = @{} }
            Test-HMBackupSource $ctx (New-TJob)
            $e = @($ctx.RunResults | Where-Object { $_ })
            $e.Count | Should -Be 1
            $e[0].Status | Should -Be 'Warning'
            $e[0].Items[0].Msg | Should -Match 'nicht auflistbar'
            @($ctx.SourceUnreachable | Where-Object { $_ }).Count | Should -Be 0
        }
        It 'Punkt 6: Start-HMBackup - nicht erreichbares Profil macht das Backup zum Fehler, Eintrag in RunIssues statt in Modules' {
            Mock Get-HMTargetEnv { @{ WINDIR = (Join-Path $TestDrive 'win'); PROFILE = '' } }
            Mock Get-HMSyncRoots { @() }
            Mock Get-HMMachineGuid { '' }
            Mock Get-HMTargetComputerName { '' }
            Mock Dismount-HMHive { }
            Mock Set-HMBackupFolderAcl { [pscustomobject]@{ Ok = $true; Who = @('Test'); Extra = @(); Notes = @(); Unchanged = $true; Skipped = $false; Error = '' } }
            Mock Update-HMCatalogStats { 0 }
            $bp = Join-Path (New-TDir 'BKS') 'neu'
            $ctx = @{ Computer = $env:COMPUTERNAME; BackupPath = $bp; BackupRoot = (Split-Path $bp -Parent); Modules = @([pscustomobject]@{ Id = 'Leer'; Name = 'Benutzer leer'; Scope = 'User'; Items = @() }); Options = @{ SkipSpaceCheck = $true }; Settings = @{}
                      ToolRoot = $TestDrive; ToolVersion = 'Test'; UserFolder = 'u'; Account = 'u'; UserSid = 'S-1-5-21-1-2-3-1001'; ProfilePath = (Join-Path $TestDrive 'profFehlt'); Threads = 2 }
            $j = New-TJob
            Start-HMBackup -Ctx $ctx -Job $j
            $j.Result.Status | Should -Be 'Error'
            @($j.Result.Modules | Where-Object { $_.Id -eq 'Source' }).Count | Should -Be 0
            @($j.Result.RunIssues | Where-Object { $_.Id -eq 'Source' -and $_.Status -eq 'Error' }).Count | Should -Be 1
            $mf = Get-Content -LiteralPath (Join-Path $bp 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $mf.Status | Should -Be 'Error'
            @($mf.Modules | Where-Object { $_ -and $_.Id -eq 'Source' }).Count | Should -Be 0
            Get-Content -LiteralPath (Join-Path $bp 'HUMig.log') -Raw -Encoding UTF8 | Should -Match 'Quelle nicht erreichbar'
        }
        It 'Punkt 5 (Backup): fortlaufend - nur ein als unbrauchbar markierter USMT-Stand wird abgewertet, die Markierung bleibt bis zu einem neuen Stand' {
            Mock Get-HMTargetEnv { @{ WINDIR = (Join-Path $TestDrive 'win'); PROFILE = '' } }
            Mock Get-HMSyncRoots { @() }
            Mock Get-HMMachineGuid { '' }
            Mock Get-HMTargetComputerName { '' }
            Mock Dismount-HMHive { }
            Mock Set-HMBackupFolderAcl { [pscustomobject]@{ Ok = $true; Who = @('Test'); Extra = @(); Notes = @(); Unchanged = $true; Skipped = $false; Error = '' } }
            Mock Update-HMCatalogStats { 0 }
            Mock Backup-HMUsmt { $script:TPrevUsable = $Ctx.PrevUsmtUsable; [pscustomobject]@{ Name = 'Usmt'; Status = 'Error'; Msg = 'USMT nicht gefunden'; Bytes = 0; Source = '' } }
            $run = {
                param($prevUsmt)
                $root = New-TDir 'BKF'; $old = Join-Path $root 'alt'; New-Item -ItemType Directory -Path $old -Force | Out-Null
                @{ Created = '2026-11-20 10:00:00'; SourceComputer = $env:COMPUTERNAME; UserName = 'u'; UserSid = 'S-1-5-21-1-2-3-1001'; Status = 'Error'; Modules = @($prevUsmt) } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $old 'manifest.json') -Encoding UTF8
                $ctx = @{ Computer = $env:COMPUTERNAME; BackupPath = (Join-Path $root 'neu'); ExistingBackup = $old; BackupRoot = $root; Options = @{ SkipSpaceCheck = $true }; Settings = @{}
                          Modules = @([pscustomobject]@{ Id = 'Usmt'; Name = 'Windows-Einstellungen (USMT)'; Scope = 'User'; Items = @([pscustomobject]@{ Name = 'Usmt'; Type = 'Builtin'; Handler = 'Usmt' }) })
                          ToolRoot = $TestDrive; ToolVersion = 'Test'; UserFolder = 'u'; Account = 'u'; UserSid = 'S-1-5-21-1-2-3-1001'; ProfilePath = (New-TDir 'profF'); Threads = 2 }
                $j = New-TJob
                Start-HMBackup -Ctx $ctx -Job $j
                $j.Result
            }
            # voriger Lauf: USMT nicht gefunden (Fehler, Stand unberuehrt) - alter Stand bleibt brauchbar
            $null = & $run ([pscustomobject]@{ Id = 'Usmt'; Name = 'USMT'; Status = 'Error'; Items = @() })
            $script:TPrevUsable | Should -BeTrue
            # voriger Lauf: Stand als unbrauchbar markiert - nicht brauchbar, und die Markierung wird weitergegeben
            $res = & $run ([pscustomobject]@{ Id = 'Usmt'; Name = 'USMT'; Status = 'Error'; MigState = 'Unusable'; Items = @() })
            $script:TPrevUsable | Should -BeFalse
            @($res.Modules | Where-Object { $_.Id -eq 'Usmt' })[0].MigState | Should -Be 'Unusable'
            # wirft Backup-HMUsmt (z. B. Verbindung weg), bleibt die Markierung trotzdem erhalten
            Mock Backup-HMUsmt { throw 'Verbindung weg' }
            $res2 = & $run ([pscustomobject]@{ Id = 'Usmt'; Name = 'USMT'; Status = 'Error'; MigState = 'Unusable'; Items = @() })
            @($res2.Modules | Where-Object { $_.Id -eq 'Usmt' })[0].MigState | Should -Be 'Unusable'
        }
        It 'Punkt 7 (Backup): Vergleich nicht moeglich ergibt Warnung statt vollstaendig' {
            Mock Invoke-HMRobocopy { [pscustomobject]@{ ExitCode = 16; Level = 'Error'; FilesCopied = 0; BytesCopied = 0; HaveDirs = $false } }
            $map = @([pscustomobject]@{ Module = 'M'; Name = 'I'; Src = (Join-Path $TestDrive 'q1'); Dst = (Join-Path $TestDrive 'nichtDa'); Files = @(); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $false })
            $v = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v.Status | Should -Be 'Warning'
            $v.Problem | Should -Match 'Vergleich nicht moeglich'
        }
        It 'Punkt 7 (Backup): keine geeignete Datei fuer die Stichprobe ist nur ein Hinweis, Status bleibt OK' {
            $src = New-TDir 'q2'; $dst = New-TDir 'd2'
            [System.IO.File]::WriteAllText((Join-Path $dst 'a.txt'), 'nur im Backup')
            [System.IO.File]::WriteAllText((Join-Path $dst 'b.txt'), 'alt'); [System.IO.File]::WriteAllText((Join-Path $src 'b.txt'), 'seit dem Kopieren geaendert')
            $map = @([pscustomobject]@{ Module = 'M'; Name = 'I'; Src = $src; Dst = $dst; Files = @(); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $false })
            $v = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v.Status | Should -Be 'OK'
            $v.Problem | Should -BeNullOrEmpty
            $v.Note | Should -Match 'keine geeignete Datei'
            # gleiche Datei an Quelle und im Backup: Stichprobe geprueft, OK
            Copy-Item -LiteralPath (Join-Path $dst 'a.txt') -Destination (Join-Path $src 'a.txt')
            $v2 = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v2.Status | Should -Be 'OK'
            $v2.Sampled | Should -Be 1
        }
        It 'Punkt 7 (Backup): geeignete Stichprobe nicht lesbar oder Quelle weg ergibt Warnung' {
            $src = New-TDir 'q3'; $dst = New-TDir 'd3'
            [System.IO.File]::WriteAllText((Join-Path $src 'c.txt'), 'gleich')
            Copy-Item -LiteralPath (Join-Path $src 'c.txt') -Destination (Join-Path $dst 'c.txt')
            $map = @([pscustomobject]@{ Module = 'M'; Name = 'I'; Src = $src; Dst = $dst; Files = @(); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $false })
            $lock = [System.IO.File]::Open((Join-Path $src 'c.txt'), 'Open', 'Read', 'None')
            try { $v = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5 } finally { $lock.Dispose() }
            $v.Status | Should -Be 'Warning'
            $v.Problem | Should -Match 'nicht lesbar'
            $map[0].Src = (Join-Path $TestDrive 'quelleWeg')
            $v2 = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v2.Status | Should -Be 'Warning'
            $v2.Problem | Should -Match 'Quelle nicht erreichbar'
        }
        It 'Punkt 7 (Backup): Robocopy-Zusammenfassung nicht erkannt bei Exitcode unter 8 ist nur ein Hinweis' {
            Mock Invoke-HMRobocopy { [pscustomobject]@{ ExitCode = 1; Level = 'OK'; FilesCopied = 0; BytesCopied = 0; HaveDirs = $false } }
            $map = @([pscustomobject]@{ Module = 'M'; Name = 'I'; Src = (Join-Path $TestDrive 'q1'); Dst = (Join-Path $TestDrive 'nichtDa'); Files = @(); XD = @(); XF = @(); NoHidden = $false; NoRecurse = $false })
            $v = Test-HMBackupIntegrity @{ Threads = 2 } (New-TJob) $map 5
            $v.Status | Should -Be 'OK'
            $v.Problem | Should -BeNullOrEmpty
            $v.Note | Should -Match 'nicht auswertbar'
            $v.Unparsed | Should -Be 1
        }
        It 'Punkt 8: WLAN ohne gespeicherte Profile ist kein Fehler, mit Profilen und ohne Export eine Warnung' {
            $script:TWx = New-TDir 'wxLeer'
            Mock Invoke-HMTarget { [pscustomobject]@{ Dir = $script:TWx; Code = 1; Text = 'kein Profil'; Profiles = 0 } }
            $ctx = @{ BackupPath = (New-TDir 'BW'); IsRemote = $false; Settings = @{ WlanExportClearKey = $false } }
            $r = Backup-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Wlan'; Name = 'WLAN' }) ([pscustomobject]@{ Name = 'Wlan'; Type = 'Builtin'; Handler = 'Wlan' }) @{}
            $r.Status | Should -Be 'Skip'
            $r.Msg | Should -Match 'keine WLAN-Profile'
            $script:TWx = New-TDir 'wxLeer2'
            Mock Invoke-HMTarget { [pscustomobject]@{ Dir = $script:TWx; Code = 1; Text = 'Fehler'; Profiles = 2 } }
            (Backup-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Wlan'; Name = 'WLAN' }) ([pscustomobject]@{ Name = 'Wlan'; Type = 'Builtin'; Handler = 'Wlan' }) @{}).Status | Should -Be 'Warning'
            # Zahl der Profile nicht feststellbar (-1): netsh-Fehler bleibt Warnung, ohne Fehler und ohne Dateien Skip
            $script:TWx = New-TDir 'wxLeer3'
            Mock Invoke-HMTarget { [pscustomobject]@{ Dir = $script:TWx; Code = 1; Text = 'Fehler'; Profiles = -1 } }
            $r3 = Backup-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Wlan'; Name = 'WLAN' }) ([pscustomobject]@{ Name = 'Wlan'; Type = 'Builtin'; Handler = 'Wlan' }) @{}
            $r3.Status | Should -Be 'Warning'
            $r3.Msg | Should -Match 'nicht feststellbar'
            $script:TWx = New-TDir 'wxLeer4'
            Mock Invoke-HMTarget { [pscustomobject]@{ Dir = $script:TWx; Code = 0; Text = ''; Profiles = -1 } }
            (Backup-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Wlan'; Name = 'WLAN' }) ([pscustomobject]@{ Name = 'Wlan'; Type = 'Builtin'; Handler = 'Wlan' }) @{}).Status | Should -Be 'Skip'
        }
        It 'Punkt 7 (Restore): Kontrolle nicht moeglich ergibt Warnung im Eintrag' {
            Mock Test-HMRestoredItem { [pscustomobject]@{ Missing = 0; Error = 'Robocopy-Code 16' } }
            $src = New-TDir 'rs'; $dst = Join-Path $TestDrive 'rd'
            $ctx = @{ UserMode = $true; IsRemote = $false; Options = @{ VerifyAfter = $true }; Threads = 2; ProfilePath = ''; Backup = [pscustomobject]@{ Manifest = $null }; VerifyFailed = @(); VerifiedDirs = 0 }
            $r = Restore-HMFolderItem -Ctx $ctx -Job (New-TJob) -Module ([pscustomobject]@{ Id = 'M'; Name = 'M' }) -Item ([pscustomobject]@{ Name = 'I'; Type = 'Folder'; Path = $dst }) -TEnv @{} -SourceOverride $src -DestOverride $dst
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'Kontrolle nicht moeglich'
            @($ctx.VerifyFailed).Count | Should -Be 1
        }
        It 'Punkt 4: Anmelde-Aufgabe ohne Kontonamen wird eingetragen und meldet nicht eingerichtet' {
            $ctx = @{ LogonActions = @('# Drucker'); Account = ''; UserMode = $false }
            $ok = Register-HMLogonTask $ctx (New-TJob)
            $ok | Should -BeFalse
            @($ctx.RunResults | Where-Object { $_.Id -eq 'LogonActions' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
        }
        It 'Punkt 4: Drucker-Restore meldet sich als abhaengig von der Anmelde-Aktion' {
            $ctx = New-TRestoreCtx @()
            $ctx.LogonActions = @(); $ctx.LogonDependents = @()
            $d = Join-Path $ctx.Backup.Path 'Printers'; New-Item -ItemType Directory -Path $d -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $d 'printers.json') -Value '{"Connections":["\\\\srv\\drucker1"],"Default":null}' -Encoding UTF8
            $r = Restore-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Printers'; Name = 'Netzwerkdrucker' }) ([pscustomobject]@{ Name = 'PrinterConnections'; Type = 'Builtin'; Handler = 'PrinterConnections' }) @{}
            $r.Status | Should -Be 'OK'
            @($ctx.LogonDependents) | Should -Contain 'Printers'
        }
        It 'Punkt 4: Nach-Skript nicht gefunden bzw. unsicher wird eingetragen (Warnung bzw. Fehler)' {
            Mock Invoke-HMTarget { @() }
            $ctx = @{ PostOptions = @{ PostScript = (Join-Path $TestDrive 'fehlt.ps1') }; UserSid = '' }
            Invoke-HMPostRestore $ctx (New-TJob)
            @($ctx.RunResults | Where-Object { $_.Id -eq 'PostScript' -and $_.Status -eq 'Warning' }).Count | Should -Be 1
            $ps = Join-Path $TestDrive 'nach.ps1'; Set-Content -LiteralPath $ps -Value '# leer'
            Mock Get-HMWritableByNonAdmins { 'Jeder' }
            $ctx2 = @{ PostOptions = @{ PostScript = $ps }; UserSid = '' }
            Invoke-HMPostRestore $ctx2 (New-TJob)
            @($ctx2.RunResults | Where-Object { $_.Id -eq 'PostScript' -and $_.Status -eq 'Error' }).Count | Should -Be 1
        }
        It 'Punkt 8: Treiber-Restore wertet den pnputil-Code aus' {
            Mock Invoke-HMTarget { 'C:\Windows' } -ParameterFilter { "$Script" -match 'windir' }
            Mock Invoke-HMTarget { [pscustomobject]@{ Code = 5; Text = 'Fehler beim Installieren' } } -ParameterFilter { "$Script" -match 'pnputil' }
            $ctx = New-TRestoreCtx @()
            New-Item -ItemType Directory -Path (Join-Path $ctx.Backup.Path 'Drivers\DRIVERS') -Force | Out-Null
            $r = Restore-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Drivers'; Name = 'Treiber' }) ([pscustomobject]@{ Name = 'Drivers'; Type = 'Builtin'; Handler = 'Drivers' }) @{}
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'pnputil Code 5'
            Mock Invoke-HMTarget { [pscustomobject]@{ Code = 3010; Text = 'Neustart' } } -ParameterFilter { "$Script" -match 'pnputil' }
            (Restore-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Drivers'; Name = 'Treiber' }) ([pscustomobject]@{ Name = 'Drivers'; Type = 'Builtin'; Handler = 'Drivers' }) @{}).Status | Should -Be 'OK'
        }
        It 'Punkt 8: WLAN-Export mit netsh-Fehler ist Warnung' {
            $wx = New-TDir 'wx'; Set-Content -LiteralPath (Join-Path $wx 'WLAN-Test.xml') -Value '<x/>'
            $script:TWx = $wx
            Mock Invoke-HMTarget { [pscustomobject]@{ Dir = $script:TWx; Code = 1; Text = 'Fehler' } }
            $ctx = @{ BackupPath = (New-TDir 'BW'); IsRemote = $false; Settings = @{ WlanExportClearKey = $false } }
            $r = Backup-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Wlan'; Name = 'WLAN' }) ([pscustomobject]@{ Name = 'Wlan'; Type = 'Builtin'; Handler = 'Wlan' }) @{}
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'netsh Code 1'
            Test-Path -LiteralPath (Join-Path $ctx.BackupPath 'Wlan\WLAN-Test.xml') | Should -BeTrue
        }
        It 'Punkt 8: Schriftarten, die nicht kopiert werden koennen, ergeben eine Warnung' {
            Mock Invoke-HMTarget { @() }
            Mock Copy-Item { throw 'Datei in Verwendung' }
            $ctx = New-TRestoreCtx @()
            $fd = Join-Path $ctx.Backup.Path 'Fonts\FONTS'; New-Item -ItemType Directory -Path $fd -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $fd 'HMTestFont.ttf') -Value 'x'
            $r = Restore-HMBuiltin $ctx (New-TJob) ([pscustomobject]@{ Id = 'Fonts'; Name = 'Schriftarten' }) ([pscustomobject]@{ Name = 'Fonts'; Type = 'Builtin'; Handler = 'Fonts' }) @{ WINDIR = (Join-Path $TestDrive 'win') }
            $r.Status | Should -Be 'Warning'
            $r.Msg | Should -Match 'HMTestFont.ttf'
        }
    }
}

