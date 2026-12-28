# `flutter build windows --release` çıktısından zip ve kurulum programı üretir.
# Inno Setup 6 ve Visual Studio gerekir.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot/../.."
$bundle = "$root/build/windows/x64/runner/Release"
$out = New-Item -ItemType Directory -Force "$root/out"

# Visual C++ kitaplıkları her bilgisayarda bulunmaz, uygulamanın yanına konur.
$vswhere = "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe"
$studio = & $vswhere -latest -property installationPath
$runtime = Get-ChildItem "$studio/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT" -Directory |
  Sort-Object FullName | Select-Object -Last 1
foreach ($name in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  Copy-Item "$($runtime.FullName)/$name" $bundle
}
Copy-Item "$root/LICENSE", "$root/THIRD_PARTY_NOTICES.md" $bundle

Compress-Archive "$bundle/*" "$out/threedify-windows-x64.zip" -Force
$version = (Select-String "$root/pubspec.yaml" -Pattern '^version: ([^+]+)').Matches[0].Groups[1].Value
& "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe" /Qp "/DVersion=$version" "/DBundle=$bundle" "/O$out" "$PSScriptRoot/installer.iss"
if ($LASTEXITCODE -ne 0) { throw 'Kurulum programı üretilemedi' }
