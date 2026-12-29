# Starts every exe in zig-out and checks that it opens, loads files and closes.
# Screenshots go to shots/.
param([string]$Machine = '8664') # PE machine type, aa64 for ARM64
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class W {
    public delegate bool Enum(IntPtr h, IntPtr l);
    public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, Enum f, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] public static extern bool IsWow64Process2(IntPtr p, out ushort proc, out ushort native);
    // rows in the biggest list view, -1 if there is none
    public static int Rows(IntPtr top) {
        int n = -1;
        EnumChildWindows(top, (h, l) => {
            var s = new StringBuilder(64);
            GetClassName(h, s, 64);
            if (s.ToString() == "SysListView32") n = Math.Max(n, (int)SendMessage(h, 0x1004, IntPtr.Zero, IntPtr.Zero));
            return true;
        }, IntPtr.Zero);
        return n;
    }
}
'@

function PeMachine($path) {
    $b = [IO.File]::ReadAllBytes($path)
    '{0:x}' -f [BitConverter]::ToUInt16($b, [BitConverter]::ToInt32($b, 0x3c) + 4)
}

function Shot($h, $name) {
    $r = New-Object W+RECT
    $null = [W]::GetWindowRect($h, [ref]$r)
    $bmp = New-Object Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $dc = $g.GetHdc()
    $null = [W]::PrintWindow($h, $dc, 2)
    $g.ReleaseHdc($dc)
    $bmp.Save("$PWD\shots\$name.png")
    "$($bmp.Width)x$($bmp.Height)"
}

# files to open
$data = "$env:TEMP\smoke"
New-Item -ItemType Directory -Force $data, shots | Out-Null
Copy-Item docs\screenshots-en.png "$data\a.png"
Set-Content "$data\a.csv" "name,qty`napple,3`norange,5"
Set-Content "$data\a.txt" 'hello'
$pdf = "%PDF-1.4`n"
$at = @()
foreach ($o in '<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>', '<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>') {
    $at += $pdf.Length
    $pdf += "$($at.Count) 0 obj`n$o`nendobj`n"
}
$x = $pdf.Length
$pdf += "xref`n0 4`n0000000000 65535 f `n" + (($at | ForEach-Object { '{0:d10} 00000 n ' -f $_ }) -join "`n") + "`ntrailer`n<</Size 4/Root 1 0 R>>`nstartxref`n$x`n%%EOF`n"
[IO.File]::WriteAllText("$data\a.pdf", $pdf)

$open = @{
    'Bulk Renamer' = 'a.txt'; 'ファイル名一括変更' = 'a.txt'
    'Bulk Text Replace' = 'a.txt'; '文字まとめて置き換え' = 'a.txt'
    'Sheet Merger' = 'a.csv'; 'Excel・CSVまとめ' = 'a.csv'
    'PDF Merge and Split' = 'a.pdf'; 'PDF結合・分割ツール' = 'a.pdf'
    'Images to PDF' = 'a.png'; '画像をPDFに' = 'a.png'
    'Image Shrinker' = 'a.png'; '画像まとめて縮小' = 'a.png'
}

$bad = 0
$i = 0
foreach ($exe in Get-ChildItem zig-out -Recurse -Filter *.exe) {
    $i++
    $why = @()
    $name = $exe.BaseName
    $file = $open[$name]
    $m = PeMachine $exe.FullName
    if ($m -ne $Machine) { $why += "machine $m" }

    $p = if ($file) { Start-Process $exe.FullName -ArgumentList "`"$data\$file`"" -PassThru } else { Start-Process $exe.FullName -PassThru }
    $null = $p.Handle
    for ($t = 0; $t -lt 100 -and -not $p.HasExited -and $p.MainWindowHandle -eq 0; $t++) { Start-Sleep -Milliseconds 100; $p.Refresh() }
    Start-Sleep -Milliseconds 1200
    $p.Refresh()

    $title = ''; $rows = -1; $size = ''
    if ($p.HasExited) { $why += "exited with $($p.ExitCode)" }
    elseif ($p.MainWindowHandle -eq 0) { $why += 'no window' }
    else {
        $h = $p.MainWindowHandle
        $title = $p.MainWindowTitle
        if ($title -ne $name) { $why += "title '$title'" }
        if (-not $p.Responding) { $why += 'not responding' }
        $emu = [uint16]0; $cpu = [uint16]0
        $null = [W]::IsWow64Process2($p.Handle, [ref]$emu, [ref]$cpu)
        if ('{0:x}' -f $cpu -ne $Machine) { $why += 'emulated' }
        $rows = [W]::Rows($h)
        if ($file -and $rows -lt 1) { $why += "$file not loaded" }
        $size = Shot $h "$($exe.Directory.Name)-$name"
        $null = $p.CloseMainWindow()
        if (-not $p.WaitForExit(5000)) { $why += 'did not close' }
        elseif ($p.ExitCode -ne 0) { $why += "exit code $($p.ExitCode)" }
    }
    if (-not $p.HasExited) { $p.Kill() }

    # drag a 300x200 box and look for the preview
    if ($name -in 'Screen Capture', '画面キャプチャツール') {
        $p = Start-Process $exe.FullName -PassThru
        $null = $p.Handle
        Start-Sleep 3; $p.Refresh()
        $h = $p.MainWindowHandle
        $from = [IntPtr](100 * 65536 + 100); $to = [IntPtr](300 * 65536 + 400)
        $null = [W]::PostMessage($h, 0x201, [IntPtr]1, $from)
        $null = [W]::PostMessage($h, 0x200, [IntPtr]1, $to)
        $null = [W]::PostMessage($h, 0x202, [IntPtr]0, $to)
        Start-Sleep 2; $p.Refresh()
        if ($p.HasExited -or $p.MainWindowHandle -in 0, $h) { $why += 'no preview' }
        else {
            $size += ' preview ' + (Shot $p.MainWindowHandle "$($exe.Directory.Name)-$name-preview")
            $null = $p.CloseMainWindow()
            if (-not $p.WaitForExit(5000)) { $why += 'preview did not close' }
        }
        if (-not $p.HasExited) { $p.Kill() }
    }
    if ($why) { $bad++ }
    '{0,2} {1} {2}/{3}  {4}  rows {5}  {6}' -f $i, ($why ? 'NG' : 'ok'), $exe.Directory.Name, $name, $size, $rows, ($why -join ', ')
}
"$i programs, $bad failed"
if ($bad -or $i -ne 32) { exit 1 }
