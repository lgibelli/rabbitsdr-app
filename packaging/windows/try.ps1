# Whether an installed RabbitSDR starts, shows its page and stops cleanly, with the demo. Swift and Visual Studio are taken
# out of the path first, so that a library that is missing in the package is missed here too.
$ErrorActionPreference = 'Stop'
$setup = Get-ChildItem build\windows\RabbitSDR-*-setup.exe | Select-Object -First 1
Start-Process -Wait $setup.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES'
$exe = "$env:LOCALAPPDATA\Programs\RabbitSDR\rabbitsdr.exe"
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
$p = Start-Process -PassThru $exe -ArgumentList '--demo', '--no-browser', '--port', '8099' -RedirectStandardOutput said.txt -RedirectStandardError wrong.txt
$null = $p.Handle      # or its exit code isn't kept
function Said { Get-Content said.txt, wrong.txt -ErrorAction SilentlyContinue | Select-Object -Last 60 }
$page = $null
foreach ($i in 1..40) {
  if ($p.HasExited) { Said; throw "it ended with $($p.ExitCode)" }
  try { $page = (Invoke-WebRequest http://127.0.0.1:8099/ -UseBasicParsing -TimeoutSec 3).Content; break } catch { Start-Sleep 1 }
}
if ($page -notmatch '<title>[^<]*RabbitSDR') { Stop-Process $p; throw 'no page' }
Start-Sleep 20      # the first look around
if ($p.HasExited) { Said; throw "it ended by itself, with $($p.ExitCode)" }
$before = $p.TotalProcessorTime; Start-Sleep 5; $p.Refresh()
"it uses {0:N0} % of one processor core and {1:N0} MB" -f (($p.TotalProcessorTime - $before).TotalSeconds * 20), ($p.WorkingSet64 / 1MB)
# As when somebody signs out: the window behind the icon is told, and the program finishes by itself.
Add-Type -Namespace Rabbit -Name Win -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string n);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr w, uint m, IntPtr a, IntPtr b);
'@
$w = [Rabbit.Win]::FindWindow('RabbitSDR.Tray', 'RabbitSDR')
if ($w -eq [IntPtr]::Zero) { Said; Stop-Process $p; throw 'there is no icon beside the clock' }
[void][Rabbit.Win]::PostMessage($w, 0x16, [IntPtr]1, [IntPtr]0)
if (-not $p.WaitForExit(20000)) { Stop-Process $p; throw "it doesn't stop" }
if ($p.ExitCode) { throw "it ended with $($p.ExitCode)" }
Said
$left = Get-ChildItem "$env:LOCALAPPDATA\Programs\RabbitSDR\unins000.exe"
Start-Process -Wait $left.FullName -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES'
Start-Sleep 3
if (Test-Path $exe) { throw 'the uninstaller left the program' }
'started, shown, stopped and removed'
