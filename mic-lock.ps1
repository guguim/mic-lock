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
$tray = New-Object System.Windows.Forms.NotifyIcon
$script:lastIcon = $null

function Update-Tray {
    $v = Get-Target
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(30, 100, 200))
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $font = New-Object System.Drawing.Font('Segoe UI', $(if ($v -ge 100) { 6.5 } else { 8 }), [System.Drawing.FontStyle]::Bold, 'Pixel')
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString([string]$v, $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, 0, 16, 16), $sf)
    $g.Dispose()
    $h = $bmp.GetHicon()
    $tray.Icon = [System.Drawing.Icon]::FromHandle($h)
    $bmp.Dispose()
    if ($script:lastIcon) { [Native]::DestroyIcon($script:lastIcon) | Out-Null }
    $script:lastIcon = $h
    $tray.Text = "Mic travado em $v%"
    foreach ($item in $menu.Items) {
        if ($item.Tag -is [int]) { $item.Checked = ($item.Tag -eq $v) }
    }
}

$menu = New-Object System.Windows.Forms.ContextMenuStrip
foreach ($p in 25, 50, 60, 70, 75, 80, 90, 100) {
    $it = New-Object System.Windows.Forms.ToolStripMenuItem "$p%"
    $it.Tag = [int]$p
    $it.Add_Click({ param($s, $e) Set-Target $s.Tag; Sync-Mic; Update-Tray })
    [void]$menu.Items.Add($it)
}
[void]$menu.Items.Add('-')
$custom = New-Object System.Windows.Forms.ToolStripMenuItem 'Outro valor...'
$custom.Add_Click({
    $r = [Microsoft.VisualBasic.Interaction]::InputBox('Volume do microfone (0 a 100):', 'Mic Lock', [string](Get-Target))
    $n = 0
    if ([int]::TryParse($r, [ref]$n) -and $n -ge 0 -and $n -le 100) { Set-Target $n; Sync-Mic; Update-Tray }
})
[void]$menu.Items.Add($custom)
$exit = New-Object System.Windows.Forms.ToolStripMenuItem 'Sair'
$exit.Add_Click({
    $timer.Stop(); $tray.Visible = $false; $tray.Dispose()
    [System.Windows.Forms.Application]::Exit()
})
[void]$menu.Items.Add($exit)
$tray.ContextMenuStrip = $menu

# Clique esquerdo tambem abre o menu
$tray.Add_MouseClick({
    param($s, $e)
    if ($e.Button -eq 'Left') {
        $mi = [System.Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [System.Reflection.BindingFlags]'Instance,NonPublic')
        $mi.Invoke($tray, $null)
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 500
$timer.Add_Tick({ Sync-Mic })

if (-not (Test-Path $cfg)) { Set-Target $Target }
Update-Tray
$tray.Visible = $true
$timer.Start()
Sync-Mic
[System.Windows.Forms.Application]::Run()
$mutex.ReleaseMutex()
