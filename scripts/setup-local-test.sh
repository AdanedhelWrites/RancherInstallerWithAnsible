#!/bin/bash
# =============================================================================
# setup-local-test.sh
# =============================================================================
# Vagrant test ortamini hazirlar:
#   1. SSH key'leri diger VM'lere dagitir
#   2. Test inventory dosyasini olusturur
#   3. Ansible baglanti testini calistirir
#   4. Vault dosyasini olusturur
#
# Bu scripti Rancher VM icinden calistirin:
#   vagrant ssh rancher
#   bash ~/infrastructure/scripts/setup-local-test.sh
# =============================================================================

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

PROJECT_DIR="$HOME/infrastructure"
KEY_FILE="$HOME/.ssh/cluster_key"
VAGRANT_PASS="vagrant"

echo -e "${CYAN}${BOLD}"
echo "========================================================"
echo "  InfrastructureBuilder - Local Test Ortami Kurulumu"
echo "========================================================"
echo -e "${NC}"

# --- 1. SSH Key Dagitimi ---
echo -e "${YELLOW}[1/4] SSH key'leri diger VM'lere dagitiliyor...${NC}"

NODES=("nfs:192.168.56.11" "master1:192.168.56.21" "worker1:192.168.56.31")

for entry in "${NODES[@]}"; do
    name="${entry%%:*}"
    ip="${entry##*:}"
    echo -n "  -> ${name} (${ip}) ... "
    sshpass -p "$VAGRANT_PASS" ssh-copy-id \
        -i "${KEY_FILE}.pub" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "vagrant@${ip}" 2>/dev/null && echo -e "${GREEN}OK${NC}" || echo -e "${RED}HATA${NC}"
done

echo ""
echo -e "${YELLOW}[1/4] SSH baglanti testi...${NC}"
for entry in "${NODES[@]}"; do
    name="${entry%%:*}"
    ip="${entry##*:}"
    echo -n "  -> ${name} ... "
    result=$(ssh -i "$KEY_FILE" -o BatchMode=yes -o ConnectTimeout=5 "vagrant@${ip}" "hostname" 2>/dev/null)
    if [[ -n "$result" ]]; then
        echo -e "${GREEN}${result}${NC}"
    else
        echo -e "${RED}BAGLANTI BASARISIZ${NC}"
        echo -e "${RED}HATA: ${name}'a SSH ile baglanilamiyor. VM'in calistigini kontrol edin.${NC}"
        exit 1
    fi
done

# --- 2. Test Inventory Olustur ---
echo ""
echo -e "${YELLOW}[2/4] Test inventory olusturuluyor...${NC}"

cat > "${PROJECT_DIR}/inventory.ini" << 'INVENTORY'
# =============================================================================
# InfrastructureBuilder - Vagrant Test Inventory
# =============================================================================
# Bu dosya setup-local-test.sh tarafindan olusturulmustur.
# Vagrant VM'leri icin ayarlanmistir (192.168.56.0/24)
# =============================================================================

[rancher]
rancher1    ansible_host=127.0.0.1    ansible_connection=local    rancher_public_ip=192.168.56.10

[nfs]
nfs1        ansible_host=192.168.56.11

[masters]
master1     ansible_host=192.168.56.21    node_name=master-01

[workers]
worker1     ansible_host=192.168.56.31    node_name=worker-01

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
ansible_user=vagrant
ansible_ssh_private_key_file=~/.ssh/cluster_key
ansible_python_interpreter=/usr/bin/python3

[masters:vars]
ansible_user=vagrant
ansible_ssh_private_key_file=~/.ssh/cluster_key
ansible_python_interpreter=/usr/bin/python3

[workers:vars]
ansible_user=vagrant
ansible_ssh_private_key_file=~/.ssh/cluster_key
ansible_python_interpreter=/usr/bin/python3

# -- Rancher (localhost) --
[rancher:vars]
ansible_python_interpreter=/usr/bin/python3
INVENTORY

echo -e "  ${GREEN}inventory.ini olusturuldu${NC}"

# --- 3. group_vars dosyalarini test ortamina gore guncelle ---
echo ""
echo -e "${YELLOW}[3/4] group_vars dosyalari guncelleniyor...${NC}"

# rancher.yml - Vagrant IP'leri ile
cat > "${PROJECT_DIR}/group_vars/rancher.yml" << 'RANCHER_VARS'
---
# Vagrant test ortami - Rancher degiskenleri
rancher_version: "v2.12.2"
rancher_container_name: "rancher"
rancher_data_dir: "/opt/rancher"
rancher_http_port: 80
rancher_https_port: 443
rancher_bootstrap_password: "{{ vault_rancher_bootstrap_password | default('TestSifre123!') }}"
rancher_admin_password: "{{ vault_rancher_admin_password | default('TestAdmin456!') }}"
rancher_server_url: "https://192.168.56.10"
rancher_wait_timeout: 300
rancher_wait_delay: 10
rancher_telemetry: "out"
RANCHER_VARS

# nfs.yml - Vagrant IP'leri ile
cat > "${PROJECT_DIR}/group_vars/nfs.yml" << 'NFS_VARS'
---
# Vagrant test ortami - NFS degiskenleri
nfs_path: "/mnt/nfsdata"
nfs_allowed_cidr: "192.168.56.0/24"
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

echo -e "  ${GREEN}rancher.yml guncellendi${NC}"
echo -e "  ${GREEN}nfs.yml guncellendi${NC}"

# --- 4. Vault olustur (test sifreleri) ---
echo ""
echo -e "${YELLOW}[4/4] Ansible Vault olusturuluyor...${NC}"

VAULT_FILE="${PROJECT_DIR}/group_vars/vault.yml"
if [ -f "$VAULT_FILE" ]; then
    echo -e "  ${CYAN}vault.yml zaten mevcut, atlaniyor.${NC}"
else
    # Test ortami icin sifrelenmemis vault (hiz icin)
    cat > "$VAULT_FILE" << 'VAULT'
---
# Vagrant test ortami - sifreler (production'da ansible-vault ile sifreleyin!)
vault_rancher_bootstrap_password: "TestBootstrap123!"
vault_rancher_admin_password: "TestAdmin456!"
VAULT
    echo -e "  ${GREEN}vault.yml olusturuldu (test sifreleri, sifrelenmemis)${NC}"
fi

# --- Ansible Ping Testi ---
echo ""
echo -e "${YELLOW}Ansible baglanti testi yapiliyor...${NC}"
echo ""
cd "$PROJECT_DIR"
ansible -i inventory.ini all -m ping

# --- Final ---
echo ""
echo -e "${GREEN}${BOLD}========================================================"
echo "  Test ortami hazir!"
echo "========================================================"
echo -e "${NC}"
echo -e "  ${CYAN}Rancher VM:${NC}   192.168.56.10 (bu makine, localhost)"
echo -e "  ${CYAN}NFS VM:${NC}       192.168.56.11"
echo -e "  ${CYAN}Master1 VM:${NC}   192.168.56.21"
echo -e "  ${CYAN}Worker1 VM:${NC}   192.168.56.31"
echo ""
echo -e "  ${CYAN}Rancher UI:${NC}   https://192.168.56.10 (kurulumdan sonra)"
echo ""
echo -e "${YELLOW}Kurulumu baslatmak icin:${NC}"
echo ""
echo "  cd ~/infrastructure"
echo "  ansible-playbook -i inventory.ini site.yml"
echo ""
echo -e "  (vault.yml sifrelenmemis, --ask-vault-pass gerekmez)"
echo ""
echo -e "${YELLOW}Belirli bir phase calistirmak icin:${NC}"
echo ""
echo "  ansible-playbook -i inventory.ini site.yml --tags phase1   # OS hazirlik"
echo "  ansible-playbook -i inventory.ini site.yml --tags phase2   # Docker"
echo "  ansible-playbook -i inventory.ini site.yml --tags phase4   # Rancher"
echo "  ansible-playbook -i inventory.ini site.yml --tags phase5   # K8s cluster"
echo "  ansible-playbook -i inventory.ini site.yml --tags phase6   # NFS server"
echo ""
echo -e "${GREEN}========================================================${NC}"
