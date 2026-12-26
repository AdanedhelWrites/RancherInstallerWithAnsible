# ADR-0003: NFS export'lari cluster node'lariyla sinirlidir

Durum: Kabul (2026-12-26). 2026-02-16 tarihli "CIDR ile export" kararinin yerine gecer.

## Baglam

Ilk karar her cluster dizinini tum subnet'e aciyordu; amac node eklerken NFS
sunucusuna dokunmamakti. Provisioner icin `no_root_squash` zorunlu oldugundan,
subnet'teki herhangi bir makine tum cluster'larin verisini root olarak okuyup
yazabiliyordu. IP listesi artik inventory'den turetildigi icin elle bakim
gerekcesi de kalmadi.

## Karar

- Her cluster icin `<nfs_path>/<cluster_nfs_subpath>` dizini yalnizca o
  cluster'in node IP'lerine export edilir (`nfs_export_scope: cluster_nodes`).
- Eski davranis `nfs_export_scope: cidr` ile bilincli olarak secilebilir.
- Export dizinleri root:root 0755'tir; `no_root_squash` sayesinde provisioner
  alt dizinleri root olarak olusturur.

## Sonuclar

- Bir cluster, digerinin verisine erisemez.
- Yeni cluster: `cluster-add.yml` Phase 6'yi zaten calistirir.
- Mevcut cluster'a yeni node: `ansible-playbook site.yml --tags phase6` gerekir.
- Node'lar NFS'e inventory'deki `ansible_host` IP'siyle cikmalidir (arada NAT olmamali).
