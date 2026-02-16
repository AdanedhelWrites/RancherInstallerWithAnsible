#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Interaktif Inventory Olusturucu
# =============================================================================
# Bu script Rancher sunucusu uzerinde calistirilir.
# Rancher sunucusu ayni zamanda Ansible kontrol makinesidir.
# Diger sunucularin bilgilerini sorar ve inventory.ini olusturur.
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
echo " InfrastructureBuilder - Inventory Olusturucu"
echo "============================================"
echo -e "${NC}"
echo -e "${BLUE}Bu script Rancher sunucusu uzerinde calistirilmaktadir.${NC}"
echo -e "${BLUE}Rancher sunucusu = Ansible kontrol makinesi (localhost)${NC}"
echo ""

# -- Rancher Sunucusunun Kendi IP'si --
# Diger sunucularin Rancher'a erisebilmesi icin gercek IP gerekli
echo -e "${YELLOW}[RANCHER SUNUCUSU (BU MAKINE)]${NC}"

# Varsayilan IP'yi otomatik bul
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

# -- SSH Ayarlari (uzak sunucular icin) --
echo ""
echo -e "${YELLOW}[SSH AYARLARI (uzak sunucular icin)]${NC}"
read -p "SSH kullanici adi [ubuntu]: " SSH_USER
SSH_USER=${SSH_USER:-ubuntu}

read -p "SSH private key dosyasi [~/.ssh/id_rsa]: " SSH_KEY
SSH_KEY=${SSH_KEY:-~/.ssh/id_rsa}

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

# -- Master Node'lar --
echo ""
echo -e "${YELLOW}[MASTER NODE'LAR]${NC}"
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
echo -e "${YELLOW}[WORKER NODE'LAR]${NC}"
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

# -- Inventory Dosyasini Olustur --
echo ""
echo -e "${BLUE}Inventory dosyasi olusturuluyor: ${INVENTORY_FILE}${NC}"

cat > "$INVENTORY_FILE" << INVENTORY_HEADER
# =============================================================================
# InfrastructureBuilder - Ansible Inventory
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan olusturulmustur.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================
# Rancher sunucusu (bu makine) = Ansible kontrol makinesi
# ansible_connection=local ile SSH kullanmadan kendisine baglanir.
# rancher_public_ip: Diger sunucularin Rancher'a erisim IP'si
# =============================================================================

[rancher]
rancher1    ansible_host=127.0.0.1    ansible_connection=local    rancher_public_ip=${RANCHER_IP}

[nfs]
nfs1        ansible_host=${NFS_IP}

[masters]
INVENTORY_HEADER

for ((i=0; i<MASTER_COUNT; i++)); do
    num=$((i+1))
    printf "master%-5s ansible_host=%-18s node_name=master-%02d\n" "$num" "${MASTER_IPS[$i]}" "$num" >> "$INVENTORY_FILE"
done

cat >> "$INVENTORY_FILE" << INVENTORY_WORKERS

[workers]
INVENTORY_WORKERS

for ((i=0; i<WORKER_COUNT; i++)); do
    num=$((i+1))
    printf "worker%-5s ansible_host=%-18s node_name=worker-%02d\n" "$num" "${WORKER_IPS[$i]}" "$num" >> "$INVENTORY_FILE"
done

cat >> "$INVENTORY_FILE" << INVENTORY_FOOTER

# -- Grup Tanimlamalari --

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

# -- Uzak Sunucu Degiskenleri (SSH) --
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

# -- Rancher Sunucusu (localhost, SSH yok) --
[rancher:vars]
ansible_python_interpreter=/usr/bin/python3
INVENTORY_FOOTER

# -- rancher.yml guncelle (rancher_server_url icin gercek IP) --
RANCHER_VARS_FILE="${PROJECT_DIR}/group_vars/rancher.yml"
cat > "$RANCHER_VARS_FILE" << RANCHER_VARS
---
# =============================================================================
# Rancher Server Degiskenleri
# =============================================================================
# Bu dosya generate-inventory.sh tarafindan guncellenmistir.
# Tarih: $(date '+%Y-%m-%d %H:%M:%S')
# =============================================================================

# Rancher version
rancher_version: "v2.12.2"

# Rancher container ayarlari
rancher_container_name: "rancher"
rancher_data_dir: "/opt/rancher"
rancher_http_port: 80
rancher_https_port: 443

# Bootstrap sifresi - Ansible Vault ile sifrelenmeli
rancher_bootstrap_password: "{{ vault_rancher_bootstrap_password | default('ChangeMe123!') }}"
rancher_admin_password: "{{ vault_rancher_admin_password | default('ChangeMe456!') }}"

# Rancher server URL - diger sunucularin erisecegi gercek IP
rancher_server_url: "https://${RANCHER_IP}"

# Rancher API beklemesi (saniye)
rancher_wait_timeout: 300
rancher_wait_delay: 10

# Telemetry
rancher_telemetry: "out"
RANCHER_VARS

# -- NFS group_vars guncelle --
NFS_VARS_FILE="${PROJECT_DIR}/group_vars/nfs.yml"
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

nfs_server_packages:
  - nfs-kernel-server
  - nfs-common
  - portmap

nfs_client_packages:
  - nfs-common
  - cifs-utils
NFS_VARS

# -- Ozet --
echo ""
echo -e "${GREEN}${BOLD}============================================${NC}"
echo -e "${GREEN}${BOLD} Inventory basariyla olusturuldu!${NC}"
echo -e "${GREEN}${BOLD}============================================${NC}"
echo ""
echo -e "  ${CYAN}Rancher (bu makine):${NC}  ${RANCHER_IP} (localhost)"
echo -e "  ${CYAN}NFS:${NC}                  ${NFS_IP} (${NFS_PATH})"
echo -e "  ${CYAN}Masters:${NC}              ${MASTER_COUNT} adet"
for ((i=0; i<MASTER_COUNT; i++)); do
    printf "                        - master-%02d: %s\n" "$((i+1))" "${MASTER_IPS[$i]}"
done
echo -e "  ${CYAN}Workers:${NC}              ${WORKER_COUNT} adet"
for ((i=0; i<WORKER_COUNT; i++)); do
    printf "                        - worker-%02d: %s\n" "$((i+1))" "${WORKER_IPS[$i]}"
done
echo ""
echo -e "${YELLOW}Sonraki adimlar:${NC}"
echo ""
echo "  1. SSH key olusturun ve diger sunuculara kopyalayin:"
echo "     ssh-keygen -t rsa -b 4096 -f ~/.ssh/cluster_key -N ''"
echo "     ssh-copy-id -i ~/.ssh/cluster_key ${SSH_USER}@${NFS_IP}"
for ((i=0; i<MASTER_COUNT; i++)); do
    echo "     ssh-copy-id -i ~/.ssh/cluster_key ${SSH_USER}@${MASTER_IPS[$i]}"
done
for ((i=0; i<WORKER_COUNT; i++)); do
    echo "     ssh-copy-id -i ~/.ssh/cluster_key ${SSH_USER}@${WORKER_IPS[$i]}"
done
echo ""
echo "  2. Sifrelerinizi ayarlayin:"
echo "     ansible-vault create group_vars/vault.yml"
echo "     # Icine:"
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
