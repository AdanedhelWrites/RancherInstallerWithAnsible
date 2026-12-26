# ADR-0002: CNI olarak Canal

Durum: Kabul (2026-02-16)

## Baglam

Referans kurulum dokumani Flannel kullanir. Flannel `NetworkPolicy`
kaynaklarini kabul eder ama sessizce yok sayar; namespace izolasyonu
yapilamaz ve CIS benchmark kontrolleri basarisiz olur.

## Karar

RKE2 varsayilani olan Canal (Flannel VXLAN + Calico policy) kullanilir.
`cni_plugin` degiskeni global ve cluster bazinda degistirilebilir
(`calico`, `cilium` de desteklenir).

## Sonuclar

- Firewall'da 8472/UDP (VXLAN) ve 9099/TCP (health) acilir.
- UFW ile uyum icin pod (10.42.0.0/16) ve service (10.43.0.0/16) CIDR'lari
  gelen trafige acilir.
