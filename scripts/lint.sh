#!/bin/bash
# =============================================================================
# InfrastructureBuilder - Lint ve Syntax Kontrolu
# =============================================================================
# Ansible kurulu degilse Docker image'i (tools/lint.Dockerfile) icinde calisir.
# CI (.github/workflows/lint.yml) ayni kontrolleri dogrudan calistirir.
#
# Kullanim:
#   ./scripts/lint.sh            # Docker ile (veya lokal ansible varsa dogrudan)
#   ./scripts/lint.sh --local    # Docker kullanma, lokal araclari kullan
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
IMAGE="infrastructure-builder-lint:latest"

run_checks() {
    cd "$PROJECT_DIR"
    echo "==> ansible --version"
    ansible --version | head -1

    echo "==> Inventory grafigi"
    ansible-inventory -i inventory.ini --graph

    echo "==> Syntax check: site.yml"
    ansible-playbook -i inventory.ini --syntax-check site.yml

    echo "==> Syntax check: cluster-add.yml"
    ansible-playbook -i inventory.ini --syntax-check cluster-add.yml -e target_cluster=staging

    echo "==> Syntax check: reset.yml"
    ansible-playbook -i inventory.ini --syntax-check reset.yml -e confirm_reset=yes

    echo "==> Degisken turetme testi (cluster kesfi, ilk master, rol)"
    ansible -i inventory.ini rancher1 -m debug -a "var=infra_clusters"
    ansible -i inventory.ini masters,workers -m debug \
        -a "msg='{{ cluster_name }} first_master={{ is_first_master }} master={{ is_master_node }} nfs={{ nfs_path }}/{{ cluster_nfs_subpath }}'"
    ansible -i inventory.ini rancher1 -m debug \
        -a "msg='url={{ rancher_server_url }} kubectl={{ kubectl_version }} nfs_ip={{ nfs_server_ip }}'"

    echo "==> ansible-lint"
    ansible-lint --offline

    echo "==> shellcheck"
    shellcheck -x scripts/*.sh

    echo ""
    echo "Tum kontroller basarili."
}

if [[ "${1:-}" == "--local" ]] || { command -v ansible-lint >/dev/null 2>&1 && command -v shellcheck >/dev/null 2>&1; }; then
    run_checks
    exit 0
fi

if ! command -v docker >/dev/null 2>&1; then
    echo "HATA: ne ansible-lint/shellcheck ne de docker bulundu." >&2
    exit 1
fi

echo "==> Docker image hazirlaniyor: ${IMAGE}"
docker build -q -t "$IMAGE" -f "${PROJECT_DIR}/tools/lint.Dockerfile" "${PROJECT_DIR}/tools" >/dev/null

# Windows (Git Bash) icin path donusumunu kapat
export MSYS_NO_PATHCONV=1
HOST_DIR="$PROJECT_DIR"
if command -v cygpath >/dev/null 2>&1; then
    HOST_DIR="$(cygpath -w "$PROJECT_DIR")"
fi

docker run --rm -t -v "${HOST_DIR}:/work" -w /work -e ANSIBLE_CONFIG=/work/ansible.cfg "$IMAGE" \
    bash -c "set -euo pipefail; git config --global --add safe.directory /work; $(declare -f run_checks); PROJECT_DIR=/work run_checks"
