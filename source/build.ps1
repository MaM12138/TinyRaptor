# Run in a fresh PowerShell process. The current checkout of dino is never read or changed.
param(
    [string]$Godot = 'D:\ProgramFiles\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe',
    [string]$MinGW = 'C:\Program Files\mingw64\bin'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$oldPath = $env:PATH
$oldApp = $env:APPDATA
$oldLocal = $env:LOCALAPPDATA
if (-not (Test-Path -LiteralPath $Godot -PathType Leaf)) {
    $Godot = (Get-Command $Godot -CommandType Application).Source
}
$Godot = (Resolve-Path -LiteralPath $Godot).Path
$dir = Join-Path $root ('.build-' + [guid]::NewGuid().ToString('N'))
$work = New-Item -ItemType Directory -Path $dir
Push-Location -LiteralPath $work.FullName
try {
    $env:PATH = $MinGW + ';' + $oldPath
    $env:APPDATA = $work.FullName
    $env:LOCALAPPDATA = $work.FullName
    Write-Host '1/3  Building the character with Godot (headless)'
    & $Godot --headless --fixed-fps 60 --path "$PSScriptRoot\rig" --quit-after 12000 --log-file "$dir\godot.log" -- "$dir\actor.tmp"
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath '.\actor.tmp') -or
            (Select-String -LiteralPath '.\godot.log' -Pattern 'ERROR:' -Quiet)) {
        throw 'Godot could not build the actor.'
    }
    Write-Host '2/3  Quantizing colors and packing pixel rows'
    & g++.exe -std=c++17 -Wall -Wextra -O3 -static ..\source\windows\compile.cpp -o compile.exe
    if ($LASTEXITCODE -ne 0) { throw 'Pixel compiler failed to build.' }
    & .\compile.exe
    if ($LASTEXITCODE -ne 0) { throw 'Pixel compilation failed.' }
    '101 RCDATA "pet.resdata"' | Set-Content -Path pet.rc -Encoding ascii
    & windres.exe -i pet.rc -o pet.o -O coff
    if ($LASTEXITCODE -ne 0) { throw 'Resource build failed.' }
    Write-Host '3/3  Linking and checking TaskbarRaptor.exe'
    & g++.exe -std=c++17 -Wall -Wextra -Os -static -s -municode -mwindows ..\source\windows\pet.cpp pet.o -o TaskbarRaptor.exe -lgdi32 -luser32 -lshell32 -ladvapi32
    if ($LASTEXITCODE -ne 0) { throw 'Link failed.' }
    $test = Start-Process -FilePath "$dir\TaskbarRaptor.exe" -ArgumentList '--check' -WindowStyle Hidden -Wait -PassThru
    if ($test.ExitCode -ne 0) { throw "Window check failed ($($test.ExitCode))." }
    Copy-Item -LiteralPath "$dir\TaskbarRaptor.exe" -Destination "$root\TaskbarRaptor.exe" -Force
    Write-Host "Ready: $root\TaskbarRaptor.exe"
} finally {
    Pop-Location
    $env:PATH = $oldPath
    $env:APPDATA = $oldApp
    $env:LOCALAPPDATA = $oldLocal
    $path = (Resolve-Path -LiteralPath $dir).Path
    if ((Split-Path -Parent $path) -eq $root -and $path -eq $work.FullName -and
            (Split-Path -Leaf $path) -match '^\.build-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $path -Force -Recurse
    }
}
