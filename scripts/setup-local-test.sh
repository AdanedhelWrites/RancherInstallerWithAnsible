#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Vagrant (Hyper-V) Test Ortami Hazirligi
# =============================================================================
# Rancher VM icinde calistirilir (scripts/local-test.ps1 bunu otomatik yapar):
#   1. SSH key'i diger VM'lere dagitir (vagrant/vagrant)
#   2. Non-interaktif inventory uretir (tek cluster: production)
#   3. Rastgele sifrelerle test vault'unu yazar (sifrelenmemis, yalnizca VM'de)
#   4. ansible all -m ping
#
# Kullanim:
#   bash ~/infrastructure/scripts/setup-local-test.sh \
#     --nfs-ip 172.20.1.11 --master-ips 172.20.1.21 --worker-ips 172.20.1.31 [--rancher-ip X]
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

KEY_FILE="$HOME/.ssh/cluster_key"
VAGRANT_PASS="${VAGRANT_PASS:-vagrant}"
RANCHER_IP=""; NFS_IP=""; MASTER_IPS=""; WORKER_IPS=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --rancher-ip)  RANCHER_IP="$2"; shift 2 ;;
        --nfs-ip)      NFS_IP="$2"; shift 2 ;;
        --master-ips)  MASTER_IPS="$2"; shift 2 ;;
        --worker-ips)  WORKER_IPS="$2"; shift 2 ;;
        *) die "Bilinmeyen parametre: $1" ;;
    esac
done

banner "InfrastructureBuilder - Local Test Ortami (Hyper-V)"

RANCHER_IP=${RANCHER_IP:-$(hostname -I | awk '{print $1}')}
is_ip "$RANCHER_IP" || die "Rancher IP gecersiz: '$RANCHER_IP'"
is_ip "$NFS_IP" || die "--nfs-ip gerekli ve gecerli olmali."
validate_ip_list "Master" "$MASTER_IPS"
validate_ip_list "Worker" "$WORKER_IPS"

# Hyper-V Default Switch DHCP: test icin master IP'sinin /16'si yeterli
FIRST_MASTER="${MASTER_IPS%%,*}"
NFS_CIDR="$(echo "$FIRST_MASTER" | cut -d. -f1,2).0.0/16"

echo "  Rancher: ${RANCHER_IP}   NFS: ${NFS_IP}   Masters: ${MASTER_IPS}   Workers: ${WORKER_IPS}"
echo "  NFS CIDR: ${NFS_CIDR}"
echo ""

# --- 1. SSH key ---
[[ -f "$KEY_FILE" ]] || ssh-keygen -t ed25519 -f "$KEY_FILE" -N '' -q -C "ansible@rancher"

warn "[1/4] SSH key'leri diger VM'lere dagitiliyor..."
for ip in "$NFS_IP" ${MASTER_IPS//,/ } ${WORKER_IPS//,/ }; do
    echo -n "  -> ${ip} ... "
    sshpass -p "$VAGRANT_PASS" ssh-copy-id -i "${KEY_FILE}.pub" -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null "vagrant@${ip}" >/dev/null 2>&1 || true
    if ssh -i "$KEY_FILE" -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "vagrant@${ip}" hostname 2>/dev/null; then
        :
    else
        die "${ip} adresine SSH ile baglanilamiyor. VM'in calistigini ve IP'nin dogru oldugunu kontrol edin."
    fi
done

# --- 2. Inventory (non-interaktif) ---
echo ""
warn "[2/4] Inventory olusturuluyor..."
# shellcheck disable=SC2088  # tilde inventory'ye literal yazilir, Ansible acar
IB_RANCHER_IP="$RANCHER_IP" IB_NFS_IP="$NFS_IP" IB_SSH_USER="vagrant" IB_SSH_KEY="~/.ssh/cluster_key" \
IB_NFS_PATH="/mnt/nfsdata" IB_NFS_CIDR="$NFS_CIDR" \
IB_CLUSTERS="production=${MASTER_IPS}/${WORKER_IPS}" \
    bash "${SCRIPT_DIR}/generate-inventory.sh"

# --- 3. Vault (bu VM icin rastgele uretilir, sifrelenmemis) ---
echo ""
warn "[3/4] Test vault'u yaziliyor..."
VAULT_FILE="${PROJECT_DIR}/group_vars/all/vault.yml"
if [[ -f "$VAULT_FILE" ]]; then
    echo "  vault.yml zaten mevcut, atlaniyor."
else
    (
        umask 077
        {
            echo "---"
            echo "# Vagrant test ortami - rastgele uretildi (production'da ansible-vault kullanin!)"
            echo "vault_rancher_bootstrap_password: \"$(openssl rand -hex 16)\""
            echo "vault_rancher_admin_password: \"$(openssl rand -hex 16)\""
        } > "$VAULT_FILE"
    )
    echo "  vault.yml olusturuldu (rastgele sifreler, yalnizca bu VM'de)"
fi

# --- 4. Ping ---
echo ""
warn "[4/4] Ansible baglanti testi..."
cd "$PROJECT_DIR"
ansible all -m ping

echo ""
ok "${BOLD}Test ortami hazir.${NC}"
echo "  Rancher UI (kurulumdan sonra): https://${RANCHER_IP}"
echo "  Kurulum: cd ~/infrastructure && ansible-playbook site.yml"
