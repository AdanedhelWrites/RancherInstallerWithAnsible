# InfrastructureBuilder

Rancher + RKE2 Kubernetes + NFS Provisioner altyapisini **sifirdan, tek komutla** kuran Ansible otomasyon projesidir.

Manuel olarak 2-3 saat suren kurulum surecini ~20-30 dakikaya dusurur. Sunucu sayisi degisken olabilir; her kurulumda interaktif inventory olusturucu ile yeni envanter hazirlanir.

---

## Ne Yapar?

Bu proje, size verilen bos Ubuntu 24.04 sunuculari uzerinde asagidaki altyapiyi otomatik kurar:

| Bilesen | Aciklama |
|---------|----------|
| **Docker CE 27.1** | Tum master ve worker node'lara version-pinned Docker kurulumu |
| **Rancher v2.12.2** | Dedicated sunucuda Docker container olarak calisir, API uzerinden otomatik bootstrap edilir |
| **RKE2 Kubernetes** | Rancher API uzerinden Custom Cluster olusturulur, node'lar otomatik kaydedilir |
| **Canal CNI** | NetworkPolicy destegi olan CNI (Flannel yerine) |
| **NFS Server** | Dedicated sunucuda NFS export, CIDR tabanli erisim |
| **NFS Provisioner** | Helm ile `nfs-subdir-external-provisioner` kurulumu, `nfs-client` StorageClass (default) |
| **kubectl + Helm** | Master node uzerinde kubectl ve Helm 3 kurulumu, kubeconfig ayarlari |

---

## Script Nereden Calistirilir?

**Bu Ansible scripti Rancher sunucusu uzerinden calistirilir.**

Rancher sunucusu iki rolu birden ustlenir:
1. **Ansible kontrol makinesi** - Diger tum sunuculara SSH ile baglanir ve kurulumu yonetir
2. **Rancher host** - Docker container olarak Rancher calistirir

Rancher sunucusu kendisine `ansible_connection=local` ile baglanir (SSH kullanmaz). Diger tum sunuculara SSH ile erisir.

```
  Rancher Sunucusu (BU MAKINE)
  ┌─────────────────────────────┐
  │  Ansible (kontrol makinesi) │
  │  Docker                     │
  │  └─ Rancher Container       │
  │                             │
  │  ansible_connection=local   │
  └──────┬──────┬──────┬────────┘
         │ SSH  │ SSH  │ SSH
         ▼      ▼      ▼
       NFS   Masters  Workers
```

---

## Sunucu Topolojisi

```
┌──────────────────┐  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐
│ RANCHER SUNUCUSU │  │  NFS SERVER  │  │  MASTER(s)   │  │  WORKER(s)   │
│ (bu makine)      │  │  (dedicated) │  │              │  │              │
│                  │  │              │  │  Docker      │  │  Docker      │
│ Ansible          │  │  nfs-server  │  │  RKE2 Agent  │  │  RKE2 Agent  │
│ Docker           │  │  /mnt/nfsdata│  │  etcd        │  │  nfs-common  │
│ └─ Rancher       │  │              │  │  ctrl-plane  │  │  workloads   │
│    Container     │  │  Port 2049   │  │  kubectl     │  │              │
│                  │  │  Port 111    │  │  helm        │  │              │
│ Port 80/443      │  │              │  │  Port 6443   │  │              │
└──────────────────┘  └──────────────┘  └──────────────┘  └──────────────┘
   Cluster DISINDA        Depolama        Cluster ICINDE    Cluster ICINDE
   Ansible buradan                        (control plane)   (workload)
   calistirilir
```

- **Rancher sunucusu**: Ansible + Rancher UI/API. Kubernetes cluster'indan bagimsiz calisir.
- **NFS sunucusu**: Persistent volume verileri burada tutulur.
- **Master node'lar**: etcd + control plane. Sayisi degisken (1, 3 veya 5). Production icin 3 onerilir.
- **Worker node'lar**: Uygulama workload'lari burada calisir. Sayisi degisken.

---

## Onkosuller

### Rancher Sunucusu (Ansible calistirilacak makine)

- **OS**: Ubuntu 24.04 LTS (Noble)
- **Paketler**: Asagidaki kurulum adimlari otomatik kurar, ama oncesinde su yeterlidir:
  - `python3` ve `pip3` (Ansible icin)
  - `ansible` >= 2.14 (`pip3 install ansible`)
- **SSH key**: Diger sunuculara baglanmak icin SSH key olusturulmali ve kopyalanmali

### Diger Sunucular (NFS, Master, Worker)

- **OS**: Ubuntu 24.04 LTS (Noble)
- **Erisim**: Rancher sunucusundan SSH ile `ubuntu` kullanicisiyla erisebilme (sudo yetkili)
- **Ag**: Tum sunucular arasi ag erisimi acik olmali (ayni subnet onerilir)
- **Minimum donanim**:

| Sunucu | CPU | RAM | Disk |
|--------|-----|-----|------|
| Rancher | 2 | 4 GB | 20 GB |
| NFS | 2 | 4 GB | Ihtiyaca gore |
| Master | 4 | 8 GB | 50 GB |
| Worker | 2 | 4 GB | 50 GB |

---

## Proje Yapisi

```
InfrastructureBuilder/
├── ansible.cfg                     # Ansible konfigurasyonu
├── inventory.ini                   # Sunucu envanteri
├── site.yml                        # Ana orchestrator (8 Phase)
├── group_vars/
│   ├── all.yml                     # Genel degiskenler (Docker version, sysctl)
│   ├── rancher.yml                 # Rancher version, sifreler, URL
│   ├── nfs.yml                     # NFS path, CIDR, export secenekleri
│   ├── masters.yml                 # Kubernetes version, CNI, etcd ayarlari
│   └── workers.yml                 # Worker-specific ayarlar
├── roles/
│   ├── common/                     # Phase 1: OS hazirlik
│   ├── docker/                     # Phase 2: Docker kurulumu
│   ├── firewall/                   # Phase 3: UFW firewall kurallari
│   ├── rancher-server/             # Phase 4: Rancher bootstrap
│   ├── rancher-cluster/            # Phase 5a: Cluster olusturma (API)
│   ├── node-registration/          # Phase 5b: Node kayit
│   ├── kubectl-setup/              # Phase 5c: kubectl + Helm
│   ├── nfs-server/                 # Phase 6: NFS server kurulumu
│   ├── nfs-client/                 # Phase 7: NFS client kurulumu
│   └── nfs-provisioner/            # Phase 8: Helm ile NFS provisioner
├── templates/
│   └── cluster-config.yml.j2       # RKE2 cluster referans template
└── scripts/
    └── generate-inventory.sh       # Interaktif inventory olusturucu
```

---

## Kurulum Adimlari

### 0. Rancher Sunucusuna Ansible Kur (tek seferlik)

Rancher sunucusuna SSH ile baglanin ve Ansible'i kurun:

```bash
sudo apt update
sudo apt install -y python3 python3-pip git
pip3 install ansible

# Projeyi klonlayin veya kopyalayin
cd /opt
git clone <REPO_URL> InfrastructureBuilder
cd InfrastructureBuilder
```

### 1. SSH Key Olustur ve Dagit

Rancher sunucusundan diger sunuculara erisim icin SSH key olusturun:

```bash
# Key olustur
ssh-keygen -t rsa -b 4096 -f ~/.ssh/cluster_key -N ''

# Her sunucuya kopyala
ssh-copy-id -i ~/.ssh/cluster_key ubuntu@<NFS_IP>
ssh-copy-id -i ~/.ssh/cluster_key ubuntu@<MASTER1_IP>
ssh-copy-id -i ~/.ssh/cluster_key ubuntu@<MASTER2_IP>
ssh-copy-id -i ~/.ssh/cluster_key ubuntu@<WORKER1_IP>
# ... diger sunucular
```

### 2. Inventory Olustur

Interaktif script sunucu bilgilerini sorar ve `inventory.ini` + `group_vars/` dosyalarini olusturur:

```bash
chmod +x scripts/generate-inventory.sh
./scripts/generate-inventory.sh
```

Script sirasiyla soracak:
- Bu sunucunun (Rancher) ag IP adresi
- SSH kullanici adi ve key dosyasi (uzak sunucular icin)
- NFS sunucu IP adresi ve export dizini
- Master node sayisi ve IP adresleri
- Worker node sayisi ve IP adresleri

### 3. Baglanti Testi

Ansible'in tum sunuculara ulasabildigini dogrulayin:

```bash
ansible -i inventory.ini all -m ping
```

Beklenen cikti:
```
rancher1 | SUCCESS => { "ping": "pong" }
nfs1     | SUCCESS => { "ping": "pong" }
master1  | SUCCESS => { "ping": "pong" }
worker1  | SUCCESS => { "ping": "pong" }
```

### 4. Sifreleri Ayarla (Ansible Vault)

Rancher bootstrap ve admin sifrelerini guvenli sekilde saklamak icin:

```bash
ansible-vault create group_vars/vault.yml
```

Acilan editorde su degiskenleri girin:

```yaml
vault_rancher_bootstrap_password: "GucluBootstrapSifre123!"
vault_rancher_admin_password: "GucluAdminSifre456!"
```

Kaydedin ve kapatin. Bu sifreler sifrelenmis olarak saklanir.

### 5. Kurulumu Baslat

Tek komutla tum altyapiyi kurun:

```bash
ansible-playbook -i inventory.ini site.yml --ask-vault-pass
```

Vault sifrenizi girdikten sonra 8 phase sirasiyla calisir:

| Phase | Islem | Hedef | Mod |
|-------|-------|-------|-----|
| 1 | OS Hazirlik (swap off, sysctl, NTP) | Tum sunucular | Paralel |
| 2 | Docker CE 27.1 Kurulumu | Rancher + Master + Worker | Paralel |
| 3 | Firewall (UFW) Konfigurasyonu | Tum sunucular | Paralel |
| 4 | Rancher Server + API Bootstrap | Rancher sunucusu (local) | Tek |
| 5a | RKE2 Custom Cluster Olusturma | Master1 uzerinden API | Tek |
| 5b | Master Node Kaydi | Master node'lar | Seri |
| 5b | Worker Node Kaydi | Worker node'lar | Paralel |
| 5c | kubectl + Helm Kurulumu | Master1 | Tek |
| 6 | NFS Server Kurulumu | NFS sunucusu | Tek |
| 7 | NFS Client Kurulumu | Master + Worker | Paralel |
| 8 | NFS Provisioner (Helm) | Master1 | Tek |

Kurulum tamamlandiginda ekranda ozet bilgiler gosterilir.

---

## Secici Calistirma (Tag'ler)

Tum kurulumu calistirmak yerine belirli phase'leri secebilirsiniz:

```bash
# Sadece OS hazirlik
ansible-playbook -i inventory.ini site.yml --tags phase1

# Sadece Docker kurulumu
ansible-playbook -i inventory.ini site.yml --tags phase2

# Sadece Rancher kurulumu
ansible-playbook -i inventory.ini site.yml --tags phase4

# Sadece Kubernetes cluster (olusturma + node kayit + kubectl)
ansible-playbook -i inventory.ini site.yml --tags phase5

# Sadece NFS (server + client + provisioner)
ansible-playbook -i inventory.ini site.yml --tags "phase6,phase7,phase8"

# Sadece NFS provisioner (cluster zaten hazirsa)
ansible-playbook -i inventory.ini site.yml --tags phase8
```

Belirli sunucularda calistirmak icin `--limit` kullanin:

```bash
# Sadece master node'larda calistir
ansible-playbook -i inventory.ini site.yml --limit masters

# Sadece NFS sunucusunda calistir
ansible-playbook -i inventory.ini site.yml --limit nfs --tags phase6
```

---

## Konfigurasyonda Degisiklik

### Docker Versiyonunu Degistirme

`group_vars/all.yml` icinde:

```yaml
docker_version: "5:27.1.0-1~ubuntu.24.04~noble"
```

### Kubernetes Versiyonunu Degistirme

`group_vars/masters.yml` icinde:

```yaml
kubernetes_version: "v1.30.5+rke2r1"
```

### Rancher Versiyonunu Degistirme

`group_vars/rancher.yml` icinde:

```yaml
rancher_version: "v2.12.2"
```

Guncel surumler icin: https://github.com/rancher/rancher/releases

### NFS Ayarlarini Degistirme

`group_vars/nfs.yml` icinde:

```yaml
nfs_path: "/mnt/nfsdata"
nfs_allowed_cidr: "10.0.0.0/24"
```

### CNI Degistirme

`group_vars/masters.yml` icinde:

```yaml
cni_plugin: "canal"    # Secenekler: canal, calico, cilium, flannel
```

> **Not:** Flannel NetworkPolicy desteklemez. Production ortamlar icin Canal veya Calico onerilir.

---

## Kurulum Sonrasi Dogrulama

Kurulum tamamlandiktan sonra master1 sunucusuna SSH ile baglanip su komutlari calistirin:

```bash
# Node'larin durumunu kontrol et
kubectl get nodes -o wide

# Tum pod'lari kontrol et
kubectl get pods -A

# StorageClass kontrol et (nfs-client default olmali)
kubectl get sc

# NFS provisioner pod'unu kontrol et
kubectl get pods -n kube-system -l app=nfs-subdir-external-provisioner

# Test PVC olustur
kubectl apply -f - <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: test-claim
spec:
  storageClassName: nfs-client
  accessModes:
    - ReadWriteMany
  resources:
    requests:
      storage: 1Mi
EOF

# PVC durumunu kontrol et (Bound olmali)
kubectl get pvc test-claim

# Temizle
kubectl delete pvc test-claim
```

Rancher web arayuzune erismek icin tarayicidan:

```
https://<RANCHER_IP>
```

---

## Sorun Giderme

| Problem | Cozum |
|---------|-------|
| `ansible ping` Rancher icin basarisiz | `ansible_connection=local` inventory'de tanimli mi kontrol edin |
| Uzak sunuculara SSH baglanti hatasi | `ssh -i ~/.ssh/cluster_key ubuntu@<IP>` ile manuel test edin |
| Rancher baslamiyor | `docker logs rancher` ile loglari kontrol edin |
| Node kaydi basarisiz | Firewall portlarini kontrol edin (6443, 9345, 8472) |
| PVC Pending kaliyor | `kubectl describe pvc <isim>` ile hataya bakin, StorageClass adini dogrulayin |
| NFS mount hatasi | NFS sunucusunda `exportfs -v` ve `systemctl status nfs-kernel-server` kontrol edin |
| Cluster Active olmuyor | Rancher UI > Cluster > Conditions sekmesini kontrol edin, en az 1 master + 1 worker gerekli |
| Helm komutu bulunamadi | `export PATH=$PATH:/var/lib/rancher/rke2/bin` ve `export KUBECONFIG=$HOME/.kube/config` calistirin |

### Loglari Inceleme

```bash
# Ansible'i verbose modda calistirin
ansible-playbook -i inventory.ini site.yml --ask-vault-pass -vvv

# Belirli bir sunucuda debug
ansible-playbook -i inventory.ini site.yml --limit master1 --tags phase5 -vvv
```

---

## Hizli Baslangic (Ozet)

Rancher sunucusunda sirasiyla:

```bash
# 1. Ansible kur
sudo apt update && sudo apt install -y python3 python3-pip
pip3 install ansible

# 2. Projeye gec
cd /opt/InfrastructureBuilder

# 3. SSH key olustur + dagit
ssh-keygen -t rsa -b 4096 -f ~/.ssh/cluster_key -N ''
ssh-copy-id -i ~/.ssh/cluster_key ubuntu@<HER_SUNUCU_IP>

# 4. Inventory olustur (interaktif)
./scripts/generate-inventory.sh

# 5. Baglanti testi
ansible -i inventory.ini all -m ping

# 6. Vault olustur
ansible-vault create group_vars/vault.yml

# 7. Kurulumu baslat
ansible-playbook -i inventory.ini site.yml --ask-vault-pass
```

---

## Local Test Ortami (Vagrant + VirtualBox)

Gercek sunuculariniz yoksa, tum pipeline'i local bilgisayarinizda test edebilirsiniz. Vagrant + VirtualBox ile 4 adet Ubuntu 24.04 VM olusturulur.

### Gereksinimler

- **Windows 10/11** (Home dahil tum surumler)
- **32 GB RAM** (16 GB VM'lere, 16 GB Windows'a ayrilir)
- **VirtualBox 7.2+**: https://www.virtualbox.org/wiki/Downloads
- **Vagrant 2.4+**: https://developer.hashicorp.com/vagrant/install

> **Not:** Hyper-V (WSL2/Docker Desktop) aktifse VirtualBox yine calisir ama biraz yavas olur. Sorun cikarsa: `bcdedit /set hypervisorlaunchtype off` ile Hyper-V'yi gecici kapatin.

### VM Topolojisi

| VM | IP | CPU | RAM | Rol |
|----|-----|-----|-----|-----|
| rancher | 192.168.56.10 | 2 | 4 GB | Ansible + Rancher container |
| nfs | 192.168.56.11 | 1 | 2 GB | NFS server |
| master1 | 192.168.56.21 | 4 | 6 GB | RKE2 etcd + control plane |
| worker1 | 192.168.56.31 | 2 | 4 GB | RKE2 worker |
| **Toplam** | | **9** | **16 GB** | |

### Adim Adim Test

**Adim 1:** VM'leri olusturun (PowerShell'i Admin olarak acin):

```powershell
cd C:\path\to\InfrastructureBuilder
vagrant up
```

Ilk seferde ~10-15 dakika surer (Ubuntu image indirilir). Tamamlandiginda 4 VM hazir olur.

**Adim 2:** Rancher VM'e baglanin:

```powershell
vagrant ssh rancher
```

**Adim 3:** Test ortamini hazirlayin (SSH key dagitimi + inventory + vault):

```bash
bash ~/infrastructure/scripts/setup-local-test.sh
```

Bu script otomatik olarak:
- SSH key'leri diger 3 VM'e dagitir
- Test inventory dosyasini Vagrant IP'leri ile olusturur
- group_vars dosyalarini test ortamina gore gunceller
- Ansible vault'u test sifreleri ile olusturur
- `ansible all -m ping` ile baglanti testini calistirir

**Adim 4:** Tum kurulumu baslatin:

```bash
cd ~/infrastructure
ansible-playbook -i inventory.ini site.yml
```

**Adim 5:** Rancher UI'a Windows tarayicinizdan erisin:

```
https://192.168.56.10
```

### Test Ortamini Yonetme

```powershell
# VM'leri durdur (veri korunur)
vagrant halt

# VM'leri tekrar baslat
vagrant up

# Sifirdan basla (her seyi sil ve yeniden olustur)
vagrant destroy -f
vagrant up

# Belirli bir VM'i yeniden olustur
vagrant destroy master1 -f
vagrant up master1

# VM durumlarini gor
vagrant status
```

### Sinirlamalar

- **Tek master + tek worker**: Production'da 3 master onerilir ama test icin 1+1 yeterli
- **Performans**: VirtualBox VM'leri bare-metal'a gore yavas (ozellikle Hyper-V aktifse)
- **Disk I/O**: etcd ve Docker image pull islemleri SSD'de bile yavas olabilir
- **Rancher UI**: Self-signed certificate uyarisi alirsiniz - "Advanced > Proceed" ile gecin

---

## Teknik Kararlar

### Neden Rancher Sunucusu Uzerinden Calistiriliyor?

Rancher sunucusu ilk verilen sunucudur ve tum diger sunucularla ayni ag'dadır. Dis bir makineden (PC) calistirmak SSH tunelleme veya VPN gerektirir. Rancher sunucusu zaten cluster disinda yasadigi icin Ansible kontrol makinesi olarak kullanmak dogal bir secimdir.

### Neden Canal (Flannel degil)?

| Kriter | Flannel | Canal |
|--------|---------|-------|
| NetworkPolicy destegi | Yok | Var (Calico) |
| Namespace izolasyonu | Yapilamaz | Yapilabilir |
| CIS Benchmark uyumu | Basarisiz | Basarili |
| RKE2 default | Hayir | Evet |

Flannel'de `NetworkPolicy` kaynaklari API server tarafindan kabul edilir ancak **sessizce goz ardi edilir**. Bu yanlis guvenlik hissi yaratir.

### Neden CIDR Notation (/etc/exports)?

PDF'te her IP tek tek yaziliyor. Bu projede CIDR notation (`10.0.0.0/24`) kullanilir. Avantaji: yeni node eklendiginde `/etc/exports` dosyasinin guncellenmesine gerek kalmaz.

### Neden CATTLE_BOOTSTRAP_PASSWORD?

Rancher bootstrap sifresini loglardan parse etmek yerine, container baslatilirken environment variable olarak veriyoruz. Bu, otomasyonu deterministic yapar.

### NFS Provisioner Davranisi

- PVC olusturuldiginda NFS uzerinde `<namespace>-<pvcName>-<pvName>` dizini olusur
- PVC silindiginde dizin `archived-` oneki ile yeniden adlandirilir (veri kaybi onlenir)
- `archiveOnDelete: true` varsayilan ayardir
- NFS kapasite kontrolu yapmaz; PVC'de belirtilen boyut enforced degildir

---

## Lisans

Internal kullanim icin hazirlanmistir.
# rancherdownloadwithrancher
