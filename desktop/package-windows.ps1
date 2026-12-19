param(
  [Parameter(Mandatory)][string]$Core,
  [Parameter(Mandatory)][string]$Runtime,
  [Parameter(Mandatory)][string]$Out,
  [string]$Compiler="$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
)
$ErrorActionPreference="Stop"
$version="0.6.8"
$base="Kazenlo-Rust-$version-windows-x64"
$bin=Join-Path $Out $base
if(Test-Path -LiteralPath $bin){throw 'Use a fresh staging directory'}
$source=Get-Content "$PSScriptRoot/src/engine.rs" -Raw
foreach($f in $Core,"$Runtime/wintun.dll"){
  $hash=(Get-FileHash -LiteralPath $f).Hash.ToLowerInvariant()
  if(!$source.Contains($hash)){throw "Unexpected file: $f"}
}
New-Item -ItemType Directory -Path $bin -Force|Out-Null
Copy-Item -LiteralPath $Core -Destination "$bin/AvenRoute.exe"
foreach($name in 'wintun.dll','vcruntime140.dll','WINTUN-LICENSE.txt'){
  Copy-Item -LiteralPath "$Runtime/$name" -Destination $bin
}
Copy-Item -LiteralPath "$PSScriptRoot/target/release/kazenlo-desktop.exe","$PSScriptRoot/../LICENSE","$PSScriptRoot/../assets/FLAGS-LICENSE.md","$PSScriptRoot/README.md","$PSScriptRoot/PARITY.md","$PSScriptRoot/QUICKJS-LICENSE.md" -Destination $bin
Compress-Archive -LiteralPath $bin -DestinationPath "$Out/$base-portable.zip"
& $Compiler /Qp "/DBin=$bin" "/O$Out" "$PSScriptRoot/KazenloRust.iss"
if($LASTEXITCODE -ne 0){throw "Chinese installer failed"}
Expand-Archive -LiteralPath "$Out/$base-portable.zip" -DestinationPath "$Out/verify"
foreach($file in Get-ChildItem -File -LiteralPath $bin){
  if((Get-FileHash $file.FullName).Hash -ne (Get-FileHash "$Out/verify/$base/$($file.Name)").Hash){throw "Zip mismatch"}
}
Get-ChildItem -File "$Out/$base-*"|ForEach-Object{(Get-FileHash $_.FullName).Hash.ToLowerInvariant()+"  "+$_.Name}|Set-Content "$Out/SHA256SUMS.txt" -Encoding ascii
Get-Content "$Out/SHA256SUMS.txt"
