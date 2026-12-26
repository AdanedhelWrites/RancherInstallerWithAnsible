#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Var Olan Cluster'a Worker/Master Ekleme
# =============================================================================
# inventory.ini'de cluster_<ad>_workers / cluster_<ad>_masters grubuna sunucu
# ekler. Ad ve numara siradakinden verilir (production-worker3 gibi). Baska
# dosyaya dokunmaz.
#
# Kullanim:
#   ./scripts/add-node.sh <cluster> worker <ip>[,<ip>...]
#   ./scripts/add-node.sh <cluster> master <ip>[,<ip>...]
#
# Ardindan:
#   ./scripts/distribute-ssh-keys.sh --cluster <cluster>
#   ansible-playbook cluster-add.yml -e target_cluster=<cluster> --ask-vault-pass
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"

[[ $# -eq 3 ]] || die "Kullanim: ./scripts/add-node.sh <cluster> <worker|master> <ip>[,<ip>...]"
CLUSTER="$1"; ROLE="$2"; IPS="$3"

[[ -f "$INVENTORY_FILE" ]] || die "inventory.ini bulunamadi. Once ./scripts/generate-inventory.sh calistirin."
is_cluster_name "$CLUSTER" || die "Gecersiz cluster adi '${CLUSTER}'."
[[ "$ROLE" == "worker" || "$ROLE" == "master" ]] || die "Rol 'worker' veya 'master' olmali: '${ROLE}'"
validate_ip_list "$ROLE" "$IPS"

GROUP="cluster_${CLUSTER}_${ROLE}s"
if ! grep -q "^\[${GROUP}\]" "$INVENTORY_FILE"; then
    known=$(sed -nE 's/^\[cluster_(.+)_masters\].*/\1/p' "$INVENTORY_FILE" | tr '\n' ' ')
    die "'${CLUSTER}' cluster'i inventory'de yok. Tanimli olanlar: ${known:-yok}. Yeni cluster icin: ./scripts/add-cluster.sh"
fi

IFS=',' read -ra NEW_IPS <<< "$IPS"
dup=$(printf '%s\n' "${NEW_IPS[@]}" | sort | uniq -d)
[[ -z "$dup" ]] || die "Ayni IP iki kez verildi: ${dup}"
for ip in "${NEW_IPS[@]}"; do
    # rancher satirinda IP, rancher_public_ip olarak durur
    owner=$(awk -v ip="$ip" '!/^#/ { for (i=2;i<=NF;i++) if ($i == "ansible_host=" ip || $i == "rancher_public_ip=" ip) { print $1; exit } }' "$INVENTORY_FILE")
    [[ -z "$owner" ]] || die "${ip} zaten inventory'de: ${owner}"
done

# Gruptaki sunucular; numara en buyugun bir fazlasi (silinmis numara tekrar kullanilmaz)
MEMBERS=$(awk -v g="[${GROUP}]" '/^\[/ { f = ($1 == g); next } f && NF && !/^#/ { print $1 }' "$INVENTORY_FILE")
COUNT=$(printf '%s\n' "$MEMBERS" | grep -c . || true)
LAST=$(printf '%s\n' "$MEMBERS" | sed -nE "s/^${CLUSTER}-${ROLE}([0-9]+)$/\1/p" | sort -n | tail -1)
NEXT=$(( ${LAST:-$COUNT} + 1 ))

BLOCK=""
for ip in "${NEW_IPS[@]}"; do
    BLOCK+=$(printf "%-24s ansible_host=%-18s node_name=%s-%s-%02d" "${CLUSTER}-${ROLE}${NEXT}" "$ip" "$CLUSTER" "$ROLE" "$NEXT")$'\n'
    NEXT=$((NEXT+1))
done

cp "$INVENTORY_FILE" "${INVENTORY_FILE}.bak.$(date +%s)"
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
# Grubun son sunucusunun altina eklenir: ilk master'in (kubectl, Helm) yeri degismez
BLOCK="$BLOCK" awk -v g="[${GROUP}]" '
    { line[NR] = $0 }
    /^\[/ { f = ($1 == g); if (f) last = NR; next }
    f && NF && !/^#/ { last = NR }
    END { for (i = 1; i <= NR; i++) { print line[i]; if (i == last) printf "%s", ENVIRON["BLOCK"] } }
' "$INVENTORY_FILE" > "$TMP"
cat "$TMP" > "$INVENTORY_FILE"

ok "${CLUSTER} cluster'ina eklendi:"
printf '%s' "$BLOCK" | sed 's/^/  /'

TOTAL=$((COUNT + ${#NEW_IPS[@]}))
if [[ "$ROLE" == "master" ]] && (( TOTAL % 2 == 0 )); then
    echo ""
    warn "UYARI: ${TOTAL} master oldu. etcd icin tek sayi gerekir (3 veya 5)."
    warn "${TOTAL} master ile dayaniklilik artmaz; $((TOTAL / 2)) master kaybinda cluster durur. Bir master daha ekleyin."
fi

echo ""
warn "Sonraki adimlar:"
echo "  1. ./scripts/distribute-ssh-keys.sh --cluster ${CLUSTER}"
echo "  2. ansible-playbook cluster-add.yml -e target_cluster=${CLUSTER} --ask-vault-pass"
