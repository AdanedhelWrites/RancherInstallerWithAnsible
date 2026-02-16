#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Multi-Cluster Interaktif Inventory Olusturucu
# =============================================================================
# Bu script Rancher sunucusu uzerinde calistirilir.
# Rancher sunucusu ayni zamanda Ansible kontrol makinesidir.
# Birden fazla cluster tanimlanabilir.
#
# Kullanim:
#   chmod +x scripts/generate-inventory.sh
#   ./scripts/generate-inventory.sh
# =============================================================================

set -euo pipefail

# Renkler
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color
BOLD='\033[1m'

# Script dizini
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"

echo -e "${CYAN}${BOLD}"
echo "============================================"
echo " InfrastructureBuilder - Multi-Cluster"
echo " Inventory Olusturucu"
echo "============================================"
echo -e "${NC}"
echo -e "${BLUE}Bu script Rancher sunucusu uzerinde calistirilmaktadir.${NC}"
echo -e "${BLUE}Rancher sunucusu = Ansible kontrol makinesi (localhost)${NC}"
echo ""

# -- Rancher Sunucusunun Kendi IP'si --
echo -e "${YELLOW}[RANCHER SUNUCUSU (BU MAKINE)]${NC}"
DEFAULT_IP=$(hostname -I 2>/dev/null | awk '{print $1}' || echo "")
if [[ -n "$DEFAULT_IP" ]]; then
    read -p "Bu sunucunun ag IP adresi [${DEFAULT_IP}]: " RANCHER_IP
    RANCHER_IP=${RANCHER_IP:-$DEFAULT_IP}
else
    read -p "Bu sunucunun ag IP adresi: " RANCHER_IP
fi

if [[ -z "$RANCHER_IP" ]]; then
    echo -e "${RED}HATA: Rancher IP adresi bos olamaz!${NC}"
    exit 1
fi
echo -e "  Rancher URL: https://${RANCHER_IP}"

# -- SSH Ayarlari --
echo ""
echo -e "${YELLOW}[SSH AYARLARI (uzak sunucular icin)]${NC}"
read -p "SSH kullanici adi [ubuntu]: " SSH_USER
SSH_USER=${SSH_USER:-ubuntu}

read -p "SSH private key dosyasi [~/.ssh/cluster_key]: " SSH_KEY
SSH_KEY=${SSH_KEY:-~/.ssh/cluster_key}

# -- NFS Sunucusu --
echo ""
echo -e "${YELLOW}[NFS SUNUCUSU]${NC}"
read -p "NFS sunucu IP adresi: " NFS_IP

if [[ -z "$NFS_IP" ]]; then
    echo -e "${RED}HATA: NFS IP adresi bos olamaz!${NC}"
    exit 1
fi

read -p "NFS export dizini [/mnt/nfsdata]: " NFS_PATH
NFS_PATH=${NFS_PATH:-/mnt/nfsdata}

read -p "NFS izin verilen CIDR [10.0.0.0/24]: " NFS_CIDR
NFS_CIDR=${NFS_CIDR:-10.0.0.0/24}

# -- Cluster Sayisi --
echo ""
echo -e "${YELLOW}[CLUSTER TANIMLARI]${NC}"
read -p "Kac adet cluster olusturulacak? [1]: " CLUSTER_COUNT
CLUSTER_COUNT=${CLUSTER_COUNT:-1}

# Her cluster icin bilgileri topla
declare -a CLUSTER_NAMES
declare -a CLUSTER_MASTER_COUNTS
declare -a CLUSTER_WORKER_COUNTS
# Master ve worker IP'lerini cluster_index:node_index formatinda tutar
declare -A CLUSTER_MASTER_IPS
declare -A CLUSTER_WORKER_IPS

for ((c=0; c<CLUSTER_COUNT; c++)); do
    echo ""
    echo -e "${CYAN}--- Cluster $((c+1)) / ${CLUSTER_COUNT} ---${NC}"
    
    if [[ $c -eq 0 ]]; then
        read -p "  Cluster adi [production]: " cname
        cname=${cname:-production}
    elif [[ $c -eq 1 ]]; then
        read -p "  Cluster adi [staging]: " cname
        cname=${cname:-staging}
    else
        read -p "  Cluster adi: " cname
    fi
    
    if [[ -z "$cname" ]]; then
        echo -e "${RED}HATA: Cluster adi bos olamaz!${NC}"
        exit 1
    fi
    CLUSTER_NAMES+=("$cname")
    
    # Cluster prefix (inventory host name icin)
    prefix="${cname:0:4}"
    
    # Master node'lar
    read -p "  ${cname}: Kac adet master node? [1]: " mcount
    mcount=${mcount:-1}
    CLUSTER_MASTER_COUNTS+=("$mcount")
    
    for ((i=1; i<=mcount; i++)); do
        read -p "    Master $i IP adresi: " ip
        if [[ -z "$ip" ]]; then
            echo -e "${RED}HATA: Master IP adresi bos olamaz!${NC}"
            exit 1
        fi
        CLUSTER_MASTER_IPS["${c}:${i}"]="$ip"
    done
    
    # Worker node'lar
    read -p "  ${cname}: Kac adet worker node? [1]: " wcount
    wcount=${wcount:-1}
    CLUSTER_WORKER_COUNTS+=("$wcount")
    
    for ((i=1; i<=wcount; i++)); do
        read -p "    Worker $i IP adresi: " ip
        if [[ -z "$ip" ]]; then
            echo -e "${RED}HATA: Worker IP adresi bos olamaz!${NC}"
            exit 1
        fi
        CLUSTER_WORKER_IPS["${c}:${i}"]="$ip"
    done
done

# -- Inventory Dosyasini Olustur --
echo ""
echo -e "${BLUE}Inventory dosyasi olusturuluyor: ${INVENTORY_FILE}${NC}"

cat > "$INVENTORY_FILE" << HEADER
# =============================================================================
# InfrastructureBuilder - Multi-Cluster Ansible Inventory
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan olusturulmustur.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

# =========================
# RANCHER SERVER
# =========================
[rancher]
rancher1    ansible_host=127.0.0.1    ansible_connection=local    rancher_public_ip=${RANCHER_IP}

# =========================
# NFS SERVER
# =========================
[nfs]
nfs1        ansible_host=${NFS_IP}

HEADER

# Her cluster icin master ve worker gruplari
MASTERS_CHILDREN=""
WORKERS_CHILDREN=""
CLUSTERS_CHILDREN=""
CLUSTER_GROUPS=""

for ((c=0; c<CLUSTER_COUNT; c++)); do
    cname="${CLUSTER_NAMES[$c]}"
    prefix="${cname:0:4}"
    mcount="${CLUSTER_MASTER_COUNTS[$c]}"
    wcount="${CLUSTER_WORKER_COUNTS[$c]}"
    
    # Masters
    cat >> "$INVENTORY_FILE" << EOF
# =========================
# CLUSTER: ${cname}
# =========================
[cluster_${cname}_masters]
EOF
    
    for ((i=1; i<=mcount; i++)); do
        ip="${CLUSTER_MASTER_IPS["${c}:${i}"]}"
        printf "${prefix}-master%-3s ansible_host=%-18s node_name=${prefix}-master-%02d\n" "$i" "$ip" "$i" >> "$INVENTORY_FILE"
    done
    
    cat >> "$INVENTORY_FILE" << EOF

[cluster_${cname}_workers]
EOF
    
    for ((i=1; i<=wcount; i++)); do
        ip="${CLUSTER_WORKER_IPS["${c}:${i}"]}"
        printf "${prefix}-worker%-3s ansible_host=%-18s node_name=${prefix}-worker-%02d\n" "$i" "$ip" "$i" >> "$INVENTORY_FILE"
    done
    
    cat >> "$INVENTORY_FILE" << EOF

[cluster_${cname}_masters:vars]
cluster_config_file=clusters/${cname}

[cluster_${cname}_workers:vars]
cluster_config_file=clusters/${cname}

EOF
    
    MASTERS_CHILDREN="${MASTERS_CHILDREN}cluster_${cname}_masters\n"
    WORKERS_CHILDREN="${WORKERS_CHILDREN}cluster_${cname}_workers\n"
    CLUSTERS_CHILDREN="${CLUSTERS_CHILDREN}cluster_${cname}\n"
    CLUSTER_GROUPS="${CLUSTER_GROUPS}[cluster_${cname}:children]\ncluster_${cname}_masters\ncluster_${cname}_workers\n\n"
done

# Aggregated groups
cat >> "$INVENTORY_FILE" << AGGREGATED
# =============================================================================
# AGGREGATED GROUPS
# =============================================================================

[masters:children]
$(echo -e "$MASTERS_CHILDREN")
[workers:children]
$(echo -e "$WORKERS_CHILDREN")
[docker_hosts:children]
rancher
masters
workers

[k8s_nodes:children]
masters
workers

[all_nodes:children]
rancher
nfs
masters
workers

# =============================================================================
# CLUSTERS LISTESI
# =============================================================================
[clusters:children]
$(echo -e "$CLUSTERS_CHILDREN")
$(echo -e "$CLUSTER_GROUPS")
# =============================================================================
# SSH AYARLARI
# =============================================================================

[rancher:vars]
ansible_python_interpreter=/usr/bin/python3

[nfs:vars]
ansible_user=${SSH_USER}
ansible_ssh_private_key_file=${SSH_KEY}
ansible_python_interpreter=/usr/bin/python3

[masters:vars]
ansible_user=${SSH_USER}
ansible_ssh_private_key_file=${SSH_KEY}
ansible_python_interpreter=/usr/bin/python3

[workers:vars]
ansible_user=${SSH_USER}
ansible_ssh_private_key_file=${SSH_KEY}
ansible_python_interpreter=/usr/bin/python3
AGGREGATED

# -- rancher.yml guncelle --
RANCHER_VARS_FILE="${PROJECT_DIR}/group_vars/rancher.yml"
cat > "$RANCHER_VARS_FILE" << RANCHER_VARS
---
# =============================================================================
# Rancher Server Degiskenleri
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan guncellenmistir.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

rancher_version: "v2.12.2"
rancher_container_name: "rancher"
rancher_data_dir: "/opt/rancher"
rancher_http_port: 80
rancher_https_port: 443

rancher_bootstrap_password: "{{ vault_rancher_bootstrap_password | default('ChangeMe123!') }}"
rancher_admin_password: "{{ vault_rancher_admin_password | default('ChangeMe456!') }}"

rancher_server_url: "https://${RANCHER_IP}"

rancher_wait_timeout: 300
rancher_wait_delay: 10
rancher_telemetry: "out"
RANCHER_VARS

# -- nfs.yml guncelle --
NFS_VARS_FILE="${PROJECT_DIR}/group_vars/nfs.yml"
NFS_CLUSTER_PATHS=""
for ((c=0; c<CLUSTER_COUNT; c++)); do
    cname="${CLUSTER_NAMES[$c]}"
    NFS_CLUSTER_PATHS="${NFS_CLUSTER_PATHS}  - name: \"${cname}\"\n    subpath: \"${cname}\"\n"
done

cat > "$NFS_VARS_FILE" << NFS_VARS
---
# =============================================================================
# NFS Server Degiskenleri
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan guncellenmistir.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

nfs_path: "${NFS_PATH}"
nfs_allowed_cidr: "${NFS_CIDR}"
nfs_export_options: "rw,sync,no_root_squash,no_subtree_check"
nfs_server_ip: "{{ hostvars[groups['nfs'][0]]['ansible_host'] }}"

nfs_cluster_paths:
$(echo -e "$NFS_CLUSTER_PATHS")
nfs_server_packages:
  - nfs-kernel-server
  - nfs-common
  - portmap

nfs_client_packages:
  - nfs-common
  - cifs-utils
NFS_VARS

# -- Cluster config dosyalarini olustur --
CLUSTER_DIR="${PROJECT_DIR}/group_vars/clusters"
mkdir -p "$CLUSTER_DIR"

for ((c=0; c<CLUSTER_COUNT; c++)); do
    cname="${CLUSTER_NAMES[$c]}"
    cat > "${CLUSTER_DIR}/${cname}.yml" << CLUSTER_CFG
---
# =============================================================================
# Cluster: ${cname}
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan olusturulmustur.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

cluster_name: "${cname}"
cluster_description: "${cname} ortami"
cluster_nfs_subpath: "${cname}"
CLUSTER_CFG
done

# -- Ozet --
echo ""
echo -e "${GREEN}${BOLD}============================================${NC}"
echo -e "${GREEN}${BOLD} Inventory basariyla olusturuldu!${NC}"
echo -e "${GREEN}${BOLD}============================================${NC}"
echo ""
echo -e "  ${CYAN}Rancher (bu makine):${NC}  ${RANCHER_IP} (localhost)"
echo -e "  ${CYAN}NFS:${NC}                  ${NFS_IP} (${NFS_PATH})"
echo -e "  ${CYAN}Cluster sayisi:${NC}       ${CLUSTER_COUNT}"

for ((c=0; c<CLUSTER_COUNT; c++)); do
    cname="${CLUSTER_NAMES[$c]}"
    mcount="${CLUSTER_MASTER_COUNTS[$c]}"
    wcount="${CLUSTER_WORKER_COUNTS[$c]}"
    echo ""
    echo -e "  ${CYAN}Cluster: ${cname}${NC}"
    echo -e "    Masters: ${mcount} adet"
    for ((i=1; i<=mcount; i++)); do
        printf "      - %s-master-%02d: %s\n" "${cname:0:4}" "$i" "${CLUSTER_MASTER_IPS["${c}:${i}"]}"
    done
    echo -e "    Workers: ${wcount} adet"
    for ((i=1; i<=wcount; i++)); do
        printf "      - %s-worker-%02d: %s\n" "${cname:0:4}" "$i" "${CLUSTER_WORKER_IPS["${c}:${i}"]}"
    done
done

echo ""
echo -e "${YELLOW}Sonraki adimlar:${NC}"
echo ""
echo "  1. SSH key olusturun ve diger sunuculara kopyalayin:"
echo "     ssh-keygen -t rsa -b 4096 -f ${SSH_KEY} -N ''"
echo "     ssh-copy-id -i ${SSH_KEY} ${SSH_USER}@${NFS_IP}"
for ((c=0; c<CLUSTER_COUNT; c++)); do
    mcount="${CLUSTER_MASTER_COUNTS[$c]}"
    wcount="${CLUSTER_WORKER_COUNTS[$c]}"
    for ((i=1; i<=mcount; i++)); do
        echo "     ssh-copy-id -i ${SSH_KEY} ${SSH_USER}@${CLUSTER_MASTER_IPS["${c}:${i}"]}"
    done
    for ((i=1; i<=wcount; i++)); do
        echo "     ssh-copy-id -i ${SSH_KEY} ${SSH_USER}@${CLUSTER_WORKER_IPS["${c}:${i}"]}"
    done
done
echo ""
echo "  2. Sifrelerinizi ayarlayin:"
echo "     ansible-vault create group_vars/vault.yml"
echo "     # vault_rancher_bootstrap_password: \"GucluSifre123!\""
echo "     # vault_rancher_admin_password: \"GucluAdminSifre456!\""
echo ""
echo "  3. Baglanti testi yapin:"
echo "     ansible -i inventory.ini all -m ping"
echo ""
echo "  4. Kurulumu baslatin:"
echo "     ansible-playbook -i inventory.ini site.yml --ask-vault-pass"
echo ""
echo -e "${GREEN}============================================${NC}"
