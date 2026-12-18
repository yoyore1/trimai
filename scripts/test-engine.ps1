# Builds and tests the edit engine on Windows. Output goes to a short folder because Windows limits path length.
$root = "$env:LOCALAPPDATA\Programs\Swift"
$version = Get-ChildItem "$root\Toolchains" | Sort-Object Name | Select-Object -Last 1 -ExpandProperty Name
$number = $version -replace '\+.*', ''
$env:Path = "$root\Toolchains\$version\usr\bin;$root\Runtimes\$number\usr\bin;$env:Path"
$env:SDKROOT = "$root\Platforms\$number\Windows.platform\Developer\SDKs\Windows.sdk\"
$package = Join-Path $PSScriptRoot '..\Packages\TrimCore'
swift test --package-path $package --scratch-path "$env:TEMP\trimcore" 2>&1 |
    Select-String -Pattern 'error:|failed|Issue|recorded|Build complete|Test run'
exit $LASTEXITCODE
