# Makes the downloads for Windows from what `swift build` builds: a folder with everything the program needs, as a .zip,
# and an installer if Inno Setup is there. Run on Windows with Swift and Visual Studio's tools, and with LIBUSB_DIR set to
# the unpacked release of libusb: packaging\windows\package.ps1 [-Out folder]
param([string]$Out = 'build\windows')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')
$here = 'packaging\windows'
$version = (Select-String -Path project.yml -Pattern 'MARKETING_VERSION: "([0-9.]+)"').Matches[0].Groups[1].Value
function Run([scriptblock]$what) { & $what; if ($LASTEXITCODE) { throw "failed: $what" } }

# The icon and the version, as Windows shows them.
New-Item -ItemType Directory -Force build | Out-Null
$rc = (Get-Content "$here\rabbitsdr.rc" -Raw).Replace('RABBIT_COMMAS', ($version -replace '\.', ',') + ',0').Replace('RABBIT_TEXT', "`"$version`"")
Set-Content build\rabbitsdr.rc $rc -Encoding ascii
Copy-Item "$here\rabbitsdr.ico" build
$rcexe = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\rc.exe" | Sort-Object FullName | Select-Object -Last 1
Run { & $rcexe.FullName /nologo /fo build\rabbitsdr.res build\rabbitsdr.rc }
$res = (Resolve-Path build\rabbitsdr.res).Path

# Without a console window. What the program has to say is on its page and beside the clock.
$flags = @('build', '-c', 'release', '--product', 'rabbitsdr', '-Xlinker', $res, '-Xlinker', '/SUBSYSTEM:WINDOWS', '-Xlinker', '/ENTRY:mainCRTStartup')
Run { & swift @flags }
$bin = (& swift @flags --show-bin-path | Select-Object -Last 1).Trim()

if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
$app = Join-Path $Out 'RabbitSDR'
New-Item -ItemType Directory -Force $app | Out-Null
Copy-Item "$bin\rabbitsdr.exe" $app
$found = Get-ChildItem $bin -Directory | Where-Object Name -match '\.(resources|bundle)$'
if (-not $found) { throw 'the lists and the page are missing' }
$found | ForEach-Object { Copy-Item -Recurse $_.FullName $app }

# Every library it needs that Windows doesn't bring along, and what those need in turn.
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath
$dumpbin = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" | Select-Object -Last 1
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Select-Object -Last 1
$usb = Get-ChildItem -Recurse $env:LIBUSB_DIR -Filter libusb-1.0.dll | Where-Object FullName -match 'VS2022\\MS64\\dll' | Select-Object -First 1
$places = @($usb.DirectoryName, $crt.FullName) + ($env:Path -split ';' | Where-Object { $_ -match 'Swift' -and (Test-Path $_) })
$todo = [Collections.Generic.Queue[string]]::new(); $todo.Enqueue("$app\rabbitsdr.exe"); $seen = @{}
while ($todo.Count) {
  foreach ($line in & $dumpbin.FullName /nologo /dependents $todo.Dequeue()) {
    if ($line -notmatch '^\s+(\S+\.dll)\s*$') { continue }
    $name = $Matches[1]
    if ($seen[$name.ToLower()]) { continue }
    $seen[$name.ToLower()] = $true
    $from = $places | ForEach-Object { Join-Path $_ $name } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($from) { Copy-Item $from $app; $todo.Enqueue((Join-Path $app $name)) }
    elseif (-not (Test-Path "$env:SystemRoot\System32\$name") -and $name -notmatch '^(api|ext)-ms-') { throw "$name is nowhere" }
  }
}
Copy-Item LICENSE "$app\LICENSE.txt"; Copy-Item NOTICE "$app\NOTICE.txt"; Copy-Item THIRD-PARTY.txt $app
$copying = Get-ChildItem -Recurse $env:LIBUSB_DIR -Filter COPYING | Select-Object -First 1
if ($copying) { Copy-Item $copying.FullName "$app\libusb-COPYING.txt" } elseif (-not (Select-String -Quiet -Path THIRD-PARTY.txt -Pattern 'libusb')) { throw 'the licence of libusb is missing' }

Compress-Archive -Path $app -DestinationPath (Join-Path $Out "RabbitSDR-$version-windows.zip")
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($iscc) { Run { & $iscc /Q "/DVersion=$version" "/DApp=$((Resolve-Path $app).Path)" "/O$((Resolve-Path $Out).Path)" "$here\rabbitsdr.iss" } }
else { 'Inno Setup is not here, so there is only the .zip' }
Get-ChildItem $app, $Out -File | Format-Table Name, Length -AutoSize
