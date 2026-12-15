#Requires -Version 5.1
# Pester-Tests (Pester 5): feste Programm-Module (Gruppe PROGRAMME) nur zeigen, wenn ihre Daten an der Quelle vorhanden sind
#  1. Zustand je Modul: Present / Absent / Unknown (Resolve-HMPresenceState, Get-HMModulePresence, Get-HMItemPresence)
#  2. Echte Dateisystem-Probe (TestDrive): Ordner vorhanden / sicher nicht vorhanden / nicht beweisbar
#  3. Ausblenden NUR bei Absent, nie wegen Fehler, Zeitgrenze oder Unknown; Haken bleiben; Vorlagenregel beim Wiedereinblenden
#  4. Antwort fuer anderen PC/Benutzer wird verworfen; neu pruefen bei Wechsel von PC oder Benutzer (Hintergrund, nie im UI-Thread)
# Die ECHTEN Funktionen kommen per AST aus den Programmdateien. Ohne Adminrechte, ohne Netz, ohne Fenster, ohne Aenderung am PC.

$script:StaD = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA')

BeforeAll {
    # Anmeldedaten je PC (Tools-Multi.ps1, 2.1.40): hier immer die gesetzten
    function Get-HMCredFor([string]$Comp) { return $script:RemoteCred }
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
    $script:EngAst = Get-FwAst 'Functions\Migration-Engine.ps1'
    $script:AppAst = Get-FwAst 'Functions\UI-Apps.ps1'
    $script:MainAst = Get-FwAst 'HUMig.ps1'
    $asg = $script:EngAst.Find({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left.Extent.Text -eq '$script:HMFsMoveCs' }, $true)
    $script:HMFsMoveCs = $asg.Right.Expression.Value
    $src = @()
    foreach ($n in @('Initialize-HMFsMove', 'Resolve-HMToken', 'Convert-HMPath', 'Invoke-HMPathProbe', 'Get-HMItemPresence', 'Resolve-HMPresenceState', 'Get-HMModulePresence', 'Invoke-HMTarget', 'Get-HMTargetEnv')) { $src += Get-FwFunction $script:EngAst $n }
    foreach ($n in @('Get-HMFixedKey', 'Get-HMFixedProgramModules', 'Test-HMPresetIncludes', 'Set-HMAbsentModules', 'ConvertFrom-HMFixedResult', 'Complete-HMFixedDetect', 'Start-HMFixedDetect')) { $src += Get-FwFunction $script:AppAst $n }
    $src += Get-FwFunction $script:MainAst 'Get-HMHiddenPresetIds'
    $src += Get-FwFunction $script:MainAst 'Get-HMCheckedBackupIds'
    . ([scriptblock]::Create(($src -join "`n")))
    $script:Engine = Join-Path $script:Root 'Functions\Migration-Engine.ps1'
    # Zeitgrenze und Zustand der Skriptvariablen wie in UI-Apps.ps1
    $script:FixedDetectSec = 45
}

Describe 'Zustand je Modul: Resolve-HMPresenceState' {
    It 'ein vorhandener Eintrag genuegt: Present' {
        Resolve-HMPresenceState @(1) | Should -Be 'Present'
        Resolve-HMPresenceState @(0, 1) | Should -Be 'Present'
        Resolve-HMPresenceState @(-1, 0, 1) | Should -Be 'Present'
    }
    It 'nur wenn JEDER Eintrag sicher fehlt: Absent' {
        Resolve-HMPresenceState @(0) | Should -Be 'Absent'
        Resolve-HMPresenceState @(0, 0) | Should -Be 'Absent'
    }
    It 'ein unsicherer Eintrag macht Absent zu Unknown' {
        Resolve-HMPresenceState @(0, -1) | Should -Be 'Unknown'
        Resolve-HMPresenceState @(-1) | Should -Be 'Unknown'
        Resolve-HMPresenceState @(-1, -1) | Should -Be 'Unknown'
    }
    It 'ohne Eintraege: Unknown (nie Absent)' {
        Resolve-HMPresenceState @() | Should -Be 'Unknown'
    }
}

Describe 'Eintrag und Modul mit gestellter Probe' {
    BeforeAll {
        # Probe gestellt: Antwort je Pfad aus $script:Answers, Standard -1; Aufrufe werden gemerkt
        function Invoke-HMPathProbe([string]$Path, [string]$StopAt) {
            $script:Calls += , @($Path, $StopAt)
            if ($script:ProbeThrows) { throw 'Probe kaputt' }
            if ($script:Answers.ContainsKey($Path)) { return $script:Answers[$Path] }
            return -1
        }
        $script:Env = @{ SYSTEMDRIVE = 'C:'; PROGRAMFILESX86 = 'C:\Program Files (x86)'; PROFILE = 'C:\Users\u'; APPDATA = 'C:\Users\u\AppData\Roaming'; LOCALAPPDATA = 'C:\Users\u\AppData\Local'; USF_READ = $true }
        $script:Ctx = @{ Computer = 'PC1'; IsRemote = $false }
        $script:Iphone = [pscustomobject]@{ Id = 'IPhone'; Items = @(
            [pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Apple Computer\MobileSync' }
            [pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }) }
    }
    BeforeEach { $script:Calls = @(); $script:Answers = @{}; $script:ProbeThrows = $false }

    It 'Probe 1 / 0 / -1 werden durchgereicht, die Obergrenze ist der Wert des Platzhalters' {
        $it = [pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = 1; Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be 1
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = 0; Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be 0
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = -1; Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be -1
        $script:Calls[0][0] | Should -Be 'C:\Users\u\AppData\Roaming\KeePass'
        $script:Calls[0][1] | Should -Be 'C:\Users\u\AppData\Roaming'
    }
    It 'fremder PC: gesucht wird ueber \\PC\C$ wie beim Backup (Convert-HMPath)' {
        $ctx = @{ Computer = 'PC2'; IsRemote = $true }
        $it = [pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }
        [void](Get-HMItemPresence -Ctx $ctx -TEnv $script:Env -Item $it)
        $script:Calls[0][0] | Should -Be '\\PC2\C$\Users\u\Apple\MobileSync'
        $script:Calls[0][1] | Should -Be '\\PC2\C$\Users\u'
    }
    It 'Probe wirft: -1 (Unknown), nie 0' {
        $script:ProbeThrows = $true
        $it = [pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be -1
    }
    It 'unsinnige Probe-Antwort: -1' {
        $script:Answers['C:\Users\u\Apple\MobileSync'] = 7
        $it = [pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be -1
    }
    It 'Registry-Eintrag: immer -1, die Probe wird nicht einmal gefragt' {
        $it = [pscustomobject]@{ Type = 'Reg'; Key = 'HKCU\Software\Foo'; Path = '' }
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item $it | Should -Be -1
        $script:Calls.Count | Should -Be 0
    }
    It 'Platzhalter nicht aufloesbar (leeres Profil, unbekannter Platzhalter): -1' {
        $leer = @{ SYSTEMDRIVE = 'C:'; PROFILE = ''; APPDATA = ''; LOCALAPPDATA = '' }
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $leer -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\SAP' }) | Should -Be -1
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{GIBTESNICHT}\x' }) | Should -Be -1
        $script:Calls.Count | Should -Be 0
    }
    It 'User Shell Folders nicht gelesen (USF_READ false oder fehlt): Fehlen unter APPDATA/LOCALAPPDATA ist nicht sicher (-1), auch wenn das Profil beim Verbinden geladen war' {
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = 0
        $script:Answers['C:\Users\u\AppData\Local\KeePass'] = 0
        $envNo = $script:Env.Clone(); $envNo.USF_READ = $false
        $envMissing = $script:Env.Clone(); $envMissing.Remove('USF_READ')
        foreach ($e in @($envNo, $envMissing)) {
            Get-HMItemPresence -Ctx $script:Ctx -TEnv $e -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) | Should -Be -1
            Get-HMItemPresence -Ctx $script:Ctx -TEnv $e -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{LOCALAPPDATA}\KeePass' }) | Should -Be -1
        }
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $envNo -Module ([pscustomobject]@{ Id = 'K'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) }) | Should -Be 'Unknown'
    }
    It 'User Shell Folders gelesen (USF_READ true) und Ordner fehlt: sicher Absent (0)' {
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = 0
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) | Should -Be 0
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module ([pscustomobject]@{ Id = 'K'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) }) | Should -Be 'Absent'
    }
    It 'PROFILE-Pfade sind unabhaengig von USF_READ: Fehlen bleibt sicher (0)' {
        $script:Answers['C:\Users\u\Apple\MobileSync'] = 0
        $envNo = $script:Env.Clone(); $envNo.USF_READ = $false
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $envNo -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }) | Should -Be 0
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $script:Env -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }) | Should -Be 0
    }
    It 'Vorhandener Ordner bleibt Present, auch wenn USF_READ false ist' {
        $script:Answers['C:\Users\u\AppData\Roaming\KeePass'] = 1
        $envNo = $script:Env.Clone(); $envNo.USF_READ = $false
        Get-HMItemPresence -Ctx $script:Ctx -TEnv $envNo -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) | Should -Be 1
    }
    It 'Modul: beide Ordner sicher weg = Absent' {
        $script:Answers['C:\Users\u\AppData\Roaming\Apple Computer\MobileSync'] = 0
        $script:Answers['C:\Users\u\Apple\MobileSync'] = 0
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module $script:Iphone | Should -Be 'Absent'
    }
    It 'Modul gemischt: ein Ordner vorhanden = Present' {
        $script:Answers['C:\Users\u\AppData\Roaming\Apple Computer\MobileSync'] = 0
        $script:Answers['C:\Users\u\Apple\MobileSync'] = 1
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module $script:Iphone | Should -Be 'Present'
    }
    It 'Modul: ein Ordner weg, einer unsicher = Unknown' {
        $script:Answers['C:\Users\u\AppData\Roaming\Apple Computer\MobileSync'] = 0
        $script:Answers['C:\Users\u\Apple\MobileSync'] = -1
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module $script:Iphone | Should -Be 'Unknown'
    }
    It 'Modul mit Registry-Eintrag wird nie Absent, auch wenn alle Ordner fehlen' {
        $m = [pscustomobject]@{ Id = 'X'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\X' }, [pscustomobject]@{ Type = 'Reg'; Key = 'HKCU\Software\X' }) }
        $script:Answers['C:\Users\u\AppData\Roaming\X'] = 0
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module $m | Should -Be 'Unknown'
    }
    It 'Modul: Probe wirft = Unknown' {
        $script:ProbeThrows = $true
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module $script:Iphone | Should -Be 'Unknown'
    }
    It 'Modul ohne Eintraege = Unknown' {
        Get-HMModulePresence -Ctx $script:Ctx -TEnv $script:Env -Module ([pscustomobject]@{ Id = 'Leer'; Items = @() }) | Should -Be 'Unknown'
    }
}

Describe 'Echte Probe im Dateisystem (TestDrive)' {
    BeforeAll {
        $script:Prof = Join-Path $TestDrive 'prof'
        New-Item -ItemType Directory -Path (Join-Path $script:Prof 'AppData\Roaming\KeePass') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Prof 'AppData\Roaming\Autodesk\v1') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Prof 'Apple') -Force | Out-Null
        $script:LEnv = @{ SYSTEMDRIVE = 'C:'; PROFILE = $script:Prof; APPDATA = (Join-Path $script:Prof 'AppData\Roaming'); LOCALAPPDATA = (Join-Path $script:Prof 'AppData\Local'); USF_READ = $true }
        $script:LCtx = @{ Computer = $env:COMPUTERNAME; IsRemote = $false }
    }
    It 'vorhandener Ordner: 1' {
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\KeePass' }) | Should -Be 1
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Autodesk\v1' }) | Should -Be 1
    }
    It 'fehlender Ordner unter lesbarem Elternordner: 0' {
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }) | Should -Be 0
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Apple Computer\MobileSync' }) | Should -Be 0
    }
    It 'Files-Eintrag: Ordner da = 1, Ordner fehlt = 0' {
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Files'; Path = '{APPDATA}\KeePass'; Filter = @('*.xml') }) | Should -Be 1
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Files'; Path = '{APPDATA}\RPS'; Filter = @('*.xml') }) | Should -Be 0
    }
    It 'Obergrenze selbst fehlt (z. B. LocalAppData nicht angelegt): nicht beweisbar, -1' {
        Get-HMItemPresence -Ctx $script:LCtx -TEnv $script:LEnv -Item ([pscustomobject]@{ Type = 'Folder'; Path = '{LOCALAPPDATA}\SAP' }) | Should -Be -1
    }
    It 'ganzes Modul wie IPhone: beide Ordner fehlen = Absent; mit vorhandenem Ordner = Present' {
        $m = [pscustomobject]@{ Id = 'IPhone'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Apple Computer\MobileSync' }, [pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\Apple\MobileSync' }) }
        Get-HMModulePresence -Ctx $script:LCtx -TEnv $script:LEnv -Module $m | Should -Be 'Absent'
        New-Item -ItemType Directory -Path (Join-Path $script:Prof 'Apple\MobileSync') -Force | Out-Null
        Get-HMModulePresence -Ctx $script:LCtx -TEnv $script:LEnv -Module $m | Should -Be 'Present'
    }
}

Describe 'Get-HMTargetEnv meldet, ob User Shell Folders wirklich gelesen wurden (USF_READ)' {
    BeforeAll {
        $script:TCtx = @{ Computer = $env:COMPUTERNAME; IsRemote = $false }
        $script:MySid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    }
    It 'Schluessel nicht lesbar (unbekannte Kennung): USF_READ false, Rueckgabe sonst unveraendert (Standardpfade)' {
        $e = Get-HMTargetEnv $script:TCtx 'S-1-5-21-1-2-3-999999' 'C:\Users\x'
        $e.USF_READ | Should -BeFalse
        $e.APPDATA | Should -Be 'C:\Users\x\AppData\Roaming'
        $e.LOCALAPPDATA | Should -Be 'C:\Users\x\AppData\Local'
        $e.APPDATA_REDIRECTED | Should -BeFalse
        $e.PROFILE | Should -Be 'C:\Users\x'
        $e.ContainsKey('WINDIR') | Should -BeTrue
    }
    It 'ohne Benutzerkennung: USF_READ false' {
        (Get-HMTargetEnv $script:TCtx '' '').USF_READ | Should -BeFalse
    }
    It 'Schluessel lesbar (geladene Registry des eigenen Kontos): USF_READ true' {
        (Get-HMTargetEnv $script:TCtx $script:MySid $env:USERPROFILE).USF_READ | Should -BeTrue
    }
    It 'Lesen scheitert: Ordner unter APPDATA fehlt = Unknown, auch wenn das Profil beim Verbinden geladen schien; lesbar und Ordner fehlt = Absent; PROFILE-Pfad unberuehrt' {
        $pp = Join-Path $TestDrive 'profil'
        New-Item -ItemType Directory -Path (Join-Path $pp 'AppData\Roaming') -Force | Out-Null
        $m = [pscustomobject]@{ Id = 'X'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\GibtEsNicht' }) }
        $mp = [pscustomobject]@{ Id = 'P'; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{PROFILE}\GibtEsNicht' }) }
        $bad = Get-HMTargetEnv $script:TCtx 'S-1-5-21-1-2-3-999999' $pp
        Get-HMModulePresence -Ctx $script:TCtx -TEnv $bad -Module $m | Should -Be 'Unknown'
        Get-HMModulePresence -Ctx $script:TCtx -TEnv $bad -Module $mp | Should -Be 'Absent'
        $good = Get-HMTargetEnv $script:TCtx $script:MySid $pp
        $good.USF_READ | Should -BeTrue
        $good.APPDATA = (Join-Path $pp 'AppData\Roaming')   # Umleitung des eigenen Kontos ausblenden: Standardpfad im TestDrive
        Get-HMModulePresence -Ctx $script:TCtx -TEnv $good -Module $m | Should -Be 'Absent'
    }
}

Describe 'Ausblenden, Haken, Vorlage, Antworten' {
    BeforeAll {
        function Out-Console([string]$Msg, [string]$Lvl = 'Info') { $script:Lines += "$Lvl|$Msg" }
        function Update-BackupPanelKeepChecks([string[]]$Check = @()) { $script:Rebuilds += , @($Check) }
        function Test-HMModuleUserOk($Module) { $true }
        function Get-HMPreset([string]$Name) { return (@($script:Presets | Where-Object { $_.Name -eq $Name }) | Select-Object -First 1) }
        function Get-TargetComputer { $script:Comp }
        function Get-SelectedProfile { $script:Prof2 }
        function Invoke-AsyncCommand { param($ScriptBlock, $ArgumentList, $OnComplete, $State, $TimeoutSec) $script:Runs += , [pscustomobject]@{ Args = $ArgumentList; State = $State; Timeout = $TimeoutSec; OnComplete = $OnComplete } }
        $script:Presets = @(
            [pscustomobject]@{ Name = 'Komplett'; Modules = @('*') }
            [pscustomobject]@{ Name = 'Standard'; Modules = @('Profile', 'Edge') }
            [pscustomobject]@{ Name = 'Eigene'; Modules = @('Profile', 'IPhone') })
        $script:Modules = @(
            [pscustomobject]@{ Id = 'IPhone'; Name = 'iPhone/iPad-Backups'; Group = 'Programme'; Show = $null; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Apple Computer\MobileSync' }) }
            [pscustomobject]@{ Id = 'KeePass'; Name = 'KeePass-Konfiguration'; Group = 'Programme'; Show = $null; Items = @([pscustomobject]@{ Type = 'Files'; Path = '{APPDATA}\KeePass'; Filter = @('*.xml') }) }
            [pscustomobject]@{ Id = 'SapGui'; Name = 'SAP'; Group = 'Programme'; Show = $false; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\SAP' }) }
            [pscustomobject]@{ Id = 'App_Foo'; Name = 'Foo'; Group = 'Programme'; Show = $true; Items = @([pscustomobject]@{ Type = 'Folder'; Path = '{APPDATA}\Foo' }) }
            [pscustomobject]@{ Id = 'Edge'; Name = 'Edge'; Group = 'Browser'; Show = $true; Items = @() })
        $script:UserMode = $false
        $script:RemoteCred = $null
        $script:ui = @{ pnlBackupModules = 1; cmbPreset = [pscustomobject]@{ SelectedItem = 'Komplett' } }
        $ui = $script:ui
    }
    BeforeEach {
        $script:Lines = @(); $script:Rebuilds = @(); $script:Runs = @()
        $script:AbsentModuleIds = @(); $script:FixedDetectKey = ''; $script:FixedDetectPending = ''
        $script:Comp = 'PC1'
        $script:Prof2 = [pscustomobject]@{ SID = 'S-1-5-21-1'; LocalPath = 'C:\Users\a'; Account = 'DOM\a'; NoProfile = $false; Loaded = $true; Interactive = $true }
        $script:ui.cmbPreset.SelectedItem = 'Komplett'
    }

    It 'geprueft werden nur sichtbare feste Programm-Module (nicht App_*, nicht Show=false, nicht andere Gruppen)' {
        @(Get-HMFixedProgramModules | ForEach-Object { $_.Id }) | Should -Be @('IPhone', 'KeePass')
    }
    It 'ConvertFrom-HMFixedResult: Zustaende werden gezaehlt, Fehler und Zeitgrenze sind nicht Ok' {
        $r = ConvertFrom-HMFixedResult @('IPhone|Absent', 'KeePass|Unknown', 'Autodesk|Present')
        $r.Ok | Should -BeTrue; $r.Absent | Should -Be @('IPhone'); $r.Present | Should -Be 1; $r.Unknown | Should -Be 1
        (ConvertFrom-HMFixedResult 'FEHLER: Timeout - keine Antwort nach 45 Sekunden (abgebrochen)').Ok | Should -BeFalse
        (ConvertFrom-HMFixedResult $null).Ok | Should -BeFalse
    }
    It 'Absent wird ausgeblendet, Unknown und Present bleiben, eine Konsolenzeile nennt nur die ausgeblendeten' {
        Start-HMFixedDetect
        $script:Runs.Count | Should -Be 1
        $st = $script:Runs[0].State
        Complete-HMFixedDetect @('IPhone|Absent', 'KeePass|Unknown') $st
        $script:AbsentModuleIds | Should -Be @('IPhone')
        $script:Rebuilds.Count | Should -Be 1
        ($script:Lines -join "`n") | Should -Be 'Info|Ohne Daten bei DOM\a ausgeblendet: iPhone/iPad-Backups'
    }
    It 'nur Unknown: nichts ausgeblendet, kein Neuaufbau, nur eine Info-Zeile (nichts pruefbar)' {
        Start-HMFixedDetect
        Complete-HMFixedDetect @('IPhone|Unknown', 'KeePass|Unknown') $script:Runs[0].State
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Rebuilds.Count | Should -Be 0
        $script:Lines.Count | Should -Be 1
        $script:Lines[0] | Should -Match 'nicht pruefbar'
    }
    It 'Ordner-Umleitung nicht gelesen: eine Zeile mit Grund und Benutzer, auch wenn andere Module Daten haben' {
        (ConvertFrom-HMFixedResult @('USF|False', 'IPhone|Unknown')).UsfRead | Should -BeFalse
        (ConvertFrom-HMFixedResult @('USF|True', 'IPhone|Absent')).UsfRead | Should -BeTrue
        $null -eq (ConvertFrom-HMFixedResult @('IPhone|Absent')).UsfRead | Should -BeTrue
        Start-HMFixedDetect
        Complete-HMFixedDetect @('USF|False', 'IPhone|Unknown', 'KeePass|Unknown') $script:Runs[0].State
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Lines.Count | Should -Be 1
        $script:Lines[0] | Should -Match 'Ordner-Umleitung von DOM\\a nicht lesbar'
        $script:Lines = @(); $script:FixedDetectKey = ''
        Start-HMFixedDetect
        Complete-HMFixedDetect @('USF|False', 'IPhone|Unknown', 'KeePass|Present') $script:Runs[-1].State
        $script:Lines.Count | Should -Be 1
        $script:Lines[0] | Should -Match 'Ordner-Umleitung'
    }
    It 'Ordner-Umleitung gelesen, nur Unknown: wie bisher "nicht pruefbar"; Hintergrundlauf meldet USF' {
        Start-HMFixedDetect
        Complete-HMFixedDetect @('USF|True', 'IPhone|Unknown') $script:Runs[0].State
        $script:Lines[0] | Should -Match 'nicht pruefbar'
        (Get-FwFunction $script:AppAst 'Start-HMFixedDetect') | Should -Match ([regex]::Escape('"USF|$([bool]$tenv[''USF_READ''])"'))
    }
    It 'Present und Unknown gemischt: keine Zeile, nichts ausgeblendet' {
        Start-HMFixedDetect
        Complete-HMFixedDetect @('IPhone|Present', 'KeePass|Unknown') $script:Runs[0].State
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Lines.Count | Should -Be 0
    }
    It 'Zeitgrenze oder Fehler (FEHLER: ...): nie ausblenden' {
        Start-HMFixedDetect
        Complete-HMFixedDetect 'FEHLER: Timeout - keine Antwort nach 45 Sekunden (abgebrochen)' $script:Runs[0].State
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Rebuilds.Count | Should -Be 0
    }
    It 'Antwort nennt ein unbekanntes oder nicht geprueftes Modul als Absent: wird nicht ausgeblendet' {
        Start-HMFixedDetect
        Complete-HMFixedDetect @('Edge|Absent', 'SapGui|Absent', 'App_Foo|Absent') $script:Runs[0].State
        @($script:AbsentModuleIds).Count | Should -Be 0
    }
    It 'verspaetete Antwort fuer anderen PC/Benutzer wird verworfen' {
        Start-HMFixedDetect
        $alt = $script:Runs[0].State
        $script:Comp = 'PC2'
        Start-HMFixedDetect
        $script:Runs.Count | Should -Be 2
        Complete-HMFixedDetect @('IPhone|Absent') $alt
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Rebuilds.Count | Should -Be 0
        Complete-HMFixedDetect @('IPhone|Absent') $script:Runs[1].State
        $script:AbsentModuleIds | Should -Be @('IPhone')
    }
    It 'Antwort mit dem Schluessel der letzten Anfrage, aber inzwischen anderem Benutzer: verworfen' {
        Start-HMFixedDetect
        $st = $script:Runs[0].State
        $script:Prof2 = [pscustomobject]@{ SID = 'S-1-5-21-2'; LocalPath = 'C:\Users\b'; Account = 'DOM\b'; NoProfile = $false; Loaded = $true; Interactive = $false }
        Complete-HMFixedDetect @('IPhone|Absent') $st
        @($script:AbsentModuleIds).Count | Should -Be 0
    }
    It 'Neu pruefen bei Wechsel des Benutzers, nicht bei gleichem Schluessel; Force nur ohne laufende Pruefung' {
        Start-HMFixedDetect
        Start-HMFixedDetect
        $script:Runs.Count | Should -Be 1
        Start-HMFixedDetect -Force
        $script:Runs.Count | Should -Be 1
        Complete-HMFixedDetect @('IPhone|Present') $script:Runs[0].State
        Start-HMFixedDetect -Force
        $script:Runs.Count | Should -Be 2
        $script:Prof2 = [pscustomobject]@{ SID = 'S-1-5-21-2'; LocalPath = 'C:\Users\b'; Account = 'DOM\b'; NoProfile = $false; Loaded = $false; Interactive = $false }
        Start-HMFixedDetect
        $script:Runs.Count | Should -Be 3
        $script:Runs[2].Args[3] | Should -Be 'S-1-5-21-2'
        $script:Runs[2].Args.Count | Should -Be 6   # kein Profilzustand beim Verbinden mehr: ob AppData umgeleitet ist, liest der Lauf selbst (USF_READ)
        $script:Runs[2].Timeout | Should -Be 45
    }
    It 'Hintergrundlauf bekommt nur einfache Daten (Id, Typ, Pfad), kein UI-Objekt' {
        Start-HMFixedDetect
        $mods = @($script:Runs[0].Args[5])
        @($mods | ForEach-Object { $_.Id }) | Should -Be @('IPhone', 'KeePass')
        $mods[1].Items[0].Type | Should -Be 'Files'
        $mods[1].Items[0].Path | Should -Be '{APPDATA}\KeePass'
    }
    It 'Benutzerwechsel gibt ausgeblendete Module vorab wieder frei (nichts vorzeitig ausblenden), Haken nach Vorlage' {
        Start-HMFixedDetect
        Complete-HMFixedDetect @('IPhone|Absent', 'KeePass|Absent') $script:Runs[0].State
        $script:Rebuilds.Count | Should -Be 1
        $script:Prof2 = [pscustomobject]@{ SID = 'S-1-5-21-2'; LocalPath = 'C:\Users\b'; Account = 'DOM\b'; NoProfile = $false; Loaded = $true; Interactive = $false }
        Start-HMFixedDetect
        @($script:AbsentModuleIds).Count | Should -Be 0
        $script:Rebuilds.Count | Should -Be 2
        @($script:Rebuilds[1]) | Should -Be @('IPhone', 'KeePass')   # Komplett: alle wieder angehakt
    }
    It 'Benutzer ohne Profil: keine Pruefung, Module wie bisher' {
        $script:Prof2 = [pscustomobject]@{ SID = $null; LocalPath = $null; Account = 'x'; NoProfile = $true }
        Start-HMFixedDetect
        $script:Runs.Count | Should -Be 0
        @($script:AbsentModuleIds).Count | Should -Be 0
    }
    It 'Vorlagenregel beim Wiedereinblenden: Komplett hakt an, Standard nicht, eigene Vorlage nur ihre Module' {
        $script:AbsentModuleIds = @('IPhone', 'KeePass')
        $script:ui.cmbPreset.SelectedItem = 'Komplett'; [void](Set-HMAbsentModules @())
        @($script:Rebuilds[-1]) | Should -Be @('IPhone', 'KeePass')
        $script:AbsentModuleIds = @('IPhone', 'KeePass')
        $script:ui.cmbPreset.SelectedItem = 'Standard'; [void](Set-HMAbsentModules @())
        @($script:Rebuilds[-1]).Count | Should -Be 0
        $script:AbsentModuleIds = @('IPhone', 'KeePass')
        $script:ui.cmbPreset.SelectedItem = 'Eigene'; [void](Set-HMAbsentModules @())
        @($script:Rebuilds[-1]) | Should -Be @('IPhone')
    }
    It 'unveraenderte Liste: kein Neuaufbau' {
        $script:AbsentModuleIds = @('IPhone')
        Set-HMAbsentModules @('IPhone') | Should -BeFalse
        $script:Rebuilds.Count | Should -Be 0
    }
    It 'bleibende Haken: das neue Ausblenden gibt keine zusaetzlichen Haken vor (Check leer)' {
        Set-HMAbsentModules @('IPhone') | Should -BeTrue
        @($script:Rebuilds[-1]).Count | Should -Be 0
    }
    It 'gespeicherte Vorlage behaelt ausgeblendete Module, die sie nennt' {
        $script:AbsentModuleIds = @('IPhone')
        $script:BackupChecks = @{ Profile = [pscustomobject]@{ IsChecked = $true }; Edge = [pscustomobject]@{ IsChecked = $false } }
        $script:ui.cmbPreset.SelectedItem = 'Eigene'
        Get-HMCheckedBackupIds | Should -Be @('IPhone', 'Profile')
        $script:ui.cmbPreset.SelectedItem = 'Standard'
        Get-HMCheckedBackupIds | Should -Be @('Profile')
    }
    It 'Komplett: ausgeblendete Module bleiben in der gespeicherten Vorlage (Befund B1)' {
        $script:AbsentModuleIds = @('IPhone', 'KeePass')
        $script:BackupChecks = @{ Profile = [pscustomobject]@{ IsChecked = $true } }
        $script:ui.cmbPreset.SelectedItem = 'Komplett'
        Get-HMCheckedBackupIds | Should -Be @('IPhone', 'KeePass', 'Profile')
        @(Get-HMHiddenPresetIds) | Should -Be @('IPhone', 'KeePass')
        $script:ui.cmbPreset.SelectedItem = 'Standard'
        @(Get-HMHiddenPresetIds).Count | Should -Be 0
    }
    It 'Zeitplan nimmt die ausgeblendeten Module der Vorlage mit' {
        $s = [IO.File]::ReadAllText((Join-Path $script:Root 'Functions\UI-BackupSchedule.ps1'))
        $s | Should -Match 'Get-HMHiddenPresetIds'
    }
}

Describe 'Einbindung im Programm' {
    It 'Build-ModulePanel kennt -Hide und die beiden Neuaufbauten fuer Backup reichen die Liste durch' {
        $t = [IO.File]::ReadAllText((Join-Path $script:Root 'HUMig.ps1'))
        $t | Should -Match '\[string\[\]\]\$Hide = @\(\)'
        ([regex]::Matches($t, 'pnlBackupModules \$script:BackupChecks -Extra \$script:DetectedModuleIds -Hide \$script:AbsentModuleIds')).Count | Should -Be 2
        $u = [IO.File]::ReadAllText((Join-Path $script:Root 'Functions\UI-Apps.ps1'))
        $u | Should -Match 'Build-ModulePanel \$ui\.pnlBackupModules \$script:BackupChecks -Extra \$script:DetectedModuleIds -Hide \$script:AbsentModuleIds'
    }
    It 'Update-SidLabel (Benutzerwechsel) und Start-HMAppDetect (Verbinden) stossen die Pruefung an, ohne die Katalog-Erkennung zu aendern' {
        (Get-FwFunction $script:MainAst 'Update-SidLabel') | Should -Match 'Start-HMFixedDetect'
        $a = Get-FwFunction $script:AppAst 'Start-HMAppDetect'
        $a | Should -Match 'Start-HMFixedDetect -Force'
        $a | Should -Match 'Get-HMSoftwareAsync -Computer \$comp -Sid \$sid -IncludeAppx'
    }
    It 'Die Pruefung laeuft ueber Invoke-AsyncCommand mit Zeitgrenze, nie direkt im UI-Thread' {
        $f = Get-FwFunction $script:AppAst 'Start-HMFixedDetect'
        $f | Should -Match 'Invoke-AsyncCommand'
        $f | Should -Match '-TimeoutSec \$script:FixedDetectSec'
    }
    It 'Build-ModulePanel -Hide blendet aus (echtes Panel)' -Skip:(-not $script:StaD) {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
        function Get-ConsoleBrush { param($c) New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($c)) }
        foreach ($n in 'Build-ModulePanel', 'New-Brush') { . ([scriptblock]::Create((Get-FwFunction $script:MainAst $n))) }
        function Update-SizeTotal { }
        $script:UserMode = $false
        $script:Groups = @('Programme')
        $script:Modules = @([pscustomobject]@{ Id = 'IPhone'; Name = 'iPhone'; Group = 'Programme'; Show = $null; Default = $false }, [pscustomobject]@{ Id = 'KeePass'; Name = 'KeePass'; Group = 'Programme'; Show = $null; Default = $false })
        $store = @{}
        Build-ModulePanel (New-Object System.Windows.Controls.StackPanel) $store
        @($store.Keys | Sort-Object) | Should -Be @('IPhone', 'KeePass')
        $store = @{}
        Build-ModulePanel (New-Object System.Windows.Controls.StackPanel) $store -Hide @('IPhone')
        @($store.Keys) | Should -Be @('KeePass')
    }
}

Describe 'User Shell Folders: nur sicher gelesen, wenn nichts ausser %USERPROFILE% aufzuloesen war' {
    It 'andere Variablen (z.B. %USERNAME%) und verworfene Werte setzen USF_READ auf false' {
        $tk = $null; $er = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:Root 'Functions\Migration-Engine.ps1'), [ref]$tk, [ref]$er)
        $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq 'Get-HMTargetEnv' }, $true).Extent.Text
        $fn | Should -Match ([regex]::Escape("if (`$v -and ([regex]::Replace(`$v, '%USERPROFILE%', '', 'IgnoreCase') -match '%')) { `$usfOk = `$false }"))
        $fn | Should -Match ([regex]::Escape('} else { $usfOk = $false }'))
        $fn | Should -Match ([regex]::Escape('$e.USF_READ = $usfOk'))
        $fn | Should -Not -Match ([regex]::Escape('$e.USF_READ = $true'))
    }
}
