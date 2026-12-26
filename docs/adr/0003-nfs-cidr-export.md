# ADR-0003: NFS export'lari CIDR ile verilir

Durum: Kabul (2026-02-16)

## Baglam

Referans dokumanda her node IP'si `/etc/exports`'a tek tek yazilir. Yeni
node eklendiginde NFS sunucusuna tekrar mudahale gerekir.

## Karar

Her cluster icin `<nfs_path>/<cluster_nfs_subpath>` dizini,
`nfs_allowed_cidr` (ornek `10.0.0.0/24`) ile export edilir. Sub-dizin listesi
inventory'deki cluster gruplarindan turetilir (ADR-0005); elle liste tutulmaz.

`nfs_export_scope: cluster_nodes` secenegi (2026-11-05) her cluster dizinini
yalnizca o cluster'in node IP'lerine acar; cluster'lar arasi izolasyon
istendiginde kullanilir, bedeli node eklendiginde Phase 6'nin tekrar
calistirilmasidir. Export dizinleri root:root 0755'tir; `no_root_squash`
sayesinde provisioner alt dizinleri root olarak olusturur.

## Sonuclar

- Node ekleme NFS tarafinda degisiklik gerektirmez.
- Cluster ekleme yalnizca `nfs-server` rolunun tekrar calismasini gerektirir
  (`cluster-add.yml` bunu yapar).
- `no_root_squash` provisioner'in dizin olusturabilmesi icin zorunludur.
