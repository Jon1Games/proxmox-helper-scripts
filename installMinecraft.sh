#!/bin/bash

if [ "$UID" -ne 0 ]; then
    echo "This script must be run as root. Please use sudo."
    exit 1
fi

container_id="$1"
if [ -z "$container_id" ]; then
    echo "Usage: $0 <container_id> <minecraft_type> <version>"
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

minecraft_types=(
    "paper"
)

# test if alpine
if ! pct exec "$container_id" -- grep -q "ID=alpine" /etc/os-release; then
    echo "This script is designed to run on Alpine Linux."
    exit 1
fi

minecraft_type="$2"
if [ -z "$minecraft_type" ]; then
    echo "Usage: $0 <container_id> <minecraft_type> <version>"
    echo "Available types: ${minecraft_types[*]}"
    exit 1
fi

minecraft_version="$3"
if [ -z "$minecraft_version" ]; then
    echo "Usage: $0 <container_id> <minecraft_type> <version>"
    exit 1
fi
echo "Using Minecraft version: $minecraft_version"

# Add amazon-corretto repo
if [ ! -f "/tmp/amazoncorretto.rsa.pub" ]; then
    wget -O /tmp/amazoncorretto.rsa.pub https://apk.corretto.aws/amazoncorretto.rsa.pub
else
    echo "/tmp/amazoncorretto.rsa.pub already exists, skipping download."
fi
pushlxc /tmp/amazoncorretto.rsa.pub /etc/apk/keys/amazoncorretto.rsa.pub
execlxc sh -c "echo "https://apk.corretto.aws/" >> /etc/apk/repositories"
execlxc apk update

IFS='.' read -r major minor patch <<< "$minecraft_version"
if [ "$major" -eq 1 ]; then
    if [ "$minor" -lt 10 ]; then
        execlxc apk add amazon-corretto-8
    elif [ "$minor" -lt 17 ]; then
        execlxc apk add amazon-corretto-11
    elif [ "$minor" -lt 21 ]; then
        execlxc apk add amazon-corretto-17
    else
        execlxc apk add amazon-corretto-21
    fi
else
    echo "Where did you get minecraft major version: $major?"
    exit 1
fi

case "$minecraft_type" in
    paper)
        echo "Selected Minecraft type: paper"
        # Fetch the latest build number for the specified version
        build_json=$(curl -s "https://api.papermc.io/v2/projects/paper/versions/${minecraft_version}")
        build_number=$(echo "$build_json" | jq -r '.builds[-1]')
        if [ "$minecraft_version" = "latest" ] || [ "$build_number" = "null" ]; then
            # Get latest version if not specified or invalid
            versions_json=$(curl -s "https://api.papermc.io/v2/projects/paper")
            minecraft_version=$(echo "$versions_json" | jq -r '.versions[-1]')
            build_json=$(curl -s "https://api.papermc.io/v2/projects/paper/versions/${minecraft_version}")
            build_number=$(echo "$build_json" | jq -r '.builds[-1]')
        fi

        if [ -z "$build_number" ] || [ "$build_number" = "null" ]; then
            echo "Could not find a valid build for version $minecraft_version"
            exit 1
        fi

        jar_name="paper-${minecraft_version}-${build_number}.jar"
        download_url="https://api.papermc.io/v2/projects/paper/versions/${minecraft_version}/builds/${build_number}/downloads/${jar_name}"
        ;;
    forge)
        echo "Selected Minecraft type: forge"
        if [ -n "$build_number" ]; then
            download_url="https://maven.minecraftforge.net/net/minecraftforge/forge/${minecraft_version}-${build_number}/forge-${minecraft_version}-${build_number}-installer.jar"
            jar_name="forge-${minecraft_version}-${build_number}-installer.jar"
        else
            case "$minecraft_version" in
            "1.20.1")
                download_url="https://maven.minecraftforge.net/net/minecraftforge/forge/1.20.1-47.4.6/forge-1.20.1-47.4.6-installer.jar"
                jar_name="forge-1.20.1-47.4.6-installer.jar"
                ;;
            *)
                echo "Forge installer URL for version $minecraft_version is not specified."
                exit 1
                ;;
            esac
        fi
        
        ;;
    *)
        echo "Unknown Minecraft type: $minecraft_type"
        echo "Available types: ${minecraft_types[*]}"
        exit 1
        ;;
esac

echo "Preparing to download $jar_name from $download_url"
mkdir -p /tmp/minecraft
if [ ! -f "/tmp/minecraft/$jar_name" ]; then
    wget -O "/tmp/minecraft/$jar_name" "$download_url"
else
    echo "/tmp/minecraft/$jar_name already exists, skipping download."
fi

# Push files
execlxc mkdir -p /usr/local/share/minecraft/
execlxc mkdir -p /var/minecraft
if [ "$minecraft_type" != "forge" ]; then
    pushlxc /var/minecraft/start.sh /usr/local/share/minecraft/start.sh
fi
pushlxc "/tmp/minecraft/$jar_name" "/usr/local/share/minecraft/server.jar"
execlxc sh -c "echo $jar_name > /usr/local/share/minecraft/version"
if [ "$minecraft_type" = "forge" ]; then
    execlxc chmod +x /usr/local/share/minecraft/server.jar
    execlxc sh -c "cd /usr/local/share/minecraft && java -jar server.jar --installServer"
    execlxc sed -i 's/"\$@"/nogui "\$@"/' /usr/local/share/minecraft/run.sh
    execlxc sed -i 's/java /exec \/usr\/lib\/jvm\/default-jvm\/bin\/java /' /usr/local/share/minecraft/run.sh
    execlxc mv /usr/local/share/minecraft/user_jvm_args.txt /var/minecraft/user_jvm_args.txt
    execlxc mv /usr/local/share/minecraft/libraries /var/minecraft/libraries
    execlxc mv /usr/local/share/minecraft/run.sh /usr/local/share/minecraft/start.sh
fi
pushlxc /var/minecraft/server.properties /var/minecraft/server.properties
execlxc sh -c "echo "eula=true" > /var/minecraft/eula.txt"
pushlxc /var/minecraft/server-icon.png /var/minecraft/server-icon.png

# Set permissions
execlxc chmod +x /usr/local/share/minecraft/start.sh

# Enable and start the Minecraft service for different operating systems
if execlxc grep -q "ID=alpine" /etc/os-release; then
    execlxc apk add ncurses
    execlxc apk add screen
    pushlxc /var/minecraft/minecraft.open-rc.service /etc/init.d/minecraft
    execlxc chmod +x /etc/init.d/minecraft
    execlxc rc-update add minecraft default
    execlxc rc-service minecraft start
else
    echo "Unsupported OS."
fi
