# InfrastructureBuilder - Tam Otomasyon Tasarimi

Tarih: 2026-11-05
Durum: Uygulandi

## Amac

Rancher + RKE2 + NFS altyapisini, kac cluster olursa olsun, **inventory'den
baska hicbir dosyaya elle dokunmadan** tek komutla kuran, tekrar
calistirilabilir (idempotent) ve lokal olarak test edilebilir bir Ansible
projesi.

Bu dokuman, 2026-02-16 tarihli "multi-cluster" donusumunun yarim kalan
kisimlarini ve tespit edilen hatalari kapatmak icin alinan kararlari toplar.
Mimari kararlarin gerekceleri `docs/adr/` altindadir.

## Tespit Edilen Sorunlar (onceki durum)

| # | Sorun | Etki |
|---|-------|------|
| 1 | `group_vars/vault.yml` "vault" grubuna ait; boyle bir grup yok | Sifreler hic yuklenmiyor, defaults kullaniliyor |
| 2 | `group_vars/nfs.yml` ve `masters.yml` sadece kendi grubuna uygulaniyor | Phase 5a (rancher), 7, 8 (masters) undefined variable ile duruyor |
| 3 | Phase 4 her seferinde bootstrap sifresiyle login oluyor | Ikinci calistirma 401 ile duruyor |
| 4 | Rancher API token sadece fact cache'te (1 saat) | `cluster-add.yml` sonradan calismiyor |
| 5 | `site.yml` production/staging hardcoded | Yeni cluster = elle play ekleme |
| 6 | `/etc/hosts`'a rancher icin `127.0.0.1` yaziliyor | Node'lar rancher-server adini cozemiyor |
| 7 | `setup-local-test.sh` eski inventory formati uretiyor | Lokal testte Phase 5 host bulamiyor |
| 8 | Vagrantfile Hyper-V/22.04'e gecmis, Docker paketi `noble` pinli | 22.04'te apt hata veriyor |
| 9 | `portmap` paketi modern Ubuntu'da yok | Phase 6 apt hatasi |
| 10 | `group_vars/clusters/` dizini `clusters` grubuyla cakisiyor | Tum cluster node'lari son dosyanin (staging) degerlerini aliyor |
| 11 | `kubernetes_version: v1.30.5` Rancher 2.12.2'de yok (v1.33.4/1.32.8/1.31.12) | Cluster olusturulamaz |
| 12 | `--insecure` system-agent-install.sh argumani degil; TLS dogrulama kapaliydi | Script fatal verir; MITM riski |
| 13 | `"{{ x \| int }}"` core 2.17'de string kalir | API body `snapshotRetention: "5"` ile reddedilir |
| 14 | rpc.mountd rastgele port; UFW sadece 111/2049 | Phase 7 `showmount` zaman asimi |
| 15 | Ilk master'da rke2.yaml beklemesi worker kaydindan once | Rancher init node'u baslatmaz, deadlock |
| 16 | reset sonrasi Rancher'da bayat cluster objesi | Yeniden kurulumda node'lar eski cluster'a kaydolur |

## Hedefler

- Cluster sayisi ve adlari **yalnizca inventory'den** turetilir.
- `site.yml` ve `cluster-add.yml` cluster adi icermez.
- Her phase tek basina tekrar calistirilabilir; ikinci `site.yml` calistirmasi
  hicbir seyi bozmaz.
- Rancher API token kalici olarak Rancher host'unda saklanir; sonraki tum
  playbook'lar oradan okur.
- Lokal test (Hyper-V) host tarafinda tek PowerShell komutuyla uctan uca kosar.
- Lint/syntax CI'da otomatik calisir.

## Hedef Olmayanlar

- Rancher'i HA (Helm/K8s uzerinde) kurmak. Docker tek-node kurulum korunur.
- Dis DNS / TLS sertifika yonetimi.
- RKE2 node'larindan Docker'i kaldirmak (README'de belgelenmis karar; RKE2
  containerd kullanir, Docker zararsizdir).

## Tasarim

### Degisken yerlesimi

```
group_vars/
  all/                 # her host'a uygulanir
    main.yml           # timezone, sysctl, cluster kesif ifadeleri
    docker.yml         # docker_version (OS'ten bagimsiz)
    kubernetes.yml     # kubernetes_version, cni, etcd, upgrade (eski masters.yml)
    nfs.yml            # nfs_path, nfs_allowed_cidr, paketler
    rancher.yml        # rancher_version, url, sifre referanslari
    vault.yml          # (gitignore) vault_* sifreler
  cluster_<name>.yml   # cluster_<name> grubuna: cluster_name, cluster_nfs_subpath,
                       # istege bagli override'lar (kubernetes_version, cni_plugin ...)
```

`group_vars/all/*` tum hostlara uygulandigi icin rancher host'u
`kubernetes_version`'i, master'lar `nfs_path`'i gorur. `vault.yml` artik
`group_vars/all/` altinda oldugu icin yuklenir.

### Cluster kesfi

`group_vars/all/main.yml`:

```yaml
infra_clusters: "{{ groups | select('match', '^cluster_.+_masters$')
                    | map('regex_replace', '^cluster_(.+)_masters$', '\\1') | list }}"
```

Her node icin (group_vars/cluster_<name>.yml'den gelen `cluster_name` ile):

```yaml
cluster_masters_group: "cluster_{{ cluster_name }}_masters"
cluster_workers_group: "cluster_{{ cluster_name }}_workers"
is_first_master: "{{ inventory_hostname == groups[cluster_masters_group][0] }}"
```

### Playbook akisi (site.yml)

| Phase | Hosts | Not |
|-------|-------|-----|
| 0 preflight | all_nodes | OS, mimari, inventory tutarliligi, sifre kontrolu |
| 1 common | all_nodes | |
| 2 docker | docker_hosts | paket adi OS surumunden turetilir |
| 3 firewall | all_nodes | ingress 80/443 + pod/service CIDR eklendi |
| 4 rancher-server | rancher | idempotent login, token dosyaya yazilir |
| 5a rancher-cluster | rancher | `infra_clusters` uzerinde loop, her cluster icin include_tasks |
| 5b node-registration | masters (serial 1), workers | token'i API'den kendisi alir |
| 5c kubectl-setup | masters | `is_first_master` degilse `end_host` |
| 6 nfs-server | nfs | sub-dizinler `infra_clusters`'tan |
| 7 nfs-client | k8s_nodes | |
| 8 nfs-provisioner | masters | `is_first_master` degilse `end_host` |
| final | masters / rancher | ozet |

`cluster-add.yml` ayni rolleri `cluster_<target>` gruplariyla sinirlar ve
`target_clusters: [target]` ile 5a'yi tek cluster'a daraltir.

### Bagimsiz review sonrasi eklenen kararlar (2026-11-05)

- Node kaydi: Rancher CA (`/v3/settings/cacerts`) node'a yazilir, script indirme
  bu CA ile dogrulanir, agent'a registration token'daki `nodeCommand`'dan
  cikarilan `--ca-checksum` verilir. `--insecure` kullanilmaz.
- RKE2 hazir bekleme `node_registration`'dan `kubectl_setup`'a tasindi (tum
  roller kaydolduktan sonra); beklenen node sayisi inventory'den.
- `nfs_server` rpc.mountd portunu 20048'e sabitler (`/etc/nfs.conf`), firewall acar.
- `reset.yml` Rancher verisi korunuyorsa cluster objelerini API'den siler.
- Rancher API body tek Jinja dict ifadesiyle kurulur (tip korunur).
- `kubernetes_version` varsayilani `v1.33.4+rke2r1` (Rancher 2.12.2 default).
- `ansible.cfg`: `stdout_callback = default` + `callback_result_format = yaml`.

### Rancher API kimlik dogrulama

- `rancher-server`: once admin sifresiyle, olmazsa bootstrap sifresiyle login.
  Bootstrap ile girildiyse sifre degistirilir. Token dosyasi
  (`/opt/rancher/infra-api-token`, 0600) yoksa veya gecersizse yeni kalici
  token uretilip yazilir.
- `rancher-api` rolu: token dosyasini rancher host'undan `slurp` eder ve
  `rancher_api_token` fact'ini set eder. `rancher-cluster` ve
  `node-registration` bu rolu kullanir. Play'ler arasi fact tasima yok.

### Lokal test (Hyper-V)

`scripts/local-test.ps1` (host, Administrator PowerShell):

1. `vagrant up`
2. Her VM'in IP'sini `vagrant ssh <vm> -c "hostname -I"` ile alir
3. Projeyi zip'leyip `vagrant upload` ile rancher VM'e kopyalar (git clone
   yerine; commit edilmemis degisiklikler de test edilir)
4. `setup-local-test.sh` + `site.yml` calistirir

`setup-local-test.sh` IP'leri parametre olarak alir ve
`generate-inventory.sh`'in non-interaktif modunu (env degiskenleri) kullanir.

### Betikler

| Betik | Gorev |
|-------|-------|
| `bootstrap-control-node.sh` | Rancher host'una Ansible (PPA) + sshpass + SSH key |
| `generate-inventory.sh` | Interaktif veya env ile inventory + cluster group_vars |
| `distribute-ssh-keys.sh` | Inventory'deki tum uzak hostlara parmak izi onayi + ssh-copy-id |
| `add-cluster.sh` | Inventory'ye cluster ekler, `group_vars/cluster_<name>.yml` yazar |
| `setup-local-test.sh` | Vagrant icin: key dagit, inventory uret, vault yaz, ping |
| `local-test.ps1` | Host tarafindan uctan uca lokal test |
| `lint.sh` | Docker ile syntax-check, ansible-lint, shellcheck |

### Builder'a birakilanlar

- Rol ici task adlandirmasi ve debug ciktisi bicimi.
- ansible-lint kurallarinin hangilerinin `.ansible-lint` ile kapatilacagi.

## Duzeltmeler (2026-12-26)

Rancher kaynak koduyla karsilastirma ve gercek bir Rancher 2.16.0 container'inda
deneme sonucu bulunan hatalar. Yukaridaki eski metinle celisirse bu bolum gecerlidir.

| Sorun | Duzeltme |
|-------|----------|
| `telemetry-opt` ayari Rancher'da yok; Phase 4 duruyordu | Gorev kaldirildi |
| `get_url` modulu `ca_path` desteklemiyor; Phase 5b duruyordu | `uri` + `dest` |
| API cagrilari `validate_certs: false` | CA container icinden okunur, hepsi dogrulanir |
| API token 90 gunde doluyor | `rancher_api` otomatik yeniler |
| `reset.yml --limit` onayi atliyor, ortak Rancher'i siliyordu | `reset_clusters` + her play'de guvenlik kontrolu |
| `prepare-host.ps1` Turkce Windows'ta grubu bulamiyordu | Grup SID ile bulunur |
| `local-test.ps1` tekrar calisinca VM'deki vault ve inventory siliniyordu | Vault korunur, `-SkipSetup` kaldirildi |
| Varsayilan/test sifreleri kodda | Varsayilan yok; test sifreleri rastgele |
| Docker 27.1.0 (CVE-2024-41110), Rancher 2.12.2 | Docker 29.10.2, Rancher 2.16.0, K8s v1.36.6, Helm 3.22.2 |

Hyper-V uzerinde ilk uctan uca kurulum (2026-12-26, Ubuntu 22.04, 4 VM) iki hata daha gosterdi:

| Sorun | Duzeltme |
|-------|----------|
| Rancher sertifikasinda sunucu IP'si yok; TLS dogrulamasi Phase 4'te takiliyordu | `server-url` ilk cagridan once container icinden ayarlanir |
| Vagrant box'u DNSSEC=yes ile geliyor; VM'de isim cozumleme calismiyordu | Provisioning'de DNSSEC=no |

O kurulumda Phase 0-8 hatasiz tamamlandi (server-url elle ayarlanarak): iki node `Ready`
(v1.36.6+rke2r2), test PVC `Bound`.

Duzeltilmis kodla sifirdan, elle mudahalesiz kurulum (2026-12-27, ayni ortam):

| Kontrol | Sonuc |
|---------|-------|
| `site.yml` Phase 0-8 | `failed=0`, 8 dakika (VM olusturma haric) |
| Cluster | 2 node `Ready`, Rancher'da `Ready`/`Connected` |
| Ikinci `site.yml` | `failed=0`, 52 saniye; yalnizca master'da `changed=4` |

Ikinci calistirmadaki 4 degisiklik: test PVC'nin olusturulup silinmesi (2) ve kubeconfig'in
kopyalanip server adresinin yeniden yazilmasi (2). Dosyanin son hali degismez.

2026-12-27, calisan cluster'a node ekleme (Hyper-V, `small` profil): `add-node.sh` + `cluster-add.yml` ile once bir worker, sonra ikinci master eklendi; iki calistirma da `failed=0`, dort node `Ready`, eski node'lar yeniden kaydedilmedi. Kapali port, SSH, sudo, DNS ve 8472/udp bilerek bozularak hata mesajlari dogrulandi.

2 GB ile acilan ikinci master'da bellek yetmedi: kubelet yonetim pod'larini `UnexpectedAdmissionError` ile reddetti, `rke2-server` yeniden baslatilinca etcd acilamadi ve iki uyeli etcd cogunlugu kaybettigi icin API durdu. Bellek artinca duzeldi; `small` profilde ek master'lar artik 2,5 GB ile aciliyor (bu yeni deger VM'de denenmedi).

VM'ler uzerinde henuz dogrulanmayanlar: `reset.yml`, `cluster-add.yml` ile yeni cluster ekleme, 3 master, Ubuntu 24.04.
