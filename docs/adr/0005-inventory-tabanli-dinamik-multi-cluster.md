# ADR-0005: Cluster'lar yalnizca inventory'den turetilir

Durum: Kabul (2026-11-05)

## Baglam

2026-02-16 multi-cluster donusumunde `site.yml` icinde production ve staging
icin play'ler kopyalanmisti. Yeni cluster eklemek `site.yml`,
`group_vars/nfs.yml` ve inventory'nin ucunu birden elle duzenlemeyi
gerektiriyordu. `group_vars/clusters/` dizini de inventory'deki `clusters`
grubuyla cakisiyor, tum node'lara son dosyanin degerleri uygulaniyordu.

## Karar

- Inventory sozlesmesi: her cluster icin `cluster_<ad>_masters`,
  `cluster_<ad>_workers` ve bunlari birlestiren `cluster_<ad>` grubu.
- Cluster'a ozel degiskenler `group_vars/cluster_<ad>.yml` dosyasindadir;
  Ansible bunlari `cluster_<ad>` grubundaki tum hostlara otomatik uygular.
- Cluster listesi `infra_clusters` ifadesiyle grup adlarindan turetilir.
  `site.yml`, `cluster-add.yml`, `nfs-server` ve `rancher-cluster` bu listeyi
  kullanir; hicbiri cluster adi icermez.
- Rancher host'unda calisan `rancher-cluster` rolu her cluster icin
  `include_tasks` ile donguye girer ve cluster dosyasini `include_vars` ile
  okur.
- `is_first_master` degiskeni, "cluster'in ilk master'inda bir kez" kosulunu
  `meta: end_host` ile saglar.

## Sonuclar

- Cluster eklemek: `add-cluster.sh` (inventory + 1 dosya) ve
  `cluster-add.yml`. Baska dosyaya dokunulmaz.
- Cluster bazinda `kubernetes_version`, `cni_plugin` gibi override'lar
  mumkundur.
- Master'lar tum cluster'lar boyunca `serial: 1` kaydedilir; bu, cluster
  sayisiyla dogrusal olarak sure ekler ama etcd guvenligini korur.
