# ADR-0001: Ansible kontrol makinesi Rancher sunucusudur

Durum: Kabul (2026-02-16)

## Baglam

Kurulum icin verilen sunucular ayni ozel agdadir. Dis bir PC'den Ansible
calistirmak VPN veya SSH tunel gerektirir. Rancher sunucusu Kubernetes
cluster'inin disinda yasar ve tum node'lara ag erisimi vardir.

## Karar

Ansible, Rancher sunucusu uzerinden calistirilir. Inventory'de Rancher
`ansible_connection=local` ile tanimlanir; dis IP'si `rancher_public_ip`
host degiskeniyle verilir. Diger sunuculara `~/.ssh/cluster_key` ile
SSH yapilir.

## Sonuclar

- Ek ag altyapisi gerekmez.
- Rancher API token'i ayni makinede bir dosyada saklanabilir (bkz. ADR-0004).
- Rancher host'unda passwordless sudo gerekir (`become=True`).
