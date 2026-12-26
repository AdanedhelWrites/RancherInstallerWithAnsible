# ADR-0006: Lokal test ortami Vagrant + Hyper-V

Durum: Kabul (2026-11-05)

## Baglam

Ilk surum VirtualBox + host-only ag (192.168.56.0/24, statik IP) kullaniyordu.
Gelistirme makinesi Windows 11 Pro uzerinde Hyper-V (WSL2/Docker Desktop)
aktif; VirtualBox bu durumda yavas ve kararsiz calisir. Hyper-V provider'i
statik `private_network` desteklemez; VM'ler Default Switch'ten DHCP alir.

## Karar

- Provider Hyper-V, box `generic/ubuntu2204` (Hyper-V icin 24.04 box'u
  bulunmadigindan). Docker paket adi OS surumunden turetildigi icin 22.04
  sorunsuz calisir.
- Switch secimi `public_network, bridge: "Default Switch"` ile sabitlenir;
  `vagrant up` interaktif soru sormaz.
- IP'ler host tarafinda `scripts/local-test.ps1` ile VM'lerden okunur ve
  `setup-local-test.sh`'a parametre olarak gecilir. Proje dosyalari git clone
  yerine `vagrant upload` ile kopyalanir; boylece commit edilmemis
  degisiklikler de test edilir.
- NFS CIDR'i test ortaminda master IP'sinin /16'si olarak hesaplanir.

## Sonuclar

- `vagrant` komutlari Administrator PowerShell gerektirir.
- Hyper-V Default Switch subnet'i host yeniden basladiginda degisebilir;
  bu durumda `local-test.ps1` tekrar calistirilir (inventory yeniden uretilir).
- VirtualBox kullanmak isteyen, Vagrantfile'daki `NODES` tanimina `ip`
  ekleyip provider blogunu degistirmelidir; desteklenen tek yol Hyper-V'dir.
