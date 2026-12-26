# -*- mode: ruby -*-
# vi: set ft=ruby :

# =============================================================================
# InfrastructureBuilder - Local Test Ortami (Hyper-V)  [ADR-0006]
# =============================================================================
# Vagrant + Hyper-V ile 4 adet Ubuntu 22.04 VM olusturur.
# (Hyper-V icin resmi Ubuntu 24.04 box'u yok; Docker paketi OS'ten turetildigi
#  icin 22.04 sorunsuz calisir.)
#
# Ag: Hyper-V "Default Switch" (DHCP). IP'ler host tarafinda okunur:
#   scripts/local-test.ps1  ->  tum akisi tek komutla kosar
#
# Elle kullanim (Administrator PowerShell):
#   vagrant up --provider hyperv
#   vagrant ssh rancher -c "hostname -I"
#   vagrant halt / vagrant destroy -f
#
# Toplam kaynak: 16 GB RAM, 9 vCPU
# =============================================================================

VAGRANT_BOX = "generic/ubuntu2204"
VAGRANT_BOX_VERSION = "4.3.12"
HYPERV_SWITCH = ENV.fetch("INFRA_HYPERV_SWITCH", "Default Switch")

# Bellek profili: INFRA_VM_PROFILE=small -> Hyper-V dinamik bellek, baslangic ~7 GB,
# ust sinir ~9 GB (varsayilan full: sabit ~16 GB)
SMALL = ENV.fetch("INFRA_VM_PROFILE", "full") == "small"

# VM tanimlari (memory = baslangic, maxmemory = ust sinir)
NODES = [
  { name: "rancher", cpus: 2, memory: SMALL ? 2048 : 4096, maxmemory: SMALL ? 3328 : 4096, is_rancher: true  },
  { name: "nfs",     cpus: 1, memory: SMALL ? 640  : 2048, maxmemory: SMALL ? 768 : 2048, is_rancher: false },
  { name: "master1", cpus: 4, memory: SMALL ? 2560 : 6144, maxmemory: SMALL ? 3072 : 6144, is_rancher: false },
  { name: "worker1", cpus: 2, memory: SMALL ? 1536 : 4096, maxmemory: SMALL ? 1792 : 4096, is_rancher: false },
  # Node ekleme testi icin; "vagrant up" ile acilmaz, adiyla acilir: vagrant up worker2 --provider hyperv
  { name: "worker2", cpus: 2, memory: SMALL ? 1536 : 4096, maxmemory: SMALL ? 1792 : 4096, is_rancher: false, extra: true },
  { name: "master2", cpus: 2, memory: SMALL ? 2560 : 6144, maxmemory: SMALL ? 3072 : 6144, is_rancher: false, extra: true },
  { name: "master3", cpus: 2, memory: SMALL ? 2560 : 6144, maxmemory: SMALL ? 3072 : 6144, is_rancher: false, extra: true },
]

Vagrant.configure("2") do |config|
  config.vm.box = VAGRANT_BOX
  config.vm.box_version = VAGRANT_BOX_VERSION
  config.vm.box_check_update = false

  # SMB synced folder Hyper-V'de sorunlu; proje local-test.ps1 ile yuklenir
  config.vm.synced_folder ".", "/vagrant", disabled: true

  # Hyper-V: switch secimini sabitle (interaktif soru sormasin)
  config.vm.network "public_network", bridge: HYPERV_SWITCH

  NODES.each do |node|
    config.vm.define node[:name], autostart: !node[:extra] do |vm_config|
      vm_config.vm.hostname = node[:name]

      vm_config.vm.provider "hyperv" do |hv|
        hv.vmname       = "infra-#{node[:name]}"
        hv.cpus         = node[:cpus]
        hv.memory       = node[:memory]
        hv.maxmemory    = node[:maxmemory]
        hv.linked_clone = true
      end

      # --- Tum VM'ler icin ortak provisioning ---
      vm_config.vm.provision "shell", inline: <<-SHELL
        #!/bin/bash
        set -euo pipefail
        export DEBIAN_FRONTEND=noninteractive

        # Box DNSSEC=yes ile gelir; sabit DNS sunuculariyla isim cozumleme tamamen durur.
        # Ubuntu varsayilanina (no) donulur. netplan'a dokunulmaz: IP degisir, baglanti kopar.
        sed -i 's/^DNSSEC=.*/DNSSEC=no/' /etc/systemd/resolved.conf
        systemctl restart systemd-resolved

        apt-get update -qq
        apt-get install -y -qq curl wget git unzip software-properties-common \
          apt-transport-https ca-certificates gnupg lsb-release python3 > /dev/null

        # Test ortami: host key kontrolu kapali
        mkdir -p /home/vagrant/.ssh
        cat > /home/vagrant/.ssh/config <<SSHCONF
Host *
  StrictHostKeyChecking no
  UserKnownHostsFile /dev/null
  LogLevel ERROR
SSHCONF
        chown -R vagrant:vagrant /home/vagrant/.ssh
        chmod 700 /home/vagrant/.ssh
        chmod 600 /home/vagrant/.ssh/config

        echo "[OK] #{node[:name]} temel provisioning tamamlandi ($(hostname -I | awk '{print $1}'))"
      SHELL

      # --- Rancher VM (Ansible kontrol makinesi) ---
      if node[:is_rancher]
        vm_config.vm.provision "shell", inline: <<-RANCHER
          #!/bin/bash
          set -euo pipefail
          export DEBIAN_FRONTEND=noninteractive

          # Ansible (resmi PPA) + sshpass
          if ! command -v ansible >/dev/null 2>&1; then
            add-apt-repository -y ppa:ansible/ansible > /dev/null
            apt-get update -qq
            apt-get install -y -qq ansible sshpass jq > /dev/null
          fi
          echo "[OK] $(ansible --version | head -1)"

          # Ansible icin SSH key
          if [ ! -f /home/vagrant/.ssh/cluster_key ]; then
            su - vagrant -c 'ssh-keygen -t ed25519 -f ~/.ssh/cluster_key -N "" -q -C "ansible@rancher"'
          fi

          cat > /usr/local/bin/show-ips <<'IPSCRIPT'
#!/bin/bash
echo "Bu VM ($(hostname)): $(hostname -I | awk '{print $1}')"
echo "Diger VM'ler icin host'ta: vagrant ssh <vm> -c 'hostname -I'"
IPSCRIPT
          chmod +x /usr/local/bin/show-ips

          echo ""
          echo "========================================================"
          echo "  Rancher VM hazir (Hyper-V)  IP: $(hostname -I | awk '{print $1}')"
          echo ""
          echo "  Tum akis icin host'ta:  .\\scripts\\local-test.ps1"
          echo "  Elle:  vagrant ssh rancher ; bash ~/infrastructure/scripts/setup-local-test.sh --help"
          echo "========================================================"
        RANCHER
      end
    end
  end
end
