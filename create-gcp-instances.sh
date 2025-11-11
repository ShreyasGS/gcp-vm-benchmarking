#!/bin/bash

###############################################################################
# Script: create-gcp-instances.sh
# Description: Prepares and starts multiple virtual machines on GCP platform
###############################################################################

set -e  # Exit on any error

# Configuration variables
PROJECT_ID=$(gcloud config get-value project)
ZONE="europe-west4-a"  # Change as needed
KEY_NAME="id_rsa"
USERNAME="shreyas"  # Change to your username
MACHINE_TYPES=("c3-standard-4" "c4-standard-4" "n4-standard-4")
IMAGE_FAMILY="ubuntu-2204-lts"
IMAGE_PROJECT="ubuntu-os-cloud"
DISK_SIZE="100GB"
TAG="cc"

echo "Starting GCP instance creation process..."
echo "Project ID: $PROJECT_ID"
echo "Zone: $ZONE"

###############################################################################
# Step 1: Generate SSH key pair
###############################################################################

echo "Step 1: Generating SSH key pair..."

# Check if SSH key already exists, if not create it
if [ ! -f "$KEY_NAME" ] || [ ! -f "${KEY_NAME}.pub" ]; then
    # Generate SSH key pair with specified username as comment
    # -t rsa: use RSA algorithm
    # -b 2048: 2048-bit key size
    # -C: comment field (username)
    # -f: output filename
    # -N "": empty passphrase
    ssh-keygen -t rsa -b 2048 -C "$USERNAME" -f "$KEY_NAME" -N ""
    echo "SSH key pair generated successfully"
else
    echo "SSH key pair already exists, skipping generation"
fi

###############################################################################
# Step 2: Prepare public key for GCP metadata format
###############################################################################

echo "Step 2: Preparing public key for GCP..."

# GCP requires format: username:ssh-rsa KEY_CONTENT username
# Extract the key content from the public key file using cat command
KEY_CONTENT=$(cat "${KEY_NAME}.pub")

# Create GCP-formatted key and save to temporary file using echo and redirection
# Format: username:ssh-rsa <key_content> username
echo "${USERNAME}:${KEY_CONTENT}" > gcp_key.txt
echo "GCP-formatted public key created"

###############################################################################
# Step 3: Upload public key to project metadata
###############################################################################

echo "Step 3: Uploading SSH public key to project metadata..."

# Add SSH key to project-wide SSH keys metadata
# This allows SSH access to all VMs in the project with this key
gcloud compute project-info add-metadata \
    --metadata-from-file ssh-keys=gcp_key.txt

echo "Public key uploaded to project metadata"

###############################################################################
# Step 4: Create firewall rule for ICMP and SSH
###############################################################################

echo "Step 4: Creating firewall rule..."

# Check if firewall rule already exists
if gcloud compute firewall-rules describe allow-cc-traffic &>/dev/null; then
    echo "Firewall rule 'allow-cc-traffic' already exists"
else
    # Create firewall rule that allows ICMP (ping) and SSH traffic
    # --allow icmp: allows ping requests
    # --allow tcp:22: allows SSH connections on port 22
    # --target-tags: applies only to VMs with the "cc" tag
    # --source-ranges: allows traffic from any IP address
    gcloud compute firewall-rules create allow-cc-traffic \
        --allow icmp,tcp:22 \
        --target-tags "$TAG" \
        --source-ranges 0.0.0.0/0 \
        --description "Allow ICMP and SSH traffic for CC assignment VMs"
    
    echo "Firewall rule created successfully"
fi

###############################################################################
# Step 5: Launch three GCP instances with different machine types
###############################################################################

echo "Step 5: Launching GCP instances..."

# Loop through each machine type and create an instance
for MACHINE_TYPE in "${MACHINE_TYPES[@]}"; do
    INSTANCE_NAME="${MACHINE_TYPE}-vm"
    
    echo "Creating instance: $INSTANCE_NAME with machine type: $MACHINE_TYPE"
    
    # Check if instance already exists
    if gcloud compute instances describe "$INSTANCE_NAME" --zone="$ZONE" &>/dev/null; then
        echo "Instance $INSTANCE_NAME already exists, skipping creation"
        continue
    fi
    
    # Create GCP compute instance with specified configuration
    # --machine-type: specifies the VM machine type (CPU/memory configuration)
    # --zone: geographic location where the VM runs
    # --tags: network tag for firewall rules (applies "cc" tag as required)
    # --image-family: Ubuntu 22.04 LTS image
    # --image-project: project containing the image
    # --boot-disk-size: size of the boot disk (100GB as required)
    # --enable-nested-virtualization: allows running VMs inside the VM (required for QEMU/KVM)
    # --metadata: disable OS Login to use SSH keys from metadata
    # Note: Not specifying --boot-disk-type allows GCP to choose appropriate default for each machine type
    gcloud compute instances create "$INSTANCE_NAME" \
        --machine-type="$MACHINE_TYPE" \
        --zone="$ZONE" \
        --tags="$TAG" \
        --image-family="$IMAGE_FAMILY" \
        --image-project="$IMAGE_PROJECT" \
        --boot-disk-size="$DISK_SIZE" \
        --enable-nested-virtualization \
        --metadata=enable-oslogin=FALSE
    
    echo "Instance $INSTANCE_NAME created successfully"
done

###############################################################################
# Step 6: Display created instances
###############################################################################

echo ""
echo "All instances created successfully!"
echo ""
echo "Listing all running instances:"

# List all compute instances in the project
gcloud compute instances list

echo ""
echo "Setup complete! You can now SSH into the VMs using:"
echo "  ssh -i $KEY_NAME $USERNAME@<EXTERNAL_IP>"
echo ""
echo "To get external IPs, run:"
echo "  gcloud compute instances list"

###############################################################################
# Cleanup temporary files
###############################################################################

# Remove temporary GCP key file
rm -f gcp_key.txt

echo "Temporary files cleaned up"
echo "Script execution completed successfully!"
