#!/bin/bash
# =============================================================================
# InfrastructureBuilder - SSH Key Dagitimi
# =============================================================================
# inventory.ini'deki tum uzak hostlara (127.0.0.1 haric) ssh-copy-id yapar ve
# BatchMode ile baglantiyi dogrular.
#
# Kullanim:
#   ./scripts/distribute-ssh-keys.sh                    # tum hostlar, sifre her host icin sorulur
#   ./scripts/distribute-ssh-keys.sh --password         # sifre bir kez sorulur (sshpass gerekir)
#   ./scripts/distribute-ssh-keys.sh --cluster staging  # sadece o cluster'in hostlari
#   SSH_PASS=... ./scripts/distribute-ssh-keys.sh --password   # non-interaktif
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"
USE_PASSWORD=false
CLUSTER_FILTER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --password) USE_PASSWORD=true; shift ;;
        --cluster)  CLUSTER_FILTER="$2"; shift 2 ;;
        -h|--help)  sed -n '2,15p' "$0"; exit 0 ;;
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

SSHPASS_CMD=()
if $USE_PASSWORD; then
    command -v sshpass >/dev/null 2>&1 || die "sshpass kurulu degil: sudo apt install sshpass"
    if [[ -z "${SSH_PASS:-}" ]]; then
        read -r -s -p "SSH sifresi (${SSH_USER}): " SSH_PASS; echo ""
    fi
    export SSHPASS="$SSH_PASS"
    SSHPASS_CMD=(sshpass -e)
fi

FAILED=()
for ip in $HOSTS; do
    echo -n "  -> ${SSH_USER}@${ip} ... "
    if ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "${SSH_USER}@${ip}" true 2>/dev/null; then
        ok "zaten erisilebilir"
        continue
    fi
    if "${SSHPASS_CMD[@]}" ssh-copy-id -i "${SSH_KEY}.pub" -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null "${SSH_USER}@${ip}" >/dev/null 2>&1 \
       && ssh -i "$SSH_KEY" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "${SSH_USER}@${ip}" true 2>/dev/null; then
        ok "OK"
    else
        echo -e "${RED}BASARISIZ${NC}"
        FAILED+=("$ip")
    fi
done

echo ""
if [[ ${#FAILED[@]} -gt 0 ]]; then
    die "Su hostlara key dagitilamadi: ${FAILED[*]}. Manuel: ssh-copy-id -i ${SSH_KEY}.pub ${SSH_USER}@<IP>"
fi
ok "Tum hostlara SSH key dagitildi. Test: ansible all -m ping"
