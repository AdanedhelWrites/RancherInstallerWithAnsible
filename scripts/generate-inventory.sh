#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Multi-Cluster Inventory Olusturucu
# =============================================================================
# Rancher sunucusu (Ansible kontrol makinesi) uzerinde calistirilir.
# inventory.ini, group_vars/cluster_<ad>.yml dosyalarini olusturur ve
# group_vars/all/nfs.yml icindeki nfs_path / nfs_allowed_cidr degerlerini gunceller.
#
# INTERAKTIF:
#   ./scripts/generate-inventory.sh
#
# NON-INTERAKTIF (env degiskenleri; IB_CLUSTERS tanimliysa soru sorulmaz):
#   IB_RANCHER_IP=10.0.0.10 IB_NFS_IP=10.0.0.15 \
#   IB_CLUSTERS="production=10.0.0.11,10.0.0.12,10.0.0.13/10.0.0.21,10.0.0.22;staging=10.0.0.31/10.0.0.41" \
#   IB_SSH_USER=ubuntu IB_SSH_KEY=~/.ssh/cluster_key IB_NFS_PATH=/mnt/nfsdata IB_NFS_CIDR=10.0.0.0/24 \
#   ./scripts/generate-inventory.sh
#
#   IB_CLUSTERS formati: <ad>=<master-ip,...>/<worker-ip,...>[;<ad>=...]
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

INVENTORY_FILE="${PROJECT_DIR}/inventory.ini"
NFS_VARS_FILE="${PROJECT_DIR}/group_vars/all/nfs.yml"

banner "InfrastructureBuilder - Inventory Olusturucu"

NONINTERACTIVE=false
[[ -n "${IB_CLUSTERS:-}" ]] && NONINTERACTIVE=true

# -----------------------------------------------------------------------------
# Girdi toplama
# -----------------------------------------------------------------------------
RANCHER_IP="${IB_RANCHER_IP:-}"
SSH_USER="${IB_SSH_USER:-ubuntu}"
SSH_KEY="${IB_SSH_KEY:-~/.ssh/cluster_key}"
NFS_IP="${IB_NFS_IP:-}"
NFS_PATH="${IB_NFS_PATH:-/mnt/nfsdata}"
NFS_CIDR="${IB_NFS_CIDR:-10.0.0.0/24}"

declare -a CLUSTER_NAMES=()
declare -A CLUSTER_MASTERS=()
declare -A CLUSTER_WORKERS=()

if $NONINTERACTIVE; then
    info "Non-interaktif mod (IB_* env degiskenleri)"
    [[ -n "$RANCHER_IP" ]] || die "IB_RANCHER_IP gerekli."
    [[ -n "$NFS_IP" ]] || die "IB_NFS_IP gerekli."
    is_ip "$RANCHER_IP" || die "IB_RANCHER_IP gecersiz: $RANCHER_IP"
    is_ip "$NFS_IP" || die "IB_NFS_IP gecersiz: $NFS_IP"

    IFS=';' read -ra defs <<< "$IB_CLUSTERS"
    for def in "${defs[@]}"; do
        [[ -n "$def" ]] || continue
        cname="${def%%=*}"
        rest="${def#*=}"
        masters="${rest%%/*}"
        workers="${rest#*/}"
        is_cluster_name "$cname" || die "Gecersiz cluster adi '${cname}' (kucuk harf/rakam, harfle baslamali)."
        [[ "$rest" == */* ]] || die "Cluster '${cname}': format <ad>=<masters>/<workers> olmali."
        validate_ip_list "${cname} master" "$masters"
        validate_ip_list "${cname} worker" "$workers"
        CLUSTER_NAMES+=("$cname")
        CLUSTER_MASTERS["$cname"]="$masters"
        CLUSTER_WORKERS["$cname"]="$workers"
    done
    [[ ${#CLUSTER_NAMES[@]} -gt 0 ]] || die "IB_CLUSTERS en az bir cluster icermeli."
else
    info "Bu script Rancher sunucusu uzerinde calistirilmaktadir."
    info "Rancher sunucusu = Ansible kontrol makinesi (localhost)"
    echo ""

    warn "[RANCHER SUNUCUSU (BU MAKINE)]"
    DEFAULT_IP=$(hostname -I 2>/dev/null | awk '{print $1}' || echo "")
    read -r -p "Bu sunucunun ag IP adresi [${DEFAULT_IP}]: " RANCHER_IP
    RANCHER_IP=${RANCHER_IP:-$DEFAULT_IP}
    is_ip "$RANCHER_IP" || die "Rancher IP gecersiz: '$RANCHER_IP'"
    echo "  Rancher URL: https://${RANCHER_IP}"

    echo ""
    warn "[SSH AYARLARI (uzak sunucular icin)]"
    read -r -p "SSH kullanici adi [${SSH_USER}]: " input; SSH_USER=${input:-$SSH_USER}
    read -r -p "SSH private key dosyasi [${SSH_KEY}]: " input; SSH_KEY=${input:-$SSH_KEY}

    echo ""
    warn "[NFS SUNUCUSU]"
    while true; do
        read -r -p "NFS sunucu IP adresi: " NFS_IP
        is_ip "$NFS_IP" && break
        echo -e "  ${RED}Gecersiz IP.${NC}"
    done
    read -r -p "NFS export dizini [${NFS_PATH}]: " input; NFS_PATH=${input:-$NFS_PATH}
    read -r -p "NFS izin verilen CIDR [${NFS_CIDR}]: " input; NFS_CIDR=${input:-$NFS_CIDR}

    echo ""
    warn "[CLUSTER TANIMLARI]"
    read -r -p "Kac adet cluster olusturulacak? [1]: " CLUSTER_COUNT
    CLUSTER_COUNT=${CLUSTER_COUNT:-1}

    for ((c=0; c<CLUSTER_COUNT; c++)); do
        echo ""
        echo -e "${CYAN}--- Cluster $((c+1)) / ${CLUSTER_COUNT} ---${NC}"
        default_name=""
        [[ $c -eq 0 ]] && default_name="production"
        [[ $c -eq 1 ]] && default_name="staging"
        while true; do
            read -r -p "  Cluster adi${default_name:+ [$default_name]}: " cname
            cname=${cname:-$default_name}
            if ! is_cluster_name "$cname"; then
                echo -e "  ${RED}Gecersiz ad (kucuk harf/rakam, harfle baslamali).${NC}"; continue
            fi
            if [[ " ${CLUSTER_NAMES[*]} " == *" ${cname} "* ]]; then
                echo -e "  ${RED}'${cname}' zaten tanimli.${NC}"; continue
            fi
            break
        done
        read -r -p "  ${cname}: Kac adet master node? [1]: " mcount; mcount=${mcount:-1}
        masters=$(read_ip_list "Master" "$mcount")
        read -r -p "  ${cname}: Kac adet worker node? [1]: " wcount; wcount=${wcount:-1}
        workers=$(read_ip_list "Worker" "$wcount")
        CLUSTER_NAMES+=("$cname")
        CLUSTER_MASTERS["$cname"]="$masters"
        CLUSTER_WORKERS["$cname"]="$workers"
    done
fi

# -----------------------------------------------------------------------------
# inventory.ini
# -----------------------------------------------------------------------------
echo ""
info "Inventory dosyasi olusturuluyor: ${INVENTORY_FILE}"
[[ -f "$INVENTORY_FILE" ]] && cp "$INVENTORY_FILE" "${INVENTORY_FILE}.bak.$(date +%s)"

{
cat << HEADER
# =============================================================================
# InfrastructureBuilder - Multi-Cluster Ansible Inventory
# =============================================================================
# generate-inventory.sh tarafindan olusturuldu: $(date '+%Y-%m-%d %H:%M:%S')
# Sozlesme (ADR-0005): her cluster icin cluster_<ad>_masters, cluster_<ad>_workers,
# cluster_<ad>:children gruplari + group_vars/cluster_<ad>.yml
# =============================================================================

# =========================
# RANCHER SERVER (bu makine)
# =========================
[rancher]
rancher1    ansible_host=127.0.0.1    ansible_connection=local    rancher_public_ip=${RANCHER_IP}

# =========================
# NFS SERVER
# =========================
[nfs]
nfs1        ansible_host=${NFS_IP}

HEADER

for cname in "${CLUSTER_NAMES[@]}"; do
    render_cluster_block "$cname" "${CLUSTER_MASTERS[$cname]}" "${CLUSTER_WORKERS[$cname]}"
done

cat << 'AGG_HEADER'
# =============================================================================
# AGGREGATED GROUPS (add-cluster.sh yeni cluster'lari buraya otomatik ekler)
# =============================================================================
[masters:children]
AGG_HEADER
for cname in "${CLUSTER_NAMES[@]}"; do echo "cluster_${cname}_masters"; done
echo ""
echo "[workers:children]"
for cname in "${CLUSTER_NAMES[@]}"; do echo "cluster_${cname}_workers"; done

cat << SSH_VARS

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
SSH_VARS
} > "$INVENTORY_FILE"

# -----------------------------------------------------------------------------
# group_vars/all/nfs.yml (sadece iki deger guncellenir)
# -----------------------------------------------------------------------------
info "group_vars/all/nfs.yml guncelleniyor (nfs_path, nfs_allowed_cidr)"
sed -i "s|^nfs_path:.*|nfs_path: \"${NFS_PATH}\"|" "$NFS_VARS_FILE"
sed -i "s|^nfs_allowed_cidr:.*|nfs_allowed_cidr: \"${NFS_CIDR}\"|" "$NFS_VARS_FILE"

# -----------------------------------------------------------------------------
# group_vars/cluster_<ad>.yml
# -----------------------------------------------------------------------------
for cname in "${CLUSTER_NAMES[@]}"; do
    info "group_vars/cluster_${cname}.yml olusturuluyor"
    write_cluster_vars "$PROJECT_DIR" "$cname" "${cname} ortami" "generate-inventory.sh"
done

# -----------------------------------------------------------------------------
# Ozet
# -----------------------------------------------------------------------------
echo ""
ok "${BOLD}============================================"
ok "${BOLD} Inventory basariyla olusturuldu!"
ok "${BOLD}============================================"
echo ""
echo -e "  ${CYAN}Rancher (bu makine):${NC}  ${RANCHER_IP}"
echo -e "  ${CYAN}NFS:${NC}                  ${NFS_IP} (${NFS_PATH}, ${NFS_CIDR})"
echo -e "  ${CYAN}Cluster sayisi:${NC}       ${#CLUSTER_NAMES[@]}"
for cname in "${CLUSTER_NAMES[@]}"; do
    echo -e "    ${CYAN}${cname}:${NC} masters=${CLUSTER_MASTERS[$cname]} workers=${CLUSTER_WORKERS[$cname]}"
done

if ! $NONINTERACTIVE; then
    echo ""
    warn "Sonraki adimlar:"
    echo "  1. SSH key'i tum sunuculara dagitin:   ./scripts/distribute-ssh-keys.sh"
    echo "  2. Sifreleri ayarlayin:                 ansible-vault create group_vars/all/vault.yml"
    echo "     (ornek: group_vars/all/vault.yml.example)"
    echo "  3. Baglanti testi:                      ansible all -m ping"
    echo "  4. Kurulum:                             ansible-playbook site.yml --ask-vault-pass"
fi
