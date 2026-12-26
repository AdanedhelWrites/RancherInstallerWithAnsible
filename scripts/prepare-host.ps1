<#
.SYNOPSIS
  InfrastructureBuilder - Windows host'u lokal Hyper-V testi icin TEK SEFERLIK hazirlar.

.DESCRIPTION
  Administrator PowerShell'de bir kez calistirilir (sag tik > Run as administrator):
    1. Hyper-V ozelliginin acik oldugunu dogrular
    2. Mevcut kullaniciyi "Hyper-V Administrators" grubuna ekler
       -> bundan sonra vagrant/Hyper-V ADMIN OLMADAN calisir (oturumu kapatip acmak gerekir)
    3. Vagrant'i winget ile kurar (yoksa)
    4. Bos RAM'i kontrol eder (4 VM icin ~16 GB; INFRA_VM_PROFILE=small ile ~12 GB)

  Sonrasinda normal (admin olmayan) bir oturumdan:
    .\scripts\local-test.ps1

.EXAMPLE
  Start-Process powershell -Verb RunAs -ArgumentList "-ExecutionPolicy Bypass -File .\scripts\prepare-host.ps1"
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$VagrantVersion = "2.4.9"

# Kurulum klasoru surume gore degisebilir; once kayitli PATH, sonra bilinen klasorler
function Find-Vagrant {
    $cmd = Get-Command vagrant -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $dirs = ([Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")) -split ";"
    $dirs += "C:\Program Files\Vagrant\bin", "C:\HashiCorp\Vagrant\bin"
    foreach ($d in $dirs) {
        if ($d -and (Test-Path -LiteralPath (Join-Path $d "vagrant.exe") -ErrorAction SilentlyContinue)) { return (Join-Path $d "vagrant.exe") }
    }
    return $null
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw "Bu script Administrator olarak calistirilmali (sag tik > Run as administrator)." }

Write-Host "==> [1/4] Hyper-V kontrolu" -ForegroundColor Cyan
$hv = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All
if ($hv.State -ne "Enabled") {
    Write-Host "    Hyper-V kapali; aciliyor (yeniden baslatma gerekir)..." -ForegroundColor Yellow
    Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
    Write-Host "    Hyper-V etkinlestirildi. Bilgisayari yeniden baslatip bu scripti tekrar calistirin." -ForegroundColor Yellow
    exit 0
}
$sw = Get-VMSwitch -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "Default Switch" }
if ($sw) { Write-Host "    Hyper-V acik, 'Default Switch' mevcut." -ForegroundColor Green }
else     { Write-Host "    UYARI: 'Default Switch' bulunamadi. Vagrantfile'a INFRA_HYPERV_SWITCH env ile baska bir switch verin." -ForegroundColor Yellow }

Write-Host "==> [2/4] Hyper-V Administrators grubu" -ForegroundColor Cyan
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
# Grup adi Windows diline gore degisir (Turkce: "Hyper-V Yoneticileri"); SID her dilde aynidir
$group = (Get-LocalGroup -SID "S-1-5-32-578").Name
$members = Get-LocalGroupMember -Group $group -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
if ($members -contains $user) {
    Write-Host "    $user zaten '$group' uyesi." -ForegroundColor Green
} else {
    Add-LocalGroupMember -Group $group -Member $user
    Write-Host "    $user '$group' grubuna eklendi. ETKILI OLMASI ICIN OTURUMU KAPATIP ACIN." -ForegroundColor Yellow
}

Write-Host "==> [3/4] Vagrant kurulumu" -ForegroundColor Cyan
$vagrantExe = Find-Vagrant
if ($vagrantExe) {
    Write-Host "    Vagrant zaten kurulu: $vagrantExe" -ForegroundColor Green
} else {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw "winget bulunamadi; Vagrant'i elle kurun: https://developer.hashicorp.com/vagrant/install" }
    Write-Host "    Vagrant $VagrantVersion winget ile kuruluyor (birkac dakika)..."
    & winget install --id Hashicorp.Vagrant --version $VagrantVersion --exact --silent --accept-package-agreements --accept-source-agreements
    $wingetExit = $LASTEXITCODE
    $vagrantExe = Find-Vagrant
    if (-not $vagrantExe) { throw "Vagrant kurulumu basarisiz (winget exit $wingetExit)" }
    Write-Host "    Vagrant kuruldu: $vagrantExe" -ForegroundColor Green
}

Write-Host "==> [4/4] Bellek kontrolu" -ForegroundColor Cyan
$freeGb = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
$totalGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
Write-Host "    Toplam $totalGb GB, bos $freeGb GB"
if ($freeGb -lt 12) {
    Write-Host "    UYARI: 4 VM icin ~16 GB (small profil ~12 GB) bos RAM gerekir." -ForegroundColor Yellow
    Write-Host "    Test oncesi kapatin: LM Studio/Ollama, Docker Desktop (wsl --shutdown), IDE'ler." -ForegroundColor Yellow
    $wsl = Get-Process vmmem* -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum
    if ($wsl.Sum -gt 0) { Write-Host ("    WSL2/Docker (vmmem) su an {0:N1} GB kullaniyor." -f ($wsl.Sum / 1GB)) -ForegroundColor Yellow }
}

Write-Host ""
Write-Host "Hazirlik tamamlandi. Oturumu kapatip actiktan sonra normal PowerShell'de:" -ForegroundColor Green
Write-Host "    .\scripts\local-test.ps1            (tam profil, 16 GB)"
Write-Host "    `$env:INFRA_VM_PROFILE='small'; .\scripts\local-test.ps1   (12 GB)"
