#!/usr/bin/python
# -*- coding: utf-8 -*-
"""Bu sunucudan hedeflere TCP erisimini dener; engeli cozumuyle birlikte raporlar."""

DOCUMENTATION = r"""
module: net_check
short_description: Hedef portlara TCP erisimini dener ve engelleri cozumuyle raporlar
description:
  - Modul, calistigi sunucudan her hedefe baglanir. Sonucu degistirmez, hata vermez;
    bulunan sorunlar C(problems) listesinde doner.
options:
  source_name:
    description: Mesajlarda gosterilecek kaynak sunucu adi
    type: str
    required: true
  source_ip:
    description: Mesajlardaki guvenlik duvari komutunda kullanilacak kaynak IP
    type: str
    required: true
  rules:
    description:
      - Kontrol listesi. Her kural C(hosts) (ad -> adres), C(ports), C(why) icerir.
      - C(listening) true ise port dinleniyor olmali; false ise "baglanti reddedildi" yeterlidir
        (servis henuz kurulmamis ama yol acik demektir).
      - C(kind) internet ise cozum, kaynak sunucunun cikis izni olarak yazilir.
      - C(service_hint) port kapaliyken gosterilecek komut, C(fix) zaman asiminda gosterilecek ozel cozum.
    type: list
    elements: dict
    required: true
  timeout:
    description: Deneme basina bekleme (saniye)
    type: int
    default: 5
  attempts:
    description: Zaman asiminda toplam deneme sayisi
    type: int
    default: 2
"""

EXAMPLES = r"""
- net_check:
    source_name: production-worker1
    source_ip: 10.0.0.21
    rules:
      - hosts: {rancher1: 10.0.0.10}
        ports: [443]
        why: "node kaydi"
        listening: true
"""

RETURN = r"""
problems:
  description: Okunabilir sorun ve cozum metinleri
  type: list
  returned: always
results:
  description: Her hedefin ham sonucu
  type: list
  returned: always
"""

import errno
import socket
from concurrent.futures import ThreadPoolExecutor

from ansible.module_utils.basic import AnsibleModule


def probe(host, port, timeout, attempts):
    try:
        info = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_STREAM)
    except socket.gaierror:
        return "dns"
    state = "timeout"
    for _attempt in range(attempts):
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(timeout)
        try:
            sock.connect(info[0][4])
            return "open"
        except ConnectionRefusedError:
            return "refused"
        except socket.timeout:
            state = "timeout"
        except OSError as exc:
            if exc.errno == errno.ETIMEDOUT:
                state = "timeout"
            else:
                state = "unreachable"
        finally:
            sock.close()
    return state


def describe(source_name, source_ip, rule, name, host, port, state):
    internet = rule.get("kind") == "internet"
    target = host if internet else "%s (%s)" % (name, host)
    head = "%s (%s) -> %s, TCP %s: " % (source_name, source_ip, target, port)

    if state == "dns":
        reason = "ISIM COZULEMEDI"
        fix = ("%s sunucusunda DNS ayarini kontrol edin (resolvectl status) ve DNS sunucusuna "
               "53/udp cikisini acin." % source_name)
    elif state == "refused":
        reason = "PORT KAPALI (sunucuya ulasildi ama servis cevap vermiyor)"
        fix = rule.get("service_hint") or "%s sunucusunda servisin calistigini kontrol edin." % name
    else:
        reason = "ERISIM YOK (zaman asimi, trafik engelleniyor)" if state == "timeout" \
            else "ERISIM YOK (aga yonlendirme yok)"
        if rule.get("fix"):
            fix = rule["fix"]
        elif internet:
            fix = "%s sunucusunun internete cikisini acin: hedef %s, TCP %s." % (source_name, host, port)
        else:
            fix = ("%s sunucusuna %s kaynagindan TCP %s erisimini acin.\n"
                   "           %s uzerinde: sudo ufw allow from %s to any port %s proto tcp\n"
                   "           Arada ag guvenlik duvari / security group varsa ayni izin orada da gerekir."
                   % (name, source_ip, port, name, source_ip, port))
    return "%s%s\n    Neden:   %s\n    Cozum:   %s" % (head, reason, rule["why"], fix)


def main():
    module = AnsibleModule(
        argument_spec=dict(
            source_name=dict(type="str", required=True),
            source_ip=dict(type="str", required=True),
            rules=dict(type="list", elements="dict", required=True),
            timeout=dict(type="int", default=5),
            attempts=dict(type="int", default=2),
        ),
        supports_check_mode=True,
    )
    p = module.params
    jobs = [(rule, name, str(host), int(port))
            for rule in p["rules"]
            for name, host in sorted(rule["hosts"].items())
            for port in rule["ports"]]
    if not jobs:
        module.exit_json(changed=False, problems=[], results=[])

    with ThreadPoolExecutor(max_workers=min(32, len(jobs))) as pool:
        states = list(pool.map(lambda j: probe(j[2], j[3], p["timeout"], p["attempts"]), jobs))

    problems, results = [], []
    for (rule, name, host, port), state in zip(jobs, states):
        ok = state == "open" or (state == "refused" and not module.boolean(rule.get("listening", False)))
        results.append(dict(name=name, host=host, port=port, state=state, ok=ok))
        if not ok:
            problems.append(describe(p["source_name"], p["source_ip"], rule, name, host, port, state))
    module.exit_json(changed=False, problems=problems, results=results)


if __name__ == "__main__":
    main()
