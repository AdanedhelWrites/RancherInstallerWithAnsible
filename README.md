# InfrastructureBuilder

Rancher + RKE2 Kubernetes + NFS Provisioner altyapisini **sifirdan, tek komutla** kuran, tekrar calistirilabilir Ansible otomasyon projesidir.

- Kac cluster olursa olsun **yalnizca inventory** tanimlanir; `site.yml` cluster adi icermez.
- Her phase idempotent'tir: `site.yml` ikinci kez calistirildiginda hicbir seyi bozmaz.
- Mevcut altyapiya cluster eklemek iki komuttur (`add-cluster.sh` + `cluster-add.yml`).
- Lokal test (Hyper-V) host tarafinda tek PowerShell komutuyla uctan uca kosar.

Mimari kararlar ve gerekceleri: [docs/adr/](docs/adr/README.md). Tasarim: [docs/superpowers/specs/](docs/superpowers/specs/2026-11-05-full-automation-design.md).

---

## Ne Yapar?

Bos Ubuntu 22.04 / 24.04 sunuculari uzerinde:

| Bilesen | Aciklama |
|---------|----------|
| **Docker CE 29.10** | Rancher host + tum node'lara version-pinned kurulum (paket adi OS surumunden turetilir) |
| **Rancher v2.16.0** | Dedicated sunucuda Docker container; API uzerinden otomatik bootstrap, API token (suresi dolunca yenilenir) |
| **RKE2 Kubernetes** | Her cluster Rancher API ile Custom Cluster olarak olusturulur, node'lar otomatik kaydedilir |
| **Canal CNI** | NetworkPolicy destegi (ADR-0002); cluster bazinda `calico`/`cilium` secilebilir |
| **NFS Server** | Dedicated sunucuda, cluster basina sub-dizin, yalnizca o cluster'in node'larina acik (ADR-0003) |
| **NFS Provisioner** | Her cluster'da `nfs-subdir-external-provisioner` (Helm), `nfs-client` StorageClass (default) |
| **kubectl + Helm** | Her cluster'in ilk master'inda, surumler pinli |
| **UFW** | Rol bazli firewall kurallari (etcd, RKE2, ingress, NFS, Rancher) |

---

## Topoloji

```
  Rancher Sunucusu (BU MAKINE)                 NFS Server         Cluster: production      Cluster: staging
  ┌─────────────────────────────┐             ┌────────────┐      ┌──────────┬──────────┐  ┌──────────┬──────────┐
  │ Ansible (kontrol makinesi)  │   SSH       │ nfs-server │      │ masters  │ workers  │  │ masters  │ workers  │
  │ Docker -> Rancher container │ ──────────► │ /mnt/nfsdata/     │ etcd+cp  │ workload │  │ etcd+cp  │ workload │
  │ /opt/rancher/infra-api-token│             │   production/     │ kubectl  │ nfs-common  │ kubectl  │          │
  │ ansible_connection=local    │             │   staging/        │ helm     │          │  │ helm     │          │
  └─────────────────────────────┘             └────────────┘      └──────────┴──────────┘  └──────────┴──────────┘
```

Ansible, Rancher sunucusu uzerinden calistirilir (ADR-0001). Rancher kendisine `ansible_connection=local` ile baglanir, diger sunuculara `~/.ssh/cluster_key` ile SSH yapar.

---

## Onkosuller

| Sunucu | OS | CPU | RAM | Disk | Not |
|--------|----|-----|-----|------|-----|
| Rancher | Ubuntu 22.04/24.04 | 2 | 4 GB | 20 GB | passwordless sudo, internet erisimi |
| NFS | Ubuntu 22.04/24.04 | 2 | 4 GB | ihtiyaca gore | |
| Master | Ubuntu 22.04/24.04 | 4 | 8 GB | 50 GB | 1, 3 veya 5 adet (production: 3) |
| Worker | Ubuntu 22.04/24.04 | 2 | 4 GB | 50 GB | |

- Tum sunucular ayni ag'da; uzak sunuculara sudo yetkili bir kullaniciyla (varsayilan `ubuntu`) SSH erisimi.
- Rancher sifreleri en az 12 karakter.

---

## Proje Yapisi

```
InfrastructureBuilder/
├── ansible.cfg
├── inventory.ini                 # ORNEK; generate-inventory.sh ile uretilir
├── site.yml                      # Ana orchestrator (Phase 0-8), cluster adi icermez
├── cluster-add.yml               # Mevcut altyapiya cluster ekler (-e target_cluster=<ad>)
├── reset.yml                     # Test dongusu icin ortami sifirlar (-e confirm_reset=yes)
├── tasks/reset-guard.yml         # reset.yml guvenlik kontrolu
├── requirements.yml              # ansible.posix, community.general
├── group_vars/
│   ├── all/                      # Her host'a uygulanir (ADR-0007)
│   │   ├── main.yml              #   timezone, sysctl, cluster kesif ifadeleri
│   │   ├── docker.yml            #   docker_version
│   │   ├── kubernetes.yml        #   kubernetes_version, cni_plugin, etcd, helm/kubectl surumleri
│   │   ├── nfs.yml               #   nfs_path, nfs_allowed_cidr (generate-inventory.sh gunceller)
│   │   ├── rancher.yml           #   rancher_version, sifre referanslari, token dosyasi
│   │   ├── vault.yml             #   (gitignore) vault_* sifreler - ansible-vault ile olusturun
│   │   └── vault.yml.example
│   ├── cluster_production.yml    # cluster_production grubuna: cluster_name, cluster_nfs_subpath, override'lar
│   └── cluster_staging.yml
├── roles/
│   ├── preflight/                # Phase 0: OS, inventory tutarliligi, sifre kontrolu
│   ├── common/                   # Phase 1: swap, sysctl, chrony, /etc/hosts
│   ├── docker/                   # Phase 2
│   ├── firewall/                 # Phase 3: UFW
│   ├── rancher_server/           # Phase 4: container, CA, bootstrap, API token
│   ├── rancher_api/              # Yardimci: token dosyasini okur (rancher_cluster, node_registration kullanir)
│   ├── rancher_cluster/          # Phase 5a: her cluster icin API ile olusturma (loop)
│   ├── node_registration/        # Phase 5b: token'i API'den alir, system-agent kurar
│   ├── kubectl_setup/            # Phase 5c
│   ├── nfs_server/               # Phase 6: sub-dizinler inventory'den
│   ├── nfs_client/               # Phase 7
│   └── nfs_provisioner/          # Phase 8: Helm + test PVC
├── scripts/
│   ├── bootstrap-control-node.sh # Rancher host: Ansible (PPA), sshpass, SSH key
│   ├── generate-inventory.sh     # Interaktif veya IB_* env ile inventory + cluster group_vars
│   ├── distribute-ssh-keys.sh    # Inventory'deki hostlara ssh-copy-id
│   ├── add-cluster.sh            # Inventory'ye cluster ekler
│   ├── setup-local-test.sh       # Vagrant VM icinde test hazirligi
│   ├── prepare-host.ps1          # Windows host tek seferlik hazirlik (Vagrant, Hyper-V Administrators)
│   ├── local-test.ps1            # Host (Windows) tarafindan uctan uca lokal test
│   ├── lint.sh                   # syntax-check + ansible-lint + shellcheck (Docker ile)
│   └── lib/common.sh
├── tools/lint.Dockerfile
├── Vagrantfile                   # Hyper-V, 4 VM
└── docs/adr/                     # Mimari kararlar
```

---

## Kurulum (Gercek Sunucular)

Tum komutlar **Rancher sunucusunda** calistirilir.

### 1. Kontrol makinesini hazirla (tek seferlik)

```bash
sudo apt-get update && sudo apt-get install -y git
git clone <REPO_URL> InfrastructureBuilder && cd InfrastructureBuilder
./scripts/bootstrap-control-node.sh
```

Ansible'i resmi PPA'dan kurar, collection'lari dogrular, `~/.ssh/cluster_key` olusturur ve passwordless sudo'yu kontrol eder.

### 2. Inventory olustur

```bash
./scripts/generate-inventory.sh
```

Sorulan bilgiler: bu sunucunun IP'si, SSH kullanici/key, NFS IP/dizin/CIDR, cluster sayisi ve her cluster icin master/worker IP'leri. Uretilenler: `inventory.ini`, `group_vars/cluster_<ad>.yml`; `group_vars/all/nfs.yml` icinde `nfs_path`/`nfs_allowed_cidr` guncellenir.

Non-interaktif (CI/otomasyon):

```bash
IB_RANCHER_IP=10.0.0.10 IB_NFS_IP=10.0.0.15 \
IB_CLUSTERS="production=10.0.0.11,10.0.0.12,10.0.0.13/10.0.0.21,10.0.0.22;staging=10.0.0.31/10.0.0.41" \
./scripts/generate-inventory.sh
```

### 3. SSH key'i dagit

```bash
./scripts/distribute-ssh-keys.sh --password     # sifre bir kez sorulur (sshpass)
ansible all -m ping
```

Script, sifreyi gondermeden once sunucularin SSH parmak izlerini gosterip onay ister. Onaylananlar `~/.ssh/known_hosts`'a yazilir ve Ansible sonraki baglantilarda bunlari dogrular.

### 4. Sifreleri ayarla (Ansible Vault)

```bash
ansible-vault create group_vars/all/vault.yml
```

Icerik (ornek `group_vars/all/vault.yml.example`):

```yaml
vault_rancher_bootstrap_password: "<en az 12 karakter>"
vault_rancher_admin_password: "<en az 12 karakter>"
```

### 5. Kurulumu baslat

```bash
ansible-playbook site.yml --ask-vault-pass
```

| Phase | Islem | Hedef | Mod |
|-------|-------|-------|-----|
| 0 | Preflight (OS, inventory, sifre, RAM) | Tum sunucular | Paralel |
| 1 | OS hazirlik (swap, sysctl, chrony, /etc/hosts) | Tum sunucular | Paralel |
| 2 | Docker CE | Rancher + node'lar | Paralel |
| 3 | UFW firewall | Tum sunucular | Paralel |
| 4 | Rancher container + bootstrap + API token | Rancher | Tek |
| 5a | RKE2 Custom Cluster olusturma (tum cluster'lar) | Rancher | Loop |
| 5b | Master kaydi (etcd quorum icin seri), worker kaydi (paralel) | Node'lar | Seri / Paralel |
| 5c | kubectl + Helm | Her cluster'in ilk master'i | Tek |
| 6 | NFS server (tum cluster sub-dizinleri) | NFS | Tek |
| 7 | NFS client | Tum node'lar | Paralel |
| 8 | NFS provisioner + test PVC | Her cluster'in ilk master'i | Tek |

Sonunda her cluster icin ozet (node'lar, StorageClass) ve Rancher URL'si gosterilir.

---

## Cluster Ekleme (Mevcut Altyapiya)

```bash
./scripts/add-cluster.sh                       # veya: ./scripts/add-cluster.sh dev 10.0.0.51 10.0.0.61,10.0.0.62
./scripts/distribute-ssh-keys.sh --cluster dev --password
ansible-playbook cluster-add.yml -e target_cluster=dev --ask-vault-pass
```

`add-cluster.sh` yalnizca `inventory.ini` (cluster gruplari + `masters/workers:children`) ve `group_vars/cluster_dev.yml` dosyasina dokunur. `site.yml`, NFS listesi ve Rancher tarafi cluster'i inventory'den otomatik gorur (ADR-0005). `cluster-add.yml` Phase 1-3'u sadece yeni node'larda, 5a-8'i yeni cluster icin calistirir; NFS server'da yeni sub-dizin eklenir.

### Cluster bazinda override

`group_vars/cluster_<ad>.yml` icinde global degerler ezilebilir:

```yaml
cluster_name: "staging"
cluster_nfs_subpath: "staging"
kubernetes_version: "v1.35.10+rke2r1"   # sadece bu cluster
cni_plugin: "calico"
```

---

## Secici Calistirma

```bash
ansible-playbook site.yml --tags phase4                          # sadece Rancher
ansible-playbook site.yml --tags phase5                          # 5a+5b+5c tum cluster'lar
ansible-playbook site.yml --tags phase5,phase8 --limit cluster_staging,rancher
ansible-playbook site.yml --tags phase6,phase7,phase8            # NFS zinciri
ansible-playbook site.yml --limit cluster_production --tags phase1,phase3
```

Not: Phase 5b node kaydi, token'i ve Rancher CA'sini API'den kendisi alir; Phase 5a onceden calismis olmali (cluster Rancher'da tanimli). RKE2'nin ayaga kalkmasi Phase 5c'de beklenir, cunku Rancher init node'u ancak etcd + control-plane + worker rolleri kaydolduktan sonra baslatir. Phase 4 API token'ini `/opt/rancher/infra-api-token` dosyasina yazar; sonraki tum playbook'lar oradan okur. Rancher token omrunu 90 gunle sinirlar; suresi dolunca Phase 4 ve 5a token'i otomatik yeniler (ADR-0004).

---

## Sifirlama (Test Dongusu)

```bash
ansible-playbook reset.yml -e confirm_reset=yes -e reset_clusters=staging   # tek cluster; Rancher ve digerleri calisir
ansible-playbook reset.yml -e confirm_reset=yes                             # tum node'lar + Rancher container
ansible-playbook reset.yml -e confirm_reset=yes -e reset_rancher_data=true -e reset_nfs_data=true   # her sey
```

`reset.yml` `--limit` ile calismaz; kapsam yalnizca `reset_clusters` ile secilir.

---

## Konfigurasyon

| Ayar | Dosya | Degisken |
|------|-------|----------|
| Docker surumu | `group_vars/all/docker.yml` | `docker_version: "29.10.2"` |
| Kubernetes surumu | `group_vars/all/kubernetes.yml` | `kubernetes_version: "v1.36.6+rke2r2"` |
| CNI | `group_vars/all/kubernetes.yml` | `cni_plugin: canal` (canal, calico, cilium, flannel) |
| Helm surumu | `group_vars/all/kubernetes.yml` | `helm_version: "v3.22.2"` |
| Rancher surumu | `group_vars/all/rancher.yml` | `rancher_version: "v2.16.0"` |
| NFS dizin / CIDR | `group_vars/all/nfs.yml` | `nfs_path`, `nfs_allowed_cidr` |
| Firewall kapat | inventory veya `-e` | `firewall_enabled: false` |
| NFS mountd portu | `group_vars/all/nfs.yml` | `nfs_mountd_port: 20048` |
| NFS export kapsami | `group_vars/all/nfs.yml` | `nfs_export_scope: cluster_nodes` (varsayilan) veya `cidr` (tum subnet) |

> **Rancher surumu secerken:** Her minor'un son yamalari yalnizca ucretli Rancher Prime'da yayimlanir (ornek: 2.12.4+ Docker Hub'da yoktur). Surumun [Docker Hub](https://hub.docker.com/r/rancher/rancher/tags)'da oldugunu dogrulayin.

Guncel surumler: [Rancher releases](https://github.com/rancher/rancher/releases), [RKE2 releases](https://github.com/rancher/rke2/releases).

---

## Kurulum Sonrasi Dogrulama

Ilgili cluster'in ilk master'inda:

```bash
kubectl get nodes -o wide
kubectl get pods -A
kubectl get sc                      # nfs-client (default)
kubectl get pods -n kube-system -l app=nfs-subdir-external-provisioner
```

Phase 8 zaten bir test PVC olusturup `Bound` olmasini dogrular ve siler. Rancher UI: `https://<RANCHER_IP>` (admin / `vault_rancher_admin_password`).

---

## Lokal Test Ortami (Vagrant + Hyper-V)

Gercek sunucu yokken tum pipeline'i Windows uzerinde test etmek icin (ADR-0006).

**Gereksinimler:** Windows 10/11 Pro (Hyper-V), 32 GB RAM (en az 12 GB bos), [Vagrant 2.4+](https://developer.hashicorp.com/vagrant/install).

**Tek seferlik hazirlik** (Administrator PowerShell; Vagrant'i kurar, kullaniciyi Hyper-V Administrators / Hyper-V Yoneticileri grubuna ekler, sonra oturumu kapatip acin):

```powershell
.\scripts\prepare-host.ps1
```

Bundan sonra `local-test.ps1` admin olmayan normal bir oturumdan calisir. Bellek azsa `$env:INFRA_VM_PROFILE='small'` ile VM'ler dinamik bellekle ~8 GB baslar (ust sinir ~12 GB).

| VM | CPU | RAM | Rol |
|----|-----|-----|-----|
| rancher | 2 | 4 GB | Ansible + Rancher container |
| nfs | 1 | 2 GB | NFS server |
| master1 | 4 | 6 GB | RKE2 etcd + control plane |
| worker1 | 2 | 4 GB | RKE2 worker |

**Tek komut** (proje dizininde):

```powershell
.\scripts\local-test.ps1
```

Yaptiklari: `vagrant up` → VM IP'lerini okur (Hyper-V DHCP) → projeyi zip'leyip rancher VM'e yukler (commit edilmemis degisiklikler dahil) → `setup-local-test.sh` (SSH key, inventory, test vault, ping) → `ansible-playbook site.yml`. Ilk calistirma ~30-40 dk.

```powershell
.\scripts\local-test.ps1 -SkipUp -Tags phase8   # sadece bir phase'i tekrar kos
.\scripts\local-test.ps1 -Destroy                           # VM'leri sil
vagrant ssh rancher                                         # VM'e baglan; proje ~/infrastructure
```

Test sifreleri her VM icin rastgele uretilir ve yalnizca VM icindeki `group_vars/all/vault.yml` dosyasinda durur. Gormek icin: `vagrant ssh rancher -c 'grep admin_password ~/infrastructure/group_vars/all/vault.yml'`

**Sinirlamalar:** Hyper-V Default Switch subnet'i host yeniden basladiginda degisebilir; bu durumda `local-test.ps1`'i tekrar calistirin (inventory yeniden uretilir). Tek master + tek worker; Rancher UI self-signed sertifika uyarisi verir.

---

## Lint / CI

```bash
./scripts/lint.sh          # Docker ile: inventory grafigi, syntax-check, degisken turetme testi, ansible-lint, shellcheck
./scripts/lint.sh --local  # lokal ansible-lint + shellcheck varsa
```

GitHub Actions (`.github/workflows/lint.yml`) her push/PR'da ayni kontrolleri calistirir.

---

## Sorun Giderme

| Problem | Cozum |
|---------|-------|
| Phase 0 "rancher_public_ip tanimli olmali" | inventory'de `rancher1 ... rancher_public_ip=<IP>` satirini kontrol edin |
| Phase 0 "sifreleri tanimli degil" | `ansible-vault create group_vars/all/vault.yml` (varsayilan sifre yoktur) |
| `ansible ping` uzak sunucuda basarisiz | `./scripts/distribute-ssh-keys.sh`; `ssh -i ~/.ssh/cluster_key ubuntu@<IP>` ile test |
| SSH `Host key verification failed` | Sunucu kayitli degil: `./scripts/distribute-ssh-keys.sh`. Yeniden kurulduysa once `ssh-keygen -R <IP>` |
| Phase 4 "giris yapilamadi" | Vault sifreleri container'in ilk acilisindaki bootstrap sifresiyle uyusmali; `docker logs rancher` |
| Phase 5b "token dosyasi bulunamadi" | `ansible-playbook site.yml --tags phase4` |
| Node kaydi basarisiz / cluster Active olmuyor | Rancher UI > Cluster > Conditions; node'da `journalctl -u rancher-system-agent -f`; portlar 6443, 9345, 8472/udp |
| PVC Pending | `kubectl describe pvc`; NFS'te `exportfs -v`; node'da `showmount -e <NFS_IP>` |
| Phase 7 `showmount` zaman asimi | NFS'te 111, 2049 ve mountd 20048 (tcp+udp) acik olmali; `ss -lntup \| grep -E '111\|2049\|20048'` |
| Node kaydinda sertifika hatasi | Rancher CA'si Phase 4'te `/opt/rancher/infra-ca.pem`'e yazilir; `--tags phase4` ile yenileyin |
| Phase 5b "token'i yok veya suresi dolmus" | `ansible-playbook site.yml --tags phase5a --ask-vault-pass` token'i yeniler |
| Helm/kubectl bulunamadi | Yeni shell acin (`/etc/profile.d/rke2.sh`) veya `export KUBECONFIG=~/.kube/config` |
| Hyper-V `vagrant up` switch soruyor | `INFRA_HYPERV_SWITCH="<switch adi>"` env ile Vagrantfile'a verin |

Verbose: `ansible-playbook site.yml --ask-vault-pass -vvv`

---

## Teknik Kararlar

Ozet; tam gerekceler [docs/adr/](docs/adr/README.md) altinda.

- **Ansible Rancher sunucusundan calisir** (ADR-0001): ayni ag, ek VPN/tunel gerekmez.
- **Canal** (ADR-0002): Flannel NetworkPolicy'yi sessizce yok sayar.
- **Node bazli NFS export** (ADR-0003): cluster'lar birbirinin verisine erisemez. Mevcut cluster'a node eklenince `--tags phase6` calistirilir.
- **Bootstrap env + yenilenen token dosyasi** (ADR-0004): deterministik, tekrar calistirilabilir, sonradan cluster eklenebilir.
- **Inventory tabanli dinamik cluster'lar** (ADR-0005): `site.yml` cluster adi icermez.
- **Hyper-V lokal test** (ADR-0006): Windows'ta WSL2/Docker Desktop ile uyumlu.
- **`group_vars/all/`** (ADR-0007): her rol her host'ta ayni degiskenleri gorur.

### NFS Provisioner Davranisi

- PVC olusturuldugunda NFS'te `<namespace>-<pvcName>-<pvName>` dizini olusur.
- PVC silindiginde dizin `archived-` oneki ile saklanir (`archiveOnDelete: true`).
- NFS kapasite kontrolu yapmaz; PVC boyutu enforced degildir.

---

## Lisans

Internal kullanim icin hazirlanmistir.
