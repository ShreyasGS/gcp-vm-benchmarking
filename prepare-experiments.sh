#!/bin/bash

###############################################################################
# Script: prepare-experiments.sh
# Description: Prepares GCP VMs for virtualization experiments
# Tasks:
#   1. Install Docker
#   2. Build Docker image with benchmark script
#   3. Install QEMU/KVM
#   4. Setup Ubuntu guest VMs (with and without KVM)
#   5. Configure cron jobs for automated benchmarking
###############################################################################

set -e  # Exit on any error

echo "========================================="
echo "Starting experiment preparation..."
echo "========================================="

###############################################################################
# Step 1: Install Docker
###############################################################################

echo ""
echo "Step 1: Installing Docker..."

# Check if Docker is already installed
if command -v docker &> /dev/null; then
    echo "Docker is already installed"
else
    # Update package index
    sudo apt-get update
    
    # Install prerequisites for Docker installation
    sudo apt-get install -y \
        ca-certificates \
        curl \
        gnupg \
        lsb-release
    
    # Add Docker's official GPG key
    sudo mkdir -p /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | \
        sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    
    # Set up Docker repository
    echo \
        "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
        $(lsb_release -cs) stable" | \
        sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
    
    # Update package index with Docker packages
    sudo apt-get update
    
    # Install Docker Engine, CLI, and containerd
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
    
    # Add current user to docker group to run docker without sudo
    sudo usermod -aG docker $USER
    
    echo "Docker installed successfully"
fi

# Ensure Docker service is running
sudo systemctl start docker
sudo systemctl enable docker

echo "Docker service is running"

###############################################################################
# Step 2: Build Docker image with benchmark script
###############################################################################

echo ""
echo "Step 2: Building Docker image for benchmarking..."

# Check if Dockerfile and benchmark.sh exist in current directory
if [ ! -f "Dockerfile" ] || [ ! -f "benchmark.sh" ]; then
    echo "Error: Dockerfile or benchmark.sh not found in current directory"
    exit 1
fi

# Build Docker image with tag "benchmark-container"
# Use sudo in case user is not yet in docker group (requires re-login)
sudo docker build -t benchmark-container .

echo "Docker image built successfully"

###############################################################################
# Step 3: Install QEMU and KVM
###############################################################################

echo ""
echo "Step 3: Installing QEMU and KVM..."

# Update package index
sudo apt-get update

# Install QEMU, KVM, and related tools
# qemu-kvm: KVM-enabled QEMU for hardware virtualization
# qemu-system-x86: QEMU system emulator for x86_64
# qemu-utils: QEMU utilities (qemu-img, etc.)
# libvirt-daemon-system: Libvirt daemon for managing VMs (optional)
# libvirt-clients: Libvirt client tools (virsh, etc.) (optional)
# bridge-utils: Network bridging utilities
# cloud-image-utils: Tools for cloud images (cloud-localds)
sudo apt-get install -y \
    qemu-kvm \
    qemu-system-x86 \
    qemu-utils \
    libvirt-daemon-system \
    libvirt-clients \
    bridge-utils \
    cloud-image-utils \
    wget

echo "QEMU and KVM installed successfully"

# Verify KVM is available
if [ -e /dev/kvm ]; then
    echo "KVM is available and can be used for hardware acceleration"
else
    echo "Warning: KVM is not available. Check if nested virtualization is enabled."
fi

###############################################################################
# Step 4: Download and prepare Ubuntu cloud image
###############################################################################

echo ""
echo "Step 4: Downloading Ubuntu 22.04 cloud image..."

# URL for Ubuntu 22.04 cloud image
CLOUD_IMAGE_URL="https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img"
CLOUD_IMAGE="ubuntu-22.04-server-cloudimg-amd64.img"

# Download cloud image if not already present
if [ ! -f "$CLOUD_IMAGE" ]; then
    wget -O "$CLOUD_IMAGE" "$CLOUD_IMAGE_URL"
    echo "Ubuntu cloud image downloaded"
else
    echo "Ubuntu cloud image already exists"
fi

###############################################################################
# Step 5: Create backing images for KVM and QEMU VMs
###############################################################################

echo ""
echo "Step 5: Creating VM disk images..."

# Create separate disk images for KVM and QEMU VMs
# Use qcow2 format with backing file for efficient storage

# KVM VM disk image (with hardware acceleration)
KVM_DISK="kvm-disk.qcow2"
if [ ! -f "$KVM_DISK" ]; then
    # Create qcow2 image with backing file (copy-on-write)
    # -F qcow2: format of backing file
    # -f qcow2: format of new image
    # 20G: size of the new image
    qemu-img create -f qcow2 -F qcow2 -b "$CLOUD_IMAGE" "$KVM_DISK" 20G
    echo "KVM disk image created"
else
    echo "KVM disk image already exists"
fi

# QEMU VM disk image (without hardware acceleration)
QEMU_DISK="qemu-disk.qcow2"
if [ ! -f "$QEMU_DISK" ]; then
    qemu-img create -f qcow2 -F qcow2 -b "$CLOUD_IMAGE" "$QEMU_DISK" 20G
    echo "QEMU disk image created"
else
    echo "QEMU disk image already exists"
fi

###############################################################################
# Step 6: Create cloud-init configuration
###############################################################################

echo ""
echo "Step 6: Creating cloud-init configuration..."

# Create cloud-init user-data file
# This configures the guest VM on first boot
cat > user-data <<EOF
#cloud-config
# Configure default user
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    # Generate SSH key: ssh-keygen -t rsa -f vm_key -N ""
    ssh_authorized_keys:
      - ssh-rsa REPLACE_WITH_YOUR_SSH_PUBLIC_KEY ubuntu

# Update and install packages
package_update: true
package_upgrade: true
packages:
  - sysbench
  - build-essential

# Enable password authentication (for debugging, can be removed)
ssh_pwauth: false

# Set timezone
timezone: Europe/Berlin

# Run commands on first boot
runcmd:
  - echo "Cloud-init setup complete" > /tmp/cloud-init-done
EOF

# Create cloud-init meta-data file
cat > meta-data <<EOF
instance-id: iid-local01
local-hostname: ubuntu-vm
EOF

# Create cloud-init ISO image for both VMs
# This ISO will be attached to the VM and read during first boot
cloud-localds kvm-seed.img user-data meta-data
cloud-localds qemu-seed.img user-data meta-data

echo "Cloud-init configuration created"
echo ""
echo "IMPORTANT: Edit user-data file and replace REPLACE_WITH_YOUR_SSH_PUBLIC_KEY"
echo "           with your actual SSH public key before starting VMs!"
echo ""

###############################################################################
# Step 7: Create scripts to start VMs
###############################################################################

echo ""
echo "Step 7: Creating VM startup scripts..."

# Get number of CPU cores
NUM_CORES=$(nproc)
# Allocate memory (4GB for each VM)
MEMORY="4G"

# Create script to start KVM VM (with hardware acceleration)
cat > start-kvm-vm.sh <<'EOF'
#!/bin/bash
# Start KVM VM with hardware acceleration

NUM_CORES=$(nproc)
MEMORY="4G"

# Start QEMU with KVM enabled
qemu-system-x86_64 \
    -name kvm-vm \
    -machine type=pc,accel=kvm \
    -cpu host \
    -smp $NUM_CORES \
    -m $MEMORY \
    -drive file=kvm-disk.qcow2,if=virtio,format=qcow2 \
    -drive file=kvm-seed.img,if=virtio,format=raw \
    -netdev user,id=net0,hostfwd=tcp::2222-:22 \
    -device virtio-net-pci,netdev=net0 \
    -display none \
    -daemonize \
    -pidfile kvm-vm.pid

echo "KVM VM started. PID: $(cat kvm-vm.pid)"
echo "SSH access: ssh -p 2222 ubuntu@localhost"
EOF

chmod +x start-kvm-vm.sh

# Create script to start QEMU VM (without hardware acceleration)
cat > start-qemu-vm.sh <<'EOF'
#!/bin/bash
# Start QEMU VM without hardware acceleration (dynamic binary translation)

NUM_CORES=$(nproc)
MEMORY="4G"

# Start QEMU without KVM (pure software emulation)
qemu-system-x86_64 \
    -name qemu-vm \
    -machine type=pc,accel=tcg \
    -cpu qemu64 \
    -smp $NUM_CORES \
    -m $MEMORY \
    -drive file=qemu-disk.qcow2,if=virtio,format=qcow2 \
    -drive file=qemu-seed.img,if=virtio,format=raw \
    -netdev user,id=net0,hostfwd=tcp::2223-:22 \
    -device virtio-net-pci,netdev=net0 \
    -display none \
    -daemonize \
    -pidfile qemu-vm.pid

echo "QEMU VM started. PID: $(cat qemu-vm.pid)"
echo "SSH access: ssh -p 2223 ubuntu@localhost"
EOF

chmod +x start-qemu-vm.sh

# Create script to stop VMs
cat > stop-vms.sh <<'EOF'
#!/bin/bash
# Stop running VMs

if [ -f kvm-vm.pid ]; then
    kill $(cat kvm-vm.pid) 2>/dev/null || true
    rm -f kvm-vm.pid
    echo "KVM VM stopped"
fi

if [ -f qemu-vm.pid ]; then
    kill $(cat qemu-vm.pid) 2>/dev/null || true
    rm -f qemu-vm.pid
    echo "QEMU VM stopped"
fi
EOF

chmod +x stop-vms.sh

echo "VM startup scripts created"

###############################################################################
# Step 8: Generate SSH key for VM access
###############################################################################

echo ""
echo "Step 8: Generating SSH key for VM access..."

# Generate SSH key for accessing VMs
if [ ! -f vm_key ]; then
    ssh-keygen -t rsa -f vm_key -N "" -C "ubuntu"
    echo "SSH key for VMs generated: vm_key (private), vm_key.pub (public)"
    echo ""
    echo "IMPORTANT: Copy the content of vm_key.pub and paste it into user-data file"
    echo "           replacing REPLACE_WITH_YOUR_SSH_PUBLIC_KEY"
    echo ""
    cat vm_key.pub
    echo ""
else
    echo "SSH key for VMs already exists"
fi

###############################################################################
# Step 9: Start VMs and wait for them to boot
###############################################################################

echo ""
echo "Step 9: Starting VMs..."

# Stop any existing VMs
./stop-vms.sh

# Wait a moment
sleep 2

# Start both VMs
./start-kvm-vm.sh
./start-qemu-vm.sh

echo "VMs started. Waiting for them to boot (this may take 2-3 minutes)..."
echo "You can check VM status with: ps aux | grep qemu"

# Wait for VMs to boot and become accessible via SSH
sleep 120

###############################################################################
# Step 10: Copy benchmark script to VMs
###############################################################################

echo ""
echo "Step 10: Copying benchmark script to VMs..."

# Function to copy file to VM via SSH
copy_to_vm() {
    local port=$1
    local retries=5
    local wait=10
    
    for i in $(seq 1 $retries); do
        if ssh -p $port -i vm_key -o StrictHostKeyChecking=no -o ConnectTimeout=5 \
               ubuntu@localhost "exit" 2>/dev/null; then
            # SSH connection successful, copy benchmark script
            scp -P $port -i vm_key -o StrictHostKeyChecking=no \
                benchmark.sh ubuntu@localhost:~/
            ssh -p $port -i vm_key -o StrictHostKeyChecking=no \
                ubuntu@localhost "chmod +x benchmark.sh"
            return 0
        fi
        echo "Waiting for VM on port $port to be ready (attempt $i/$retries)..."
        sleep $wait
    done
    
    echo "Warning: Could not connect to VM on port $port"
    return 1
}

# Copy to KVM VM (port 2222)
echo "Copying to KVM VM..."
copy_to_vm 2222 && echo "Benchmark script copied to KVM VM" || echo "Failed to copy to KVM VM"

# Copy to QEMU VM (port 2223)
echo "Copying to QEMU VM..."
copy_to_vm 2223 && echo "Benchmark script copied to QEMU VM" || echo "Failed to copy to QEMU VM"

###############################################################################
# Step 11: Setup cron jobs for automated benchmarking
###############################################################################

echo ""
echo "Step 11: Setting up cron jobs..."

# Get the current working directory (full path)
CURRENT_DIR=$(pwd)

# Create crontab entry to run execute-experiments.sh every 30 minutes
# Format: minute hour day month weekday command
# */30 * * * * = every 30 minutes

# Check if execute-experiments.sh exists
if [ ! -f "$CURRENT_DIR/execute-experiments.sh" ]; then
    echo "Warning: execute-experiments.sh not found. Cron job cannot be created yet."
    echo "After creating execute-experiments.sh, manually add the cron job with:"
    echo "  (crontab -l 2>/dev/null; echo \"*/30 * * * * cd $CURRENT_DIR && ./execute-experiments.sh >> experiment.log 2>&1\") | crontab -"
else
    # Add cron job (remove existing similar entries first)
    (crontab -l 2>/dev/null | grep -v "execute-experiments.sh"; \
     echo "*/30 * * * * cd $CURRENT_DIR && ./execute-experiments.sh >> experiment.log 2>&1") | crontab -
    
    echo "Cron job added successfully"
    echo "Current crontab:"
    crontab -l
fi

###############################################################################
# Summary
###############################################################################

echo ""
echo "========================================="
echo "Experiment preparation completed!"
echo "========================================="
echo ""
echo "Summary:"
echo "  - Docker installed and image built"
echo "  - QEMU/KVM installed"
echo "  - Guest VMs prepared and started"
echo "  - Benchmark script copied to VMs"
echo "  - Cron job configured for automated execution"
echo ""
echo "VM Access:"
echo "  KVM VM:  ssh -p 2222 -i vm_key ubuntu@localhost"
echo "  QEMU VM: ssh -p 2223 -i vm_key ubuntu@localhost"
echo ""
echo "Management Scripts:"
echo "  Start VMs:  ./start-kvm-vm.sh && ./start-qemu-vm.sh"
echo "  Stop VMs:   ./stop-vms.sh"
echo ""
echo "Next steps:"
echo "  1. Verify VMs are accessible via SSH"
echo "  2. Test benchmark script: ./benchmark.sh"
echo "  3. Test execute-experiments.sh manually before relying on cron"
echo "  4. Monitor experiment.log for automated execution logs"
echo ""

