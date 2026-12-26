#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Ortak shell fonksiyonlari (source edilir)
# =============================================================================

# Renkler
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

info()  { echo -e "${BLUE}$*${NC}"; }
ok()    { echo -e "${GREEN}$*${NC}"; }
warn()  { echo -e "${YELLOW}$*${NC}"; }
die()   { echo -e "${RED}HATA: $*${NC}" >&2; exit 1; }

banner() {
    echo -e "${CYAN}${BOLD}"
    echo "============================================"
    echo " $*"
    echo "============================================"
    echo -e "${NC}"
}

# IPv4 dogrulama
is_ip() {
    local ip="$1"
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    read -ra o <<< "$ip"
    for n in "${o[@]}"; do (( n <= 255 )) || return 1; done
    return 0
}

# Cluster adi: kucuk harf ve rakam (Rancher DNS-1123 + Ansible grup adi uyumu)
is_cluster_name() {
    [[ "$1" =~ ^[a-z][a-z0-9]{0,30}$ ]]
}

# Inventory'ye bir cluster blogu yazar (stdout'a)
#   $1 cluster adi, $2 master IP listesi (virgul), $3 worker IP listesi (virgul)
render_cluster_block() {
    local cname="$1" masters="$2" workers="$3"
    local i ip
    echo "# ========================="
    echo "# CLUSTER: ${cname}"
    echo "# ========================="
    echo "[cluster_${cname}_masters]"
    i=0
    IFS=',' read -ra arr <<< "$masters"
    for ip in "${arr[@]}"; do
        i=$((i+1))
        printf "%-24s ansible_host=%-18s node_name=%s-master-%02d\n" "${cname}-master${i}" "$ip" "$cname" "$i"
    done
    echo ""
    echo "[cluster_${cname}_workers]"
    i=0
    IFS=',' read -ra arr <<< "$workers"
    for ip in "${arr[@]}"; do
        i=$((i+1))
        printf "%-24s ansible_host=%-18s node_name=%s-worker-%02d\n" "${cname}-worker${i}" "$ip" "$cname" "$i"
    done
    echo ""
    echo "[cluster_${cname}:children]"
    echo "cluster_${cname}_masters"
    echo "cluster_${cname}_workers"
    echo ""
}

# group_vars/cluster_<ad>.yml yazar
#   $1 proje dizini, $2 cluster adi, $3 aciklama, $4 olusturan script adi
write_cluster_vars() {
    local project_dir="$1" cname="$2" desc="$3" origin="$4"
    cat > "${project_dir}/group_vars/cluster_${cname}.yml" << EOF
---
# =============================================================================
# Cluster: ${cname}
# =============================================================================
# ${origin} tarafindan olusturuldu: $(date '+%Y-%m-%d %H:%M:%S')
# Bu dosya inventory'deki cluster_${cname} grubuna otomatik uygulanir.
#
# Opsiyonel override'lar (global degerler group_vars/all/kubernetes.yml):
#   kubernetes_version: "v1.35.10+rke2r1"
#   cni_plugin: "calico"
# =============================================================================

cluster_name: "${cname}"
cluster_description: "${desc}"
cluster_nfs_subpath: "${cname}"
EOF
}

# Virgulle ayrilmis IP listesini dogrular
validate_ip_list() {
    local label="$1" list="$2" ip
    [[ -n "$list" ]] || die "${label} IP listesi bos olamaz."
    IFS=',' read -ra arr <<< "$list"
    for ip in "${arr[@]}"; do
        is_ip "$ip" || die "${label}: gecersiz IP '${ip}'"
    done
}

# Interaktif IP listesi okur: $1 etiket, $2 adet -> stdout virgullu liste
read_ip_list() {
    local label="$1" count="$2" i ip list=""
    for ((i=1; i<=count; i++)); do
        while true; do
            read -r -p "    ${label} ${i} IP adresi: " ip
            if is_ip "$ip"; then break; fi
            echo -e "    ${RED}Gecersiz IP, tekrar girin.${NC}" >&2
        done
        list="${list:+${list},}${ip}"
    done
    echo "$list"
}
