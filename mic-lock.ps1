param(
    [int]$Target = 75,
    [switch]$Once
)

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
    int RegisterControlChangeNotify(IntPtr p);
    int UnregisterControlChangeNotify(IntPtr p);
    int GetChannelCount(out uint c);
    int SetMasterVolumeLevel(float l, ref Guid g);
    int SetMasterVolumeLevelScalar(float l, ref Guid g);
    int GetMasterVolumeLevel(out float l);
    int GetMasterVolumeLevelScalar(out float l);
    int SetChannelVolumeLevel(uint c, float l, ref Guid g);
    int SetChannelVolumeLevelScalar(uint c, float l, ref Guid g);
    int GetChannelVolumeLevel(uint c, out float l);
    int GetChannelVolumeLevelScalar(uint c, out float l);
    int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g);
    int GetMute(out bool m);
}

[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice {
    int Activate(ref Guid id, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o);
}

[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator {
    int EnumAudioEndpoints(int flow, int mask, out IntPtr devs);
    int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice dev);
}

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
class MMDeviceEnumeratorComObject { }

public static class Mic {
    static IAudioEndpointVolume Vol() {
        var e = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
        IMMDevice d; e.GetDefaultAudioEndpoint(1, 1, out d); // eCapture, eMultimedia
        Guid iid = typeof(IAudioEndpointVolume).GUID; object o;
        d.Activate(ref iid, 23, IntPtr.Zero, out o);
        return (IAudioEndpointVolume)o;
    }
    public static float Get() { float v; Vol().GetMasterVolumeLevelScalar(out v); return v; }
    public static void Set(float v) { Guid g = Guid.Empty; Vol().SetMasterVolumeLevelScalar(v, ref g); }
}

public static class Native {
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
}
'@

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic

$cfg = Join-Path $PSScriptRoot 'mic-lock.cfg'

function Get-Target {
    if (Test-Path $cfg) {
        $v = 0
        if ([int]::TryParse((Get-Content $cfg -Raw).Trim(), [ref]$v) -and $v -ge 0 -and $v -le 100) { return $v }
    }
    return $Target
}

function Set-Target([int]$v) { Set-Content -Path $cfg -Value $v -Encoding ascii }

function Sync-Mic {
    $want = (Get-Target) / 100.0
    try {
        $cur = [Mic]::Get()
        if ([math]::Abs($cur - $want) -gt 0.004) { [Mic]::Set([single]$want) }
    } catch { }
}

# Modo sem bandeja: aplica uma vez e sai
if ($Once) {
    Sync-Mic
    Write-Host ("mic em {0:P0}" -f [Mic]::Get())
    return
}

# Instancia unica
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\MicLock75', [ref]$created)
if (-not $created) { return }

[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------- icone de microfone (cor segue o tema da barra de tarefas) ----------
$script:lastIcon = [IntPtr]::Zero
function New-MicIcon {
    $light = $false
    try {
        $light = ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).SystemUsesLightTheme -eq 1)
    } catch { }
    $col = if ($light) { [System.Drawing.Color]::FromArgb(32, 32, 32) } else { [System.Drawing.Color]::White }
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush $col
    $pen = New-Object System.Drawing.Pen $col, 2.6
    $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
    # capsula
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(10, 3, 12, 12, 180, 180)
    $path.AddLine(22, 9, 22, 16)
    $path.AddArc(10, 11, 12, 12, 0, 180)
    $path.CloseFigure()
    $g.FillPath($brush, $path)
    # suporte em U, haste e base
    $g.DrawArc($pen, 6, 8, 20, 17, 0, 180)
    $g.DrawLine($pen, 16, 25, 16, 29)
    $g.DrawLine($pen, 11, 29, 21, 29)
    $g.Dispose(); $brush.Dispose(); $pen.Dispose(); $path.Dispose()
    $h = $bmp.GetHicon()
    $bmp.Dispose()
    return $h
}

$tray = New-Object System.Windows.Forms.NotifyIcon
function Update-Icon {
    $h = New-MicIcon
    $tray.Icon = [System.Drawing.Icon]::FromHandle($h)
    if ($script:lastIcon -ne [IntPtr]::Zero) { [Native]::DestroyIcon($script:lastIcon) | Out-Null }
    $script:lastIcon = $h
}

# ---------- popup com controle deslizante ----------
$form = New-Object System.Windows.Forms.Form
$form.FormBorderStyle = 'None'
$form.ShowInTaskbar = $false
$form.TopMost = $true
$form.StartPosition = 'Manual'
$form.Size = New-Object System.Drawing.Size 76, 250
$form.BackColor = [System.Drawing.Color]::FromArgb(43, 43, 43)
$form.Padding = New-Object System.Windows.Forms.Padding 1

$lbl = New-Object System.Windows.Forms.Label
$lbl.ForeColor = [System.Drawing.Color]::White
$lbl.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$lbl.TextAlign = 'MiddleCenter'
$lbl.Dock = 'Top'
$lbl.Height = 40
$form.Controls.Add($lbl)

$bar = New-Object System.Windows.Forms.TrackBar
$bar.Orientation = 'Vertical'
$bar.Minimum = 0
$bar.Maximum = 100
$bar.TickFrequency = 25
$bar.TickStyle = 'Both'
$bar.SmallChange = 1
$bar.LargeChange = 5
$bar.Dock = 'Fill'
$bar.BackColor = $form.BackColor
$form.Controls.Add($bar)
$bar.BringToFront()

$script:updating = $false
function Show-Value([int]$v) {
    $script:updating = $true
    $bar.Value = 100 - $v          # vertical: topo = minimo, entao invertemos
    $script:updating = $false
    $lbl.Text = "$v%"
    $tray.Text = "Mic travado em $v%"
}

$bar.Add_ValueChanged({
    if ($script:updating) { return }
    $v = 100 - $bar.Value
    Set-Target $v
    Sync-Mic
    $lbl.Text = "$v%"
    $tray.Text = "Mic travado em $v%"
})

$script:hiddenAt = [DateTime]::MinValue
$form.Add_Deactivate({ $form.Hide(); $script:hiddenAt = [DateTime]::Now })

function Show-Popup {
    if (([DateTime]::Now - $script:hiddenAt).TotalMilliseconds -lt 300) { return }
    Show-Value (Get-Target)
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $pos = [System.Windows.Forms.Cursor]::Position
    $x = [Math]::Min([Math]::Max($pos.X - $form.Width / 2, $wa.Left), $wa.Right - $form.Width)
    $y = [Math]::Min([Math]::Max($pos.Y - $form.Height - 12, $wa.Top), $wa.Bottom - $form.Height)
    $form.Location = New-Object System.Drawing.Point ([int]$x), ([int]$y)
    $form.Show()
    $form.Activate()
    $bar.Focus() | Out-Null
}

# ---------- tray ----------
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$exit = New-Object System.Windows.Forms.ToolStripMenuItem 'Sair'
$exit.Add_Click({
    $timer.Stop(); $tray.Visible = $false; $tray.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
[void]$menu.Items.Add($exit)
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({
    param($s, $e)
    if ($e.Button -eq 'Left') { Show-Popup }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({ Sync-Mic })

if (-not (Test-Path $cfg)) { Set-Target $Target }
Update-Icon
$tray.Text = "Mic travado em $(Get-Target)%"
$tray.Visible = $true
$timer.Start()
Sync-Mic
[System.Windows.Forms.Application]::Run()
$mutex.ReleaseMutex()
