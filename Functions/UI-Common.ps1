#Requires -Version 5.1
<#
.SYNOPSIS
    Gemeinsame Oberflaechen-Bausteine: Tabellenfenster (Filter, Sortierung, CSV, Drucken, Aktions-Buttons),
    Texteingabe-Dialog, verstaendliche Remote-Fehlermeldungen.
.NOTES
    Wird im UI-Thread geladen (dot-source aus HUMig.ps1). Nutzt $script:Window, $script:AppIcon.
#>

# ----------------------------------------------------------------------------
# Meldungen und Rueckfragen im HUMig-Stil (ersetzt die Windows-MessageBox ueberall nach dem Start)
# Mode: OK | OKCancel | YesNo | YesNoCancel.  Icon: Information | Warning | Error | Question.
# Rueckgabe als Text: 'OK' | 'Cancel' | 'Yes' | 'No' (wie MessageBoxResult, Vergleiche mit -eq 'Yes' bleiben gueltig).
# Schliessen (X, Esc): OK -> 'OK', OKCancel/YesNoCancel -> 'Cancel', YesNo -> 'No'.
# -Default bestimmt den Enter-Knopf; ohne Angabe: Warnung mit Ja/Nein -> Nein (sicher), sonst erster Knopf.
# Rueckfall auf die Windows-MessageBox, wenn das Hauptfenster noch nicht steht oder das Fenster nicht aufgebaut werden kann.
# ----------------------------------------------------------------------------
function Show-HMDialogBox {
    # -Labels: eigene Knopftexte je Rueckgabewert (z.B. @{ Yes = 'Starten'; No = 'Nicht starten' }) - Rueckgabe, Standardknopf,
    # Enter, Esc und Schliessen bleiben wie ohne den Parameter
    # -YesColor: optionale Farbe des Ja-/OK-Knopfs (#AARRGGBB oder #RRGGBB); ohne Angabe wie bisher (Warnung/Fehler rot, sonst blau)
    # -CloseResult: Rueckgabe fuer Esc und Schliessen (X), wenn sie keinem Knopf entsprechen soll (z.B. 'Later', wenn der
    #   letzte Knopf eine dauerhafte Wahl ist). Ohne Angabe wie bisher: Esc/X = Nein bzw. Abbrechen.
    param([object]$Owner = $null, [string]$Text = '', [string]$Title = 'HUMig', [string]$Mode = 'OK', [string]$Icon = 'Information', [string]$Default = '', [hashtable]$Labels = $null, [string]$YesColor = '', [string]$CloseResult = '')
    $Mode = switch ("$Mode") { 'YesNo' { 'YesNo' } 'YesNoCancel' { 'YesNoCancel' } 'OKCancel' { 'OKCancel' } default { 'OK' } }
    $Icon = switch ("$Icon") { 'Warning' { 'Warning' } 'Exclamation' { 'Warning' } 'Error' { 'Error' } 'Stop' { 'Error' } 'Hand' { 'Error' } 'Question' { 'Question' } default { 'Information' } }
    $o = $null
    try { if ($Owner -is [System.Windows.Window] -and $Owner.IsLoaded) { $o = $Owner } elseif ($script:Window -and $script:Window.IsLoaded) { $o = $script:Window } } catch { $o = $null }
    $fallback = {
        if ($Labels -and $Labels.Count) {
            $fix = @{ Yes = 'Ja'; No = 'Nein'; Cancel = 'Abbrechen'; OK = 'OK' }
            # mit -CloseResult gilt Abbrechen in der Windows-Meldung als "spaeter fragen" (X/Esc sind dort nicht unterscheidbar)
            $leg = @(foreach ($k in 'Yes', 'No', 'OK', 'Cancel') { if ($Labels.ContainsKey($k) -and "$($Labels[$k])") { "$($fix[$k]) = $(if ($k -eq 'Cancel' -and $CloseResult) { 'spaeter fragen' } else { $Labels[$k] })" } }) -join ', '
            if ($leg) { $Text = "($leg)`n`n$Text" }
        }
        $img = $(if ($Icon -eq 'Information') { 'Information' } else { $Icon })
        $def = $(if ($Default) { $Default } elseif ($Mode -eq 'YesNo' -and $Icon -eq 'Warning') { 'No' } elseif ($Mode -in @('YesNoCancel', 'OKCancel') -and $Icon -eq 'Warning') { 'Cancel' } else { '' })
        $r = if ($o -and $def) { [System.Windows.MessageBox]::Show($o, $Text, $Title, $Mode, $img, $def) }
        elseif ($o) { [System.Windows.MessageBox]::Show($o, $Text, $Title, $Mode, $img) }
        elseif ($def) { [System.Windows.MessageBox]::Show($Text, $Title, $Mode, $img, $def) }
        else { [System.Windows.MessageBox]::Show($Text, $Title, $Mode, $img) }
        # Windows-Meldung unterscheidet X/Esc nicht vom Abbrechen-Knopf: mit -CloseResult gilt beides als "nicht entschieden"
        if ($CloseResult -and "$r" -in @('Cancel', 'None')) { return $CloseResult }
        return "$r"
    }
    if (-not $o) { return (& $fallback) }
    try {
        $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" MinWidth="420" MinHeight="150" WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#FF1E1E2E" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="#FF181825" BorderBrush="#FF313244" BorderThickness="0,1,0,0" Padding="14,9">
      <StackPanel x:Name="pnlButtons" Orientation="Horizontal" HorizontalAlignment="Right"/>
    </Border>
    <Grid Margin="18,18,22,16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid x:Name="icoBox" Width="34" Height="34" VerticalAlignment="Top" Margin="0,0,16,0">
        <Ellipse x:Name="icoCircle"/>
        <TextBlock x:Name="icoGlyph" Foreground="#FF1E1E2E" FontSize="19" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
      </Grid>
      <ScrollViewer x:Name="scroll" Grid.Column="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" VerticalAlignment="Center">
        <TextBox x:Name="txt" IsReadOnly="True" TextWrapping="Wrap" BorderThickness="0" Background="Transparent" Foreground="#FFCDD6F4"
                 FontSize="13" Padding="0" Cursor="Arrow" IsTabStop="False" MinWidth="300"/>
      </ScrollViewer>
    </Grid>
  </DockPanel>
</Window>
'@
        $w = [System.Windows.Markup.XamlReader]::Parse($x)
        $w.Title = "$Title"
        if ($script:AppIcon) { try { $w.Icon = $script:AppIcon } catch { } }
        try { $w.Owner = $o } catch { $w.WindowStartupLocation = 'CenterScreen'; $w.ShowInTaskbar = $true }
        $txt = "$Text".TrimEnd()
        $tb = $w.FindName('txt'); $tb.Text = $txt
        $len = $txt.Length; $lines = @($txt -split "`n").Count
        $tb.MaxWidth = $(if ($len -gt 1200 -or $lines -gt 24) { 760 } elseif ($len -gt 400) { 620 } else { 520 })
        $wa = [System.Windows.SystemParameters]::WorkArea
        $w.FindName('scroll').MaxHeight = [Math]::Max(240, $wa.Height * 0.65)
        $bc = [System.Windows.Media.BrushConverter]::new()
        $ic = switch ($Icon) { 'Warning' { @('#FFF9E2AF', '!') } 'Error' { @('#FFF38BA8', [string][char]0x2715) } 'Question' { @('#FFCBA6F7', '?') } default { @('#FF89B4FA', 'i') } }
        $w.FindName('icoCircle').Fill = $bc.ConvertFrom($ic[0])
        $g = $w.FindName('icoGlyph'); $g.Text = $ic[1]
        if ($Icon -eq 'Error') { $g.FontSize = 16; $g.Margin = [System.Windows.Thickness]::new(0) }
        $kind = switch ($Icon) { 'Warning' { 'Warnung' } 'Error' { 'Fehler' } 'Question' { 'Frage' } default { 'Hinweis' } }
        $ap = [System.Windows.Automation.AutomationProperties]
        $short = $(if ($txt.Length -gt 400) { $txt.Substring(0, 400) + ' ...' } else { $txt })
        $ap::SetName($w, "${kind}: $Title"); $ap::SetName($w.FindName('icoBox'), $kind); $ap::SetName($tb, $short)
        # Knoepfe: Blau = Standardaktion, Rot = Ja bei Warnung (etwas Riskantes), Grau = Nein/Abbrechen
        $yesCol = $(if ($YesColor -match '^#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$') { $YesColor } elseif ($Icon -in @('Warning', 'Error')) { '#FFF38BA8' } else { '#FF89B4FA' })
        $defs = @(switch ($Mode) {
            'YesNo' { @(@('Yes', 'Ja', $yesCol, '#FF1E1E2E'), @('No', 'Nein', '#FF45475A', '#FFCDD6F4')) }
            'YesNoCancel' { @(@('Yes', 'Ja', $yesCol, '#FF1E1E2E'), @('No', 'Nein', '#FF45475A', '#FFCDD6F4'), @('Cancel', 'Abbrechen', '#FF45475A', '#FFCDD6F4')) }
            'OKCancel' { @(@('OK', 'OK', $yesCol, '#FF1E1E2E'), @('Cancel', 'Abbrechen', '#FF45475A', '#FFCDD6F4')) }
            default { , @('OK', 'OK', '#FF89B4FA', '#FF1E1E2E') }
        })
        if ($Labels) { foreach ($d in $defs) { if ($Labels.ContainsKey($d[0]) -and "$($Labels[$d[0]])") { $d[1] = "$($Labels[$d[0]])" } } }
        $keys = @($defs | ForEach-Object { $_[0] })
        $cancelKey = $(switch ($Mode) { 'YesNo' { 'No' } 'YesNoCancel' { 'Cancel' } 'OKCancel' { 'Cancel' } default { 'OK' } })
        $defaultKey = $(if ($Default -and $keys -contains "$Default") { "$Default" } elseif ($Mode -eq 'YesNo' -and $Icon -eq 'Warning') { 'No' } elseif ($Mode -in @('YesNoCancel', 'OKCancel') -and $Icon -eq 'Warning') { $cancelKey } else { $keys[0] })
        $st = @{ R = $(if ($CloseResult) { $CloseResult } else { $cancelKey }); First = $null }
        $w.Tag = $st
        foreach ($b in $defs) {
            $btn = New-Object System.Windows.Controls.Button
            $btn.Content = $b[1]; $btn.Tag = $b[0]; $btn.MinWidth = 96; $btn.Height = 28; $btn.FontWeight = [System.Windows.FontWeights]::SemiBold
            $btn.Padding = [System.Windows.Thickness]::new(12, 0, 12, 0); $btn.Cursor = [System.Windows.Input.Cursors]::Hand
            $btn.Background = $bc.ConvertFrom($b[2]); $btn.Foreground = $bc.ConvertFrom($b[3]); $btn.BorderThickness = [System.Windows.Thickness]::new(0)
            $ap::SetName($btn, $(if ($b[0] -eq $defaultKey -and $defs.Count -gt 1) { "$($b[1]) (Enter)" } else { "$($b[1])" }))
            $ap::SetHelpText($btn, $short)
            if ($b[0] -eq $defaultKey) { $btn.IsDefault = $true; $st.First = $btn }
            if ($b[0] -eq $cancelKey -and -not $CloseResult) { $btn.IsCancel = $true }
            $btn.Add_Click({ param($sd, $e) $win = [System.Windows.Window]::GetWindow($sd); $win.Tag.R = "$($sd.Tag)"; $win.Close() })
            if ($b[0] -eq $defaultKey -and $defs.Count -gt 1) {
                # vorgewaehlter Knopf (Enter) mit hellem Rahmen
                $fr = New-Object System.Windows.Controls.Border
                $fr.BorderBrush = $bc.ConvertFrom('#FFCDD6F4'); $fr.BorderThickness = [System.Windows.Thickness]::new(2)
                $fr.CornerRadius = [System.Windows.CornerRadius]::new(4); $fr.Padding = [System.Windows.Thickness]::new(1); $fr.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
                $fr.ToolTip = 'Enter'; $fr.Child = $btn
                [void]$w.FindName('pnlButtons').Children.Add($fr)
            } else { $btn.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0); [void]$w.FindName('pnlButtons').Children.Add($btn) }
        }
        $w.Add_KeyDown({
            param($sd, $e)
            if ($e.Key -eq 'Escape' -and $sd.Tag.Close) { $sd.Close(); $e.Handled = $true; return }
            if ($e.Key -eq 'C' -and ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Control)) {
                $t = $sd.FindName('txt'); if ($t.SelectionLength) { return }
                try { [System.Windows.Clipboard]::SetText("$($sd.Title)`r`n`r`n$($t.Text)") } catch { }
                $e.Handled = $true
            }
        })
        $st.Close = [bool]$CloseResult
        $w.Add_ContentRendered({ param($sd, $e) if ($sd.Tag.First) { [void]$sd.Tag.First.Focus() } })
        Set-HMWindowScale $w
        [void]$w.ShowDialog()
        return "$($st.R)"
    } catch {
        try { Out-Console "Meldungsfenster: $($_.Exception.Message) - Windows-Meldung verwendet" 'Warning' } catch { }
        return (& $fallback)
    }
}

# Wartefenster (nicht modal): zeigt "bitte warten", wird spaeter mit Update-HMWaitBox auf Ergebnis gestellt und freigegeben.
# Rueckgabe: Fenster (oder $null, wenn das Hauptfenster noch nicht steht).
# Benutzer im Anmeldefenster pruefen: '' = in Ordnung, sonst der Hinweis (leer, nur "PC\" ohne Konto, Leerzeichen am Rand der Teile)
function Test-HMCredUserName([string]$Name) {
    $n = "$Name".Trim()
    if (-not $n) { return 'Bitte einen Benutzer eingeben, z.B. PC\Konto.' }
    if ($n -match '\\$' -or $n -match '^\\') { return 'Bitte den Kontonamen ergaenzen, z.B. PC\Konto (nur "PC\" reicht nicht).' }
    if ($n -match '@$' -or $n -match '^@') { return 'Bitte den Benutzer vollstaendig eingeben, z.B. konto@domaene oder PC\Konto.' }
    return ''
}
# XAML des Anmeldefensters (ohne Fenster zu zeigen, damit Tests es laden koennen). Mit $SaveText kommt unter dem Kennwort ein Haken (chkSave)
function Get-HMCredBoxXaml([string]$SaveText = '') {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" MinWidth="440" WindowStartupLocation="CenterOwner" ResizeMode="NoResize"
        ShowInTaskbar="False" Background="#FF1E1E2E" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="#FF181825" BorderBrush="#FF313244" BorderThickness="0,1,0,0" Padding="14,9">
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
        <Border BorderBrush="#FFCDD6F4" BorderThickness="2" CornerRadius="4" Padding="1" Margin="8,0,0,0" ToolTip="Enter">
          <Button x:Name="btnOk" Content="Verbinden" IsDefault="True" MinWidth="96" Height="28" FontWeight="SemiBold" Padding="12,0" Cursor="Hand" Background="#FF89B4FA" Foreground="#FF1E1E2E" BorderThickness="0" ToolTip="Mit diesen Anmeldedaten verbinden"/>
        </Border>
        <Button x:Name="btnCancel" Content="Abbrechen" IsCancel="True" MinWidth="96" Height="28" FontWeight="SemiBold" Padding="12,0" Margin="8,0,0,0" Cursor="Hand" Background="#FF45475A" Foreground="#FFCDD6F4" BorderThickness="0" ToolTip="Nicht verbinden"/>
      </StackPanel>
    </Border>
    <StackPanel Margin="18,16,22,14">
      <TextBlock x:Name="txt" TextWrapping="Wrap" MaxWidth="480" Foreground="#FFCDD6F4" FontSize="13" Margin="0,0,0,12"/>
      <TextBlock Text="Benutzer (PC\Konto):" Foreground="#FFA6ADC8" Margin="0,0,0,3"/>
      <TextBox x:Name="txtUser" Background="#FF313244" Foreground="#FFCDD6F4" BorderBrush="#FF45475A" CaretBrush="#FFCDD6F4" Padding="4,3" Margin="0,0,0,10" ToolTip="Konto mit Adminrechten am anderen PC, z.B. PC\Konto fuer ein lokales Konto oder DOMAENE\Konto"/>
      <TextBlock Text="Kennwort:" Foreground="#FFA6ADC8" Margin="0,0,0,3"/>
      <PasswordBox x:Name="pwd" Background="#FF313244" Foreground="#FFCDD6F4" BorderBrush="#FF45475A" CaretBrush="#FFCDD6F4" Padding="4,3" ToolTip="Kennwort des Kontos - wird nicht gespeichert, gilt nur bis HUMig beendet wird"/>
      <!--HMSAVE-->
      <TextBlock x:Name="txtErr" Visibility="Collapsed" TextWrapping="Wrap" MaxWidth="480" Foreground="#FFF38BA8" Margin="0,8,0,0"/>
    </StackPanel>
  </DockPanel>
</Window>
'@
    if ("$SaveText".Trim()) {
        $t = [System.Security.SecurityElement]::Escape("$SaveText".Trim())
        $tip = 'Kennwort verschluesselt in der Windows-Anmeldeinformationsverwaltung dieses Kontos. Lesen koennen es Programme, die unter demselben Windows-Konto laufen wie HUMig. Entfernen: Werkzeuge &gt; Gespeicherte Anmeldedaten.'
        $chk = '<CheckBox x:Name="chkSave" Foreground="#FFCDD6F4" FontSize="13" Margin="0,10,0,0" VerticalContentAlignment="Top" Cursor="Hand" ToolTip="' + $tip + '"><TextBlock Text="' + $t + '" TextWrapping="Wrap" MaxWidth="450" Foreground="#FFCDD6F4" FontSize="13"/></CheckBox>'
        $x = $x.Replace('<!--HMSAVE-->', $chk)
        # das Kennwort wird dann gemerkt, wenn der Haken gesetzt ist: der Hinweis "wird nicht gespeichert" waere falsch
        $x = $x.Replace('ToolTip="Kennwort des Kontos - wird nicht gespeichert, gilt nur bis HUMig beendet wird"', 'ToolTip="Kennwort des Kontos"')
    } else {
        $x = $x.Replace("      <!--HMSAVE-->`r`n", '').Replace("      <!--HMSAVE-->`n", '').Replace('<!--HMSAVE-->', '')
    }
    return $x
}
# Anmeldedaten fuer einen anderen PC im HUMig-Design (Get-Credential zeigt unter PowerShell 7 kein Fenster, sondern fragt in der
# Konsole - die ist bei HUMig nicht sichtbar). Rueckgabe ohne $SaveText: PSCredential oder $null (Abbrechen, leerer Benutzer).
# Mit $SaveText (Text des Hakens "speichern"): [pscustomobject]@{ Credential; Save } oder $null
function Show-HMCredentialBox {
    param([object]$Owner = $null, [string]$Title = 'Anmeldedaten', [string]$Text = '', [string]$UserName = '', [string]$SaveText = '', [bool]$SaveChecked = $false)
    $withSave = [bool]("$SaveText".Trim())
    $o = $null
    try { if ($Owner -is [System.Windows.Window] -and $Owner.IsLoaded) { $o = $Owner } elseif ($script:Window -and $script:Window.IsLoaded) { $o = $script:Window } } catch { $o = $null }
    try { $w = [System.Windows.Markup.XamlReader]::Parse((Get-HMCredBoxXaml $SaveText)) } catch {
        # Rueckfall nur, wenn das Fenster gar nicht geladen werden kann, und nur unter Windows PowerShell (dort zeigt Get-Credential
        # ein Fenster, unter PowerShell 7 fragt es unsichtbar in der Konsole)
        if ($PSVersionTable.PSEdition -ne 'Desktop') { return $null }
        try {
            if ($UserName) { $gc = Get-Credential -UserName $UserName -Message $Text } else { $gc = Get-Credential -Message $Text }
            if ($withSave -and $gc) { return [pscustomobject]@{ Credential = $gc; Save = [bool]$SaveChecked } }
            return $gc
        } catch { return $null }
    }
    try {
        $w.Title = "$Title"
        if ($script:AppIcon) { try { $w.Icon = $script:AppIcon } catch { } }
        if ($o) { try { $w.Owner = $o } catch { $w.WindowStartupLocation = 'CenterScreen'; $w.ShowInTaskbar = $true } } else { $w.WindowStartupLocation = 'CenterScreen'; $w.ShowInTaskbar = $true }
        $w.FindName('txt').Text = "$Text".TrimEnd()
        $u = $w.FindName('txtUser'); $u.Text = "$UserName"
        if ($withSave) { $w.FindName('chkSave').IsChecked = $SaveChecked }
        $st = @{ Ok = $false }
        $w.Tag = $st
        $w.FindName('btnOk').Add_Click({
            param($sd, $e)
            $win = [System.Windows.Window]::GetWindow($sd)
            $why = Test-HMCredUserName "$($win.FindName('txtUser').Text)"
            if ($why) { $er = $win.FindName('txtErr'); $er.Text = $why; $er.Visibility = 'Visible'; [void]$win.FindName('txtUser').Focus(); return }
            $win.Tag.Ok = $true; $win.Close()
        })
        $w.Add_ContentRendered({ param($sd, $e) $t = $sd.FindName('txtUser'); if ("$($t.Text)" -and "$($t.Text)" -notmatch '\\$') { [void]$sd.FindName('pwd').Focus() } else { [void]$t.Focus(); $t.CaretIndex = $t.Text.Length } })
        try { Set-HMWindowScale $w } catch { }
        [void]$w.ShowDialog()
        if (-not $st.Ok) { return $null }
        $name = "$($u.Text)".Trim()
        if (-not $name) { return $null }
        $cred = New-Object System.Management.Automation.PSCredential($name, $w.FindName('pwd').SecurePassword)
        if (-not $withSave) { return $cred }
        return [pscustomobject]@{ Credential = $cred; Save = ($w.FindName('chkSave').IsChecked -eq $true) }
    } catch { return $null }
}
function Show-HMWaitBox([string]$Title, [string]$Text, [object]$Owner = $null) {
    $o = $null
    try { if ($Owner -is [System.Windows.Window] -and $Owner.IsLoaded) { $o = $Owner } elseif ($script:Window -and $script:Window.IsLoaded) { $o = $script:Window } } catch { $o = $null }
    if (-not $o) { return $null }
    try {
        $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" MinWidth="440" WindowStartupLocation="CenterOwner" ResizeMode="NoResize" ShowInTaskbar="False"
        Background="#FF1E1E2E" UseLayoutRounding="True" TextOptions.TextFormattingMode="Display">
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="#FF181825" BorderBrush="#FF313244" BorderThickness="0,1,0,0" Padding="14,9">
      <DockPanel>
        <TextBlock x:Name="lblState" Foreground="#FFA6ADC8" VerticalAlignment="Center" FontSize="12"/>
        <Button x:Name="btnOk" Content="OK" MinWidth="96" Height="28" HorizontalAlignment="Right" FontWeight="SemiBold" Background="#FF89B4FA" Foreground="#FF1E1E2E" BorderThickness="0" IsEnabled="False" Cursor="Hand"/>
      </DockPanel>
    </Border>
    <Grid Margin="18,18,22,16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Grid Width="34" Height="34" VerticalAlignment="Top" Margin="0,0,16,0">
        <Ellipse x:Name="icoCircle" Fill="#FF89B4FA"/>
        <TextBlock x:Name="icoGlyph" Text="…" Foreground="#FF1E1E2E" FontSize="19" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-6,0,0"/>
      </Grid>
      <StackPanel Grid.Column="1" VerticalAlignment="Center">
        <TextBlock x:Name="txt" Foreground="#FFCDD6F4" FontSize="13" TextWrapping="Wrap" MaxWidth="560"/>
        <ProgressBar x:Name="bar" IsIndeterminate="True" Height="6" Margin="0,12,0,0" Background="#FF313244" Foreground="#FF89B4FA" BorderThickness="0"/>
      </StackPanel>
    </Grid>
  </DockPanel>
</Window>
'@
        $w = [System.Windows.Markup.XamlReader]::Parse($x)
        $w.Title = "$Title"
        if ($script:AppIcon) { try { $w.Icon = $script:AppIcon } catch { } }
        try { $w.Owner = $o } catch { }
        $w.FindName('txt').Text = "$Text"
        $w.FindName('lblState').Text = 'Bitte warten ...'
        $w.Tag = @{ Done = $false }
        $w.FindName('btnOk').Add_Click({ param($sd, $e) [System.Windows.Window]::GetWindow($sd).Close() })
        # solange nicht fertig: Schliessen (X, Alt+F4) nur ausblenden, nicht moeglich - Ergebnis soll ankommen
        $w.Add_Closing({ param($sd, $e) if (-not $sd.Tag.Done) { $e.Cancel = $true } })
        Set-HMWindowScale $w
        $w.Show()
        return $w
    } catch { return $null }
}
# Wartefenster auf Ergebnis stellen: Icon Information | Success | Warning | Error, Text, OK-Knopf frei (Enter/Esc schliessen)
function Update-HMWaitBox($W, [string]$Text, [string]$Icon = 'Success', [string]$State = 'Fertig') {
    if (-not $W) { return }
    try {
        if (-not $W.IsLoaded) { return }
        $bc = [System.Windows.Media.BrushConverter]::new()
        $ic = switch ($Icon) { 'Success' { @('#FFA6E3A1', [string][char]0x2713) } 'Warning' { @('#FFF9E2AF', '!') } 'Error' { @('#FFF38BA8', [string][char]0x2715) } default { @('#FF89B4FA', 'i') } }
        $W.FindName('icoCircle').Fill = $bc.ConvertFrom($ic[0])
        $g = $W.FindName('icoGlyph'); $g.Text = $ic[1]; $g.Margin = [System.Windows.Thickness]::new(0, -2, 0, 0)
        $W.FindName('txt').Text = "$Text"
        $W.FindName('bar').Visibility = 'Collapsed'
        $W.FindName('lblState').Text = "$State"
        $W.Tag.Done = $true
        $b = $W.FindName('btnOk'); $b.IsEnabled = $true; $b.IsDefault = $true; $b.IsCancel = $true
        $b.Background = $bc.ConvertFrom($ic[0])
        try { $W.Activate() | Out-Null; [void]$b.Focus() } catch { }
    } catch { }
}

# ----------------------------------------------------------------------------
# Tabellenfenster (nicht modal)
# ----------------------------------------------------------------------------
function Show-DataGridWindow {
    param(
        [string]$Title,
        [string[]]$Columns,
        [object[]]$Rows,               # Array von Arrays (Werte in Spaltenreihenfolge)
        [string]$Sort = '',
        [string]$CountText = '',
        [int]$Width = 900,
        [int]$Height = 560,
        [hashtable]$ColumnTypes = @{},
        [object[]]$Actions = @(),      # @{ Text; Color; Handler = { param($rows, $win, $ctx) }; NoSelection = $true }
        [object]$ActionContext = $null
    )
    $safeTitle = [System.Security.SecurityElement]::Escape($Title)
    $dgXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$safeTitle" Height="$Height" Width="$Width" MinWidth="400" MinHeight="250"
        WindowStartupLocation="CenterOwner" Background="#FF1E1E2E" ResizeMode="CanResizeWithGrip">
  <DockPanel LastChildFill="True">
    <Border DockPanel.Dock="Top" Background="#FF181825" Padding="6,4">
      <DockPanel>
        <TextBlock Text="Filter:" Foreground="#FFA6ADC8" VerticalAlignment="Center" Margin="0,0,6,0"/>
        <TextBox x:Name="txtFilter" Background="#FF313244" Foreground="#FFCDD6F4" BorderBrush="#FF585B70" CaretBrush="#FFCDD6F4" Padding="4,2"/>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#FF11111B" Padding="6,4">
      <StackPanel Orientation="Horizontal">
        <StackPanel x:Name="pnlActions" Orientation="Horizontal"/>
        <Button x:Name="btnPrint" Content="Drucken" Width="100" Height="26" Background="#FF89B4FA" Foreground="#FF1E1E2E" FontWeight="SemiBold" Cursor="Hand"/>
        <Button x:Name="btnCsv" Content="Als CSV exportieren" Width="160" Height="26" Margin="6,0,0,0" Background="#FFA6E3A1" Foreground="#FF1E1E2E" FontWeight="SemiBold" Cursor="Hand"/>
        <TextBlock x:Name="lblCount" Text="" Foreground="#FFA6ADC8" VerticalAlignment="Center" Margin="12,0,0,0"/>
      </StackPanel>
    </Border>
    <DataGrid x:Name="dg" AutoGenerateColumns="True" IsReadOnly="True"
              Background="#FF313244" Foreground="#FFCDD6F4" RowBackground="#FF313244"
              AlternatingRowBackground="#FF45475A" GridLinesVisibility="Horizontal"
              HorizontalGridLinesBrush="#FF585B70" BorderBrush="#FF585B70"
              HeadersVisibility="Column" CanUserSortColumns="True" SelectionUnit="FullRow">
      <DataGrid.ColumnHeaderStyle>
        <Style TargetType="DataGridColumnHeader">
          <Setter Property="Background" Value="#FF181825"/>
          <Setter Property="Foreground" Value="#FFCDD6F4"/>
          <Setter Property="FontWeight" Value="SemiBold"/>
          <Setter Property="Padding" Value="6,4"/>
          <Setter Property="BorderBrush" Value="#FF45475A"/>
          <Setter Property="BorderThickness" Value="0,0,1,1"/>
        </Style>
      </DataGrid.ColumnHeaderStyle>
      <DataGrid.CellStyle>
        <Style TargetType="DataGridCell">
          <Setter Property="BorderThickness" Value="0"/>
          <Style.Triggers>
            <Trigger Property="IsSelected" Value="True">
              <Setter Property="Background" Value="#FF89B4FA"/>
              <Setter Property="Foreground" Value="#FF1E1E2E"/>
            </Trigger>
          </Style.Triggers>
        </Style>
      </DataGrid.CellStyle>
    </DataGrid>
  </DockPanel>
</Window>
"@
    $w = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlNodeReader]::new(([xml]$dgXaml)))
    $dg        = $w.FindName('dg')
    $btnPrint  = $w.FindName('btnPrint')
    $btnCsv    = $w.FindName('btnCsv')
    $lblCnt    = $w.FindName('lblCount')
    $txtFilter = $w.FindName('txtFilter')
    if ($script:AppIcon) { $w.Icon = $script:AppIcon }

    $dt = New-Object System.Data.DataTable
    foreach ($c in $Columns) {
        $type = if ($ColumnTypes.ContainsKey($c)) { $ColumnTypes[$c] } else { [string] }
        [void]$dt.Columns.Add($c, $type)
    }
    foreach ($r in $Rows) {
        $row = $dt.NewRow()
        for ($i = 0; $i -lt $Columns.Count; $i++) {
            $v = if ($i -lt @($r).Count) { @($r)[$i] } else { $null }
            if ($null -eq $v -or "$v" -eq '') { $row[$i] = [System.DBNull]::Value } else { $row[$i] = $v }
        }
        $dt.Rows.Add($row)
    }
    $dv = $dt.DefaultView
    if ($Sort) { try { $dv.Sort = $Sort } catch { } }
    # Spaltenkopf als TextBlock: sonst verschluckt WPF '_' (Access-Key)
    $dg.Add_AutoGeneratingColumn({
        param($s, $e)
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = ("$($e.PropertyName)" -replace '_', ' ')
        $e.Column.Header = $tb
        # Breite nach Inhalt (ganzer Text sichtbar, sonst waagrechter Bildlauf)
        $e.Column.Width = [System.Windows.Controls.DataGridLength]::Auto
    })
    $dg.ItemsSource = $dv
    $baseCount = if ($CountText) { $CountText } else { "$($dt.Rows.Count) Eintraege" }
    $lblCnt.Text = $baseCount
    $printTitle = $Title
    $colNames = @($Columns)

    # Diese Handler brauchen nur lokale Variablen -> GetNewClosure ist hier korrekt
    $txtFilter.Add_TextChanged({
        $t = $txtFilter.Text
        if ([string]::IsNullOrWhiteSpace($t)) { $dv.RowFilter = ''; $lblCnt.Text = $baseCount; return }
        $sb = New-Object System.Text.StringBuilder
        foreach ($ch in $t.Trim().ToCharArray()) {
            if ($ch -eq "'") { [void]$sb.Append("''") }
            elseif ('*%[]'.IndexOf($ch) -ge 0) { [void]$sb.Append("[$ch]") }
            else { [void]$sb.Append($ch) }
        }
        $pat = $sb.ToString()
        $parts = foreach ($cn in $colNames) { "Convert([$cn], 'System.String') LIKE '*$pat*'" }
        try { $dv.RowFilter = ($parts -join ' OR ') } catch { $dv.RowFilter = '' }
        $lblCnt.Text = "$($dv.Count) von $($dt.Rows.Count) Eintraegen (gefiltert)"
    }.GetNewClosure())

    $btnPrint.Add_Click({
        $pd = New-Object System.Windows.Controls.PrintDialog
        if ($pd.ShowDialog() -eq $true) {
            try {
                $dg.UpdateLayout()
                $size = New-Object System.Windows.Size $pd.PrintableAreaWidth, $pd.PrintableAreaHeight
                $dg.Measure($size); $dg.Arrange((New-Object System.Windows.Rect $size))
                $pd.PrintVisual($dg, $printTitle)
            } catch { [void](Show-HMDialogBox -Text "Druck fehlgeschlagen: $_" -Title 'Drucken' -Mode 'OK' -Icon 'Error') }
            finally { $dg.InvalidateMeasure() }
        }
    }.GetNewClosure())

    $btnCsv.Add_Click({
        $sfd = New-Object Microsoft.Win32.SaveFileDialog
        $sfd.Filter = 'CSV (*.csv)|*.csv'
        $sfd.FileName = ($printTitle -replace '[\\/:*?"<>|]', '_') + '.csv'
        if ($sfd.ShowDialog() -eq $true) {
            try {
                $out = foreach ($rv in $dv) {
                    $o = [ordered]@{}
                    foreach ($cn in $colNames) { $val = $rv.Row[$cn]; $o[$cn] = if ($val -is [System.DBNull]) { '' } elseif ($val -is [datetime]) { $val.ToString('dd.MM.yyyy HH:mm:ss') } else { "$val" } }
                    [pscustomobject]$o
                }
                @($out) | Export-Csv -Path $sfd.FileName -NoTypeInformation -Encoding UTF8 -Delimiter ';' -Force
                [void](Show-HMDialogBox -Text ("Exportiert: $($sfd.FileName)") -Title 'CSV-Export' -Mode 'OK' -Icon 'Information')
            } catch { [void](Show-HMDialogBox -Text "CSV-Export fehlgeschlagen: $_" -Title 'Export' -Mode 'OK' -Icon 'Error') }
        }
    }.GetNewClosure())

    # Aktions-Buttons: Daten im Tag, Handler ohne Closure (Skript-Funktionen bleiben sichtbar)
    $pnl = $w.FindName('pnlActions')
    foreach ($act in @($Actions)) {
        if (-not $act) { continue }
        $b = New-Object System.Windows.Controls.Button
        $b.Content = $act.Text
        $b.Height = 26; $b.MinWidth = 90
        $b.Padding = [System.Windows.Thickness]::new(10, 0, 10, 0)
        $b.Margin = [System.Windows.Thickness]::new(0, 0, 6, 0)
        $b.FontWeight = [System.Windows.FontWeights]::SemiBold
        $b.Cursor = [System.Windows.Input.Cursors]::Hand
        $b.Foreground = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString('#FF1E1E2E'))
        $col = if ($act.Color) { $act.Color } else { '#FF89B4FA' }
        $b.Background = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($col))
        $b.Tag = @{ Act = $act; Ctx = $ActionContext; Grid = $dg; Win = $w; Cols = $colNames }
        $b.Add_Click({
            param($src)
            $t = $src.Tag
            $selRows = @(foreach ($rv in @($t.Grid.SelectedItems)) {
                if ($rv -isnot [System.Data.DataRowView]) { continue }
                $o = [ordered]@{}
                foreach ($cn in $t.Cols) { $v = $rv.Row[$cn]; $o[$cn] = if ($v -is [System.DBNull]) { $null } else { $v } }
                [pscustomobject]$o
            })
            if (-not $t.Act.NoSelection -and $selRows.Count -eq 0) {
                [void](Show-HMDialogBox -Owner $t.Win -Text 'Bitte zuerst eine oder mehrere Zeilen markieren.' -Title ("$($t.Act.Text)") -Mode 'OK' -Icon 'Information')
                return
            }
            try { & $t.Act.Handler $selRows $t.Win $t.Ctx }
            catch { [void](Show-HMDialogBox -Owner $t.Win -Text ("Fehler: $($_.Exception.Message)") -Title ("$($t.Act.Text)") -Mode 'OK' -Icon 'Error') }
        })
        [void]$pnl.Children.Add($b)
    }
    $w.Owner = $script:Window; Set-HMWindowScale $w
    $w.Show()
}

# ----------------------------------------------------------------------------
# Mehrzeilige Texteingabe (z.B. Liste von PC-Namen)
# ----------------------------------------------------------------------------
function Show-TextInputDialog {
    param([string]$Title, [string]$Label, [string]$Text = '', [object]$Owner = $null, [switch]$MultiLine)
    $x = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$([System.Security.SecurityElement]::Escape($Title))" Width="480" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner" Background="#FF1E1E2E">
  <StackPanel Margin="14">
    <TextBlock x:Name="lbl" Foreground="#FFCDD6F4" TextWrapping="Wrap" Margin="0,0,0,8"/>
    <TextBox x:Name="txt" Background="#FF313244" Foreground="#FFCDD6F4" BorderBrush="#FF585B70" CaretBrush="#FFCDD6F4" Padding="4,3" Margin="0,0,0,12"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
      <Button x:Name="ok" Content="OK" Width="100" Height="28" Background="#FFA6E3A1" Foreground="#FF1E1E2E" FontWeight="SemiBold" Margin="0,0,6,0" IsDefault="True"/>
      <Button x:Name="cancel" Content="Abbrechen" Width="100" Height="28" Background="#FF45475A" Foreground="#FFCDD6F4" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
"@
    $w = [System.Windows.Markup.XamlReader]::Parse($x)
    if ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.FindName('lbl').Text = $Label
    $t = $w.FindName('txt'); $t.Text = $Text
    if ($MultiLine) { $t.AcceptsReturn = $true; $t.Height = 160; $t.VerticalScrollBarVisibility = 'Auto'; $w.FindName('ok').IsDefault = $false }
    $res = @{ V = $null }
    $w.FindName('ok').Add_Click({ $res.V = $t.Text; $w.DialogResult = $true }.GetNewClosure())
    $w.Owner = $(if ($Owner) { $Owner } else { $script:Window }); Set-HMWindowScale $w
    [void]$t.Focus()
    if ($w.ShowDialog() -eq $true) { return $res.V }
    return $null
}

# ----------------------------------------------------------------------------
# Remote-Fehler kurz und verstaendlich (WinRM / Kerberos / DNS)
# ----------------------------------------------------------------------------
$script:RemoteErrorMap = @(
    @{ P = '0x80090322|SEC_E_WRONG_PRINCIPAL'; T = 'Kerberos: falsches Ziel (0x80090322) - DNS zeigt auf fremde IP, doppelter SPN oder Computerkonto defekt' }
    @{ P = '0x80090324|SEC_E_TIME_SKEW|Zeitunterschied|clock skew|time difference'; T = 'Kerberos: Uhrzeit weicht mehr als 5 min ab (0x80090324) - am Client w32tm /resync' }
    @{ P = '0x80090311|SEC_E_NO_AUTHENTICATING_AUTHORITY|keine Authentifizierungsautorit|No authority could be contacted'; T = 'Kerberos: kein Domaenencontroller erreichbar bzw. Client nicht in der Domaene (0x80090311)' }
    @{ P = '0x80090303|SEC_E_TARGET_UNKNOWN'; T = 'Kerberos: Ziel unbekannt (0x80090303) - Computerkonto/SPN fehlt im AD' }
    @{ P = '0x8009030e|SEC_E_NO_CREDENTIALS|Anmeldesitzung ist nicht vorhanden|logon session does not exist'; T = 'Anmeldedaten fehlen (0x8009030E) - Kerberos-Ticket abgelaufen (klist purge) oder Doppel-Hop' }
    @{ P = '0x8009030c|SEC_E_LOGON_DENIED'; T = 'Anmeldung verweigert (0x8009030C) - Konto/Kennwort pruefen' }
    @{ P = 'Vertrauensstellung|trust relationship'; T = 'Vertrauensstellung Client <-> Domaene defekt - am Client Test-ComputerSecureChannel -Repair' }
    @{ P = 'mit einer IP-Adresse|with an IP address'; T = 'Ziel als IP angegeben - Kerberos braucht den Computernamen' }
    @{ P = 'TrustedHosts'; T = 'Kerberos nicht moeglich (Alias/CNAME, SPN fehlt, fremde Domaene oder IP) - Computernamen verwenden' }
    @{ P = '0x80338012|in der Anforderung angegebenen Ziel|cannot connect to the destination'; T = 'WinRM nicht erreichbar (0x80338012) - PC aus, Firewall oder WinRM-Dienst/Listener fehlt' }
    @{ P = '0x80072ee7|cannot be resolved|could not be resolved|nicht aufgel|Cannot find the computer|Der angeforderte Name ist g'; T = 'DNS: Computername nicht aufloesbar (0x80072EE7)' }
    @{ P = 'MaxShellsPerUser|maximale Anzahl|maximum number of concurrent|Kontingent|quota'; T = 'WinRM-Kontingent erschoepft (zu viele offene Sitzungen) - WinRM-Dienst am Client neu starten' }
    @{ P = '0x800706BA|RPC-Server ist nicht verf|RPC server is unavailable'; T = 'WMI nicht erreichbar (RPC-Server nicht verfuegbar) - PC aus bzw. nicht im Netz, oder die Firewall am PC laesst WMI nicht durch. Abhilfe: am PC selbst HUMig starten, Lokal waehlen, dann Werkzeuge > Fernwartung aktivieren' }
    @{ P = 'UserName.*Format|user ?name.*format|Benutzername oder (das )?Kennwort ist falsch|user name or password is incorrect|0x8007052E|0x80070523|Format f.r einen Kontennamen|format for an account name'; T = 'Anmeldung abgelehnt - Benutzername oder Kennwort falsch bzw. Benutzer nicht im Format PC\Konto' }
    @{ P = 'Zugriff verweigert|Access is denied|0x80070005'; T = 'Zugriff verweigert - dein Konto ist am Client kein lokaler Admin. PC ohne AD-Domaene mit lokalem Konto: Windows sperrt lokale Admin-Konten fuer den Fernzugriff - am PC selbst HUMig starten, Lokal waehlen, Werkzeuge > Fernwartung aktivieren und lokale Admin-Konten freigeben' }
    @{ P = '0x80338029|within the time specified|innerhalb der angegebenen Zeit|0x80072efd|0x80072ee2|0x800705b4|Zeit.berschreitung|timed out'; T = 'Zeitueberschreitung - PC aus, Firewall blockt WinRM (5985) oder Netzwerk sehr langsam' }
    @{ P = 'WinRM(-| )?(client )?cannot (complete|process)|WinRM(-Client)? kann (den Vorgang|die Anforderung) nicht'; T = 'WinRM nicht erreichbar - PC aus, falscher Name, Firewall oder WinRM deaktiviert' }
)
# -Remote: der Text kommt sicher von einem Zugriff auf einen anderen PC (WMI/DCOM, Verbinden) - dann auch ohne die Stichwoerter
# von WinRM deuten (DCOM meldet nur "Zugriff verweigert" bzw. "Der RPC-Server ist nicht verfuegbar")
function Format-RemoteError([string]$Text, [switch]$Remote) {
    if (-not $Text) { return $Text }
    foreach ($m in $script:RemoteErrorMap) { if ($Text.Contains($m.T)) { return $Text } }
    if (-not $Remote -and $Text -notmatch '(?i)Remoteserver|remote server|WinRM|WS-Management|WS-Verwaltung|Kerberos|0x8[0-9a-f]{7}') { return $Text }
    $pre = ''
    if ($Text -match '^(\s*(?:(?:FEHLER|ERR|WARN|OK)\b[:| ]*)?(?:[^:"]{1,40}:\s+)?)') { $pre = $Matches[1] }
    if ($pre -and $pre -notmatch '(?i)^\s*(FEHLER|ERR|WARN|OK)' -and $pre -match '(?i)Beim Verbinden|Connecting') { $pre = '' }
    foreach ($m in $script:RemoteErrorMap) { if ($Text -match "(?i)$($m.P)") { return "$pre$($m.T)" } }
    if ($Text.Length -gt 300) { return $Text.Substring(0, 300) + ' ...' }
    return $Text
}

# ----------------------------------------------------------------------------
# Datei (Protokoll, Bericht, Anleitung) oeffnen.
# HTML: direkt mit dem Standard-Browser starten (Browser-Zuordnung https), NICHT ueber die .html-Zuordnung - Windows 11 zeigt
# sonst "Waehlen Sie eine App aus" (z.B. wenn HUMig unter einem eigenen Admin-Konto laeuft oder ein neues Programm .html
# registriert hat). Laeuft HUMig unter einem anderen Konto als der Desktop-Benutzer, gilt dessen Standard-Browser (ProgId aus
# seinem Hive, Befehl aber nur aus HKLM und nur ein Programm unter Programme/Windows - sonst der eigene bzw. Edge).
# ----------------------------------------------------------------------------
# Befehlszeile zu einer ProgId (Root = 'HKCU:' oder 'Registry::HKEY_USERS\<SID>'), sonst ''
# -MachineOnly (fremder Benutzer-Hive): Befehl NUR aus HKLM\SOFTWARE\Classes und nur ein Programm unter Programme/Windows,
# keine Skript-Hosts/Installer - den Hive eines anderen Kontos kann dessen Benutzer beliebig fuellen, HUMig startet das als
# Administrator. Mit -Ext zusaetzlich: Browser (http/https/.htm/.html) nur bekannte Browser-Programme, andere Endungen nur
# eine ProgId, die in HKLM fuer diese Endung eingetragen ist (Standardwert oder OpenWithProgids) - sonst z.B. Msi.Package.
function Get-HMProgIdCommand([string]$ProgId, [string]$Root = 'HKCU:', [switch]$MachineOnly, [string]$Ext = '') {
    if (-not "$ProgId".Trim()) { return '' }
    $keys = @("$Root\Software\Classes\$ProgId\shell\open\command", "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\$ProgId\shell\open\command")
    $browser = $false
    if ($MachineOnly) {
        $keys = @($keys[1])
        if ($Ext) {
            $browser = @('http', 'https', '.htm', '.html') -contains $Ext.ToLowerInvariant()
            if (-not $browser -and -not (Test-HMMachineProgIdForExt $ProgId $Ext)) { return '' }
        }
    }
    foreach ($cls in $keys) {
        try {
            $c = (Get-ItemProperty -LiteralPath $cls -ErrorAction Stop).'(default)'
            if ("$c".Trim()) {
                if ($MachineOnly -and -not (Test-HMSafeHandlerCommand "$c".Trim())) { return '' }
                if ($browser -and -not (Test-HMBrowserCommand "$c".Trim())) { return '' }
                return "$c".Trim()
            }
        } catch { }
    }
    return ''
}
# Erstes Programm einer Befehlszeile (Pfad wie angegeben, Umgebungsvariablen aufgeloest), sonst ''
function Get-HMCommandExe([string]$Cmd) {
    if (-not $Cmd -or $Cmd -notmatch '^\s*"([^"]+)"|^\s*(\S+)') { return '' }
    $exe = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
    return [Environment]::ExpandEnvironmentVariables($exe)
}
# Ist das Programm der Befehlszeile ein bekannter Browser? (nur Dateiname; Ort prueft Test-HMSafeHandlerCommand)
function Test-HMBrowserCommand([string]$Cmd) {
    $exe = Get-HMCommandExe $Cmd
    if (-not $exe) { return $false }
    $name = [System.IO.Path]::GetFileName(($exe -replace '\\', '/').Split('/')[-1]).ToLowerInvariant()
    return (@('msedge.exe', 'chrome.exe', 'firefox.exe', 'brave.exe', 'opera.exe', 'launcher.exe', 'vivaldi.exe', 'iexplore.exe') -contains $name)
}
# Ist die ProgId in HKLM fuer diese Endung eingetragen (Standardwert von HKLM\SOFTWARE\Classes\<ext> oder OpenWithProgids)?
function Test-HMMachineProgIdForExt([string]$ProgId, [string]$Ext) {
    if (-not "$ProgId".Trim() -or -not "$Ext".StartsWith('.')) { return $false }
    $k = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\$Ext"
    try { if ("$((Get-ItemProperty -LiteralPath $k -ErrorAction Stop).'(default)')" -ieq $ProgId) { return $true } } catch { }
    try {
        $o = Get-ItemProperty -LiteralPath "$k\OpenWithProgids" -ErrorAction Stop
        if (@($o.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' -and $_.Name -ieq $ProgId }).Count) { return $true }
    } catch { }
    return $false
}
# Programm einer Befehlszeile: liegt es unter %ProgramFiles%, %ProgramFiles(x86)% oder %windir% und ist kein Skript-Host,
# Installer oder sonstiges Werkzeug, das Befehle/Programme startet? (explorer bleibt erlaubt - legitimer Handler)
function Test-HMSafeHandlerCommand([string]$Cmd) {
    $exe = Get-HMCommandExe $Cmd
    if (-not $exe) { return $false }
    if (-not [System.IO.Path]::IsPathRooted($exe) -or $exe -like '\\*') { return $false }
    try { $full = [System.IO.Path]::GetFullPath($exe) } catch { return $false }
    $name = [System.IO.Path]::GetFileNameWithoutExtension($full)
    $deny = @('mshta', 'wscript', 'cscript', 'cmd', 'powershell', 'powershell_ise', 'pwsh', 'rundll32', 'regsvr32',
        'msiexec', 'mmc', 'hh', 'control', 'infdefaultinstall', 'cmstp', 'msbuild', 'installutil', 'regasm', 'regsvcs', 'forfiles',
        'bitsadmin', 'certutil', 'wmic', 'schtasks', 'reg', 'sc', 'net', 'net1', 'msdt', 'odbcconf', 'pcalua')
    if ($deny -contains $name.ToLowerInvariant()) { return $false }
    foreach ($b in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:windir)) {
        if (-not "$b".Trim()) { continue }
        $bp = "$b".TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
        if ($full.StartsWith($bp, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}
# ProgId aus UserChoice bzw. (neuere Windows 11) UserChoiceLatest
function Get-HMUserChoiceProgId([string]$KeyPath) {
    foreach ($k in @("$KeyPath\UserChoiceLatest", "$KeyPath\UserChoice")) {
        try { $p0 = "$((Get-ItemProperty -LiteralPath $k -ErrorAction Stop).ProgId)"; if ($p0) { return $p0 } } catch { }
    }
    return ''
}
function Get-HMAssocCommand([string]$Ext, [string]$Root = 'HKCU:', [switch]$MachineOnly) {
    return (Get-HMProgIdCommand (Get-HMUserChoiceProgId "$Root\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\$Ext") $Root -MachineOnly:$MachineOnly -Ext $Ext)
}
# Standard-Browser (Befehlszeile) eines Kontos, sonst ''
function Get-HMBrowserCommand([string]$Root = 'HKCU:', [switch]$MachineOnly) {
    foreach ($proto in @('https', 'http')) {
        $c = Get-HMProgIdCommand (Get-HMUserChoiceProgId "$Root\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\$proto") $Root -MachineOnly:$MachineOnly -Ext $proto
        if ($c) { return $c }
    }
    return ''
}
function Get-HMDesktopUserSid {
    try {
        $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $sess = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Where-Object { $_.SessionId -eq $sess })) {
            $o = Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction SilentlyContinue
            if ($o -and "$($o.Sid)" -and "$($o.Sid)" -ne $sid) { return "$($o.Sid)" }
        }
    } catch { }
    return ''
}
# Befehlszeile mit Platzhalter %1 starten. Rueckgabe: $true = gestartet
function Start-HMCommandWithFile([string]$Cmd, [string]$Path) {
    if (-not $Cmd -or $Cmd -notmatch '^\s*"([^"]+)"\s*(.*)$|^\s*(\S+)\s*(.*)$') { return $false }
    $exe = if ($Matches[1]) { $Matches[1] } else { $Matches[3] }
    $rest = if ($Matches[1]) { $Matches[2] } else { $Matches[4] }
    $exe = [Environment]::ExpandEnvironmentVariables($exe)
    if (-not (Test-Path -LiteralPath $exe)) { return $false }
    # %1 / %L = Datei (Platzhalter vereinheitlichen, uebrige wie %* entfernen), Pfad nur ohne vorhandene Anfuehrungszeichen quoten
    $r2 = ($rest -replace '%[1lL]', '<<HMFILE>>' -replace '%\*', '' -replace '%[A-Za-z0-9]', '').Trim()
    if ($r2 -notmatch '<<HMFILE>>') { $r2 = "$r2 <<HMFILE>>".Trim() }
    $q = if ($r2 -match '"<<HMFILE>>"' -or $r2 -match '--single-argument\s+<<HMFILE>>') { $Path } else { '"' + $Path + '"' }
    try { Start-Process -FilePath $exe -ArgumentList $r2.Replace('<<HMFILE>>', $q) -ErrorAction Stop; return $true } catch { return $false }
}
# ---- Ansicht-Kopien: Berichte aus dem geschuetzten Backup-Ordner fuer den Browser des Desktop-Benutzers ----
# Darf dieser Benutzer die Datei lesen? Nur ein Allow-Eintrag mit Leserecht fuer seine SID oder fuer Jeder (S-1-1-0),
# Authentifizierte Benutzer (S-1-5-11), Benutzer (S-1-5-32-545), INTERAKTIV (S-1-5-4) zaehlt; die Gruppe Administratoren
# zaehlt nicht (im nicht angehobenen Token nur "deny only"). Ein Deny mit Leserecht fuer genau diese SID sperrt.
# Nicht lesbare ACL, fehlende SID oder Datentraeger ohne ACL: $true (= wie bisher oeffnen, kein neues Risiko).
function Test-HMFileReadableBy([string]$Path, [string]$Sid) {
    try {
        if (-not $Path -or -not $Sid) { return $true }
        $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $rules = @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))
        $readBit = [int][System.Security.AccessControl.FileSystemRights]::ReadData
        $anyone = @($Sid, 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545', 'S-1-5-4')
        foreach ($r in $rules) {
            if (("$($r.AccessControlType)" -eq 'Deny') -and ("$($r.IdentityReference.Value)" -eq $Sid) -and (([int]$r.FileSystemRights -band $readBit) -ne 0)) { return $false }
        }
        foreach ($r in $rules) {
            if (("$($r.AccessControlType)" -eq 'Allow') -and (([int]$r.FileSystemRights -band $readBit) -ne 0) -and ($anyone -contains "$($r.IdentityReference.Value)")) { return $true }
        }
        return $false
    } catch { return $true }
}
# Besitzer (Datei oder Ordner) ist SYSTEM, Administratoren oder das ausfuehrende Konto?
function Test-HMTrustedOwner([string]$Path) {
    try {
        $o = (Get-Acl -LiteralPath $Path -ErrorAction Stop).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        return (@('S-1-5-18', 'S-1-5-32-544', $me) -contains $o)
    } catch { return $false }
}
# Darf ein normaler Benutzer in diesen Ordner schreiben oder Eintraege anlegen? Ja = ein Allow-Eintrag (nicht nur vererbend) mit
# Schreibrecht fuer eine andere SID als SYSTEM, Administratoren und -AllowSid. Nicht lesbare ACL gilt als beschreibbar.
function Test-HMDirUserWritable([string]$Path, [string[]]$AllowSid = @()) {
    try {
        $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $ok = @('S-1-5-18', 'S-1-5-32-544') + @($AllowSid)
        $bad = [long][System.Security.AccessControl.FileSystemRights]'WriteData, AppendData, WriteExtendedAttributes, WriteAttributes, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
        $bad = $bad -bor 0x50000000L   # GENERIC_WRITE, GENERIC_ALL
        foreach ($r in @($acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier]))) {
            if ("$($r.AccessControlType)" -ne 'Allow') { continue }
            if (([int]$r.PropagationFlags -band 2) -ne 0) { continue }   # nur vererbend (InheritOnly): gilt nicht fuer den Ordner selbst
            if ($ok -contains "$($r.IdentityReference.Value)") { continue }
            if (([long]$r.FileSystemRights -band $bad) -ne 0) { return $true }
        }
        return $false
    } catch { return $true }
}
# Ordner mit fertigen Rechten anlegen (Vererbung aus, SYSTEM + Administratoren Vollzugriff, dazu Zusatzrechte) - in einem Schritt,
# kein Moment mit geerbten Rechten: Windows PowerShell 5.1 DirectoryInfo.Create(DirectorySecurity), PowerShell 7 FileSystemAclExtensions.Create
# (wie Core-Protect.ps1). Gibt es keinen der beiden Wege, wird nichts angelegt (Fehler).
function New-HMLockedDir([string]$Path, [object[]]$Extra = @()) {
    $sec = New-Object System.Security.AccessControl.DirectorySecurity
    $sec.SetAccessRuleProtection($true, $false)
    $all = @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl')) + @($Extra)
    foreach ($x in $all) {
        $sec.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule((New-Object System.Security.Principal.SecurityIdentifier("$($x[0])")), [System.Security.AccessControl.FileSystemRights]"$($x[1])", 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    $di = New-Object System.IO.DirectoryInfo $Path
    if ($di.GetType().GetMethod('Create', [type[]]@([System.Security.AccessControl.DirectorySecurity]))) { $di.Create($sec) }
    elseif ('System.IO.FileSystemAclExtensions' -as [type]) { [System.IO.FileSystemAclExtensions]::Create($di, $sec) }
    else { throw 'Ordner mit Rechten nicht atomar anlegbar' }
}
# Grund, warum die Ansichtskopie nicht moeglich ist (kurzer Text, steht in der Meldung von Get-HMViewablePath). Gibt $false zurueck,
# damit eine Ablehnungsstelle "return (Set-HMViewWhy '...')" schreiben kann.
function Set-HMViewWhy([string]$Why) { $script:HMViewWhy = $Why; return $false }
# Kette Elternordner (%ProgramData%\HUMig) + Ansicht pruefen, fehlende sicher anlegen. Rueckgabe $true = darf benutzt werden.
# -Strict: jeder Ordner muss existieren (oder wird angelegt), keine Verknuepfung sein, einem vertrauenswuerdigen Besitzer gehoeren
# (SYSTEM/Administratoren/eigenes Konto, -OwnerCheck ersetzt die Pruefung) UND fuer normale Benutzer nicht beschreibbar sein.
# Ohne -Strict (Tests mit eigenem Wurzelordner): nur Wurzel, nur Verknuepfungs-Pruefung. -NoCreate: nichts anlegen (Aufraeumen).
function Initialize-HMViewRoot([string]$Root, [switch]$Strict, [switch]$NoCreate, [string[]]$FullControlSid = @(), [scriptblock]$OwnerCheck = $null) {
    try {
        if (-not $Root) { return $false }
        $Root = $Root.TrimEnd('\', '/')
        if (-not $OwnerCheck) { $OwnerCheck = { param($p) Test-HMTrustedOwner $p } }
        $extra = @($FullControlSid | Where-Object { $_ } | ForEach-Object { , @($_, 'FullControl') })
        $chain = $(if ($Strict) { @((Split-Path -Parent $Root), $Root) } else { @($Root) })
        foreach ($d in $chain) {
            if (-not $d) { return (Set-HMViewWhy 'Ansichtsordner: leerer Pfad in der Kette') }
            if (Test-HMReparse $d) { return (Set-HMViewWhy "Ansichtsordner: $d ist eine Verknuepfung") }
            if (-not [System.IO.Directory]::Exists($d)) {
                if ($NoCreate) { return (Set-HMViewWhy "Ansichtsordner: $d fehlt") }
                try {
                    if ($d -eq $Root) { New-HMLockedDir $d $extra } else { New-HMLockedDir $d @(, @('S-1-5-32-545', 'ReadAndExecute')) }
                } catch { return (Set-HMViewWhy "Ordner anlegen: $d - $($_.Exception.Message)") }
            }
            if (Test-HMReparse $d) { return (Set-HMViewWhy "Ansichtsordner: $d ist eine Verknuepfung") }
            if ($Strict) {
                if (-not [bool](& $OwnerCheck $d)) { return (Set-HMViewWhy "Ansichtsordner: Besitzer von $d nicht vertrauenswuerdig") }
                if (Test-HMDirUserWritable $d $FullControlSid) { return (Set-HMViewWhy "Ansichtsordner: $d fuer Benutzer beschreibbar") }
            }
        }
        return $true
    } catch { return (Set-HMViewWhy "Ansichtsordner: $($_.Exception.Message)") }
}
# Attribute, Anzahl Hardlinks und endgueltiger Pfad eines GEOEFFNETEN Streams (GetFileInformationByHandle, GetFinalPathNameByHandle).
# Rueckgabe: Objekt mit Attr, Links, Final - oder $null, wenn etwas nicht lesbar ist.
function Get-HMHandleInfo($Stream) {
    try {
        if (-not ('HMViewH' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class HMViewH {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct BHFI { public uint Attr; public long C; public long A; public long W; public uint Vol; public uint SizeHi; public uint SizeLo; public uint Links; public uint IdxHi; public uint IdxLo; }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFileInformationByHandle(IntPtr h, out BHFI i);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern uint GetFinalPathNameByHandleW(IntPtr h, StringBuilder b, uint len, uint flags);
    public static string Query(IntPtr h) {
        BHFI i;
        if (!GetFileInformationByHandle(h, out i)) return null;
        var sb = new StringBuilder(1024);
        uint n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0);
        if (n == 0) return null;
        if (n >= sb.Capacity) { sb = new StringBuilder((int)n + 1); n = GetFinalPathNameByHandleW(h, sb, (uint)sb.Capacity, 0); if (n == 0) return null; }
        string r = sb.ToString();
        if (r.StartsWith(@"\\?\UNC\", StringComparison.Ordinal)) r = @"\\" + r.Substring(8); else if (r.StartsWith(@"\\?\", StringComparison.Ordinal)) r = r.Substring(4);
        return i.Attr.ToString() + "|" + i.Links.ToString() + "|" + r;
    }
}
'@ -ErrorAction Stop
        }
        $s = [HMViewH]::Query($Stream.SafeFileHandle.DangerousGetHandle())
        if (-not $s) { return $null }
        $p = $s.Split([char[]]@('|'), 3)
        return [pscustomobject]@{ Attr = [int]$p[0]; Links = [int]$p[1]; Final = $p[2] }
    } catch { return $null }
}
# Besitzer eines geoeffneten Streams (vom Handle gelesen) ist SYSTEM, Administratoren oder das ausfuehrende Konto?
# Windows PowerShell 5.1: FileStream.GetAccessControl(), PowerShell 7: FileSystemAclExtensions.GetAccessControl(FileStream).
function Test-HMStreamTrustedOwner($Stream) {
    try {
        $sec = $(if ($Stream.GetType().GetMethod('GetAccessControl', [type[]]@())) { $Stream.GetAccessControl() } else { [System.IO.FileSystemAclExtensions]::GetAccessControl($Stream) })
        $o = $sec.GetOwner([System.Security.Principal.SecurityIdentifier]).Value
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        return (@('S-1-5-18', 'S-1-5-32-544', $me) -contains $o)
    } catch { return $false }
}
# Security Descriptor (Besitzer + DACL) eines GEOEFFNETEN Streams als SDDL-Text (vom Handle gelesen).
# Windows PowerShell 5.1: FileStream.GetAccessControl(), PowerShell 7: FileSystemAclExtensions.GetAccessControl(FileStream).
function Get-HMStreamSddl($Stream) {
    $sec = $(if ($Stream.GetType().GetMethod('GetAccessControl', [type[]]@())) { $Stream.GetAccessControl() } else { [System.IO.FileSystemAclExtensions]::GetAccessControl($Stream) })
    return $sec.GetSecurityDescriptorSddlForm([System.Security.AccessControl.AccessControlSections]'Owner, Access')
}
# Wer gehoert zu diesem PC? Domaenen-Mitglied (ja/nein) und die Kennungen (S-1-5-21-x-y-z) der lokalen Konten sowie des eigenen Kontos.
# Ohne Netzabfrage (CIM Win32_ComputerSystem, lokale Konten). Nicht ermittelbar: DomainJoined = $true, keine Kennungen (= sicherste Auslegung:
# dann zaehlt jede unbekannte S-1-5-21-Kennung als Risiko). Gemerkt je Sitzung.
function Get-HMViewAuthInfo {
    if ($script:HMViewAuthInfo) { return $script:HMViewAuthInfo }
    $dom = $true; $auth = New-Object System.Collections.Generic.List[string]
    try {
        $dom = [bool](Get-CimInstance -ClassName Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).PartOfDomain
        if (-not $dom) {
            $loc = @(Get-CimInstance -ClassName Win32_UserAccount -Filter 'LocalAccount=True' -OperationTimeoutSec 5 -ErrorAction Stop)
            foreach ($u in $loc) { if ("$($u.SID)" -match '^(S-1-5-21-\d+-\d+-\d+)-\d+$') { if (-not $auth.Contains($Matches[1])) { $auth.Add($Matches[1]) } } }
            if ($auth.Count -eq 0) { $dom = $true }
        }
    } catch { $dom = $true }
    try {
        $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        if ("$me" -match '^(S-1-5-21-\d+-\d+-\d+)-\d+$') { if (-not $auth.Contains($Matches[1])) { $auth.Add($Matches[1]) } }
    } catch { }
    $script:HMViewAuthInfo = [pscustomobject]@{ DomainJoined = $dom; Authorities = $auth.ToArray() }
    return $script:HMViewAuthInfo
}
# Kennungen aus dem Anmelde-Token des Desktop-Benutzers $Sid: er selbst und seine Gruppen, auch nur noch "deny only" gefuehrte (lokale Gruppen,
# Domaenengruppen, Jeder, Benutzer ...; lokal gelesen, ohne Netz). Quelle: Token eines explorer.exe dieser Sitzung, das diesem Benutzer
# gehoert. Nicht ermittelbar (kein Explorer, Token nicht lesbar, Token gehoert jemand anderem): leeres Feld, dann gilt die vorsichtige
# Regel ohne Token. -Reader (nur Tests): liefert die Kennungen zu einer Prozessnummer. Gemerkt je Sitzung und Benutzer.
function Get-HMDesktopTokenSids([string]$Sid, [scriptblock]$Reader = $null) {
    if (-not $Sid) { return @() }
    if (-not $Reader -and $script:HMViewTokSids -and $script:HMViewTokSids.ContainsKey($Sid)) { return @($script:HMViewTokSids[$Sid]) }
    $res = @()
    try {
        if (-not $Reader) {
            if (-not ('HMViewPT' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HMViewPT {
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint a, bool inherit, int pid);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint a, out IntPtr t);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static IntPtr Token(int pid) {
        IntPtr p = OpenProcess(0x1000, false, pid);
        if (p == IntPtr.Zero) return IntPtr.Zero;
        try { IntPtr t; if (!OpenProcessToken(p, 8, out t)) return IntPtr.Zero; return t; } finally { CloseHandle(p); }
    }
    public static void Close(IntPtr h) { if (h != IntPtr.Zero) CloseHandle(h); }
}
'@ -ErrorAction Stop
            }
            $Reader = {
                param($ProcId)
                $h = [HMViewPT]::Token([int]$ProcId)
                if ($h -eq [IntPtr]::Zero) { return @() }
                try {
                    $id = New-Object System.Security.Principal.WindowsIdentity($h)
                    # auch Gruppen, die im Token nur noch "deny only" sind: ein selbst eingeschraenktes Token darf keine Gruppe verstecken
                    try { return @($id.User.Value) + @($id.Groups | ForEach-Object { $_.Value }) + @($id.Claims | Where-Object { "$($_.Type)" -match '(?i)denyonly[a-z]*sid$' } | ForEach-Object { $_.Value }) } finally { $id.Dispose() }
                } finally { [HMViewPT]::Close($h) }
            }
        }
        $sess = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -OperationTimeoutSec 5 -ErrorAction Stop | Where-Object { $_.SessionId -eq $sess })) {
            $l = @(& $Reader $p.ProcessId | Where-Object { $_ } | ForEach-Object { "$_" })
            # das Token muss genau diesem Benutzer gehoeren (erste Kennung = Benutzer), sonst zaehlt es nicht
            if (($l.Count -gt 1) -and ($l[0] -eq $Sid)) { $res = $l; break }
        }
    } catch { $res = @() }
    if (-not $PSBoundParameters.ContainsKey('Reader')) {
        if (-not $script:HMViewTokSids) { $script:HMViewTokSids = @{} }
        $script:HMViewTokSids[$Sid] = $res
    }
    return @($res)
}
# Schutz der QUELLDATEI aus ihrem Security Descriptor (SDDL): '' = geschuetzt, sonst kurzer Grund. Rein (kein Zugriff auf Dateien).
# Geschuetzt heisst: kein Allow-Eintrag mit Schreiben, Loeschen, Rechte aendern oder Besitz uebernehmen (auch GENERIC_WRITE/ALL) fuer
# eine SID, die auf DIESEM PC (oder in dessen Domaene) etwas bewirken kann. Erlaubt sind SYSTEM, Administratoren, TrustedInstaller und das
# eigene Konto (-OwnSid). Jeder, Authentifizierte Benutzer, Benutzer, INTERAKTIV, der Desktop-Benutzer (-DesktopSid) und jede andere SID
# zaehlen als Risiko. Ausnahme OHNE -UserSids: eine S-1-5-21-Kennung einer FREMDEN Autoritaet (Konto des PCs, auf dem das Backup entstand), nur wenn
# dieser PC kein Domaenen-Mitglied ist und die Autoritaet (-Authorities) weder lokal noch die des eigenen Kontos ist. Keine DACL oder nicht
# lesbar: Risiko. Der Besitzer ist keine Bedingung, ausser er ist der Desktop-Benutzer selbst (er koennte die Rechte aendern).
# -UserSids (Kennungen aus dem Anmelde-Token des Desktop-Benutzers: er selbst und seine Gruppen, Get-HMDesktopTokenSids): sind sie bekannt,
# entscheidet bei S-1-5-21-Kennungen NUR, ob der Eintrag dem Desktop-Benutzer oder einer seiner Gruppen gehoert - gleich auf PCs mit und
# ohne Domaene (ein Konto oder eine Gruppe, zu der er nicht gehoert, gibt IHM kein Schreibrecht). Ohne -UserSids gilt die Regel oben.
function Get-HMSdRisk([string]$Sddl, [string]$DesktopSid = '', [string]$OwnSid = '', [string[]]$Authorities = @(), [bool]$DomainJoined = $true, [string[]]$UserSids = @()) {
    try {
        $sd = New-Object System.Security.AccessControl.RawSecurityDescriptor($Sddl)
        $owner = $(if ($sd.Owner) { "$($sd.Owner.Value)" } else { '' })
        if ($DesktopSid -and ($owner -eq $DesktopSid)) { return "Besitzer ist der Desktop-Benutzer ($owner)" }
        if (($owner -match '^S-1-5-21-') -and (@($UserSids) -contains $owner)) { return "Besitzer ist eine Gruppe des Desktop-Benutzers ($owner)" }
        $dacl = $sd.DiscretionaryAcl
        if ($null -eq $dacl) { return 'keine DACL (jeder darf schreiben)' }
        # Der Parser ueberliest Unlesbares still: stimmt die Zahl der Eintraege nicht mit den Klammern im Text, gilt der Text als nicht lesbar
        if (([regex]::Matches($Sddl, '\(')).Count -ne $dacl.Count) { return 'Sicherheitsbeschreibung nicht lesbar (Zahl der Eintraege stimmt nicht)' }
        $ok = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
        if ($OwnSid) { $ok += $OwnSid }
        $badMask = 0x10000000L -bor 0x40000000L -bor 0xD0156L   # GENERIC_ALL, GENERIC_WRITE, Schreiben/Anhaengen/EA/Attribute/Unterelemente loeschen, Loeschen, Rechte aendern, Besitz
        foreach ($ace in $dacl) {
            # Auch Objekt-Eintraege (OA) wirken auf die Datei wie ein normaler Eintrag: gleich pruefen. Unbekannte Art: Risiko
            if ($ace -isnot [System.Security.AccessControl.QualifiedAce]) { return 'Sicherheitsbeschreibung enthaelt einen Eintrag unbekannter Art' }
            if ("$($ace.AceQualifier)" -ne 'AccessAllowed') { continue }
            if (([int]$ace.AceFlags -band 8) -ne 0) { continue }   # nur vererbend (InheritOnly): gilt nicht fuer diese Datei
            if (([long]$ace.AccessMask -band $badMask) -eq 0) { continue }
            $s = "$($ace.SecurityIdentifier.Value)"
            if ($DesktopSid -and ($s -eq $DesktopSid)) { return "darf von $s (Desktop-Benutzer) geaendert werden" }
            if ($ok -contains $s) { continue }
            if ($s -match '^(S-1-5-21-\d+-\d+-\d+)-\d+$') {
                if (@($UserSids | Where-Object { $_ }).Count -gt 0) {
                    if (@($UserSids) -contains $s) { return "darf von $s (Gruppe des Desktop-Benutzers) geaendert werden" }
                    continue
                }
                if ((-not $DomainJoined) -and (@($Authorities).Count -gt 0) -and (@($Authorities) -notcontains $Matches[1])) { continue }
            }
            return "darf von $s geaendert werden"
        }
        return ''
    } catch { return "Sicherheitsbeschreibung nicht lesbar ($($_.Exception.Message))" }
}
# Quelle fuer die Kopie ok? Endung .html/.htm, normale Datei (kein Ordner, kein Reparse-Punkt, auch kein Verknuepfungs-Ordner im Pfad:
# Test-HMSafePath), hoechstens -MaxBytes gross, vor Aenderung durch normale Benutzer geschuetzt (Get-HMSdRisk; -OwnerCheck ersetzt diese
# Pruefung, nur fuer Tests; -SdProvider liefert den SDDL-Text statt vom Handle, nur fuer Tests). -Sid = Desktop-Benutzer.
# Nicht pruefbar = nicht ok. Bei Ablehnung steht der Grund in $script:HMViewWhy.
function Test-HMViewSource([string]$Path, [scriptblock]$OwnerCheck = $null, [long]$MaxBytes = 52428800, $Stream = $null, [string]$Sid = '', [scriptblock]$SdProvider = $null) {
    try {
        if ([System.IO.Path]::GetExtension($Path).ToLowerInvariant() -notin @('.html', '.htm')) { return (Set-HMViewWhy 'Quelle: Endung ist nicht .html oder .htm') }
        if (-not [System.IO.File]::Exists($Path)) { return (Set-HMViewWhy 'Quelle: Datei nicht gefunden') }
        if ($Stream) {
            # Pruefung am GEOEFFNETEN Handle (nicht mehr am Pfad, der zwischen Oeffnen und Pruefen getauscht werden koennte):
            # Attribute, Anzahl Hardlinks (muss 1 sein), endgueltiger Pfad (muss dem erwarteten entsprechen), Groesse, Schutz (Rechte)
            $info = Get-HMHandleInfo $Stream
            if (-not $info) { return (Set-HMViewWhy 'Quelle: Handle-Angaben nicht lesbar') }
            $bad = [int][System.IO.FileAttributes]::ReparsePoint -bor [int][System.IO.FileAttributes]::Directory
            if (($info.Attr -band $bad) -ne 0) { return (Set-HMViewWhy 'Quelle: Ordner oder Verknuepfung') }
            if ($info.Links -ne 1) { return (Set-HMViewWhy "Quelle: mehrere Hardlinks ($($info.Links))") }
            if ($Stream.Length -gt $MaxBytes) { return (Set-HMViewWhy "Quelle: groesser als $MaxBytes Bytes") }
            Initialize-HMJson
            $expected = [HMJ.PathCheck]::LongPath([System.IO.Path]::GetFullPath($Path))
            if ("$($info.Final)".TrimEnd('\') -ine "$expected".TrimEnd('\')) { return (Set-HMViewWhy "Quelle: Pfad des Handles weicht ab ($($info.Final) / $expected)") }
            if ($OwnerCheck) {
                if ([bool](& $OwnerCheck $Path)) { return $true }
                return (Set-HMViewWhy 'Quelle: Besitzer nicht vertrauenswuerdig')
            }
            $sddl = $(if ($SdProvider) { [string](& $SdProvider $Path) } else { Get-HMStreamSddl $Stream })
            $ai = Get-HMViewAuthInfo
            $tok = @(Get-HMDesktopTokenSids $Sid)
            $why = Get-HMSdRisk $sddl $Sid ([System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value) $ai.Authorities $ai.DomainJoined $tok
            if ($why) { return (Set-HMViewWhy ("Quelle: $why" + $(if ($tok.Count -eq 0) { ', Gruppen des Desktop-Benutzers nicht lesbar (vorsichtige Regel)' } else { '' }))) }
            return $true
        }
        if (-not $OwnerCheck) { $OwnerCheck = { param($p) Test-HMTrustedOwner $p } }
        $a = [int][System.IO.File]::GetAttributes($Path)
        if (($a -band ([int][System.IO.FileAttributes]::ReparsePoint -bor [int][System.IO.FileAttributes]::Directory)) -ne 0) { return (Set-HMViewWhy 'Quelle: Ordner oder Verknuepfung') }
        if ((New-Object System.IO.FileInfo $Path).Length -gt $MaxBytes) { return (Set-HMViewWhy "Quelle: groesser als $MaxBytes Bytes") }
        if (-not (Test-HMSafePath $Path '')) { return (Set-HMViewWhy 'Quelle: Verknuepfung im Pfad') }
        if ([bool](& $OwnerCheck $Path)) { return $true }
        return (Set-HMViewWhy 'Quelle: Besitzer nicht vertrauenswuerdig')
    } catch { return (Set-HMViewWhy "Quelle: Pruefung nicht moeglich ($($_.Exception.Message))") }
}
# Geoeffneten Strom ganz in den Speicher lesen, hoechstens -MaxBytes. Rueckgabe: Bytes, $null = groesser (auch wenn die Datei nach der
# Groessenpruefung noch gewachsen ist).
function Read-HMViewBytes($Stream, [long]$MaxBytes) {
    $ms = New-Object System.IO.MemoryStream
    try {
        $buf = New-Object byte[] 81920
        while (($n = $Stream.Read($buf, 0, $buf.Length)) -gt 0) {
            if (($ms.Length + $n) -gt $MaxBytes) { return $null }
            $ms.Write($buf, 0, $n)
        }
        return , $ms.ToArray()
    } finally { $ms.Dispose() }
}
# Berichte, auf die eine kopierte HTML-Datei verweist (Uebersicht: Spalte Protokoll), in denselben Ansichtsordner mitkopieren und die
# Verweise im Text umschreiben. Rueckgabe: die (geaenderten) Bytes der Datei. Mitkopiert wird nur, was alle Bedingungen erfuellt:
# Verweis relativ in der Form <Ordner>/Bericht_<...>.html (kein Schema, kein Laufwerk, kein \, kein . oder ..), Ziel liegt unter dem Ordner
# der Quelldatei, und die Datei besteht dieselbe Pruefung wie die Quelle selbst (Test-HMViewSource am geoeffneten Handle: keine Verknuepfung,
# ein Hardlink, Pfad stimmt, Groesse, Schutz). Die Kopien liegen FLACH im Ansichtsordner (vNNN_<Dateiname>), keine Unterordner (das
# Aufraeumen loescht nur Ordner, die nur Dateien enthalten). Verweisen wird nur eine Ebene tief gefolgt. Grenzen: -MaxLinks Dateien,
# -MaxTotal Bytes zusammen. Was nicht mitgeht, behaelt seinen Verweis (fuehrt in der Kopie ins Leere) und zaehlt als Failed.
# Der Text wird als Latin-1 behandelt (jedes Byte bleibt, wie es ist; die Verweise selbst sind ASCII). Fehler gehen nie nach aussen:
# dann kommen die unveraenderten Bytes zurueck. Zahlen stehen in $script:HMViewLinked (Copied, Failed).
function Copy-HMViewLinks([byte[]]$Bytes, [string]$SrcFile, [string]$Sub, [string]$Sid, [scriptblock]$OwnerCheck = $null, [long]$MaxBytes = 52428800, [scriptblock]$SdProvider = $null, [int]$MaxLinks = 500, [long]$MaxTotal = 209715200) {
    $res = [pscustomobject]@{ Copied = 0; Direct = 0; Failed = 0 }
    $script:HMViewLinked = $res
    $whyBefore = $script:HMViewWhy
    try {
        $lat = [System.Text.Encoding]::GetEncoding(28591)
        $text = $lat.GetString($Bytes)
        $ms = [regex]::Matches($text, '(?i)(?<=\shref=")[^"#?<>]+(?=")')
        if ($ms.Count -eq 0) { return , $Bytes }
        $SrcFile = [System.IO.Path]::GetFullPath($SrcFile)
        $base = [System.IO.Path]::GetDirectoryName($SrcFile).TrimEnd('\')
        $map = @{}          # Verweistext -> neuer Verweis ('' = bleibt)
        $done = @{}         # voller Pfad (klein) -> neuer Verweis
        $total = 0L
        foreach ($m in $ms) {
            $h = $m.Value
            if ($map.ContainsKey($h)) { continue }
            $map[$h] = ''
            if (($h -notmatch '(?i)\.html?$') -or ($h -match '^(?i)[a-z][a-z0-9+.\-]*:')) { continue }     # andere Dateien und Adressen mit Schema (Internet): kein Bericht, zaehlt nicht
            $rel = ''
            try { $rel = [System.Uri]::UnescapeDataString($h) } catch { $res.Failed++; continue }
            if (($rel -match '[:\\]') -or $rel.StartsWith('/') -or ($rel.IndexOfAny([System.IO.Path]::GetInvalidPathChars()) -ge 0)) { $res.Failed++; continue }
            $parts = @($rel -split '/')
            # nur das, was die Uebersicht selbst erzeugt: <Backup-Ordner>/Bericht_<...>.html
            if (($parts.Count -ne 2) -or ($parts[1] -notmatch '^(?i)Bericht_[^/]*\.html?$') -or (@($parts | Where-Object { (-not $_) -or ($_ -match '^\.+$') -or ($_ -ne $_.Trim()) -or ($_.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) }).Count -gt 0)) { $res.Failed++; continue }
            $full = ''
            try { $full = [System.IO.Path]::GetFullPath((Join-Path $base ($parts -join '\'))) } catch { $res.Failed++; continue }   # z.B. Pfad zu lang (Windows PowerShell 5.1)
            if ((-not $full.StartsWith($base + '\', [System.StringComparison]::OrdinalIgnoreCase)) -or ($full -ieq $SrcFile)) { $res.Failed++; continue }
            $key = $full.ToLowerInvariant()
            if ($done.ContainsKey($key)) { $map[$h] = $done[$key]; continue }
            $done[$key] = ''
            # Darf der Desktop-Benutzer den Bericht selbst lesen (z.B. Backup, das auf diesem PC wiederhergestellt wurde), braucht es keine
            # Kopie: der Verweis zeigt dann auf das Original (legt nichts offen, der Browser liest mit den Rechten des Benutzers)
            $direct = $false
            try { $direct = ([System.IO.File]::Exists($full) -and (Test-HMFileReadableBy $full $Sid)) } catch { $direct = $false }
            if ($direct) {
                $new = ''; try { $new = ([System.Uri]$full).AbsoluteUri } catch { $new = '' }
                if ($new -and ($new -match '^file:///[\x21-\x7E]+$') -and ($new -notmatch '["<>]')) { $done[$key] = $new; $map[$h] = $new; $res.Direct++; continue }
            }
            if ($res.Copied -ge $MaxLinks) { $res.Failed++; continue }
            $in = $null
            try {
                if (-not [System.IO.File]::Exists($full)) { $res.Failed++; continue }
                $in = [System.IO.File]::Open($full, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
                if (-not (Test-HMViewSource $full $OwnerCheck $MaxBytes $in $Sid $SdProvider)) { $res.Failed++; continue }
                $b = Read-HMViewBytes $in $MaxBytes
                if (($null -eq $b) -or (($total + $b.Length) -gt $MaxTotal)) { $res.Failed++; continue }
                $name = ('v{0:d3}_' -f ($res.Copied + 1)) + [System.IO.Path]::GetFileName($full)
                $out = [System.IO.File]::Open((Join-Path $Sub $name), [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
                try { $out.Write($b, 0, $b.Length) } finally { $out.Dispose() }
                $total += $b.Length
                $res.Copied++
                $new = [System.Uri]::EscapeUriString($name)
                $done[$key] = $new; $map[$h] = $new
            } catch { $res.Failed++ } finally { if ($in) { $in.Dispose() } }
        }
        if (($res.Copied + $res.Direct) -eq 0) { return , $Bytes }
        $sb = New-Object System.Text.StringBuilder
        $pos = 0
        foreach ($m in $ms) {
            $new = $map[$m.Value]
            if (-not $new) { continue }
            [void]$sb.Append($text, $pos, $m.Index - $pos).Append($new)
            $pos = $m.Index + $m.Length
        }
        [void]$sb.Append($text, $pos, $text.Length - $pos)
        return , $lat.GetBytes($sb.ToString())
    } catch { return , $Bytes } finally { $script:HMViewWhy = $whyBefore }
}
# Eine Datei fuer den Desktop-Benutzer lesbar kopieren: <Root>\<zufaelliger Name>\<Dateiname>. Rueckgabe: Pfad der Kopie, '' = nicht moeglich.
# Berichte, auf die die Datei verweist, gehen mit (Copy-HMViewLinks, -NoLinks schaltet das ab).
# Root = Ordner "Ansicht" (Standard %ProgramData%\HUMig\Ansicht, dann gilt immer -RequireTrustedOwner); nur SYSTEM/Administratoren,
# der Unterordner zusaetzlich Lesen fuer $Sid. Quelle: wird zuerst geoeffnet (dann nicht mehr austauschbar) und danach geprueft
# (Test-HMViewSource), kopiert wird aus dem geoeffneten Strom. -FullControlSid: weitere Konten mit Vollzugriff (nur fuer Tests ohne Adminrechte).
function New-HMViewCopy([string]$Path, [string]$Sid, [string]$Root = '', [switch]$RequireTrustedOwner, [string[]]$FullControlSid = @(), [scriptblock]$OwnerCheck = $null, [long]$MaxBytes = 52428800, [scriptblock]$SdProvider = $null, [switch]$NoLinks) {
    $in = $null
    $script:HMViewWhy = ''
    $script:HMViewLinked = [pscustomobject]@{ Copied = 0; Direct = 0; Failed = 0 }
    $step = 'Kopie'
    try {
        if (-not $Path -or -not $Sid) { [void](Set-HMViewWhy 'Quelle: Pfad oder Benutzer fehlt'); return '' }
        $strict = [bool]$RequireTrustedOwner
        if (-not $Root) { $Root = Join-Path $env:ProgramData 'HUMig\Ansicht'; $strict = $true }
        $Path = [System.IO.Path]::GetFullPath($Path)
        if (-not [System.IO.File]::Exists($Path)) { [void](Set-HMViewWhy 'Quelle: Datei nicht gefunden'); return '' }
        # Lesen mit Mitlesen UND Mitschreiben anderer (die Uebersicht wird kurz vor dem Oeffnen neu geschrieben, ein noch offener Schreiber
        # soll nicht stoeren); ohne Loeschen/Umbenennen: die geoeffnete Datei bleibt unter ihrem Namen, sonst wuerde der Pfad-Vergleich anschlagen
        $step = 'Quelle oeffnen'
        $in = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $step = 'Quelle pruefen'
        if (-not (Test-HMViewSource $Path $OwnerCheck $MaxBytes $in $Sid $SdProvider)) { return '' }
        $Root = $Root.TrimEnd('\', '/')
        if (-not (Initialize-HMViewRoot $Root -Strict:$strict -FullControlSid $FullControlSid -OwnerCheck $OwnerCheck)) { return '' }
        $extra = @($FullControlSid | Where-Object { $_ } | ForEach-Object { , @($_, 'FullControl') })
        $sub = Join-Path $Root ([guid]::NewGuid().ToString('N'))
        $step = 'Ordner anlegen'
        New-HMLockedDir $sub (@(, @($Sid, 'ReadAndExecute')) + @($extra))
        if (Test-HMReparse $sub) { [void](Set-HMViewWhy "Ansichtsordner: $sub ist eine Verknuepfung"); return '' }
        $step = 'Kopieren'
        $dst = Join-Path $sub ([System.IO.Path]::GetFileName($Path))
        $bytes = Read-HMViewBytes $in $MaxBytes
        if ($null -eq $bytes) { [void](Set-HMViewWhy "Quelle: groesser als $MaxBytes Bytes"); return '' }
        if (-not $NoLinks) { $bytes = Copy-HMViewLinks -Bytes $bytes -SrcFile $Path -Sub $sub -Sid $Sid -OwnerCheck $OwnerCheck -MaxBytes $MaxBytes -SdProvider $SdProvider }
        $out = [System.IO.File]::Open($dst, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try { $out.Write($bytes, 0, $bytes.Length) } finally { $out.Dispose() }
        return $dst
    } catch { [void](Set-HMViewWhy "${step}: $($_.Exception.Message)"); return '' } finally { if ($in) { $in.Dispose() } }
}
# Eine Ansicht-Kopie loeschen - nur wenn alles stimmt: Name genau 32 Hex-Zeichen, direkter Unterordner von Root, keine Verknuepfung,
# Besitzer vertrauenswuerdig, und der Ordner enthaelt NUR Dateien (kein Unterordner, kein Reparse-Punkt: dann nichts anfassen).
# Rueckgabe $true = geloescht.
function Remove-HMViewFolder([string]$Dir, [string]$Root, [scriptblock]$OwnerCheck = $null) {
    try {
        if (-not $OwnerCheck) { $OwnerCheck = { param($p) Test-HMTrustedOwner $p } }
        $Dir = $Dir.TrimEnd('\', '/'); $Root = $Root.TrimEnd('\', '/')
        if ((Split-Path -Leaf $Dir) -cnotmatch '^[0-9a-f]{32}$') { return $false }
        if ((Split-Path -Parent $Dir) -ine $Root) { return $false }
        if (-not [System.IO.Directory]::Exists($Dir) -or (Test-HMReparse $Dir)) { return $false }
        if (-not [bool](& $OwnerCheck $Dir)) { return $false }
        $files = @([System.IO.Directory]::GetFileSystemEntries($Dir))
        $bad = [int][System.IO.FileAttributes]::ReparsePoint -bor [int][System.IO.FileAttributes]::Directory
        foreach ($f in $files) { if (([int][System.IO.File]::GetAttributes($f) -band $bad) -ne 0) { return $false } }
        foreach ($f in $files) {
            if (([int][System.IO.File]::GetAttributes($f) -band [int][System.IO.FileAttributes]::ReadOnly) -ne 0) { [System.IO.File]::SetAttributes($f, [System.IO.FileAttributes]::Normal) }
            [System.IO.File]::Delete($f)
        }
        [System.IO.Directory]::Delete($Dir, $false)
        return $true
    } catch { return $false }
}
# Ansicht-Kopien aufraeumen: ohne -OlderThanDays die in dieser Sitzung angelegten (beim Beenden), mit -OlderThanDays alle direkten
# Unterordner von Root, die aelter sind (Reste frueherer Sitzungen). Ohne -Root (Standard) gilt die strenge Pruefung der ganzen Kette
# (HUMig und Ansicht); faellt sie durch, wird nichts geloescht. Geloescht wird nur, was Remove-HMViewFolder erlaubt. Fehler gehen nie nach aussen.
function Clear-HMViewCopies([string]$Root = '', [int]$OlderThanDays = -1, [switch]$RequireTrustedOwner, [scriptblock]$OwnerCheck = $null, [string[]]$FullControlSid = @()) {
    try {
        $std = (-not $Root)
        $strict = ($RequireTrustedOwner -or $std)
        if ($OlderThanDays -lt 0) {
            $mine = @($script:HMViewCopies)
            $script:HMViewCopies = New-Object System.Collections.Generic.List[string]
            foreach ($d in $mine) {
                if (-not $d) { continue }
                $r = Split-Path -Parent $d
                if (-not $std -and $r.TrimEnd('\', '/') -ine $Root.TrimEnd('\', '/')) { continue }
                if (Initialize-HMViewRoot $r -Strict:$strict -NoCreate -FullControlSid $FullControlSid -OwnerCheck $OwnerCheck) { [void](Remove-HMViewFolder $d $r $OwnerCheck) }
            }
            return
        }
        if ($std) { $Root = Join-Path $env:ProgramData 'HUMig\Ansicht' }
        if (-not (Initialize-HMViewRoot $Root -Strict:$strict -NoCreate -FullControlSid $FullControlSid -OwnerCheck $OwnerCheck)) { return }
        $limit = (Get-Date).AddDays(-$OlderThanDays)
        foreach ($c in [System.IO.Directory]::GetDirectories($Root)) {
            if ([System.IO.Directory]::GetLastWriteTime($c) -lt $limit) { [void](Remove-HMViewFolder $c $Root $OwnerCheck) }
        }
    } catch { }
}
# Art des Tokens dieses Prozesses: 1 = Default (kein geteiltes Token, z.B. UAC aus), 2 = Full (angehoben, es gibt ein eingeschraenktes
# Gegenstueck), 3 = Limited, 0 = unbekannt
function Get-HMTokenElevationType {
    try {
        if (-not ('HMViewTok' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class HMViewTok {
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint a, out IntPtr t);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr t, int c, out int v, int len, out int ret);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    public static int ElevationType() {
        IntPtr t;
        if (!OpenProcessToken(GetCurrentProcess(), 8, out t)) return 0;
        try { int v, r; if (!GetTokenInformation(t, 18, out v, 4, out r)) return 0; return v; } finally { CloseHandle(t); }
    }
}
'@ -ErrorAction Stop
        }
        return [int][HMViewTok]::ElevationType()
    } catch { return 0 }
}
# Zielbenutzer fuer die Lesbarkeitsregel: der Desktop-Benutzer. Ist es das HUMig-Konto selbst (SID leer), nur wenn HUMig mit einem
# angehobenen, GETEILTEN Token laeuft (TokenElevationType Full: es gibt einen nicht angehobenen Browser-Kontext desselben Kontos);
# bei Default (kein geteiltes Token, z.B. UAC aus oder eingebauter Administrator) und Limited '' = wie bisher, keine Kopie.
function Get-HMViewUserSid([string]$DesktopSid, [int]$ElevationType = -1) {
    if ($DesktopSid) { return $DesktopSid }
    try {
        if ($ElevationType -lt 0) { $ElevationType = Get-HMTokenElevationType }
        if ($ElevationType -eq 2) { return [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    } catch { }
    return ''
}
# Satzteil der Konsolenmeldung zu den Verweisen in der Kopie (rein): mitkopierte Berichte, nicht mitkopierte, sonst der allgemeine Hinweis
function Get-HMViewLinkNote($Linked) {
    $c = 0; $f = 0; $d = 0
    if ($Linked) { $c = [int]$Linked.Copied; $f = [int]$Linked.Failed; $d = [int]$Linked.Direct }
    $t = ''
    if ($c -eq 1) { $t += ' 1 verlinkter Bericht ist mitkopiert.' } elseif ($c -gt 1) { $t += " $c verlinkte Berichte sind mitkopiert." }
    if ($d -eq 1) { $t += ' 1 verlinkten Bericht darf der Browser selbst lesen, der Verweis zeigt auf das Original.' } elseif ($d -gt 1) { $t += " $d verlinkte Berichte darf der Browser selbst lesen, die Verweise zeigen auf das Original." }
    if ($f -eq 1) { $t += ' 1 verlinkter Bericht liess sich nicht mitkopieren, der Verweis darauf funktioniert in der Kopie nicht.' } elseif ($f -gt 1) { $t += " $f verlinkte Berichte liessen sich nicht mitkopieren, die Verweise darauf funktionieren in der Kopie nicht." }
    if (($c + $d) -gt 0) { return $t + ' Andere Verweise auf Dateien des Backups funktionieren in der Kopie nicht.' }
    return $t + ' Verweise in der Kopie auf andere Dateien des Backups funktionieren nicht.'
}
# Pfad, den der Browser oeffnen soll: Original, oder bei nicht lesbarer Datei eine Kopie in %ProgramData%\HUMig\Ansicht
function Get-HMViewablePath([string]$Path, [string]$DesktopSid, [int]$ElevationType = -1) {
    try {
        $sid = Get-HMViewUserSid $DesktopSid $ElevationType
        if (-not $sid) { return $Path }
        if (Test-HMFileReadableBy $Path $sid) { return $Path }
        $who = $sid; try { $who = (New-Object System.Security.Principal.SecurityIdentifier($sid)).Translate([System.Security.Principal.NTAccount]).Value } catch { }
        $script:HMViewWhy = ''
        $copy = New-HMViewCopy -Path $Path -Sid $sid
        if (-not $copy) {
            $why = $(if ($script:HMViewWhy) { " ($($script:HMViewWhy))" } else { '' })
            if (Get-Command Out-Console -ErrorAction SilentlyContinue) { Out-Console "Der Browser von $who darf den geschuetzten Backup-Ordner vermutlich nicht lesen, eine sichere Kopie zur Ansicht war nicht moeglich$why - die Datei wird wie bisher geoeffnet." 'Info' }
            return $Path
        }
        if (-not $script:HMViewCopies) { $script:HMViewCopies = New-Object System.Collections.Generic.List[string] }
        $script:HMViewCopies.Add((Split-Path -Parent $copy))
        # alte Reste frueherer Sitzungen erst jetzt, nachdem die ganze Kette geprueft ist (macht Clear-HMViewCopies selbst streng)
        if (-not $script:HMViewSwept) { $script:HMViewSwept = $true; Clear-HMViewCopies -OlderThanDays 1 }
        if (Get-Command Out-Console -ErrorAction SilentlyContinue) {
            Out-Console ("Der Browser von $who darf den geschuetzten Backup-Ordner nicht lesen - Kopie des Berichts zur Ansicht geoeffnet (wird beim Beenden geloescht)." + (Get-HMViewLinkNote $script:HMViewLinked)) 'Info'
        }
        return $copy
    } catch {
        if (Get-Command Out-Console -ErrorAction SilentlyContinue) { Out-Console "Ansichtskopie nicht moeglich (Fehler: $($_.Exception.Message)) - die Datei wird wie bisher geoeffnet." 'Info' }
        return $Path
    }
}
function Open-HMFile([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
    $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    $us = Get-HMDesktopUserSid
    $uRoot = if ($us -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$us")) { "Registry::HKEY_USERS\$us" } else { '' }
    if ($ext -in @('.html', '.htm')) {
        $Path = Get-HMViewablePath $Path $us
        $cmds = @()
        if ($uRoot) { $cmds += Get-HMBrowserCommand $uRoot -MachineOnly }
        $cmds += Get-HMBrowserCommand 'HKCU:'
        $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($edge) { $cmds += "`"$edge`" `"%1`"" }
        foreach ($c in @($cmds | Where-Object { $_ })) { if (Start-HMCommandWithFile $c $Path) { return } }
        Start-Process -FilePath $Path; return
    }
    # andere Dateien: eigene Zuordnung, sonst die des Desktop-Benutzers
    if (-not $ext -or (Get-HMAssocCommand $ext) -or -not $uRoot) { Start-Process -FilePath $Path; return }
    if (Start-HMCommandWithFile (Get-HMAssocCommand $ext $uRoot -MachineOnly) $Path) { return }
    Start-Process -FilePath $Path
}

# Webseite im Standard-Browser oeffnen (wie Open-HMFile: Browser des Desktop-Benutzers, Adresse unveraendert uebergeben -
# ueber explorer.exe wurden lange Adressen mit ?-Teil teils verfaelscht, GitHub zeigte dann "Seite nicht gefunden")
function Open-HMUrl([string]$Url) {
    if ("$Url" -notmatch '^https?://') { return }
    $cmds = @()
    $us = Get-HMDesktopUserSid
    if ($us -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$us")) { $cmds += Get-HMBrowserCommand "Registry::HKEY_USERS\$us" -MachineOnly }
    $cmds += Get-HMBrowserCommand 'HKCU:'
    foreach ($c in @($cmds | Where-Object { $_ })) { if (Start-HMCommandWithFile $c $Url) { return } }
    try { Start-Process -FilePath $Url } catch { }
}
