param([switch]$Test,[switch]$Smoke,[switch]$Package)
$ErrorActionPreference='Stop'
$fx="$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$out=Join-Path (Split-Path $PSScriptRoot) 'dist'
New-Item -ItemType Directory -Force $out | Out-Null
$qa=Join-Path $out 'qa'
if ($Test -or $Smoke) { New-Item -ItemType Directory -Force $qa | Out-Null }
$refs=foreach($name in 'System.Drawing','System.Windows.Forms','System.Xaml','System.Net.Http','System.Web.Extensions','System.Security','System.Runtime','System.Runtime.InteropServices.WindowsRuntime','System.Runtime.WindowsRuntime','WPF\WindowsBase','WPF\PresentationFramework','WPF\PresentationCore','WPF\WindowsFormsIntegration'){
    "/r:$fx\$name.dll"
}
$refs+=foreach($name in 'Foundation','Globalization','Graphics','Media','Storage'){"/r:$env:windir\System32\WinMetadata\Windows.$name.winmd"}
$common=@('/nologo','/platform:x64','/optimize+','/codepage:65001','/unsafe+',"/win32manifest:$PSScriptRoot\app.manifest")+$refs
$source=(Get-ChildItem -LiteralPath $PSScriptRoot -Filter *.cs).FullName
& "$fx\csc.exe" @common /target:winexe "/out:$out\CutPro.exe" "/win32icon:$PSScriptRoot\CutPro.ico" @source
if ($LASTEXITCODE) { throw 'CutPro build failed' }
if ($Test) {
    $tests=(Get-ChildItem -LiteralPath "$PSScriptRoot\tests" -Filter *.cs).FullName
    & "$fx\csc.exe" @common /target:exe /main:CutPro.Suite "/out:$qa\CutPro.Tests.exe" @source @tests
    if ($LASTEXITCODE) { throw 'Test build failed' }
    & "$qa\CutPro.Tests.exe"
    if ($LASTEXITCODE) { throw 'CutPro tests failed' }
}
if ($Smoke) {
    & "$fx\csc.exe" @common /target:exe /main:CutPro.Smoke "/out:$qa\CutPro.Smoke.exe" @source "$PSScriptRoot\tests\Smoke.cs"
    if ($LASTEXITCODE) { throw 'Smoke test build failed' }
    & "$qa\CutPro.Smoke.exe"
    if ($LASTEXITCODE) { throw 'Smoke test failed' }
}
if ($Package) {
    $zip=Join-Path $out 'CutPro-Windows-x64-preview.zip'
    Compress-Archive -LiteralPath "$out\CutPro.exe","$PSScriptRoot\README.md","$PSScriptRoot\..\LICENSE" -DestinationPath $zip -Force
    Get-FileHash -LiteralPath $zip -Algorithm SHA256
}
Get-Item -LiteralPath "$out\CutPro.exe" | Select-Object FullName,Length
