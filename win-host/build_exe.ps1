$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
pip install -r requirements.txt
pyinstaller --noconfirm --onefile --windowed --icon ..\host-rs\assets\icon.ico --name PokePadHost pokepad_win_host.py
Write-Host "Built: $PSScriptRoot\dist\PokePadHost.exe"
