# ADR-0007: Paylasilan degiskenler `group_vars/all/` altinda

Durum: Kabul (2026-11-05)

## Baglam

Ansible `group_vars/<grup>.yml` dosyasini yalnizca o gruptaki hostlara
uygular. Ilk surumde `nfs.yml` (nfs grubu) icindeki `nfs_path`,
`nfs_client_packages` master/worker'larda; `masters.yml` icindeki
`kubernetes_version` ise rancher host'unda tanimsizdi. `vault.yml` ise var
olmayan `vault` grubuna aitti ve hic yuklenmiyordu.

## Karar

Tum paylasilan degiskenler `group_vars/all/` dizinine konur (Ansible bu
dizindeki tum dosyalari alfabetik sirayla her host icin yukler):

| Dosya | Icerik |
|-------|--------|
| `main.yml` | timezone, sysctl, cluster kesif ifadeleri |
| `docker.yml` | Docker surumu |
| `kubernetes.yml` | RKE2/K8s surumu, CNI, etcd, upgrade stratejisi |
| `nfs.yml` | NFS path, CIDR, paketler |
| `rancher.yml` | Rancher surumu, URL, sifre referanslari, token dosyasi |
| `vault.yml` | (gitignore) `vault_*` sifreler |

Gruba ozel tek dosya `group_vars/cluster_<ad>.yml`'dir (ADR-0005).

## Sonuclar

- Her rol her host'ta ayni degiskenleri gorur; `hostvars[...]` ile dolasma
  azalir.
- `ansible-vault create group_vars/all/vault.yml` dokumantasyonda guncellendi.
- `generate-inventory.sh` artik `rancher.yml`'i yeniden yazmaz; yalnizca
  `nfs.yml` icindeki iki degeri gunceller.
