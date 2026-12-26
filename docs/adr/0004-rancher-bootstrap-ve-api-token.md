# ADR-0004: Bootstrap sifresi env ile verilir, API token diske yazilir

Durum: Kabul (2026-11-05, 2026-02-16 kararinin genisletilmesi)

## Baglam

Rancher'in ilk bootstrap sifresini container loglarindan parse etmek
deterministik degildir. Ayrica ilk surumde API token yalnizca Ansible fact
cache'inde (1 saat) tutuluyordu; sonradan calistirilan `cluster-add.yml`
token'i bulamiyordu. Ikinci `site.yml` calistirmasi da bootstrap sifresiyle
login denedigi icin 401 aliyordu.

## Karar

1. Container `CATTLE_BOOTSTRAP_PASSWORD` ile baslatilir.
2. `rancher-server` rolu once `rancher_admin_password` ile login dener;
   basarisizsa bootstrap sifresiyle girer ve sifreyi degistirir.
3. Rancher'in kendi CA'si container icinden (`docker exec ... kubectl`, ag
   uzerinden degil) okunur ve `{{ rancher_data_dir }}/infra-ca.pem` dosyasina
   yazilir. Tum API cagrilari ve node'daki script indirme bu CA ile dogrulanir;
   TLS dogrulamasi hicbir yerde kapatilmaz.
   `server-url` da ayni yerel kanaldan, ilk API cagrisindan once ayarlanir:
   Rancher sunucu IP'sini sertifikasina ancak bu ayardan sonra ekler.
4. API token `{{ rancher_data_dir }}/infra-api-token` dosyasina `0600` ile
   yazilir. `ttl: 0` istense de Rancher omru `auth-token-max-ttl-minutes`
   (varsayilan 90 gun) ile sinirlar.
5. Token'a ihtiyac duyan her rol `rancher_api` rolunu include eder. Rol token'i
   dogrular; gecersizse Rancher host'unda admin sifresiyle yenisini uretir.
   Play'ler arasi fact tasinmaz.

## Sonuclar

- `site.yml` ve `cluster-add.yml` herhangi bir zamanda tekrar calistirilabilir;
  90 gunluk sure dolsa da Phase 5a token'i yeniler.
- Token dosyasi hassastir; yalnizca root okur. Tam sifirlamada silinir.
- Varsayilan sifre yoktur; vault tanimli degilse Phase 0 durur.
- Sifreler Ansible Vault ile `group_vars/all/vault.yml` icinde tutulur
  (ADR-0007).
