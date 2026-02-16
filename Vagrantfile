# -*- mode: ruby -*-
# vi: set ft=ruby :

# =============================================================================
# InfrastructureBuilder - Local Test Ortami
# =============================================================================
# Vagrant + VirtualBox ile 4 adet Ubuntu 24.04 VM olusturur.
# Gercek sunucu yokken Ansible pipeline'ini test etmek icindir.
#
# Ag: 192.168.56.0/24 (VirtualBox host-only)
#   rancher  - 192.168.56.10  (Rancher + Ansible kontrol makinesi)
#   nfs      - 192.168.56.11  (NFS server)
#   master1  - 192.168.56.21  (RKE2 master: etcd + control plane)
#   worker1  - 192.168.56.31  (RKE2 worker)
#
# Toplam kaynak: 16 GB RAM, 9 CPU (32 GB makinede rahat calisir)
#
# Kullanim:
#   vagrant up                  # Tum VM'leri olustur (~10-15 dk)
#   vagrant ssh rancher         # Rancher VM'e baglan
#   vagrant destroy -f          # Tum VM'leri sil
#   vagrant halt                # Tum VM'leri durdur (silmeden)
#   vagrant up --provision      # VM'leri tekrar provisioning ile baslat
# =============================================================================

VAGRANT_BOX = "bento/ubuntu-24.04"

# VM tanimlari: name, ip, cpus, memory (MB), rancher mi?
NODES = [
  { name: "rancher", ip: "192.168.56.10", cpus: 2, memory: 4096, is_rancher: true  },
  { name: "nfs",     ip: "192.168.56.11", cpus: 1, memory: 2048, is_rancher: false },
  { name: "master1", ip: "192.168.56.21", cpus: 4, memory: 6144, is_rancher: false },
  { name: "worker1", ip: "192.168.56.31", cpus: 2, memory: 4096, is_rancher: false },
]

# Tum node'larin /etc/hosts icin listesi
HOSTS_ENTRIES = NODES.map { |n| "#{n[:ip]}  #{n[:name]}" }.join("\n")

Vagrant.configure("2") do |config|

  config.vm.box = VAGRANT_BOX
  config.vm.box_check_update = false

  # Varsayilan synced folder'i kapat (sadece rancher'da acilacak)
  config.vm.synced_folder ".", "/vagrant", disabled: true

  NODES.each do |node|
    config.vm.define node[:name] do |vm_config|
      vm_config.vm.hostname = node[:name]
      vm_config.vm.network "private_network", ip: node[:ip]

      # VirtualBox ayarlari
      vm_config.vm.provider "virtualbox" do |vb|
        vb.name   = "infra-#{node[:name]}"
        vb.cpus   = node[:cpus]
        vb.memory = node[:memory]

        # DNS cozumlemesi ve performans
        vb.customize ["modifyvm", :id, "--natdnshostresolver1", "on"]
        vb.customize ["modifyvm", :id, "--ioapic", "on"]
      end

      # Rancher VM'e proje dosyalarini sync et
      if node[:is_rancher]
        vm_config.vm.synced_folder ".", "/home/vagrant/infrastructure",
          owner: "vagrant", group: "vagrant"
      end

      # --- Tum VM'ler icin ortak provisioning ---
      vm_config.vm.provision "shell", inline: <<-SHELL
        set -euo pipefail
        export DEBIAN_FRONTEND=noninteractive

        # /etc/hosts guncelle
        cat >> /etc/hosts <<EOF

# InfrastructureBuilder - Vagrant test ortami
#{HOSTS_ENTRIES}
EOF

        # Temel paketler
        apt-get update -qq
        apt-get install -y -qq curl wget git software-properties-common \
          apt-transport-https ca-certificates gnupg lsb-release > /dev/null

        # SSH konfigurasyonu (host key checking kapat - test ortami)
        cat > /home/vagrant/.ssh/config <<SSHCONF
Host 192.168.56.* rancher nfs master1 worker1
  StrictHostKeyChecking no
  UserKnownHostsFile /dev/null
  LogLevel ERROR
SSHCONF
        chown vagrant:vagrant /home/vagrant/.ssh/config
        chmod 600 /home/vagrant/.ssh/config

        echo "[OK] #{node[:name]} (#{node[:ip]}) temel provisioning tamamlandi"
      SHELL

      # --- Rancher VM'e ozel provisioning ---
      if node[:is_rancher]
        vm_config.vm.provision "shell", inline: <<-RANCHER
          set -euo pipefail
          export DEBIAN_FRONTEND=noninteractive

          # Ansible kur
          apt-get install -y -qq ansible sshpass > /dev/null
          echo "[OK] Ansible kuruldu: $(ansible --version | head -1)"

          # Docker kur (Rancher container icin)
          if ! command -v docker &>/dev/null; then
            curl -fsSL https://get.docker.com | sh > /dev/null 2>&1
            usermod -aG docker vagrant
          fi
          echo "[OK] Docker kuruldu: $(docker --version)"

          # Ansible icin SSH key olustur
          if [ ! -f /home/vagrant/.ssh/cluster_key ]; then
            su - vagrant -c 'ssh-keygen -t ed25519 -f ~/.ssh/cluster_key -N "" -q -C "ansible@rancher"'
          fi

          echo ""
          echo "========================================================"
          echo "  Rancher VM hazir!"
          echo ""
          echo "  Proje dosyalari: /home/vagrant/infrastructure"
          echo ""
          echo "  Sonraki adimlar:"
          echo "    1. vagrant ssh rancher"
          echo "    2. bash ~/infrastructure/scripts/setup-local-test.sh"
          echo "========================================================"
        RANCHER
      end
    end
  end
end
