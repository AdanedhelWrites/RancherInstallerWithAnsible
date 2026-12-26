#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Kontrol Makinesi (Rancher sunucusu) Hazirligi
# =============================================================================
# Rancher sunucusunda bir kez calistirilir:
#   1. Ansible (resmi PPA), sshpass, git, jq kurar
#   2. Gerekli collection'lari dogrular
#   3. ~/.ssh/cluster_key (ed25519) olusturur
#   4. Passwordless sudo'yu kontrol eder
#
# Kullanim:
#   sudo apt-get update && sudo apt-get install -y git
#   git clone <REPO_URL> InfrastructureBuilder && cd InfrastructureBuilder
#   ./scripts/bootstrap-control-node.sh
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
# shellcheck source=scripts/lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

KEY_FILE="${SSH_KEY_FILE:-$HOME/.ssh/cluster_key}"

banner "InfrastructureBuilder - Kontrol Makinesi Hazirligi"

[[ "$(id -u)" -ne 0 ]] || die "Bu scripti root olarak degil, sudo yetkili normal kullanici ile calistirin."

# -- Passwordless sudo --
if sudo -n true 2>/dev/null; then
    ok "[1/4] Passwordless sudo: OK"
else
    warn "[1/4] Passwordless sudo yok. Ansible (become) icin gerekli."
    echo "      Eklemek icin: echo \"$USER ALL=(ALL) NOPASSWD:ALL\" | sudo tee /etc/sudoers.d/$USER"
    die "Passwordless sudo ayarlayip tekrar calistirin."
fi

# -- Ansible --
info "[2/4] Ansible kuruluyor..."
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq software-properties-common git jq curl sshpass python3 >/dev/null
if ! command -v ansible >/dev/null 2>&1; then
    sudo add-apt-repository -y ppa:ansible/ansible >/dev/null
    sudo apt-get update -qq
    sudo apt-get install -y -qq ansible >/dev/null
fi
ok "      $(ansible --version | head -1)"

# -- Collection'lar --
info "[3/4] Ansible collection'lari kontrol ediliyor..."
for col in ansible.posix community.general; do
    if ansible-galaxy collection list 2>/dev/null | grep -q "^${col} "; then
        echo "      ${col}: OK"
    else
        ansible-galaxy collection install -r "${PROJECT_DIR}/requirements.yml" >/dev/null
        echo "      ${col}: kuruldu"
    fi
done

# -- SSH key --
info "[4/4] SSH key kontrol ediliyor..."
mkdir -p "$(dirname "$KEY_FILE")"
chmod 700 "$(dirname "$KEY_FILE")"
if [[ -f "$KEY_FILE" ]]; then
    echo "      Mevcut key kullaniliyor: ${KEY_FILE}"
else
    ssh-keygen -t ed25519 -f "$KEY_FILE" -N '' -q -C "ansible@$(hostname)"
    echo "      Olusturuldu: ${KEY_FILE}"
fi

echo ""
ok "${BOLD}Kontrol makinesi hazir.${NC}"
echo ""
warn "Sonraki adimlar:"
echo "  1. ./scripts/generate-inventory.sh"
echo "  2. ./scripts/distribute-ssh-keys.sh --password"
echo "  3. ansible-vault create group_vars/all/vault.yml   (ornek: group_vars/all/vault.yml.example)"
echo "  4. ansible all -m ping"
echo "  5. ansible-playbook site.yml --ask-vault-pass"
