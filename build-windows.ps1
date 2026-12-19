param(
  [string]$Flutter = 'flutter',
  [string]$CoreSource = (Join-Path $PSScriptRoot '../avenroute-windows-port'),
  [switch]$Offline
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Push-Location $PSScriptRoot
try {
  $coreVersion = '0.3.4'
  $sha = '126DAE54F537E5593A794C914D664520600EAE24D935C0B01A771247BB6731E0'
  $asset = "AvenRoute-$coreVersion-windows-x86_64.zip"
  New-Item -ItemType Directory -Force vendor | Out-Null
  $zipPath = Join-Path $PSScriptRoot "vendor/$asset"
  if (!(Test-Path -LiteralPath $zipPath)) {
    if ($Offline) { throw "离线构建需要 vendor/$asset。" }
    Invoke-WebRequest "https://github.com/kurumitokisaki12666/AvenRoute/releases/download/v$coreVersion/$asset" -OutFile $zipPath
  }
  if ((Get-FileHash -LiteralPath $zipPath).Hash -ne $sha) { throw '内核发布包 SHA-256 校验失败。' }
  # Never reuse a loose EXE from a previous build.
  Expand-Archive -LiteralPath $zipPath -DestinationPath vendor -Force
  if ((& ./vendor/AvenRoute.exe --version) -ne "AvenRoute $coreVersion") { throw '内核版本不匹配。' }

  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
  $env:KAZENLO_VS = & $vswhere -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -latest -property installationPath
  if (!$env:KAZENLO_VS) { throw '缺少 Visual Studio C++ x64 工具链。' }
  $cargoMode = if ($Offline) { ' --offline' } else { '' }
  # Use the verified upstream archive only for Wintun, licenses and examples.
  # The live-switch controller is in the paired Windows candidate source.
  $env:KAZENLO_CORE_SOURCE = (Resolve-Path -LiteralPath $CoreSource).Path
  $coreCmd = 'call "%KAZENLO_VS%\VC\Auxiliary\Build\vcvars64.bat" && cd /d "%KAZENLO_CORE_SOURCE%" && cargo build --release --locked --target-dir target' + $cargoMode
  & cmd.exe /d /c $coreCmd
  if ($LASTEXITCODE -ne 0) { throw 'AvenRoute 构建失败。' }
  $candidate = Join-Path $CoreSource 'target/release/AvenRoute.exe'
  if ((& $candidate --version) -ne 'AvenRoute 0.3.5-rc.1') { throw '需要配套的 Windows 0.3.5-rc.1 内核源码。' }
  Copy-Item -LiteralPath $candidate -Destination "$PSScriptRoot/vendor/AvenRoute.exe" -Force
  $cmd = 'call "%KAZENLO_VS%\VC\Auxiliary\Build\vcvars64.bat" && cargo build --locked --release --target x86_64-pc-windows-msvc --manifest-path native/Cargo.toml' + $cargoMode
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
