#Requires -Version 5.1
# Pester-Tests (Pester 5): Testmeldung der Handy-Fernbedienung und Rueckmeldung des Service Workers.
# Kein Netz: der Versand an den Push-Dienst ist durch eine Attrappe ersetzt, Anfragen laufen direkt ueber Get-HMRemoteResponse.

BeforeAll {
    $script:Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
    . (Join-Path $script:Root 'Functions\Remote-Core.ps1')
    . (Join-Path $script:Root 'Functions\Remote-Web.ps1')
    . (Join-Path $script:Root 'Functions\UI-Remote.ps1')
    # Out-Console steckt im Hauptskript (HUMig.ps1): Ausgabe der Oberflaeche aufzeichnen
    function Out-Console([string]$Msg, [string]$Lvl = 'Info') { $script:Out += , @($Lvl, $Msg) }
    $script:T0 = Get-Date '2026-12-18 10:00:00'
    function Invoke-HMPtReq($S, [string]$Method, [string]$Path, $Body = $null, [string]$Token = '', [int]$Sec = 0) {
        $b = if ($null -ne $Body) { $Body | ConvertTo-Json -Compress } else { '' }
        return (Get-HMRemoteResponse $S @{ Method = $Method; Path = $Path; Query = @{}; Auth = $(if ($Token) { "Bearer $Token" } else { '' }); Origin = 'https://10.0.0.5:8443'; Host = '10.0.0.5:8443'; Body = $b; Ip = '10.0.0.9'; Now = $script:T0.AddSeconds($Sec) })
    }
    function New-HMPtState {
        $S = New-HMRemoteState
        $S.Pc = 'TESTPC'; $S.Version = '9.9.9'; $S.PushKey = 'BPUBKEY'
        $code = Open-HMRemotePairing $S
        $script:Tok = ((Invoke-HMPtReq $S 'POST' '/api/pair' @{ code = $code; name = 'Testhandy' }).Text | ConvertFrom-Json).token
        $script:Hash = Get-HMRemoteHash $script:Tok
        [void]$S.Events.Dequeue()   # Paired
        return $S
    }
    $script:Ep1 = 'https://fcm.googleapis.com/fcm/send/abo-eins'
    $script:Ep2 = 'https://fcm.googleapis.com/fcm/send/abo-zwei'
}

Describe 'Testmeldung vom Handy (/api/push/test)' {
    It 'nur mit Token, nur mit Schluessel am PC, nur mit eingeschalteten Benachrichtigungen' {
        $S = New-HMPtState
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 }).Code | Should -Be 401
        (Invoke-HMPtReq $S 'GET' '/api/push/test' -Token $script:Tok).Code | Should -Be 405
        # ohne Abo am PC und ohne gueltiges Abo der Seite: abgelehnt, nichts angefordert
        $r = Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = ''; local = 'ausgeloest'; perm = 'granted' } -Token $script:Tok
        $r.Code | Should -Be 409; $r.Log | Should -Match 'kein Abo'
        $S.PushTests.Count | Should -Be 0
        $S.PushKey = ''
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 } -Token $script:Tok).Code | Should -Be 409
    }
    It 'gleiches Abo: Anforderung fuer genau dieses Handy, Protokoll nennt Abo, direkte Meldung und Berechtigung' {
        $S = New-HMPtState
        $S.Devices[$script:Hash].PushEndpoint = $script:Ep1
        $r = Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1; local = 'ausgeloest'; perm = 'granted' } -Token $script:Tok
        $r.Code | Should -Be 202
        ($r.Text | ConvertFrom-Json).updated | Should -BeFalse
        $S.PushTests.Count | Should -Be 1
        $q = $S.PushTests.Peek(); $q.Hash | Should -Be $script:Hash; $q.Name | Should -Be 'Testhandy'
        $r.Log | Should -Match 'Testmeldung angefordert \(Testhandy\) - Abo: passt, direkte Meldung am Handy: ausgeloest, Berechtigung: granted'
        $S.DevDirty = $false
        # zweite Anforderung innerhalb von 10 s: abgelehnt; danach wieder moeglich
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 } -Token $script:Tok -Sec 5).Code | Should -Be 429
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 } -Token $script:Tok -Sec 11).Code | Should -Be 202
        $S.DevDirty | Should -BeFalse
    }
    It 'zwei Handys kurz nacheinander: beide Anforderungen bleiben erhalten' {
        $S = New-HMPtState
        $S.Devices[$script:Hash].PushEndpoint = $script:Ep1
        $code = Open-HMRemotePairing $S
        $tok2 = ((Invoke-HMPtReq $S 'POST' '/api/pair' @{ code = $code; name = 'Zweites' }).Text | ConvertFrom-Json).token
        $S.Devices[(Get-HMRemoteHash $tok2)].PushEndpoint = $script:Ep2
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 } -Token $script:Tok).Code | Should -Be 202
        (Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep2 } -Token $tok2).Code | Should -Be 202
        @($S.PushTests.ToArray() | ForEach-Object { $_.Name }) -join ',' | Should -Be 'Testhandy,Zweites'
    }
    It 'anderes Abo der Seite wird uebernommen, fremde Adresse nie' {
        $S = New-HMPtState
        $S.Devices[$script:Hash].PushEndpoint = $script:Ep1
        $r = Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep2 } -Token $script:Tok
        $r.Code | Should -Be 202; ($r.Text | ConvertFrom-Json).updated | Should -BeTrue
        $r.Log | Should -Match 'Abo: erneuert'
        $S.Devices[$script:Hash].PushEndpoint | Should -Be $script:Ep2
        $S.DevDirty | Should -BeTrue
        $r = Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = 'https://10.0.0.1/hook' } -Token $script:Tok -Sec 20
        $r.Code | Should -Be 202; $r.Log | Should -Match 'Abo: keins auf der Seite'
        $S.Devices[$script:Hash].PushEndpoint | Should -Be $script:Ep2
    }
    It 'Werte vom Handy werden entschaerft und gekuerzt, unbekannte Berechtigung als ?' {
        $S = New-HMPtState
        $S.Devices[$script:Hash].PushEndpoint = $script:Ep1
        $r = Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1; local = ("Fehler`r`n2026-01-01 gefaelscht" + ('x' * 500)); perm = 'alles<script>' } -Token $script:Tok
        $r.Log | Should -Not -Match '[\r\n]'
        $r.Log | Should -Match 'Berechtigung: \?$'
        $r.Log.Length | Should -BeLessThan 400
    }
}

Describe 'Rueckmeldung des Service Workers (/api/push/ack)' {
    It 'angekommen und angezeigt: Protokoll, Ereignis fuer die Konsole, Ergebnis fuer die Seite' {
        $S = New-HMPtState
        $r = Invoke-HMPtReq $S 'POST' '/api/push/ack' @{ shown = $true; err = ''; pc = $true; perm = 'granted'; v = '2.1.44' } -Token $script:Tok
        $r.Code | Should -Be 200
        $r.Log | Should -Be 'Push angekommen (Testhandy): Meldung angezeigt, Stand vom PC geholt, Berechtigung: granted, Service Worker 2.1.44'
        $ev = $S.Events.Dequeue(); $ev.Kind | Should -Be 'PushAck'; $ev.Shown | Should -BeTrue
        $j = (Invoke-HMPtReq $S 'GET' '/api/push' -Token $script:Tok -Sec 4).Text | ConvertFrom-Json
        $j.test.ack.shown | Should -BeTrue; $j.test.ack.age | Should -Be 4; $j.test.ack.pc | Should -BeTrue
        $j.test.sent | Should -BeNullOrEmpty
        # nach 5 Minuten nicht mehr gezeigt
        ((Invoke-HMPtReq $S 'GET' '/api/push' -Token $script:Tok -Sec 301).Text | ConvertFrom-Json).test.ack | Should -BeNullOrEmpty
    }
    It 'Anzeige gescheitert: Fehlertext entschaerft, falsche Werte ersetzt' {
        $S = New-HMPtState
        $r = Invoke-HMPtReq $S 'POST' '/api/push/ack' @{ shown = 'true'; err = "TypeError: keine Berechtigung`nzweite Zeile"; pc = 1; perm = 'x'; v = 'abc' } -Token $script:Tok
        $r.Code | Should -Be 200
        $r.Log | Should -Match 'Anzeige gescheitert: TypeError: keine Berechtigung zweite Zeile, Stand vom PC nicht geholt, Berechtigung: \?, Service Worker \?$'
        $S.Devices[$script:Hash].PushAck.Shown | Should -BeFalse
        (Invoke-HMPtReq $S 'POST' '/api/push/ack' @{ shown = $true } -Token '').Code | Should -Be 401
        (Invoke-HMPtReq $S 'GET' '/api/push/ack' -Token $script:Tok).Code | Should -Be 405
    }
    It 'eine neue Testmeldung loescht das alte Ergebnis' {
        $S = New-HMPtState
        $S.Devices[$script:Hash].PushEndpoint = $script:Ep1
        [void](Invoke-HMPtReq $S 'POST' '/api/push/ack' @{ shown = $true; pc = $true } -Token $script:Tok)
        $S.Devices[$script:Hash].PushLast = @{ Code = 201; Err = ''; At = $script:T0 }
        [void](Invoke-HMPtReq $S 'POST' '/api/push/test' @{ endpoint = $script:Ep1 } -Token $script:Tok -Sec 1)
        $j = (Invoke-HMPtReq $S 'GET' '/api/push' -Token $script:Tok -Sec 2).Text | ConvertFrom-Json
        $j.test.ack | Should -BeNullOrEmpty; $j.test.sent | Should -BeNullOrEmpty
    }
}

Describe 'Abgleich des Abos beim Oeffnen von Mehr (/api/push mit sync)' {
    It 'gleiches Abo ohne Protokollzeile, anderes Abo uebernommen und vermerkt, Einschalten wie bisher' {
        $S = New-HMPtState
        $r = Invoke-HMPtReq $S 'POST' '/api/push' @{ endpoint = $script:Ep1 } -Token $script:Tok
        $r.Code | Should -Be 200; $r.Log | Should -Be 'Push-Meldungen an: Testhandy'
        $S.DevDirty = $false
        $r = Invoke-HMPtReq $S 'POST' '/api/push' @{ endpoint = $script:Ep1; sync = $true } -Token $script:Tok
        $r.Code | Should -Be 200; $r.Log | Should -Be ''
        $S.DevDirty | Should -BeFalse
        $r = Invoke-HMPtReq $S 'POST' '/api/push' @{ endpoint = $script:Ep2; sync = $true } -Token $script:Tok
        $r.Log | Should -Match 'Push-Abo erneuert'
        $S.Devices[$script:Hash].PushEndpoint | Should -Be $script:Ep2
        (Invoke-HMPtReq $S 'POST' '/api/push' @{ endpoint = 'https://10.0.0.1/x'; sync = $true } -Token $script:Tok).Code | Should -Be 400
        $S.Devices[$script:Hash].PushEndpoint | Should -Be $script:Ep2
    }
}

Describe 'Versand am PC (Send-HMRemotePush -Only, Update-HMRemotePushRuns)' {
    BeforeEach {
        $script:Out = @()
        # Attrappen: keine Schluessel, kein Netz
        function Get-HMRemotePushRequests($Devices, $Vapid) {
            return ,@(@($Devices.Keys) | Sort-Object | ForEach-Object { @{ Hash = $_; Name = "$($Devices[$_].Name)"; Url = "$($Devices[$_].PushEndpoint)"; Auth = 'x' } })
        }
        $script:HMPushSendScript = { param($Reqs) foreach ($q in @($Reqs)) { @{ Hash = $q.Hash; Name = $q.Name; Url = $q.Url; Code = 201; Error = '' } } }
        $script:HMPushVapid = @{ Public = 'x' }
        $script:HMPushRuns.Clear()
    }
    AfterEach { $script:HMRemote = $null; $script:HMPushVapid = $null }
    It 'Testmeldung geht nur an das angefragte Handy, Antwort des Push-Dienstes steht danach fuer die Seite bereit' {
        $S = New-HMRemoteState
        $S.Devices['a' * 64] = @{ Id = 'a1'; Name = 'Handy A'; PushEndpoint = $script:Ep1 }
        $S.Devices['b' * 64] = @{ Id = 'b1'; Name = 'Handy B'; PushEndpoint = $script:Ep2 }
        $script:HMRemote = @{ S = $S }
        Send-HMRemotePush -Text 'Testmeldung' -Only ('b' * 64)
        $script:HMPushRuns.Count | Should -Be 1
        $run = $script:HMPushRuns[0]
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $run.Handle.IsCompleted -and $sw.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 50 }
        Update-HMRemotePushRuns
        $ok = @($script:Out | Where-Object { $_[1] -match 'abgegeben' })
        $ok.Count | Should -Be 1
        $ok[0][1] | Should -Match "an 'Handy B'"
        $S.Devices['b' * 64].PushLast.Code | Should -Be 201
        $S.Devices['a' * 64].PushLast | Should -BeNullOrEmpty
        $S.Notice.Text | Should -Be 'Testmeldung'
        $S.Notice.Test | Should -BeTrue
    }
    It 'Testtext und echte Meldungen werden nicht zusammengelegt' {
        $S = New-HMRemoteState
        $script:HMRemote = @{ S = $S }
        Send-HMRemotePush -Text 'Backup - erfolgreich'
        Send-HMRemotePush -Text 'Testmeldung' -Only ('c' * 64)
        $S.Notice.Text | Should -Be 'Testmeldung'
        Send-HMRemotePush -Text 'Restore - erfolgreich'
        $S.Notice.Text | Should -Be 'Restore - erfolgreich'
        $S.Notice.Test | Should -BeFalse
        # echte Meldungen kurz hintereinander werden weiter gesammelt
        Send-HMRemotePush -Text 'App-Updates - erfolgreich'
        $S.Notice.Text | Should -Be "Restore - erfolgreich`nApp-Updates - erfolgreich"
    }
    It 'ohne Abo beim angefragten Handy: nichts gesendet, eigene Konsolenzeile' {
        $S = New-HMRemoteState
        $S.Devices['a' * 64] = @{ Id = 'a1'; Name = 'Handy A'; PushEndpoint = $script:Ep1 }
        $script:HMRemote = @{ S = $S }
        Send-HMRemotePush -Text 'Testmeldung' -Only ('c' * 64)
        $script:HMPushRuns.Count | Should -Be 0
        @($script:Out | Where-Object { $_[1] -match 'Testmeldung nicht gesendet' }).Count | Should -Be 1
    }
    It 'Rueckmeldung des Handys erscheint in der Konsole (angezeigt oder gescheitert)' {
        $S = New-HMRemoteState
        $S.Events.Enqueue(@{ Kind = 'PushAck'; Name = 'Handy A'; Shown = $true; Err = '' })
        $S.Events.Enqueue(@{ Kind = 'PushAck'; Name = 'Handy B'; Shown = $false; Err = 'TypeError: x' })
        Show-HMRemoteEvents $S
        $script:Out[0][0] | Should -Be 'Success'; $script:Out[0][1] | Should -Match "Push bei 'Handy A' angekommen, Meldung angezeigt"
        $script:Out[1][0] | Should -Be 'Warning'; $script:Out[1][1] | Should -Match 'Anzeige gescheitert: TypeError: x'
    }
}

Describe 'Seite und Service Worker' {
    It 'Knopf Testmeldung im Reiter Mehr, Abgleich des Abos, Rueckmeldung nach jedem Push ohne Inhalt der Nachricht' {
        $f = Get-HMRemoteWebFiles -Version '2.1.44' -Pc 'PC'
        $html = [Text.Encoding]::UTF8.GetString($f['/index.html'].Bytes)
        $js = [Text.Encoding]::UTF8.GetString($f['/app.js'].Bytes); $sw = [Text.Encoding]::UTF8.GetString($f['/sw.js'].Bytes)
        $html | Should -Match 'id="nTest"'; $html | Should -Match 'id="nRes"'
        $js | Should -Match 'function pushTest'; $js | Should -Match "'/api/push/test'"; $js | Should -Match 'sync: true'
        $js | Should -Match "addEventListener\('click', pushTest\)"
        $sw | Should -Match "'/api/push/ack'"
        $sw | Should -Match "v: '2\.1\.44'"
        $sw | Should -Not -Match 'e\.data'
    }
}
