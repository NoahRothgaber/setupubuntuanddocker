#!/usr/bin/env bash
# Created by Noah Rothgaber, updated for Ubuntu 24.04 / ROS 2 Jazzy / Docker GPU workflows
#
# Installs:
#   - Common dev utilities
#   - Docker Engine + Docker Compose plugin
#   - NVIDIA Container Toolkit for Docker --gpus all
#   - ROS 2 Jazzy desktop + ros-dev-tools
#   - VS Code
#   - Slack, Discord, Spotify
#
# Usage:
#   sudo ./ubuntu24_dev_setup.sh
#   sudo ./ubuntu24_dev_setup.sh --all
#   sudo ./ubuntu24_dev_setup.sh --just-docker
#   sudo ./ubuntu24_dev_setup.sh --just-ros2
#   sudo ./ubuntu24_dev_setup.sh --just-apps
#   sudo ./ubuntu24_dev_setup.sh --with-nvidia-driver
#
# Notes:
#   - Run this after installing Ubuntu 24.04 and connecting to the internet.
#   - Reboot after the script finishes, especially if Docker group membership or NVIDIA drivers changed.
#   - The NVIDIA driver install is opt-in because driver changes are the spicy part of the soup.

set -euo pipefail

REAL_USER="${SUDO_USER:-$(logname 2>/dev/null || whoami)}"
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"
UBUNTU_CODENAME="$(
  . /etc/os-release
  echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
)"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Please run this script with sudo:"
  echo "  sudo $0"
  exit 1
fi

if [[ "${UBUNTU_CODENAME}" != "noble" ]]; then
  echo "Warning: this script is intended for Ubuntu 24.04 Noble."
  echo "Detected codename: ${UBUNTU_CODENAME:-unknown}"
  echo "Press Ctrl+C now if this is not what you want."
  sleep 5
fi

log() {
  echo
  echo "============================================================"
  echo "$1"
  echo "============================================================"
}

install_base_tools() {
  log "Installing base tools"

  apt update
  apt install -y \
    apt-transport-https \
    ca-certificates \
    curl \
    wget \
    gnupg \
    gpg \
    lsb-release \
    software-properties-common \
    build-essential \
    git \
    terminator \
    python3 \
    python3-pip \
    python3-venv \
    pipx \
    unzip \
    htop \
    tree \
    net-tools

  apt install -y snapd
  systemctl enable --now snapd.socket || true
}

install_vscode() {
  log "Installing VS Code from Microsoft's apt repository"

  install -m 0755 -d /etc/apt/keyrings

  wget -qO- https://packages.microsoft.com/keys/microsoft.asc \
    | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg

  chmod a+r /etc/apt/keyrings/microsoft.gpg

  cat > /etc/apt/sources.list.d/vscode.sources <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft.gpg
EOF

  apt update
  apt install -y code
}

install_gui_apps() {
  log "Installing Slack, Discord, and Spotify"

  snap install slack || echo "Slack snap install failed; install manually from https://slack.com/downloads/linux"
  snap install discord || echo "Discord snap install failed; install manually from https://discord.com/download"
  snap install spotify || echo "Spotify snap install failed; install manually from https://www.spotify.com/us/download/linux/"
}

install_docker() {
  log "Installing Docker Engine"

  install -m 0755 -d /etc/apt/keyrings

  curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    -o /etc/apt/keyrings/docker.asc

  chmod a+r /etc/apt/keyrings/docker.asc

  cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

  apt update

  apt install -y \
    docker-ce \
    docker-ce-cli \
    containerd.io \
    docker-buildx-plugin \
    docker-compose-plugin

  systemctl enable --now docker

  usermod -aG docker "$REAL_USER"

  echo "Docker installed. User '$REAL_USER' added to docker group."
  echo "You need to log out/in or reboot before running docker without sudo."
}

install_nvidia_container_toolkit() {
  log "Installing NVIDIA Container Toolkit for Docker GPU support"

  apt update
  apt install -y --no-install-recommends ca-certificates curl gnupg2

  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
    | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg

  curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
    | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
    > /etc/apt/sources.list.d/nvidia-container-toolkit.list

  apt update
  apt install -y nvidia-container-toolkit

  nvidia-ctk runtime configure --runtime=docker
  systemctl restart docker

  echo "NVIDIA Container Toolkit installed and Docker runtime configured."
}

install_nvidia_driver_optional() {
  log "Installing recommended NVIDIA driver"

  apt update
  apt install -y ubuntu-drivers-common
  ubuntu-drivers install

  echo "NVIDIA driver install attempted. Reboot before testing nvidia-smi or Docker GPU containers."
}

install_ros2_jazzy() {
  log "Installing ROS 2 Jazzy desktop"

  apt update
  apt install -y locales
  locale-gen en_US en_US.UTF-8
  update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8
  export LANG=en_US.UTF-8

  apt install -y software-properties-common curl
  add-apt-repository -y universe

  ROS_APT_SOURCE_VERSION="$(
    curl -s https://api.github.com/repos/ros-infrastructure/ros-apt-source/releases/latest \
      | grep -F "tag_name" \
      | awk -F'"' '{print $4}'
  )"

  if [[ -z "$ROS_APT_SOURCE_VERSION" ]]; then
    echo "Could not determine latest ros-apt-source release from GitHub API."
    exit 1
  fi

  curl -L -o /tmp/ros2-apt-source.deb \
    "https://github.com/ros-infrastructure/ros-apt-source/releases/download/${ROS_APT_SOURCE_VERSION}/ros2-apt-source_${ROS_APT_SOURCE_VERSION}.${UBUNTU_CODENAME}_all.deb"

  dpkg -i /tmp/ros2-apt-source.deb

  apt update
  apt upgrade -y

  apt install -y ros-jazzy-desktop ros-dev-tools

  if ! grep -q "source /opt/ros/jazzy/setup.bash" "$REAL_HOME/.bashrc"; then
    echo "" >> "$REAL_HOME/.bashrc"
    echo "# ROS 2 Jazzy" >> "$REAL_HOME/.bashrc"
    echo "source /opt/ros/jazzy/setup.bash" >> "$REAL_HOME/.bashrc"
    chown "$REAL_USER:$REAL_USER" "$REAL_HOME/.bashrc"
  fi

  echo "ROS 2 Jazzy installed. New terminals will source /opt/ros/jazzy/setup.bash automatically."
}

create_posecnn_folders() {
  log "Creating PoseCNN host folders from the runbook"

  sudo -u "$REAL_USER" mkdir -p "$REAL_HOME/posecnn_data/models"
  sudo -u "$REAL_USER" mkdir -p "$REAL_HOME/posecnn_data/checkpoints"
  sudo -u "$REAL_USER" mkdir -p "$REAL_HOME/posecnn_results"

  cat <<EOF
Created:
  $REAL_HOME/posecnn_data/models
  $REAL_HOME/posecnn_data/checkpoints
  $REAL_HOME/posecnn_results

These match the generic runbook layout:
  \$HOME/posecnn_data
  \$HOME/posecnn_results
EOF
}

test_docker_basic() {
  log "Testing Docker basic install"

  docker run --rm hello-world || {
    echo "Docker hello-world failed. Try rebooting, then run: docker run --rm hello-world"
    return 1
  }
}

test_ros2_basic() {
  log "ROS 2 basic check"

  sudo -u "$REAL_USER" bash -lc '
    source /opt/ros/jazzy/setup.bash
    ros2 --help >/dev/null
    echo "ros2 command is available."
  '
}

print_final_notes() {
  log "Final notes"

  cat <<EOF
Setup script finished.

Recommended next steps:
  1. Reboot.
  2. Check NVIDIA driver:
       nvidia-smi

  3. Check Docker:
       docker run --rm hello-world

  4. Check Docker GPU access:
       docker run --rm --gpus all nvidia/cuda:12.6.0-base-ubuntu24.04 nvidia-smi

  5. Check ROS 2:
       source /opt/ros/jazzy/setup.bash
       ros2 run demo_nodes_cpp talker

PoseCNN reminder:
  Your runbook uses:
       -v "\$HOME/posecnn_data:/workspace/data"
       -v "\$HOME/posecnn_results:/workspace/results"
       TORCH_CUDA_ARCH_LIST="8.6"

Tiny but important:
  Docker group membership usually requires logging out/in or rebooting.
EOF
}

install_everything() {
  install_base_tools
  install_vscode
  install_gui_apps
  install_docker
  install_nvidia_container_toolkit
  install_ros2_jazzy
  create_posecnn_folders
  test_docker_basic || true
  test_ros2_basic || true
  print_final_notes
}

case "${1:---all}" in
  --all)
    install_everything
    ;;
  --just-docker)
    install_base_tools
    install_docker
    install_nvidia_container_toolkit
    create_posecnn_folders
    test_docker_basic || true
    print_final_notes
    ;;
  --just-ros2)
    install_base_tools
    install_ros2_jazzy
    test_ros2_basic || true
    print_final_notes
    ;;
  --just-apps)
    install_base_tools
    install_vscode
    install_gui_apps
    print_final_notes
    ;;
  --with-nvidia-driver)
    install_base_tools
    install_nvidia_driver_optional
    print_final_notes
    ;;
  *)
    echo "Unknown option: $1"
    echo
    echo "Usage:"
    echo "  sudo $0"
    echo "  sudo $0 --all"
    echo "  sudo $0 --just-docker"
    echo "  sudo $0 --just-ros2"
    echo "  sudo $0 --just-apps"
    echo "  sudo $0 --with-nvidia-driver"
    exit 1
    ;;
esac
