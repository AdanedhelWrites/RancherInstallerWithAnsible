#!/bin/bash
# =============================================================================
# InfrastructureBuilder - SSH Key Dagitimi
# =============================================================================
# inventory.ini'deki tum uzak hostlara (127.0.0.1 haric) ssh-copy-id yapar ve
# BatchMode ile baglantiyi dogrular.
#
# Sifre gonderilmeden ONCE yeni sunucularin parmak izleri gosterilir ve onay
# istenir; onaylananlar ~/.ssh/known_hosts'a yazilir. Ansible de sonraki tum
# baglantilarda bu kayitlari dogrular.
#
# Kullanim:
#   ./scripts/distribute-ssh-keys.sh                    # tum hostlar, sifre her host icin sorulur
#   ./scripts/distribute-ssh-keys.sh --password         # sifre bir kez sorulur (sshpass gerekir)
#   ./scripts/distribute-ssh-keys.sh --cluster staging  # sadece o cluster'in hostlari
#   SSH_PASS=... ./scripts/distribute-ssh-keys.sh --password --trust-host-keys   # non-interaktif
#
#   --trust-host-keys: parmak izlerini SORMADAN kabul eder. Yalnizca aga
#   guveniyorsaniz kullanin; araya giren biri sifreyi alabilir.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"
USE_PASSWORD=false
TRUST_HOST_KEYS=false
CLUSTER_FILTER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --password) USE_PASSWORD=true; shift ;;
        --trust-host-keys) TRUST_HOST_KEYS=true; shift ;;
        --cluster)  CLUSTER_FILTER="$2"; shift 2 ;;
        -h|--help)  awk 'NR>1 && !/^#/{exit} NR>1{print}' "$0"; exit 0 ;;
        *) die "Bilinmeyen parametre: $1" ;;
    esac
done

banner "InfrastructureBuilder - SSH Key Dagitimi"
[[ -f "$INVENTORY_FILE" ]] || die "inventory.ini bulunamadi."

# -- Inventory'den SSH ayarlari --
SSH_USER=$(awk '/^\[masters:vars\]/{f=1;next} /^\[/{f=0} f && /^ansible_user=/{sub(/^ansible_user=/,""); print; exit}' "$INVENTORY_FILE")
SSH_KEY=$(awk '/^\[masters:vars\]/{f=1;next} /^\[/{f=0} f && /^ansible_ssh_private_key_file=/{sub(/^ansible_ssh_private_key_file=/,""); print; exit}' "$INVENTORY_FILE")
SSH_USER=${SSH_USER:-ubuntu}
SSH_KEY=${SSH_KEY:-~/.ssh/cluster_key}
SSH_KEY="${SSH_KEY/#\~/$HOME}"

[[ -f "$SSH_KEY" ]] || die "SSH key bulunamadi: ${SSH_KEY}. Olusturmak icin: ssh-keygen -t ed25519 -f ${SSH_KEY} -N ''"
[[ -f "${SSH_KEY}.pub" ]] || die "Public key bulunamadi: ${SSH_KEY}.pub"

# -- Host listesi --
if [[ -n "$CLUSTER_FILTER" ]]; then
    HOSTS=$(awk -v c="$CLUSTER_FILTER" '
        /^\[/ { f = ($0 == "[cluster_" c "_masters]" || $0 == "[cluster_" c "_workers]") ; next }
        f && /ansible_host=/ { for (i=1;i<=NF;i++) if ($i ~ /^ansible_host=/) { sub(/^ansible_host=/,"",$i); print $i } }
    ' "$INVENTORY_FILE")
else
    HOSTS=$(grep -oE 'ansible_host=[0-9.]+' "$INVENTORY_FILE" | cut -d= -f2 | grep -v '^127\.0\.0\.1$' | sort -u)
fi
[[ -n "$HOSTS" ]] || die "Dagitilacak host bulunamadi${CLUSTER_FILTER:+ (cluster: $CLUSTER_FILTER)}."

echo -e "  Kullanici: ${SSH_USER}"
echo -e "  Key:       ${SSH_KEY}"
echo -e "  Hostlar:   $(echo "$HOSTS" | tr '\n' ' ')"
echo ""

# -- Sunucu kimligi (host key) dogrulamasi --
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
touch "$KNOWN_HOSTS"; chmod 600 "$KNOWN_HOSTS"

NEW_KEYS=$(mktemp)
trap 'rm -f "$NEW_KEYS"' EXIT
UNREACHABLE=()
for ip in $HOSTS; do
    ssh-keygen -F "$ip" -f "$KNOWN_HOSTS" >/dev/null 2>&1 && continue
    key=""
    for type in ed25519 ecdsa rsa; do
        key=$(ssh-keyscan -T 5 -t "$type" "$ip" 2>/dev/null | grep -v '^#' | head -1 || true)
        [[ -n "$key" ]] && break
    done
    if [[ -n "$key" ]]; then echo "$key" >> "$NEW_KEYS"; else UNREACHABLE+=("$ip"); fi
done
[[ ${#UNREACHABLE[@]} -eq 0 ]] || die "Su sunucularin SSH portuna ulasilamadi: ${UNREACHABLE[*]}"

if [[ -s "$NEW_KEYS" ]]; then
    warn "Ilk kez baglanilacak sunucularin parmak izleri:"
    ssh-keygen -lf "$NEW_KEYS" | sed 's/^/    /'
    echo ""
    echo "  Karsilastirmak icin sunucunun kendi konsolunda calistirin:"
    echo "    for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf \"\$f\"; done"
    echo ""
    if $TRUST_HOST_KEYS; then
        warn "  --trust-host-keys verildi: parmak izleri dogrulanmadan kabul ediliyor."
    else
        read -r -p "Parmak izleri sunuculardakiyle ayni mi? [evet/hayir]: " answer || answer=""
        [[ "$answer" == "evet" ]] || die "Onaylanmadi; hicbir sunucuya sifre veya key gonderilmedi."
    fi
    cat "$NEW_KEYS" >> "$KNOWN_HOSTS"
    ok "  Parmak izleri kaydedildi: ${KNOWN_HOSTS}"
    echo ""
fi

SSH_OPTS=(-o StrictHostKeyChecking=yes -o "UserKnownHostsFile=${KNOWN_HOSTS}")

SSHPASS_CMD=()
if $USE_PASSWORD; then
    command -v sshpass >/dev/null 2>&1 || die "sshpass kurulu degil: sudo apt install sshpass"
    if [[ -z "${SSH_PASS:-}" ]]; then
        read -r -s -p "SSH sifresi (${SSH_USER}): " SSH_PASS; echo ""
    fi
    export SSHPASS="$SSH_PASS"
    SSHPASS_CMD=(sshpass -e)
fi

can_login() {
    ssh -i "$SSH_KEY" "${SSH_OPTS[@]}" -o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR "${SSH_USER}@$1" true
}

FAILED=()
for ip in $HOSTS; do
    echo -n "  -> ${SSH_USER}@${ip} ... "
    if can_login "$ip" 2>/dev/null; then
        ok "zaten erisilebilir"
        continue
    fi
    if err=$("${SSHPASS_CMD[@]}" ssh-copy-id -i "${SSH_KEY}.pub" "${SSH_OPTS[@]}" "${SSH_USER}@${ip}" 2>&1 >/dev/null) \
       && can_login "$ip" 2>/dev/null; then
        ok "OK"
    else
        echo -e "${RED}BASARISIZ${NC}"
        if [[ "$err" == *"HOST IDENTIFICATION HAS CHANGED"* ]]; then
            echo "     Sunucunun kimligi kayittakinden FARKLI. Sunucu yeniden kurulmadiysa araya girilmis olabilir."
            echo "     Yeniden kurulduysa eski kaydi silip tekrar calistirin: ssh-keygen -R ${ip}"
        fi
        FAILED+=("$ip")
    fi
done

echo ""
if [[ ${#FAILED[@]} -gt 0 ]]; then
    die "Su hostlara key dagitilamadi: ${FAILED[*]}. Manuel: ssh-copy-id -i ${SSH_KEY}.pub ${SSH_USER}@<IP>"
fi
ok "Tum hostlara SSH key dagitildi. Test: ansible all -m ping"
