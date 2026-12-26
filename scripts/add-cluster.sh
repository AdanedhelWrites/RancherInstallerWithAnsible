#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Mevcut Altyapiya Cluster Ekleme
# =============================================================================
# inventory.ini'ye cluster gruplarini ekler ve group_vars/cluster_<ad>.yml
# olusturur. Baska dosyaya dokunmaz (site.yml ve NFS listesi inventory'den
# turetilir - ADR-0005).
#
# INTERAKTIF:
#   ./scripts/add-cluster.sh
# NON-INTERAKTIF:
#   ./scripts/add-cluster.sh <ad> <master-ip,...> <worker-ip,...> ["aciklama"]
#
# Ardindan:
#   ./scripts/distribute-ssh-keys.sh --cluster <ad>
#   ansible-playbook cluster-add.yml -e target_cluster=<ad> --ask-vault-pass
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"

banner "InfrastructureBuilder - Cluster Ekleme"

[[ -f "$INVENTORY_FILE" ]] || die "inventory.ini bulunamadi. Once ./scripts/generate-inventory.sh calistirin."
grep -q '^\[masters:children\]' "$INVENTORY_FILE" || die "inventory.ini'de [masters:children] grubu yok; dosya generate-inventory.sh formatinda degil."

if [[ $# -ge 3 ]]; then
    CLUSTER_NAME="$1"; MASTERS="$2"; WORKERS="$3"; CLUSTER_DESC="${4:-${1} ortami}"
else
    warn "[YENI CLUSTER BILGILERI]"
    read -r -p "Cluster adi (ornek: staging, dev, test): " CLUSTER_NAME
    read -r -p "Cluster aciklamasi [${CLUSTER_NAME} ortami]: " CLUSTER_DESC
    CLUSTER_DESC=${CLUSTER_DESC:-"${CLUSTER_NAME} ortami"}
    echo ""
    warn "[MASTER NODE'LAR - ${CLUSTER_NAME}]"
    read -r -p "Kac adet master node? [1]: " MASTER_COUNT; MASTER_COUNT=${MASTER_COUNT:-1}
    MASTERS=$(read_ip_list "Master" "$MASTER_COUNT")
    echo ""
    warn "[WORKER NODE'LAR - ${CLUSTER_NAME}]"
    read -r -p "Kac adet worker node? [1]: " WORKER_COUNT; WORKER_COUNT=${WORKER_COUNT:-1}
    WORKERS=$(read_ip_list "Worker" "$WORKER_COUNT")
fi

is_cluster_name "$CLUSTER_NAME" || die "Gecersiz cluster adi '${CLUSTER_NAME}' (kucuk harf/rakam, harfle baslamali)."
grep -q "^\[cluster_${CLUSTER_NAME}_masters\]" "$INVENTORY_FILE" && die "'${CLUSTER_NAME}' cluster'i zaten inventory'de tanimli."
validate_ip_list "Master" "$MASTERS"
validate_ip_list "Worker" "$WORKERS"

# -- Yedek --
cp "$INVENTORY_FILE" "${INVENTORY_FILE}.bak.$(date +%s)"

# -- Cluster blogunu ekle (dosya sonuna; INI'de sira onemsiz) --
info "inventory.ini guncelleniyor..."
{
    echo ""
    render_cluster_block "$CLUSTER_NAME" "$MASTERS" "$WORKERS"
} >> "$INVENTORY_FILE"

# -- Aggregated gruplara ekle --
sed -i "/^\[masters:children\]/a cluster_${CLUSTER_NAME}_masters" "$INVENTORY_FILE"
sed -i "/^\[workers:children\]/a cluster_${CLUSTER_NAME}_workers" "$INVENTORY_FILE"

# -- Cluster vars --
info "group_vars/cluster_${CLUSTER_NAME}.yml olusturuluyor..."
write_cluster_vars "$PROJECT_DIR" "$CLUSTER_NAME" "$CLUSTER_DESC" "add-cluster.sh"

# -- Ozet --
echo ""
ok "${BOLD}============================================"
ok "${BOLD} Cluster '${CLUSTER_NAME}' tanimlandi!"
ok "${BOLD}============================================"
echo ""
echo -e "  ${CYAN}Masters:${NC} ${MASTERS}"
echo -e "  ${CYAN}Workers:${NC} ${WORKERS}"
echo ""
warn "Sonraki adimlar:"
echo "  1. SSH key'i yeni sunuculara dagitin:"
echo "     ./scripts/distribute-ssh-keys.sh --cluster ${CLUSTER_NAME}"
echo "  2. Baglanti testi:"
echo "     ansible cluster_${CLUSTER_NAME} -m ping"
echo "  3. Cluster'i kurun:"
echo "     ansible-playbook cluster-add.yml -e target_cluster=${CLUSTER_NAME} --ask-vault-pass"
