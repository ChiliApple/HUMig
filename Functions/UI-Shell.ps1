#Requires -Version 5.1
<#
.SYNOPSIS
    Windows-Integration: Starter HUMig.exe (mit Logo, ohne Konsolenfenster), Desktop-Verknuepfung,
    Fenstergroesse/-position merken.
.NOTES
    Wird im UI-Thread geladen (dot-source aus HUMig.ps1). Zielmaschine: der PC, auf dem HUMig laeuft.
#>

# ----------------------------------------------------------------------------
# Starter HUMig.exe: wird lokal aus C#-Quelltext erzeugt (nicht im Repo, kein fremdes Programm).
# Startet powershell.exe unsichtbar (SW_HIDE) mit Administratorrechten -> kein aufblitzendes Konsolenfenster.
# Heisst die Datei *-Benutzer.exe (HUMig-Benutzer.exe): ohne Administratorrechte im Benutzer-Modus.
# ----------------------------------------------------------------------------
$script:LauncherSource = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

public static class HUMigLauncher
{
    [STAThread]
    public static int Main(string[] args)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string ps1 = Path.Combine(dir, "HUMig.ps1");
        if (!File.Exists(ps1))
        {
            MessageBox.Show("HUMig.ps1 nicht gefunden in:\n" + dir + "\n\nPull.ps1 ausfuehren, um die Dateien zu laden.", "HUMig", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
        bool user = Path.GetFileNameWithoutExtension(Application.ExecutablePath).EndsWith("-Benutzer", StringComparison.OrdinalIgnoreCase);
        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
        ProcessStartInfo psi = new ProcessStartInfo(ps, "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + ps1 + "\" -HideConsole" + (user ? " -UserMode" : ""));
        psi.UseShellExecute = true;
        if (!user) psi.Verb = "runas";
        psi.WindowStyle = ProcessWindowStyle.Hidden;
        psi.WorkingDirectory = dir;
        try { Process.Start(psi); }
        catch (System.ComponentModel.Win32Exception) { return 2; }
        return 0;
    }
}
'@

function New-HMLauncher {
    param([switch]$Force, [string]$Name = 'HUMig.exe')
    $exe = Join-Path $script:AppRoot $Name
    $ico = Join-Path $script:AppRoot 'Assets\icon.ico'
    if ((Test-Path -LiteralPath $exe) -and -not $Force) { return $true }
    try {
        if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force -ErrorAction Stop }
        $cp = New-Object System.CodeDom.Compiler.CompilerParameters
        $cp.GenerateExecutable = $true
        $cp.GenerateInMemory = $false
        $cp.OutputAssembly = $exe
        $cp.CompilerOptions = '/target:winexe /optimize+' + $(if (Test-Path -LiteralPath $ico) { " /win32icon:`"$ico`"" } else { '' })
        [void]$cp.ReferencedAssemblies.Add('System.dll')
        [void]$cp.ReferencedAssemblies.Add('System.Windows.Forms.dll')
        # eindeutiger Typname: mehrere Starter in einer Sitzung erzeugen (HUMig.exe + HUMig-Benutzer.exe)
        $src = $script:LauncherSource -replace 'HUMigLauncher', ('HUMigLauncher' + [guid]::NewGuid().ToString('N'))
        Add-Type -TypeDefinition $src -Language CSharp -CompilerParameters $cp -ErrorAction Stop
        return (Test-Path -LiteralPath $exe)
    } catch {
        Write-Host "[WARN] Starter HUMig.exe nicht erstellt: $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }
}

function New-HMDesktopShortcut {
    $exe = Join-Path $script:AppRoot 'HUMig.exe'
    if (-not (Test-Path -LiteralPath $exe)) { [void](New-HMLauncher) }
    $target = if (Test-Path -LiteralPath $exe) { $exe } else { Join-Path $script:AppRoot 'Start.cmd' }
    $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'HUMig.lnk'
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($lnk)
    $s.TargetPath = $target
    $s.WorkingDirectory = $script:AppRoot
    $s.IconLocation = "$(Join-Path $script:AppRoot 'Assets\icon.ico'),0"
    $s.Description = 'HUMig v2 - Benutzerprofil-Migration'
    $s.Save()
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh)
    return $lnk
}

# ----------------------------------------------------------------------------
# Fenstergroesse / -position (Config\WindowState.json, lokal)
# ----------------------------------------------------------------------------
# Pulsierender Punkt: Hintergrund-Aufgaben laufen (Statusleiste = alle, Server-Backup-Reiter = Kennung 'Sb')
$script:HMPulse = $null
function Set-HMBusyDot($Dot, [bool]$On) {
    if (-not $Dot) { return }
    if ($On) {
        if ("$($Dot.Visibility)" -ne 'Visible') {
            $Dot.Visibility = 'Visible'
            if (-not $script:HMPulse) {
                $a = New-Object System.Windows.Media.Animation.DoubleAnimation
                $a.From = 1.0; $a.To = 0.15; $a.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(650))
                $a.AutoReverse = $true; $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
                $script:HMPulse = $a
            }
            $Dot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $script:HMPulse)
        }
    } elseif ("$($Dot.Visibility)" -eq 'Visible') {
        $Dot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $Dot.Visibility = 'Collapsed'
    }
}
function Update-HMBusyUi {
    if (-not $ui) { return }
    $all = [int]$script:AsyncBusy['*']; $sb = [int]$script:AsyncBusy['Sb']
    if ($ui.dotBusy) { Set-HMBusyDot $ui.dotBusy ($all -gt 0); $ui.dotBusy.ToolTip = "Im Hintergrund laufen $all Aufgabe(n)" }
    if ($ui.dotSbBusy) { Set-HMBusyDot $ui.dotSbBusy ($sb -gt 0) }
    $au = [int]$script:AsyncBusy['Au']
    if ($ui.dotAuBusy) { Set-HMBusyDot $ui.dotAuBusy ($au -gt 0) }
    if ($ui.lblAuBusy) {
        $ui.lblAuBusy.Text = $(if ($au -gt 0) { $t = "$($script:AsyncBusyText['Au'])"; if ($t) { $t } else { 'laeuft ...' } } else { '' })
        $ui.lblAuBusy.Visibility = $(if ($au -gt 0) { 'Visible' } else { 'Collapsed' })
    }
    if ($ui.lblSbBusy) {
        $ui.lblSbBusy.Text = $(if ($sb -gt 0) { $t = "$($script:AsyncBusyText['Sb'])"; if ($t) { $t } else { 'wird geladen ...' } } else { '' })
        $ui.lblSbBusy.Visibility = $(if ($sb -gt 0) { 'Visible' } else { 'Collapsed' })
    }
}

# ---- Trenner (GridSplitter) merken: EINE Stelle fuer alle Trenner der App ----
# Jeder Trenner im XAML wird mit Register-HMSplitter angemeldet (Wachter-Test: ein nicht angemeldeter Trenner macht die CI rot).
# Gemerkt wird beim Loslassen (DragCompleted) und beim Beenden, wiederhergestellt beim Start; Datei Config\WindowState.json, Schluessel Splitters.<Name>.
# Zwei Arten: nur -First = Pixelhoehe/-breite dieser Zeile bzw. Spalte (Konsole); -First und -Second = Anteil von First an beiden (immer 0,1 bis 0,9,
# waechst und schrumpft mit dem Fenster mit). Werte ausserhalb des sinnvollen Bereichs werden verworfen, der Standard aus dem XAML bleibt dann.
$script:HMSplitters = [ordered]@{}
function Register-HMSplitter {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Splitter, [Parameter(Mandatory)]$First, $Second = $null, [double]$Min = 40, [string]$LegacyKey = '')
    if (-not $Splitter -or -not $First) { return }
    $script:HMSplitters[$Name] = [pscustomobject]@{ Name = $Name; Splitter = $Splitter; First = $First; Second = $Second; Min = $Min; LegacyKey = $LegacyKey }
    $Splitter.Add_DragCompleted({ Save-HMSplitterState })
}
# Groesse einer Zeilen-/Spaltendefinition in Pixeln (0, solange sie nicht angeordnet ist, z. B. Reiter nicht sichtbar)
function Get-HMDefSize($Def) {
    if ($Def -is [System.Windows.Controls.RowDefinition]) { return [double]$Def.ActualHeight }
    if ($Def -is [System.Windows.Controls.ColumnDefinition]) { return [double]$Def.ActualWidth }
    return [double]0
}
# Gueltiger Wert oder $null. Mode 'Pixel': Min bis Max, 'Ratio': 0,1 bis 0,9
function Test-HMSplitterValue([string]$Mode, $Value, [double]$Min, [double]$Max) {
    if ($null -eq $Value -or "$Value" -eq '') { return $null }
    $d = 0.0
    if (-not [double]::TryParse(("$Value" -replace ',', '.'), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
    if ($Mode -eq 'Ratio') { if ($d -lt 0.1 -or $d -gt 0.9) { return $null } }
    elseif ($d -lt $Min -or $d -gt $Max) { return $null }
    return $d
}
# aktueller Wert eines angemeldeten Trenners oder $null (nicht angeordnet / unsinnig)
function Get-HMSplitterCurrent($E) {
    $a = Get-HMDefSize $E.First
    if ($E.Second) {
        $b = Get-HMDefSize $E.Second
        if ($a -le 0 -or $b -le 0) { return $null }
        return (Test-HMSplitterValue 'Ratio' ($a / ($a + $b)) 0 0)
    }
    $max = $(if ($E.First -is [System.Windows.Controls.RowDefinition]) { [System.Windows.SystemParameters]::VirtualScreenHeight } else { [System.Windows.SystemParameters]::VirtualScreenWidth })
    return (Test-HMSplitterValue 'Pixel' $a $E.Min $max)
}
function Get-HMSplitterSaved($State, $E) {
    $mode = $(if ($E.Second) { 'Ratio' } else { 'Pixel' })
    $max = $(if ($E.First -is [System.Windows.Controls.ColumnDefinition]) { [System.Windows.SystemParameters]::VirtualScreenWidth } else { [System.Windows.SystemParameters]::VirtualScreenHeight })
    $v = $null
    if ($State -and $State.PSObject.Properties['Splitters'] -and $State.Splitters -and $State.Splitters.PSObject.Properties[$E.Name]) { $v = Test-HMSplitterValue $mode $State.Splitters.($E.Name) $E.Min $max }
    if ($null -eq $v -and $E.LegacyKey -and $State -and $State.PSObject.Properties[$E.LegacyKey]) { $v = Test-HMSplitterValue $mode $State.($E.LegacyKey) $E.Min $max }
    return $v
}
# Werte aller angemeldeten Trenner: aktueller Wert, sonst der zuletzt gemerkte (Reiter gerade nicht sichtbar), sonst nichts
function Get-HMSplitterSnapshot($State) {
    $o = [ordered]@{}
    foreach ($k in @($script:HMSplitters.Keys)) {
        $e = $script:HMSplitters[$k]
        $v = Get-HMSplitterCurrent $e
        if ($null -eq $v) { $v = Get-HMSplitterSaved $State $e }
        if ($null -ne $v) { $o[$k] = [Math]::Round($v, 3) }
    }
    return $o
}
function Save-HMSplitterState {
    try {
        $f = Join-Path $script:ConfigDir 'WindowState.json'
        $s = Read-JsonFile $f
        $o = [ordered]@{}
        if ($s) { foreach ($p in $s.PSObject.Properties) { if ($p.Name -ne 'Splitters') { $o[$p.Name] = $p.Value } } }
        $sn = Get-HMSplitterSnapshot $s
        $o['Splitters'] = [pscustomobject]$sn
        foreach ($k in @($script:HMSplitters.Keys)) { $e = $script:HMSplitters[$k]; if ($e.LegacyKey -and $sn.Contains($k)) { $o[$e.LegacyKey] = $sn[$k] } }
        Write-JsonFile $f ([pscustomobject]$o)
    } catch { }
}
function Restore-HMSplitterEntry($State, $E) {
    $v = Get-HMSplitterSaved $State $E
    if ($null -eq $v) { return }
    if ($E.Second) {
        $g1 = New-Object System.Windows.GridLength $v, ([System.Windows.GridUnitType]::Star)
        $g2 = New-Object System.Windows.GridLength (1.0 - $v), ([System.Windows.GridUnitType]::Star)
        if ($E.First -is [System.Windows.Controls.ColumnDefinition]) { $E.First.Width = $g1; $E.Second.Width = $g2 } else { $E.First.Height = $g1; $E.Second.Height = $g2 }
    } elseif ($E.First -is [System.Windows.Controls.ColumnDefinition]) { $E.First.Width = New-Object System.Windows.GridLength $v }
    else { $E.First.Height = New-Object System.Windows.GridLength $v }
}
function Restore-HMSplitters($State) {
    foreach ($k in @($script:HMSplitters.Keys)) { Restore-HMSplitterEntry $State $script:HMSplitters[$k] }
}
# Trenner eines Unterfensters: anmelden, gemerkten Wert sofort setzen, beim Schliessen merken und wieder abmelden
# (sonst hielte die Liste Verweise auf geschlossene Fenster). Name je Fenster und Trenner eindeutig, z. B. 'SwWindow.Liste'.
function Register-HMWindowSplitter {
    param([Parameter(Mandatory)]$Window, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Splitter, [Parameter(Mandatory)]$First, $Second = $null, [double]$Min = 40)
    if (-not $Window -or -not $Splitter -or -not $First) { return }
    Register-HMSplitter -Name $Name -Splitter $Splitter -First $First -Second $Second -Min $Min
    $e = $script:HMSplitters[$Name]
    try { Restore-HMSplitterEntry (Read-JsonFile (Join-Path $script:ConfigDir 'WindowState.json')) $e } catch { }
    # ohne GetNewClosure (dort zeigte $script: nicht mehr auf die App): das Fenster kommt als Absender, die Namen aus der Liste je Fenster
    $wk = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($Window)
    if (-not $script:HMWindowSplitters.ContainsKey($wk)) {
        $script:HMWindowSplitters[$wk] = New-Object System.Collections.Generic.List[string]
        $Window.Add_Closed({ param($s, $ev) Close-HMWindowSplitters $s })
    }
    if (-not $script:HMWindowSplitters[$wk].Contains($Name)) { $script:HMWindowSplitters[$wk].Add($Name) }
}
$script:HMWindowSplitters = @{}
function Close-HMWindowSplitters($Window) {
    $wk = [System.Runtime.CompilerServices.RuntimeHelpers]::GetHashCode($Window)
    try { Save-HMSplitterState } catch { }
    if ($script:HMWindowSplitters.ContainsKey($wk)) {
        foreach ($n in @($script:HMWindowSplitters[$wk])) { [void]$script:HMSplitters.Remove($n) }
        $script:HMWindowSplitters.Remove($wk)
    }
}
# Trenner fuer Unterfenster als XAML (die Fenster haben eigene Ressourcen, der Stil HMSplitter des Hauptfensters gilt dort nicht).
# Senkrecht (Spalten) oder waagerecht (Zeilen), gleiches Aussehen wie HMSplitter: Leiste mit Griff, blau beim Zeigen und Ziehen.
function Get-HMSplitterXaml([string]$Name, [int]$Column = -1, [int]$Row = -1, [switch]$Vertical, [string]$ToolTip = 'Grenze verschieben (wird gemerkt)') {
    $pos = ''
    if ($Column -ge 0) { $pos += ' Grid.Column="{0}"' -f $Column }
    if ($Row -ge 0) { $pos += ' Grid.Row="{0}"' -f $Row }
    $size = $(if ($Vertical) { 'Width="6" VerticalAlignment="Stretch" HorizontalAlignment="Center" ResizeDirection="Columns" Cursor="SizeWE"' } else { 'Height="6" HorizontalAlignment="Stretch" VerticalAlignment="Center" ResizeDirection="Rows" Cursor="SizeNS"' })
    $grip = $(if ($Vertical) { 'Width="2" Height="48"' } else { 'Width="48" Height="2"' })
    return "<GridSplitter x:Name=`"$Name`"$pos $size ShowsPreview=`"False`" Background=`"#FF313244`" ToolTip=`"$ToolTip`"><GridSplitter.Template><ControlTemplate TargetType=`"GridSplitter`"><Border Background=`"{TemplateBinding Background}`" CornerRadius=`"3`"><Border x:Name=`"Grip`" $grip CornerRadius=`"1`" HorizontalAlignment=`"Center`" VerticalAlignment=`"Center`" Background=`"#FFA6ADC8`"/></Border><ControlTemplate.Triggers><Trigger Property=`"IsMouseOver`" Value=`"True`"><Setter TargetName=`"Grip`" Property=`"Background`" Value=`"#FF89B4FA`"/></Trigger><Trigger Property=`"IsDragging`" Value=`"True`"><Setter TargetName=`"Grip`" Property=`"Background`" Value=`"#FF89B4FA`"/></Trigger></ControlTemplate.Triggers></ControlTemplate></GridSplitter.Template></GridSplitter>"
}

function Save-HMWindowState {
    try {
        $w = $script:Window
        $isMax = ($w.WindowState -eq [System.Windows.WindowState]::Maximized)
        $rb = if ($isMax) { $w.RestoreBounds } else { New-Object System.Windows.Rect $w.Left, $w.Top, $w.Width, $w.Height }
        $o = [ordered]@{ Left = $rb.Left; Top = $rb.Top; Width = $rb.Width; Height = $rb.Height; Maximized = $isMax }
        $s = Read-JsonFile (Join-Path $script:ConfigDir 'WindowState.json')
        $sn = Get-HMSplitterSnapshot $s
        $o['Splitters'] = [pscustomobject]$sn
        # alter Schluessel der Konsolenhoehe bleibt mitgeschrieben (aeltere Versionen lesen ihn)
        foreach ($k in @($script:HMSplitters.Keys)) { $e = $script:HMSplitters[$k]; if ($e.LegacyKey) { $o[$e.LegacyKey] = $(if ($sn.Contains($k)) { $sn[$k] } else { $null }) } }
        Write-JsonFile (Join-Path $script:ConfigDir 'WindowState.json') ([pscustomobject]$o)
    } catch { }
}
function Restore-HMWindowState {
    $w = $script:Window
    $wa = [System.Windows.SystemParameters]::WorkArea
    $s = Read-JsonFile (Join-Path $script:ConfigDir 'WindowState.json')
    $ok = $false
    if ($s) {
        $vl = [System.Windows.SystemParameters]::VirtualScreenLeft; $vt = [System.Windows.SystemParameters]::VirtualScreenTop
        $vw = [System.Windows.SystemParameters]::VirtualScreenWidth; $vh = [System.Windows.SystemParameters]::VirtualScreenHeight
        $ok = ($s.Width -ge 700) -and ($s.Height -ge 450) -and ($s.Left -ge $vl - 50) -and ($s.Left -lt $vl + $vw - 100) -and ($s.Top -ge $vt - 50) -and ($s.Top -lt $vt + $vh - 100)
        if ($ok) {
            $w.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
            $w.Left = [double]$s.Left; $w.Top = [double]$s.Top; $w.Width = [double]$s.Width; $w.Height = [Math]::Min([double]$s.Height, [double]$vh)
            if ($s.Maximized) { $w.WindowState = [System.Windows.WindowState]::Maximized }
        }
        Restore-HMSplitters $s
    }
    if (-not $ok) {
        # Erststart: gross (ca. 90 % des Arbeitsbereichs), zentriert
        $w.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
        $w.Width = [Math]::Max([Math]::Min(1500, $wa.Width * 0.9), [Math]::Min($w.MinWidth, $wa.Width))
        $w.Height = [Math]::Max([Math]::Min(1000, $wa.Height * 0.92), [Math]::Min($w.MinHeight, $wa.Height))
        $w.Left = $wa.Left + ($wa.Width - $w.Width) / 2
        $w.Top = $wa.Top + ($wa.Height - $w.Height) / 2
    }
}

# ----------------------------------------------------------------------------
# Anzeige-Groesse (Text + Oberflaeche skalieren, fuer kleine Bildschirme / bessere Lesbarkeit)
# Einstellung UiScale: 0 = automatisch (passt sich an kleine Bildschirme an), sonst 0.7 - 1.6
# Strg + Mausrad, Strg + Plus/Minus, Strg + 0 = automatisch
# ----------------------------------------------------------------------------
$script:UiScale = 1.0
function Get-HMAutoScale {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $f = [Math]::Min($wa.Width / 1280.0, $wa.Height / 860.0)
    return [Math]::Round([Math]::Max(0.7, [Math]::Min(1.0, $f)), 2)
}
function Set-HMWindowScale($W) {
    try {
        $s = [double]$script:UiScale
        if (-not $W -or -not $W.Content -or [Math]::Abs($s - 1.0) -lt 0.01) { return }
        $W.Content.LayoutTransform = New-Object System.Windows.Media.ScaleTransform ($s, $s)
        $wa = [System.Windows.SystemParameters]::WorkArea
        if (-not [double]::IsNaN($W.Width) -and $W.Width -gt 0) { $W.Width = [Math]::Min($W.Width * $s, $wa.Width) }
        if ($W.SizeToContent -eq 'Manual' -and -not [double]::IsNaN($W.Height) -and $W.Height -gt 0) { $W.Height = [Math]::Min($W.Height * $s, $wa.Height) }
        if ($W.MinWidth -gt 0) { $W.MinWidth = [Math]::Min($W.MinWidth * $s, $wa.Width) }
        if ($W.MinHeight -gt 0) { $W.MinHeight = [Math]::Min($W.MinHeight * $s, $wa.Height) }
    } catch { }
}
function Set-HMUiScale([double]$Scale, [switch]$Quiet) {
    $s = [Math]::Round([Math]::Max(0.7, [Math]::Min(1.6, $Scale)), 2)
    $script:UiScale = $s
    $w = $script:Window
    if (-not $w -or -not $w.Content) { return }
    $w.Content.LayoutTransform = $(if ([Math]::Abs($s - 1.0) -lt 0.01) { $null } else { New-Object System.Windows.Media.ScaleTransform ($s, $s) })
    $wa = [System.Windows.SystemParameters]::WorkArea
    $w.MinWidth = [Math]::Min(900 * $s, $wa.Width); $w.MinHeight = [Math]::Min(600 * $s, $wa.Height)
    if (-not $Quiet) { Set-Status ("Anzeige {0:N0} %  (Strg + Mausrad / Strg + Plus/Minus, Strg + 0 = automatisch)" -f ($s * 100)) '#FF89B4FA' }
}
function Initialize-HMUiScale {
    $v = 0.0
    try { $v = [double]$script:Settings.UiScale } catch { $v = 0.0 }
    $script:UiScaleAuto = ($v -le 0)
    Set-HMUiScale $(if ($v -le 0) { Get-HMAutoScale } else { $v }) -Quiet
    $script:Window.Add_PreviewMouseWheel({
        param($s, $e)
        if ([System.Windows.Input.Keyboard]::Modifiers -ne [System.Windows.Input.ModifierKeys]::Control) { return }
        $script:UiScaleAuto = $false
        Set-HMUiScale ($script:UiScale + $(if ($e.Delta -gt 0) { 0.05 } else { -0.05 }))
        $e.Handled = $true
    })
    $script:Window.Add_PreviewKeyDown({
        param($s, $e)
        if ([System.Windows.Input.Keyboard]::Modifiers -ne [System.Windows.Input.ModifierKeys]::Control) { return }
        switch ("$($e.Key)") {
            { $_ -in 'OemPlus', 'Add' } { $script:UiScaleAuto = $false; Set-HMUiScale ($script:UiScale + 0.05); $e.Handled = $true }
            { $_ -in 'OemMinus', 'Subtract' } { $script:UiScaleAuto = $false; Set-HMUiScale ($script:UiScale - 0.05); $e.Handled = $true }
            { $_ -in 'D0', 'NumPad0' } { $script:UiScaleAuto = $true; Set-HMUiScale (Get-HMAutoScale); $e.Handled = $true }
        }
    })
}
# beim Beenden merken (0 = automatisch)
function Get-HMUiScaleSetting { if ($script:UiScaleAuto) { return 0 } else { return [double]$script:UiScale } }

