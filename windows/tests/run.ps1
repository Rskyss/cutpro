param([ValidateSet('Stress','Live','Qwen')][string]$Case='Stress',[switch]$CompileOnly)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
$qa=Join-Path (Split-Path $root) 'dist\qa'
New-Item -ItemType Directory -Force $qa | Out-Null
$fx="$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$refs=foreach($name in 'System.Drawing','System.Windows.Forms','System.Xaml','System.Net.Http','System.Web.Extensions','System.Security','System.Runtime','System.Runtime.InteropServices.WindowsRuntime','System.Runtime.WindowsRuntime','WPF\WindowsBase','WPF\PresentationFramework','WPF\PresentationCore','WPF\WindowsFormsIntegration'){
    "/r:$fx\$name.dll"
}
$refs+=foreach($name in 'Foundation','Globalization','Graphics','Media','Storage'){"/r:$env:windir\System32\WinMetadata\Windows.$name.winmd"}
$source=(Get-ChildItem -LiteralPath $root -Filter *.cs).FullName
if($Case -eq 'Live'){$source+="$PSScriptRoot\RecorderTests.cs"}
$exe="$qa\CutPro.$Case.exe"
& "$fx\csc.exe" /nologo /platform:x64 /optimize+ /codepage:65001 /unsafe+ "/win32manifest:$root\app.manifest" @refs /target:exe "/main:CutPro.$Case" "/out:$exe" @source "$PSScriptRoot\$Case.cs"
if($LASTEXITCODE){throw 'Test build failed'}
if(!$CompileOnly) {
    & $exe
    if($LASTEXITCODE){throw "$Case failed"}
}
