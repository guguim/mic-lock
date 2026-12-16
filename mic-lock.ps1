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

# ---------- popup com slider horizontal desenhado a mao ----------
$W = 280; $H = 128
$form = New-Object System.Windows.Forms.Form
$form.FormBorderStyle = 'None'
$form.ShowInTaskbar = $false
$form.TopMost = $true
$form.StartPosition = 'Manual'
$form.KeyPreview = $true
$form.Size = New-Object System.Drawing.Size $W, $H
$form.BackColor = [System.Drawing.Color]::FromArgb(36, 36, 40)

$rr = New-Object System.Drawing.Drawing2D.GraphicsPath
$r = 16
$rr.AddArc(0, 0, $r, $r, 180, 90); $rr.AddArc($W - $r, 0, $r, $r, 270, 90)
$rr.AddArc($W - $r, $H - $r, $r, $r, 0, 90); $rr.AddArc(0, $H - $r, $r, $r, 90, 90)
$rr.CloseFigure()
$form.Region = New-Object System.Drawing.Region $rr

$script:val = 75
$script:drag = $false
$accent = [System.Drawing.Color]::FromArgb(76, 194, 255)

$panel = New-Object System.Windows.Forms.Panel
$panel.Dock = 'Fill'
$panel.BackColor = $form.BackColor
[System.Windows.Forms.Panel].GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($panel, $true)
$form.Controls.Add($panel)

$padX = 26
function Get-ValueFromX([int]$x) {
    $t = ($x - $padX) / ($W - 2 * $padX)
    return [int][Math]::Round([Math]::Min(1.0, [Math]::Max(0.0, [double]$t)) * 100)
}

$fontTitle = New-Object System.Drawing.Font('Segoe UI', 10)
$fontVal = New-Object System.Drawing.Font('Segoe UI Semibold', 20)

$panel.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'ClearTypeGridFit'
    $v = $script:val
    $gray = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(160, 160, 168))
    $white = [System.Drawing.Brushes]::White
    $g.DrawString('Microfone', $fontTitle, $gray, $padX - 2, 14)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Far'
    $g.DrawString("$v%", $fontVal, $white, (New-Object System.Drawing.RectangleF 0, 4, ($W - $padX + 2), 34), $sf)
    # trilho
    $cy = 66; $x0 = $padX; $x1 = $W - $padX; $x = $x0 + ($x1 - $x0) * $v / 100.0
    $trackBg = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(70, 70, 78))
    $g.FillRectangle($trackBg, $x0, $cy - 2, ($x1 - $x0), 4)
    $g.FillEllipse($trackBg, $x0 - 2, $cy - 2, 4, 4); $g.FillEllipse($trackBg, $x1 - 2, $cy - 2, 4, 4)
    $fill = New-Object System.Drawing.SolidBrush $accent
    $g.FillRectangle($fill, $x0, $cy - 2, ($x - $x0), 4)
    $g.FillEllipse($fill, $x0 - 2, $cy - 2, 4, 4)
    # bolinha
    $rad = if ($script:drag) { 10 } else { 9 }
    $g.FillEllipse($white, $x - $rad, $cy - $rad, 2 * $rad, 2 * $rad)
    $g.FillEllipse($fill, $x - 4, $cy - 4, 8, 8)
    # rodape: Saiba mais / Sair
    $line = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(62, 62, 70)), 1
    $g.DrawLine($line, 12, 90, $W - 12, 90)
    $g.DrawString('Saiba mais', $fontTitle, (New-Object System.Drawing.SolidBrush $accent), $padX - 2, 99)
    $g.DrawString('Sair', $fontTitle, $gray, (New-Object System.Drawing.RectangleF 0, 99, ($W - $padX + 2), 24), $sf)
    $line.Dispose()
    $gray.Dispose(); $trackBg.Dispose(); $fill.Dispose(); $sf.Dispose()
})

function Set-Value([int]$v) {
    $v = [Math]::Min(100, [Math]::Max(0, $v))
    if ($v -eq $script:val) { return }
    $script:val = $v
    Set-Target $v
    Sync-Mic
    $tray.Text = "Mic travado em $v%"
    $panel.Invalidate()
}
$panel.Add_MouseDown({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    if ($e.Y -ge 90) {
        if ($e.X -lt $W / 2) {
            $form.Hide()
            Start-Process 'https://github.com/guguim/mic-lock'
        } else {
            $timer.Stop(); $form.Hide(); $tray.Visible = $false; $tray.Dispose()
            [System.Windows.Forms.Application]::Exit()
        }
        return
    }
    if ($e.Y -ge 48) { $script:drag = $true; Set-Value (Get-ValueFromX $e.X); $panel.Invalidate() }
})

$panel.Add_MouseMove({ param($s, $e) if ($script:drag) { Set-Value (Get-ValueFromX $e.X) } })
$panel.Add_MouseUp({ $script:drag = $false; $panel.Invalidate() })
$form.Add_MouseWheel({ param($s, $e) Set-Value ($script:val + [Math]::Sign($e.Delta) * 2) })
$form.Add_KeyDown({
    param($s, $e)
    switch ($e.KeyCode) {
        'Left'  { Set-Value ($script:val - 1) }
        'Right' { Set-Value ($script:val + 1) }
        'Down'  { Set-Value ($script:val - 1) }
        'Up'    { Set-Value ($script:val + 1) }
        'Escape' { $form.Hide() }
    }
})

$script:hiddenAt = [DateTime]::MinValue
$form.Add_Deactivate({ $form.Hide(); $script:hiddenAt = [DateTime]::Now })

function Show-Popup {
    if (([DateTime]::Now - $script:hiddenAt).TotalMilliseconds -lt 300) { return }
    $script:val = Get-Target
    $panel.Invalidate()
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $pos = [System.Windows.Forms.Cursor]::Position
    $x = [Math]::Min([Math]::Max($pos.X - $form.Width / 2, $wa.Left + 8), $wa.Right - $form.Width - 8)
    $y = [Math]::Min([Math]::Max($pos.Y - $form.Height - 14, $wa.Top), $wa.Bottom - $form.Height - 8)
    $form.Location = New-Object System.Drawing.Point ([int]$x), ([int]$y)
    $form.Show()
    $form.Activate()
}

# ---------- tray ----------
$tray.Add_MouseUp({
    param($s, $e)
    if ($e.Button -eq 'Right') { Show-Popup }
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
