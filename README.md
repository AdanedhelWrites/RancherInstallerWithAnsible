# InfrastructureBuilder

Bos Ubuntu sunuculardan **tek komutla** Rancher + Kubernetes (RKE2) + kalici disk (NFS) altyapisi kurar. Sonradan worker, master veya yeni cluster eklemek de tek komuttur.

![Ansible, Rancher sunucusundan calisir: Rancher'da cluster'i olusturur, master ve worker'lari SSH ile kurar; node'lar Rancher'a kaydolur ve NFS disklerini kullanir](docs/diagrams/infrastructure.svg)

| Ozellik | Ne saglar |
|---|---|
| **Istediginiz kadar node** | 1, 3 veya 5 master; worker ve cluster sayisi serbest. Yalnizca IP'leri yazarsiniz |
| **Anlasilir hatalar** | Eksik port, SSH, sudo veya internet izni; kaynak, hedef ve cozum komutuyla gosterilir |
| **Tekrar calistirilabilir** | Ayni komut ikinci kez calisinca kurulu olani bozmaz, eksigi tamamlar |
| **Guvenli varsayilanlar** | TLS dogrulanir, varsayilan sifre yoktur, NFS yalnizca ilgili cluster'a aciktir |

**Icindekiler:** [Hizli baslangic](#hizli-baslangic) · [Sunucular ve donanim](#sunucular-ve-donanim) · [Node ekleme](#node-ekleme) · [Cluster ekleme](#cluster-ekleme) · [Erisim kontrolleri](#erisim-kontrolleri) · [Ayarlar](#ayarlar) · [Isletim](#isletim) · [Lokal test](#lokal-test-hyper-v) · [Sorun giderme](#sorun-giderme) · [Proje yapisi](#proje-yapisi)

---

## Hizli baslangic

Proje yalnizca **Rancher sunucusuna** konur ve butun komutlar orada calisir. Diger sunuculara oradan SSH ile baglanilir; onlara dosya kopyalamaniz gerekmez.

**Baslamadan once elinizde olsun:**

- Butun sunucularin IP'leri
- Hepsinde ayni olan, **sifresiz sudo** yetkili bir kullanici (ornek: `ubuntu`) ve SSH sifresi
- Rancher sunucusundan digerlerine 22/tcp izni (diger portlar: [Erisim kontrolleri](#erisim-kontrolleri))

**1. Projeyi alin, Ansible'i kurun**

```bash
sudo apt-get update && sudo apt-get install -y git
git clone <REPO_URL> InfrastructureBuilder && cd InfrastructureBuilder
./scripts/bootstrap-control-node.sh
```

Script'i `root` ile degil, sudo yetkili kullaniciyla calistirin. Sunuculara baglanmak icin gereken SSH key'i de bu adim uretir (`~/.ssh/cluster_key`); kimseden key istemeniz gerekmez.

**2. Sunucularinizi tanimlayin**

```bash
./scripts/generate-inventory.sh
```

Sorular tek tek gelir. Koseli parantez icindeki deger varsayilandir, kabul etmek icin **Enter'a basin**:

```text
Bu sunucunun ag IP adresi [10.0.0.10]:              Enter
SSH kullanici adi [ubuntu]:                         Enter (farkliysa yazin)
SSH private key dosyasi [~/.ssh/cluster_key]:       Enter (1. adimda uretildi)
NFS sunucu IP adresi:                               10.0.0.15
NFS export dizini [/mnt/nfsdata]:                   Enter
NFS izin verilen CIDR [10.0.0.0/24]:                kendi aginiz
Kac adet cluster olusturulacak? [1]:                Enter
  Cluster adi [production]:                         Enter
  production: Kac adet master node? [1]:            3
    Master 1 IP adresi:                             10.0.0.11
    ...
  production: Kac adet worker node? [1]:            2
    Worker 1 IP adresi:                             10.0.0.21
    ...
```

**3. SSH key'i dagitin**

```bash
./scripts/distribute-ssh-keys.sh --password
```

Once sunucularin parmak izlerini gosterir; dogruysa `evet` yazin. Sonra SSH sifresini bir kez sorar ve key'i butun sunuculara kopyalar. Sunucularin sifreleri farkliysa `--password` yazmadan calistirin, her biri icin ayri sorar.

<details>
<summary>Sunuculara sifreyle girilemiyorsa (bulut sunucularinda sik gorulur)</summary>

Rancher sunucusunda acik key'i yazdirin:

```bash
cat ~/.ssh/cluster_key.pub
```

Cikan satiri her sunucuda ilgili kullanicinin `~/.ssh/authorized_keys` dosyasina ekletin. Bu satir gizli degildir; `.pub` uzantisi olmayan dosyayi ise kimseyle paylasmayin. Sonra sifresiz calistirin:

```bash
./scripts/distribute-ssh-keys.sh
```

</details>

**4. Rancher sifrelerini belirleyin** (en az 12 karakter)

```bash
ansible-vault create group_vars/all/vault.yml
```

```yaml
vault_rancher_bootstrap_password: "<sifre>"
vault_rancher_admin_password: "<sifre>"
```

**5. Kurun**

```bash
ansible-playbook site.yml --ask-vault-pass
```

Bittiginde Rancher adresi ve node'larin durumu ekrana yazilir. 4 sunuculu test ortaminda kurulum yaklasik 8 dakika surer; sure sunucu sayisina ve internet hizina baglidir.

<details>
<summary>Soru sormadan inventory uretmek (otomasyon icin)</summary>

`<ad>=<master'lar>/<worker'lar>`, cluster'lar `;` ile ayrilir:

```bash
IB_RANCHER_IP=10.0.0.10 IB_NFS_IP=10.0.0.15 \
IB_CLUSTERS="production=10.0.0.11,10.0.0.12,10.0.0.13/10.0.0.21,10.0.0.22;staging=10.0.0.31/10.0.0.41" \
./scripts/generate-inventory.sh
```

</details>

---

## Sunucular ve donanim

Proje **sunuculari olusturmaz**, sizin verdiginiz sunuculari kurar. CPU, RAM ve diski sunucuyu acarken siz belirlersiniz; kurulum sunucuda ne varsa onu kullanir.

| Sunucu | Adet | CPU | RAM | Disk |
|--------|------|-----|-----|------|
| Rancher | 1 | 2 | 4 GB | 20 GB |
| NFS | 1 | 2 | 4 GB | ihtiyaca gore |
| Master | 1, 3 veya 5 | 4 | 8 GB | 50 GB |
| Worker | en az 1 | 2 | 4 GB | 50 GB |

Bunlar onerilen degerlerdir. RAM alt sinirin altindaysa Phase 0 uyarir ama durmaz; sinirlar `preflight_min_memory_mb` ile degisir. CPU ve disk denetlenmez.

**Gerekenler**

- Ubuntu 22.04 veya 24.04 (testler 22.04 uzerinde yapildi).
- **Sabit IP.** IP'si degisen node cluster'dan kopar.
- Sifresiz sudo yetkili bir kullaniciyla SSH erisimi ve internet cikisi.

**Neden tek sayida master?** etcd cogunlukla karar verir: 3 master 1 kaybi, 5 master 2 kaybi kaldirir. 2 master'da biri giderse cluster durur; bu, 1 master'dan daha dayanikli degildir.

---

## Node ekleme

Calisan cluster'a worker veya master:

```bash
./scripts/add-node.sh production worker 10.0.0.23              # birden fazlasi virgulle ayrilir
./scripts/add-node.sh production master 10.0.0.12,10.0.0.13    # 1 master'dan 3'e
```

```bash
./scripts/distribute-ssh-keys.sh --cluster production --password
ansible-playbook cluster-add.yml -e target_cluster=production --ask-vault-pass
```

Kayitli node'lar yeniden kaydedilmez, NFS izni yeni node icin otomatik acilir. Komut, yeni node `Ready` olmadan basarili bitmez.

---

## Cluster ekleme

```bash
./scripts/add-cluster.sh dev 10.0.0.51 10.0.0.61,10.0.0.62     # <ad> <master'lar> <worker'lar>
./scripts/distribute-ssh-keys.sh --cluster dev --password
ansible-playbook cluster-add.yml -e target_cluster=dev --ask-vault-pass
```

Yeni cluster ayni Rancher ve NFS sunucusunu kullanir, diger cluster'lara dokunulmaz. Surum veya ag eklentisi cluster bazinda degisebilir (`group_vars/cluster_dev.yml`):

```yaml
cluster_name: "dev"
cluster_nfs_subpath: "dev"
kubernetes_version: "v1.35.10+rke2r1"
```

---

## Erisim kontrolleri

Eksik izinler, node'lar kaydedilmeden once tek listede gosterilir:

```text
1) production-worker1 (10.0.0.21) -> rancher1 (10.0.0.10), TCP 443: ERISIM YOK (zaman asimi, trafik engelleniyor)
    Neden:   Node, Rancher'a bu porttan kaydolur ve surekli bagli kalir
    Cozum:   production-worker1 (10.0.0.21) kaynagindan Rancher sunucusuna (10.0.0.10) TCP 443 erisimini acin.
```

Ag ekibinden isteyeceginiz izinler:

| Kaynak | Hedef | Port |
|--------|-------|------|
| Rancher sunucusu | Tum sunucular | 22/tcp |
| Rancher sunucusu ve node'lar | Internet | 443/tcp, DNS |
| Tum node'lar | Rancher | 443/tcp |
| Tum node'lar | Master'lar | 9345, 6443/tcp |
| Master'lar | Master'lar | 2379, 2380/tcp |
| Tum node'lar | Tum node'lar | 10250/tcp, 8472/udp |
| Tum node'lar | NFS | 2049, 111, 20048/tcp |

Sunuculardaki UFW kurallarini kurulum acar; aradaki ag guvenlik duvari veya security group sizin sorumlulugunuzdadir. SSH key, sifresiz sudo ve node'lar arasi pod agi da denetlenir.

Kurulu ortamda yalnizca erisimi denetlemek icin (hicbir seyi degistirmez):

```bash
ansible-playbook site.yml --tags access --ask-vault-pass
```

Internet yerine ic ayna kullaniyorsaniz `group_vars/all/main.yml` icine `access_internet_docker_hosts: []` ve `access_internet_first_master: []` yazin.

---

## Kurulumun adimlari

| Phase | Ne yapar | Nerede |
|-------|----------|--------|
| 0 | SSH, sudo, internet, OS, inventory ve sifre kontrolu | Tum sunucular |
| 1 | Swap, kernel ayarlari, saat, `/etc/hosts` | Tum sunucular |
| 2 | Docker | Rancher + node'lar |
| 3 | UFW firewall | Tum sunucular |
| 4 | Rancher container'i, sifre, API token | Rancher |
| 5 | Node'larin Rancher, NFS ve birbirine erisimi | Node'lar |
| 5a | Cluster'lari Rancher API ile olusturma | Rancher |
| 5b | Node kaydi (master'lar sirayla, worker'lar birlikte) | Node'lar |
| 5c | Tum node'larin `Ready` olmasi, kubectl ve Helm | Ilk master |
| 5d | Node'lar arasi pod agi kontrolu | Node'lar |
| 6 | NFS sunucusu, cluster basina ayri dizin | NFS |
| 7 | NFS istemcisi | Node'lar |
| 8 | `nfs-client` StorageClass ve test diski | Ilk master |

Tek bir bolumu calistirmak icin:

```bash
ansible-playbook site.yml --tags phase4 --ask-vault-pass                 # yalnizca Rancher
ansible-playbook site.yml --tags phase6,phase7,phase8 --ask-vault-pass   # NFS zinciri
```

---

## Ayarlar

| Ayar | Degisken | Dosya (`group_vars/all/`) |
|------|----------|---------------------------|
| Rancher surumu | `rancher_version: "v2.16.0"` | `rancher.yml` |
| Kubernetes surumu | `kubernetes_version: "v1.36.6+rke2r2"` | `kubernetes.yml` |
| Ag eklentisi | `cni_plugin: "canal"` | `kubernetes.yml` |
| Helm surumu | `helm_version: "v3.22.2"` | `kubernetes.yml` |
| Docker surumu | `docker_version: "29.10.2"` | `docker.yml` |
| NFS dizini | `nfs_path` | `nfs.yml` |
| NFS kapsami | `nfs_export_scope`: `cluster_nodes` veya `cidr` | `nfs.yml` |
| RAM uyari sinirlari | `preflight_min_memory_mb` | `main.yml` |
| UFW'yi kapatma | `firewall_enabled: false` | inventory veya `-e` |

> **Rancher surumu secerken:** her ana surumun son yamalari yalnizca ucretli Rancher Prime'da yayimlanir. Surumun [Docker Hub](https://hub.docker.com/r/rancher/rancher/tags)'da oldugunu dogrulayin.

---

## Isletim

**Durumu gormek** (ilk master'da):

```bash
kubectl get nodes -o wide
kubectl get sc                      # nfs-client (default)
```

Rancher arayuzu: `https://<RANCHER_IP>`, kullanici `admin`. Sertifika kendinden imzali oldugu icin tarayici uyari verir.

**Kalici diskler:** PVC olusturulunca NFS'te `<namespace>-<pvc>-<pv>` dizini acilir. PVC silinince dizin `archived-` on ekiyle saklanir. NFS boyut siniri uygulamaz.

**Sifirlama** (geri alinamaz):

```bash
ansible-playbook reset.yml -e confirm_reset=yes -e reset_clusters=staging   # tek cluster
ansible-playbook reset.yml -e confirm_reset=yes                             # tum node'lar + Rancher container'i
```

Rancher ve NFS verisi yalnizca `-e reset_rancher_data=true -e reset_nfs_data=true` eklenirse silinir. Kapsam `reset_clusters` ile secilir, `--limit` kabul edilmez.

---

## Lokal test (Hyper-V)

Gercek sunucu olmadan Windows 10/11 Pro uzerinde 4 VM ile denemek icin. En az 12 GB bos RAM gerekir.

Bir kez, Administrator PowerShell'de (Vagrant'i kurar, Hyper-V yetkisi verir; sonra oturumu kapatip acin):

```powershell
.\scripts\prepare-host.ps1
```

Kurulum ve silme:

```powershell
$env:INFRA_VM_PROFILE='small'; .\scripts\local-test.ps1
```

```powershell
.\scripts\local-test.ps1 -Destroy
```

| VM | CPU | RAM (varsayilan) | RAM (`small`, ust sinir) |
|----|-----|------------------|--------------------------|
| rancher | 2 | 4 GB | 3,25 GB |
| nfs | 1 | 2 GB | 0,75 GB |
| master1 | 4 | 6 GB | 3 GB |
| worker1 | 2 | 4 GB | 1,75 GB |

VM'lerin CPU ve RAM degerleri `Vagrantfile` icindeki `NODES` listesinden degisir. Node eklemeyi denemek icin hazir bekleyen `worker2`, `master2` ve `master3` adiyla acilir: `vagrant up worker2 --provider hyperv`.

- **Yeniden baslatmayin:** Hyper-V IP'leri degistirir ve test cluster'i calismaz. Boyle olursa silip yeniden kurun.
- **Admin sifresi** her kurulumda rastgele uretilir: `vagrant ssh rancher -c "grep admin_password ~/infrastructure/group_vars/all/vault.yml"`

---

## Sorun giderme

| Belirti | Yapilacak |
|---------|-----------|
| `ERISIM SORUNU BULUNDU` | Listedeki cozumleri uygulayip ayni komutu tekrar calistirin |
| `NODE CLUSTER'A KATILAMADI` | Mesajdaki servis durumuna ve hataya bakin; ayrinti icin verilen `journalctl` komutu |
| Phase 0 "sifreleri tanimli degil" | `ansible-vault create group_vars/all/vault.yml` |
| Phase 4 "giris yapilamadi" | Vault'taki sifre, Rancher'in ilk kuruldugu sifreyle ayni olmali; `docker logs rancher` |
| "token'i yok veya suresi dolmus" | `ansible-playbook site.yml --tags phase5a --ask-vault-pass` |
| Node'da sertifika hatasi | `ansible-playbook site.yml --tags phase4 --ask-vault-pass` |
| PVC `Pending` | `kubectl describe pvc <ad>`; NFS sunucusunda `sudo exportfs -v` |
| Master `Ready` ama yonetim pod'lari `UnexpectedAdmissionError` | RAM yetersiz; artirip `sudo systemctl restart rke2-server` |
| `kubectl` bulunamadi | Oturumu kapatip acin (`/etc/profile.d/rke2.sh`) |

---

## Proje yapisi

```text
site.yml                 Sifirdan kurulum (Phase 0-8)
cluster-add.yml          Cluster ekler veya var olana node ekler
reset.yml                Ortami sifirlar
inventory.ini            Sunucu listesi (ornek; generate-inventory.sh uretir)
group_vars/all/          Ortak ayarlar ve sifreler (vault.yml git'e girmez)
group_vars/cluster_*.yml Cluster'a ozel ayarlar
roles/                   Her phase icin bir rol
library/net_check.py     Port erisimini deneyen Ansible modulu
scripts/                 Inventory, SSH key, node/cluster ekleme, lokal test, lint
docs/adr/                Mimari kararlar ve gerekceleri
docs/diagrams/           Bu sayfadaki grafik
```

**Neden boyle?** Kararlar ve gerekceleri [docs/adr/](docs/adr/README.md) altindadir: Ansible'in Rancher sunucusundan calismasi, Canal secimi, NFS yalitimi, token yonetimi, inventory'den turetilen cluster'lar.

**Kod kontrolu:** `./scripts/lint.sh` (ansible-lint, syntax-check, shellcheck; Docker ile). Ayni kontroller her push'ta GitHub Actions'ta calisir.

---

## Lisans

Internal kullanim icin hazirlanmistir.
