#!/bin/bash

if [ "$UID" -ne 0 ]; then
    echo "This script must be run as root. Please use sudo."
    exit 1
fi

container_id="$1"
if [ -z "$container_id" ]; then
    echo "Usage: $0 <container_id>"
    exit 1
fi

# Check if the container exists
if ! pct config "$container_id" > /dev/null 2>&1; then
    echo "Container with ID $container_id does not exist."
    exit 1
fi

# Check if the container is running
if ! pct status "$container_id" | grep -q "status: running"; then
    echo "Container with ID $container_id is not running. Starting it now..."
    pct start "$container_id"
    if [ $? -ne 0 ]; then
        echo "Failed to start container with ID $container_id."
        exit 1
    fi
    echo "Container with ID $container_id started successfully."
fi

execlxc() {
    pct exec "$container_id" -- "$@"
}

pushlxc() {
    pct push "$container_id" "$@"
}

# List of files used by this script
repositorie_gpg=(
    "/usr/local/share/amazoncorretto.rsa.pub"
)

repositorie_url=(
    "https://apk.corretto.aws/"
)



distro="unknown"
if execlxc test -f /etc/alpine-release; then
    distro="alpine"
elif execlxc test -f /etc/debian_version; then
    distro="debian"
elif execlxc test -f /etc/arch-release; then
    distro="arch"
elif execlxc test -f /etc/redhat-release; then
    distro="redhat"
fi

for gpg_file in "${repositorie_gpg[@]}"; do
    name=$(basename "$gpg_file")
    case "$distro" in
        alpine)
            pushlxc "$gpg_file" "/etc/apk/keys/$name"
            ;;
        debian)
            pushlxc "$gpg_file" "/etc/apt/trusted.gpg.d/$name"
            ;;
        arch)
            pushlxc "$gpg_file" "/etc/pacman.d/gnupg/$name"
            ;;
        redhat)
            pushlxc "$gpg_file" "/etc/pki/rpm-gpg/$name"
            ;;
        *)
            echo "Unknown distro: $distro. Skipping GPG key push."
            ;;
    esac
done

for repo_url in "${repositorie_url[@]}"; do
    case "$distro" in
        alpine)
            execlxc sh -c "echo '$repo_url' >> /etc/apk/repositories"
            execlxc apk update
            ;;
        debian)
            execlxc sh -c "echo 'deb $repo_url' >> /etc/apt/sources.list.d/gaminglounge.list"
            execlxc apt update
            ;;
        arch)
            execlxc sh -c "echo '$repo_url' >> /etc/pacman.d/mirrorlist"
            execlxc pacman -Sy
            ;;
        redhat)
            execlxc sh -c "echo '$repo_url' >> /etc/yum.repos.d/gaminglounge.repo"
            execlxc dnf makecache
            ;;
        *)
            echo "Unknown distro: $distro. Skipping repository addition."
            ;;
    esac
done