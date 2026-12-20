param(
  [Parameter(Mandatory)][string]$Core,
  [Parameter(Mandatory)][string]$Runtime,
  [Parameter(Mandatory)][string]$Out,
  [string]$Compiler="$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
)
$ErrorActionPreference="Stop"
$version="0.7.7"
$base="Kazenlo-$version-windows-x64"
$bin=Join-Path $Out $base
if(Test-Path -LiteralPath $bin){throw 'Use a fresh staging directory'}
$source=Get-Content "$PSScriptRoot/src/engine.rs" -Raw
foreach($f in $Core,"$Runtime/wintun.dll"){
  $hash=(Get-FileHash -LiteralPath $f).Hash.ToLowerInvariant()
  if(!$source.Contains($hash)){throw "Unexpected file: $f"}
}
New-Item -ItemType Directory -Path $bin -Force|Out-Null
Copy-Item -LiteralPath $Core -Destination "$bin/AvenRoute.exe"
foreach($name in 'wintun.dll','vcruntime140.dll','vcruntime140_1.dll','WINTUN-LICENSE.txt'){
  Copy-Item -LiteralPath "$Runtime/$name" -Destination $bin
}
Copy-Item -LiteralPath "$PSScriptRoot/target/release/Kazenlo.exe","$PSScriptRoot/../LICENSE","$PSScriptRoot/../assets/FLAGS-LICENSE.md","$PSScriptRoot/README.md","$PSScriptRoot/PARITY.md","$PSScriptRoot/QUICKJS-LICENSE.md" -Destination $bin
Copy-Item "$PSScriptRoot/vendor/slint-winit/LICENSES/LicenseRef-Slint-Royalty-free-2.0.md" "$bin/SLINT-LICENSE.md"
$dump=Get-ChildItem 'C:/Program Files/Microsoft Visual Studio/*/*/VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe','C:/Program Files (x86)/Microsoft Visual Studio/*/*/VC/Tools/MSVC/*/bin/Hostx64/x64/dumpbin.exe' -ErrorAction SilentlyContinue |Select-Object -Last 1
if(!$dump){throw 'MSVC dumpbin required'}
foreach($pe in Get-ChildItem -LiteralPath $bin -File |Where-Object Extension -in '.exe','.dll'){
  $deps=& $dump.FullName /dependents $pe.FullName
  if($LASTEXITCODE){throw 'PE import scan failed'}
  foreach($line in $deps){
    if($line -notmatch '^\s+([a-zA-Z0-9_.-]+\.dll)\s*$'){continue}
    $dll=$Matches[1]
    if(Test-Path -LiteralPath "$bin/$dll"){continue}
    if($dll -match '^(api-ms-|ext-ms-)'){continue}
    if($dll -match '^(msvcp|vcruntime|concrt)' -or !(Test-Path -LiteralPath "$env:SystemRoot/System32/$dll")){throw "Missing dependency $dll"}
  }
}
if((Get-Item "$bin/Kazenlo.exe").VersionInfo.ProductVersion -ne $version){throw 'Missing or stale PE resources'}
New-Item -ItemType File -Path "$bin/portable.enabled"|Out-Null
Compress-Archive -LiteralPath $bin -DestinationPath "$Out/$base-portable.zip"
& $Compiler /Qp "/DBin=$bin" "/O$Out" "$PSScriptRoot/Kazenlo.iss"
if($LASTEXITCODE -ne 0){throw "Chinese installer failed"}
Expand-Archive -LiteralPath "$Out/$base-portable.zip" -DestinationPath "$Out/verify"
foreach($file in Get-ChildItem -File -LiteralPath $bin){
  if((Get-FileHash $file.FullName).Hash -ne (Get-FileHash "$Out/verify/$base/$($file.Name)").Hash){throw "Zip mismatch"}
}
Get-ChildItem -File "$Out/$base-*"|ForEach-Object{(Get-FileHash $_.FullName).Hash.ToLowerInvariant()+"  "+$_.Name}|Set-Content "$Out/SHA256SUMS.txt" -Encoding ascii
Get-Content "$Out/SHA256SUMS.txt"
