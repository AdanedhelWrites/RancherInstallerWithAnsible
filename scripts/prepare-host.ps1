<#
.SYNOPSIS
  InfrastructureBuilder - Windows host'u lokal Hyper-V testi icin TEK SEFERLIK hazirlar.

.DESCRIPTION
  Administrator PowerShell'de bir kez calistirilir (sag tik > Run as administrator):
    1. Hyper-V ozelliginin acik oldugunu dogrular
    2. Vagrant'i winget ile kurar (yoksa)
    3. Mevcut kullaniciyi "Hyper-V Administrators" grubuna ekler
       -> bundan sonra vagrant/Hyper-V ADMIN OLMADAN calisir (oturumu kapatip acmak gerekir)
    4. Bos RAM'i kontrol eder (4 VM icin ~16 GB; INFRA_VM_PROFILE=small ile ~11 GB)

  Sonrasinda normal (admin olmayan) bir oturumdan:
    .\scripts\local-test.ps1

.EXAMPLE
  Start-Process powershell -Verb RunAs -ArgumentList "-ExecutionPolicy Bypass -File .\scripts\prepare-host.ps1"
#>
[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"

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

Write-Host "==> [2/4] Vagrant kurulumu" -ForegroundColor Cyan
$vagrantExe = "C:\HashiCorp\Vagrant\bin\vagrant.exe"
if (Get-Command vagrant -ErrorAction SilentlyContinue) {
    Write-Host "    Vagrant zaten kurulu: $(& vagrant --version)" -ForegroundColor Green
} elseif (Test-Path $vagrantExe) {
    Write-Host "    Vagrant kurulu (PATH'e yeni oturumda girer): $(& $vagrantExe --version)" -ForegroundColor Green
} else {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw "winget bulunamadi; Vagrant'i elle kurun: https://developer.hashicorp.com/vagrant/install" }
    Write-Host "    winget ile kuruluyor (birkac dakika)..."
    & winget install --id Hashicorp.Vagrant --exact --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0 -and -not (Test-Path $vagrantExe)) { throw "Vagrant kurulumu basarisiz (winget exit $LASTEXITCODE)" }
    Write-Host "    Vagrant kuruldu: $(& $vagrantExe --version)" -ForegroundColor Green
}

Write-Host "==> [3/4] Hyper-V Administrators grubu" -ForegroundColor Cyan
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

Write-Host "==> [4/4] Bellek kontrolu" -ForegroundColor Cyan
$freeGb = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)
$totalGb = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
Write-Host "    Toplam $totalGb GB, bos $freeGb GB"
if ($freeGb -lt 12) {
    Write-Host "    UYARI: 4 VM icin ~16 GB (small profil ~11 GB) bos RAM gerekir." -ForegroundColor Yellow
    Write-Host "    Test oncesi kapatin: LM Studio/Ollama, Docker Desktop (wsl --shutdown), IDE'ler." -ForegroundColor Yellow
    $wsl = Get-Process vmmem* -ErrorAction SilentlyContinue | Measure-Object WorkingSet64 -Sum
    if ($wsl.Sum -gt 0) { Write-Host ("    WSL2/Docker (vmmem) su an {0:N1} GB kullaniyor." -f ($wsl.Sum / 1GB)) -ForegroundColor Yellow }
}

Write-Host ""
Write-Host "Hazirlik tamamlandi. Oturumu kapatip actiktan sonra normal PowerShell'de:" -ForegroundColor Green
Write-Host "    .\scripts\local-test.ps1            (tam profil, 16 GB)"
Write-Host "    `$env:INFRA_VM_PROFILE='small'; .\scripts\local-test.ps1   (11 GB)"
