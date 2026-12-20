param([Parameter(Mandatory)][string]$Archive)
$ErrorActionPreference='Stop'
$pin='5f6db6e9a97bc9a4f7828862d8ca0ef5e27330621b02393d48c44e4ab43371c2'
$target=Join-Path $PSScriptRoot '../vendor/AvenRoute-0.2.6-windows-x86_64.zip'
if((Get-FileHash -LiteralPath $Archive).Hash -ne $pin){throw 'Unexpected archive digest'}
if(!(Test-Path -LiteralPath $target)){[IO.File]::Copy((Resolve-Path -LiteralPath $Archive).Path,$target,$false)}
if((Get-FileHash -LiteralPath $target).Hash -ne $pin){throw 'Existing fixture has unexpected digest'}
Write-Output 'PASS updater reference fixture'
