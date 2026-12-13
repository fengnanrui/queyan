param([string]$Dart = "dart.exe", [string]$Output = "$PSScriptRoot\out",
      [string]$Packages = "$PSScriptRoot\..\.dart_tool\package_config.json")
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force $Output | Out-Null
& $Dart compile exe "--packages=$Packages" "$PSScriptRoot\engine.dart" -o "$Output\engine.exe"
if ($LASTEXITCODE) { throw "Dart compilation failed" }
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:winexe /platform:x64 /optimize+ /utf8output /codepage:65001 "/win32icon:$PSScriptRoot\Queyan.ico" "/out:$Output\Queyan.exe" /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Web.Extensions.dll "$PSScriptRoot\Coach.cs"
if ($LASTEXITCODE) { throw "Windows UI compilation failed" }
Copy-Item "$PSScriptRoot\..\assets\models\joypip-faces.json" $Output
Copy-Item "$PSScriptRoot\joypip-windows.json" $Output
