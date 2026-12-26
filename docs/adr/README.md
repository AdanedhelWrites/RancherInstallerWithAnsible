# Architecture Decision Records

Bu dizin projenin mimari kararlarini ve gerekcelerini tutar. Her karar tek
dosyadir; format: Baglam, Karar, Sonuclar.

| No | Karar | Durum |
|----|-------|-------|
| [0001](0001-ansible-rancher-host-uzerinden-calisir.md) | Ansible kontrol makinesi Rancher sunucusudur | Kabul |
| [0002](0002-canal-cni.md) | CNI olarak Canal (Flannel degil) | Kabul |
| [0003](0003-nfs-cidr-export.md) | NFS export'lari cluster node'lariyla sinirlidir | Kabul |
| [0004](0004-rancher-bootstrap-ve-api-token.md) | Bootstrap sifresi env ile verilir, API token diske yazilir | Kabul |
| [0005](0005-inventory-tabanli-dinamik-multi-cluster.md) | Cluster'lar yalnizca inventory'den turetilir | Kabul |
| [0006](0006-lokal-test-hyperv.md) | Lokal test ortami Vagrant + Hyper-V | Kabul |
| [0007](0007-group-vars-all-dizini.md) | Paylasilan degiskenler `group_vars/all/` altinda | Kabul |
