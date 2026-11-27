# Watches the newest Studio log for "[NightThief] Photo: <name>" lines (from PhotoTour.client)
# and saves a capture of the Studio window for each stop. Stops at "Photo: done" or after
# $TimeoutSeconds. Usage: powershell -File grab-tour.ps1 -OutDir <folder>
param([string]$OutDir, [int]$TimeoutSeconds = 600)
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
New-Item -ItemType Directory -Force $OutDir | Out-Null
$log = Get-ChildItem "$env:LOCALAPPDATA\Roblox\logs\*Studio*_last.log" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$start = (Get-Content $log.FullName | Measure-Object -Line).Lines
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$seen = @{}
"watching $($log.Name) from line $start"
while ((Get-Date) -lt $deadline) {
  $lines = Get-Content $log.FullName | Select-Object -Skip $start
  foreach ($l in $lines) {
    if ($l -match '\[NightThief\] Photo: (\w+)$') {
      $name = $Matches[1]
      if ($name -eq 'done') { "done"; exit 0 }
      if (-not $seen[$name]) {
        $seen[$name] = $true
        $p = Get-Process RobloxStudioBeta | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
        $h = $p.MainWindowHandle
        [Win]::ShowWindow($h, 9) | Out-Null
        [Win]::SetForegroundWindow($h) | Out-Null
        Start-Sleep -Milliseconds 300
        $r = New-Object Win+RECT
        [Win]::GetWindowRect($h, [ref]$r) | Out-Null
        $w = $r.Right - $r.Left; $hgt = $r.Bottom - $r.Top
        $bmp = New-Object System.Drawing.Bitmap $w, $hgt
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.Left, $r.Top, 0, 0, $bmp.Size)
        $file = Join-Path $OutDir "$name.png"
        $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
        $g.Dispose(); $bmp.Dispose()
        "saved $file"
      }
    }
  }
  Start-Sleep -Milliseconds 250
}
"timed out"
