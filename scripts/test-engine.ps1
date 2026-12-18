# Builds and tests the edit engine on Windows. Output goes to a short folder because Windows limits path length.
$root = "$env:LOCALAPPDATA\Programs\Swift"
$version = Get-ChildItem "$root\Toolchains" | Sort-Object Name | Select-Object -Last 1 -ExpandProperty Name
$number = $version -replace '\+.*', ''
$env:Path = "$root\Toolchains\$version\usr\bin;$root\Runtimes\$number\usr\bin;$env:Path"
$env:SDKROOT = "$root\Platforms\$number\Windows.platform\Developer\SDKs\Windows.sdk\"
$package = Join-Path $PSScriptRoot '..\Packages\TrimCore'
$log = "$env:TEMP\trimcore.log"
cmd /c "swift test --package-path `"$package`" --scratch-path `"$env:TEMP\trimcore`" > `"$log`" 2>&1"
$code = $LASTEXITCODE
# The Windows SDK prints thousands of harmless warnings, so only results are shown. The full log stays in $log.
Get-Content $log -Encoding utf8 |
    Where-Object { $_ -match 'error:|recorded an issue|Test run|Fatal|Build complete' -and $_ -notmatch 'ucrt|WinSDK' } |
    Select-Object -Unique -First 80 | ForEach-Object { if ($_.Length -gt 420) { $_.Substring(0, 420) } else { $_ } }
exit $code
