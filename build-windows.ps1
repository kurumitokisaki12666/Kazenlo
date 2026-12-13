param(
  [string]$Flutter = 'flutter',
  [switch]$Offline
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Push-Location $PSScriptRoot
try {
  $coreVersion = '0.2.8'
  $sha = 'CA170B67700CF544F27304A1F7F9BD6CE4477AEAFA1ABCE47B42B4C5AF427BDA'
  $asset = "AvenRoute-$coreVersion-windows-x86_64.zip"
  if (!(Test-Path vendor/AvenRoute.exe) -or !(Test-Path vendor/avenroute.example.yaml)) {
    New-Item -ItemType Directory -Force vendor | Out-Null
    $zipPath = Join-Path $PSScriptRoot "vendor/$asset"
    if (!(Test-Path -LiteralPath $zipPath)) {
      Invoke-WebRequest "https://github.com/kurumiZafkiel12/avenroute/releases/download/v$coreVersion/$asset" -OutFile $zipPath
    }
    if ((Get-FileHash -LiteralPath $zipPath).Hash -ne $sha) { throw '内核发布包 SHA-256 校验失败。' }
    Expand-Archive -LiteralPath $zipPath -DestinationPath vendor -Force
  }

  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
  $env:KAZENLO_VS = & $vswhere -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -latest -property installationPath
  if (!$env:KAZENLO_VS) { throw '缺少 Visual Studio C++ x64 工具链。' }
  $cargoMode = if ($Offline) { ' --offline' } else { '' }
  $cmd = 'call "%KAZENLO_VS%\VC\Auxiliary\Build\vcvars64.bat" && cargo build --release --target x86_64-pc-windows-msvc --manifest-path native/Cargo.toml' + $cargoMode
  & cmd.exe /d /c $cmd
  if ($LASTEXITCODE -ne 0) { throw "Rust 构建失败（$LASTEXITCODE）。" }

  $pubFlags = if ($Offline) { @('--offline') } else { @() }
  & $Flutter --no-version-check pub get @pubFlags
  if ($LASTEXITCODE -ne 0) { throw "Flutter 依赖准备失败（$LASTEXITCODE）。" }
  & $Flutter --no-version-check build windows --release --no-pub
  if ($LASTEXITCODE -ne 0) { throw "Flutter Windows 构建失败（$LASTEXITCODE）。" }
} finally {
  Pop-Location
}
