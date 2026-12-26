<#
.SYNOPSIS
  InfrastructureBuilder - Hyper-V uzerinde uctan uca lokal test (host tarafi).

.DESCRIPTION
  Administrator PowerShell'de calistirilir:
    1. vagrant up (4 VM: rancher, nfs, master1, worker1)
    2. VM IP'lerini okur (Hyper-V DHCP)
    3. Proje dosyalarini zip'leyip rancher VM'e yukler (commit edilmemis degisiklikler dahil)
    4. setup-local-test.sh (SSH key, inventory, vault, ping)
    5. ansible-playbook site.yml

.PARAMETER SkipUp
  vagrant up adimini atla (VM'ler zaten calisiyor).
.PARAMETER Tags
  ansible-playbook'a --tags olarak gecilir (ornek: "phase5,phase8").
.PARAMETER Destroy
  Tum VM'leri sil ve cik.

.EXAMPLE
  .\scripts\local-test.ps1
  .\scripts\local-test.ps1 -SkipUp -Tags phase8
  .\scripts\local-test.ps1 -Destroy
#>
[CmdletBinding()]
param(
    [switch]$SkipUp,
    [string]$Tags = "",
    [switch]$Destroy
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

function Invoke-Vagrant {
    param([string[]]$VagrantArgs)
    & vagrant @VagrantArgs
    if ($LASTEXITCODE -ne 0) { throw "vagrant $($VagrantArgs -join ' ') basarisiz (exit $LASTEXITCODE)" }
}

function Get-VmIp {
    param([string]$Name)
    $out = & vagrant ssh $Name -c "hostname -I"
    if ($LASTEXITCODE -ne 0) { throw "vagrant ssh $Name basarisiz" }
    $ip = (($out -join " ").Trim() -split "\s+")[0]
    if ($ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { throw "$Name icin IP okunamadi: '$out'" }
    return $ip
}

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

$vagrantExe = Find-Vagrant
if (-not $vagrantExe) { throw "vagrant bulunamadi. Tek seferlik hazirlik: .\scripts\prepare-host.ps1 (Administrator)" }
$env:PATH = (Split-Path $vagrantExe) + ";" + $env:PATH
# Hyper-V icin Administrator VEYA "Hyper-V Administrators" grubu uyeligi yeterlidir (prepare-host.ps1)
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$hvAdminSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-578")
$isHvAdmin = $identity.Groups -contains $hvAdminSid
if (-not ($isAdmin -or $isHvAdmin)) {
    throw "Hyper-V erisimi yok. Bir kez Administrator olarak .\scripts\prepare-host.ps1 calistirin, oturumu kapatip acin."
}

if ($Destroy) {
    Invoke-Vagrant @("destroy", "-f")
    Write-Host "VM'ler silindi." -ForegroundColor Green
    exit 0
}

Write-Host "==> [1/5] vagrant up" -ForegroundColor Cyan
# --provision: yarim kalmis bir kurulumun eksik adimlari da tamamlanir
if (-not $SkipUp) { Invoke-Vagrant @("up", "--provider", "hyperv", "--provision") }

Write-Host "==> [2/5] VM IP adresleri okunuyor" -ForegroundColor Cyan
$ips = @{}
foreach ($vm in @("rancher", "nfs", "master1", "worker1")) {
    $ips[$vm] = Get-VmIp $vm
    Write-Host ("    {0,-8} {1}" -f $vm, $ips[$vm])
}

Write-Host "==> [3/5] Proje dosyalari rancher VM'e yukleniyor" -ForegroundColor Cyan
# Compress-Archive (PS 5.1) ters slash kullanir ve unzip hata verir; Windows'un yerlesik tar.exe'si kullanilir
$tgz = Join-Path $env:TEMP "infrastructure-builder.tgz"
if (Test-Path $tgz) { Remove-Item $tgz -Force }
& tar.exe -czf $tgz --exclude=.git --exclude=.vagrant --exclude=vault.yml -C $root .
if ($LASTEXITCODE -ne 0) { throw "tar.exe arsiv olusturamadi (exit $LASTEXITCODE)" }
Invoke-Vagrant @("upload", $tgz, "/tmp/infrastructure.tgz", "rancher")
# VM'deki vault korunur: Rancher bu sifrelerle kurulur, yenisi uretilirse giris yapilamaz
$unpack = "if [ -f ~/infrastructure/group_vars/all/vault.yml ]; then cp -p ~/infrastructure/group_vars/all/vault.yml ~/.infra-vault.yml; fi; " +
          "rm -rf ~/infrastructure && mkdir -p ~/infrastructure && tar xzf /tmp/infrastructure.tgz -C ~/infrastructure " +
          "&& find ~/infrastructure -type f \( -name '*.sh' -o -name '*.yml' -o -name '*.cfg' -o -name '*.ini' -o -name '*.j2' -o -name '*.example' \) -exec sed -i 's/\r$//' {} + " +
          "&& chmod +x ~/infrastructure/scripts/*.sh && rm -f /tmp/infrastructure.tgz " +
          "&& if [ -f ~/.infra-vault.yml ]; then cp -p ~/.infra-vault.yml ~/infrastructure/group_vars/all/vault.yml; fi"
Invoke-Vagrant @("ssh", "rancher", "-c", $unpack)

Write-Host "==> [4/5] Test ortami hazirlaniyor (SSH key, inventory, vault, ping)" -ForegroundColor Cyan
$setup = "bash ~/infrastructure/scripts/setup-local-test.sh --rancher-ip $($ips.rancher) --nfs-ip $($ips.nfs) --master-ips $($ips.master1) --worker-ips $($ips.worker1)"
Invoke-Vagrant @("ssh", "rancher", "-c", $setup)

Write-Host "==> [5/5] ansible-playbook site.yml" -ForegroundColor Cyan
$play = "cd ~/infrastructure && ansible-playbook site.yml"
if ($Tags) { $play += " --tags $Tags" }
Invoke-Vagrant @("ssh", "rancher", "-c", $play)

Write-Host ""
Write-Host "Kurulum tamamlandi. Rancher UI: https://$($ips.rancher)  (kullanici: admin)" -ForegroundColor Green
Write-Host "Admin sifresini gormek icin: vagrant ssh rancher -c 'grep admin_password ~/infrastructure/group_vars/all/vault.yml'"
Write-Host "Baglanmak icin: vagrant ssh rancher ; cd ~/infrastructure"
