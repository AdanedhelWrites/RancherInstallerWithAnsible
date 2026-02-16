#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Mevcut Altyapiya Cluster Ekleme Wizard
# =============================================================================
# Bu script mevcut inventory.ini, group_vars/nfs.yml ve
# group_vars/clusters/<name>.yml dosyalarini guncelleyerek
# yeni bir cluster tanimlar.
#
# Kullanim:
#   chmod +x scripts/add-cluster.sh
#   ./scripts/add-cluster.sh
#
# Ardindan:
#   ansible-playbook -i inventory.ini cluster-add.yml \
#     --extra-vars "target_cluster=<CLUSTER_ADI>" --ask-vault-pass
# =============================================================================

set -euo pipefail

# Renkler
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

# Script dizini
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"
NFS_VARS_FILE="${PROJECT_DIR}/group_vars/nfs.yml"
CLUSTER_DIR="${PROJECT_DIR}/group_vars/clusters"

echo -e "${CYAN}${BOLD}"
echo "============================================"
echo " InfrastructureBuilder - Cluster Ekleme"
echo "============================================"
echo -e "${NC}"

# Kontrol: inventory.ini var mi?
if [[ ! -f "$INVENTORY_FILE" ]]; then
    echo -e "${RED}HATA: inventory.ini bulunamadi!${NC}"
    echo "Once ./scripts/generate-inventory.sh calistirin."
    exit 1
fi

# -- Cluster Bilgileri --
echo -e "${YELLOW}[YENI CLUSTER BILGILERI]${NC}"
read -p "Cluster adi (ornek: staging, dev, test): " CLUSTER_NAME

if [[ -z "$CLUSTER_NAME" ]]; then
    echo -e "${RED}HATA: Cluster adi bos olamaz!${NC}"
    exit 1
fi

# Cluster zaten var mi?
if grep -q "\[cluster_${CLUSTER_NAME}_masters\]" "$INVENTORY_FILE" 2>/dev/null; then
    echo -e "${RED}HATA: '${CLUSTER_NAME}' cluster'i zaten inventory'de tanimli!${NC}"
    exit 1
fi

PREFIX="${CLUSTER_NAME:0:4}"

read -p "Cluster aciklamasi [${CLUSTER_NAME} ortami]: " CLUSTER_DESC
CLUSTER_DESC=${CLUSTER_DESC:-"${CLUSTER_NAME} ortami"}

# SSH ayarlarini mevcut inventory'den oku
SSH_USER=$(grep -A1 '^\[masters:vars\]' "$INVENTORY_FILE" | grep 'ansible_user=' | sed 's/.*ansible_user=//' || echo "ubuntu")
SSH_KEY=$(grep -A2 '^\[masters:vars\]' "$INVENTORY_FILE" | grep 'ansible_ssh_private_key_file=' | sed 's/.*ansible_ssh_private_key_file=//' || echo "~/.ssh/cluster_key")

echo -e "  SSH kullanici: ${SSH_USER}"
echo -e "  SSH key: ${SSH_KEY}"

# -- Master Node'lar --
echo ""
echo -e "${YELLOW}[MASTER NODE'LAR - ${CLUSTER_NAME}]${NC}"
read -p "Kac adet master node? [1]: " MASTER_COUNT
MASTER_COUNT=${MASTER_COUNT:-1}

declare -a MASTER_IPS
for ((i=1; i<=MASTER_COUNT; i++)); do
    read -p "  Master $i IP adresi: " ip
    if [[ -z "$ip" ]]; then
        echo -e "${RED}HATA: Master IP adresi bos olamaz!${NC}"
        exit 1
    fi
    MASTER_IPS+=("$ip")
done

# -- Worker Node'lar --
echo ""
echo -e "${YELLOW}[WORKER NODE'LAR - ${CLUSTER_NAME}]${NC}"
read -p "Kac adet worker node? [1]: " WORKER_COUNT
WORKER_COUNT=${WORKER_COUNT:-1}

declare -a WORKER_IPS
for ((i=1; i<=WORKER_COUNT; i++)); do
    read -p "  Worker $i IP adresi: " ip
    if [[ -z "$ip" ]]; then
        echo -e "${RED}HATA: Worker IP adresi bos olamaz!${NC}"
        exit 1
    fi
    WORKER_IPS+=("$ip")
done

# -- Yedek Al --
echo ""
echo -e "${BLUE}Yedek aliniyor...${NC}"
cp "$INVENTORY_FILE" "${INVENTORY_FILE}.bak.$(date +%s)"
cp "$NFS_VARS_FILE" "${NFS_VARS_FILE}.bak.$(date +%s)"

# -- inventory.ini'ye Cluster Gruplari Ekle --
echo -e "${BLUE}inventory.ini guncelleniyor...${NC}"

# Cluster node tanimlari - AGGREGATED GROUPS'dan once ekle
CLUSTER_BLOCK="# =========================
# CLUSTER: ${CLUSTER_NAME}
# =========================
[cluster_${CLUSTER_NAME}_masters]
"

for ((i=0; i<MASTER_COUNT; i++)); do
    num=$((i+1))
    CLUSTER_BLOCK+=$(printf "${PREFIX}-master%-3s ansible_host=%-18s node_name=${PREFIX}-master-%02d\n" "$num" "${MASTER_IPS[$i]}" "$num")
    CLUSTER_BLOCK+=$'\n'
done

CLUSTER_BLOCK+="
[cluster_${CLUSTER_NAME}_workers]
"

for ((i=0; i<WORKER_COUNT; i++)); do
    num=$((i+1))
    CLUSTER_BLOCK+=$(printf "${PREFIX}-worker%-3s ansible_host=%-18s node_name=${PREFIX}-worker-%02d\n" "$num" "${WORKER_IPS[$i]}" "$num")
    CLUSTER_BLOCK+=$'\n'
done

CLUSTER_BLOCK+="
[cluster_${CLUSTER_NAME}_masters:vars]
cluster_config_file=clusters/${CLUSTER_NAME}

[cluster_${CLUSTER_NAME}_workers:vars]
cluster_config_file=clusters/${CLUSTER_NAME}
"

# AGGREGATED GROUPS satirindan hemen once ekle
sed -i "/^# =*$/,/^# AGGREGATED GROUPS/{
    /^# AGGREGATED GROUPS/i\\
${CLUSTER_BLOCK}
}" "$INVENTORY_FILE" 2>/dev/null || {
    # sed basarisiz olursa fallback: dosyanin sonuna ekle bilgi mesajla
    echo -e "${YELLOW}UYARI: Otomatik ekleme basarisiz, dosya sonuna ekleniyor.${NC}"
    echo "" >> "$INVENTORY_FILE"
    echo "$CLUSTER_BLOCK" >> "$INVENTORY_FILE"
}

# masters:children'a ekle
sed -i "/^\[masters:children\]/a cluster_${CLUSTER_NAME}_masters" "$INVENTORY_FILE"

# workers:children'a ekle
sed -i "/^\[workers:children\]/a cluster_${CLUSTER_NAME}_workers" "$INVENTORY_FILE"

# clusters:children'a ekle
sed -i "/^\[clusters:children\]/a cluster_${CLUSTER_NAME}" "$INVENTORY_FILE"

# Birlesik cluster grubu ekle (clusters:children'dan sonra uygun yere)
echo "" >> "$INVENTORY_FILE"
echo "[cluster_${CLUSTER_NAME}:children]" >> "$INVENTORY_FILE"
echo "cluster_${CLUSTER_NAME}_masters" >> "$INVENTORY_FILE"
echo "cluster_${CLUSTER_NAME}_workers" >> "$INVENTORY_FILE"

# -- nfs.yml'ye cluster path ekle --
echo -e "${BLUE}group_vars/nfs.yml guncelleniyor...${NC}"

# nfs_cluster_paths listesine ekle
sed -i "/^nfs_cluster_paths:/a\\  - name: \"${CLUSTER_NAME}\"\n    subpath: \"${CLUSTER_NAME}\"" "$NFS_VARS_FILE"

# -- Cluster config dosyasi olustur --
echo -e "${BLUE}group_vars/clusters/${CLUSTER_NAME}.yml olusturuluyor...${NC}"
mkdir -p "$CLUSTER_DIR"

cat > "${CLUSTER_DIR}/${CLUSTER_NAME}.yml" << CLUSTER_CFG
---
# =============================================================================
# Cluster: ${CLUSTER_NAME}
# =============================================================================
# Bu dosya add-cluster.sh tarafindan olusturulmustur.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

cluster_name: "${CLUSTER_NAME}"
cluster_description: "${CLUSTER_DESC}"
cluster_nfs_subpath: "${CLUSTER_NAME}"
CLUSTER_CFG

# -- site.yml Uyarisi --
echo ""
echo -e "${YELLOW}${BOLD}ONEMLI: site.yml guncellenmesi gerekiyor!${NC}"
echo -e "${YELLOW}Yeni cluster icin site.yml'ye Phase 5a/5b/5c/8 play'lerini${NC}"
echo -e "${YELLOW}manuel olarak eklemeniz veya cluster-add.yml kullanmaniz gerekir.${NC}"

# -- Ozet --
echo ""
echo -e "${GREEN}${BOLD}============================================${NC}"
echo -e "${GREEN}${BOLD} Cluster '${CLUSTER_NAME}' basariyla tanimlandi!${NC}"
echo -e "${GREEN}${BOLD}============================================${NC}"
echo ""
echo -e "  ${CYAN}Cluster:${NC}   ${CLUSTER_NAME}"
echo -e "  ${CYAN}Masters:${NC}   ${MASTER_COUNT} adet"
for ((i=0; i<MASTER_COUNT; i++)); do
    printf "    - ${PREFIX}-master-%02d: %s\n" "$((i+1))" "${MASTER_IPS[$i]}"
done
echo -e "  ${CYAN}Workers:${NC}   ${WORKER_COUNT} adet"
for ((i=0; i<WORKER_COUNT; i++)); do
    printf "    - ${PREFIX}-worker-%02d: %s\n" "$((i+1))" "${WORKER_IPS[$i]}"
done
echo ""
echo -e "${YELLOW}Sonraki adimlar:${NC}"
echo ""
echo "  1. SSH key'i yeni sunuculara kopyalayin:"
for ((i=0; i<MASTER_COUNT; i++)); do
    echo "     ssh-copy-id -i ${SSH_KEY} ${SSH_USER}@${MASTER_IPS[$i]}"
done
for ((i=0; i<WORKER_COUNT; i++)); do
    echo "     ssh-copy-id -i ${SSH_KEY} ${SSH_USER}@${WORKER_IPS[$i]}"
done
echo ""
echo "  2. Baglanti testi yapin:"
echo "     ansible -i inventory.ini cluster_${CLUSTER_NAME} -m ping"
echo ""
echo "  3. Cluster'i kur:"
echo "     ansible-playbook -i inventory.ini cluster-add.yml \\"
echo "       --extra-vars \"target_cluster=${CLUSTER_NAME}\" --ask-vault-pass"
echo ""
echo -e "${GREEN}============================================${NC}"
