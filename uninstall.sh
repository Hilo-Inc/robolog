#!/bin/bash
# Robolog Uninstaller Script for Linux/WSL2
# This script completely removes Robolog and all its components

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored output
print_message() {
    echo -e "${2}${1}${NC}"
}

# Function to check if running as root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        print_message "This script must be run as root (use sudo)" "$RED"
        exit 1
    fi
}

# Function to confirm uninstallation
confirm_uninstall() {
    print_message "WARNING: This will completely remove Robolog and all its components!" "$YELLOW"
    print_message "This includes:" "$YELLOW"
    echo "  - All Robolog services (analyzer, app, fluent-bit)"
    echo "  - Ollama service and models (if installed by Robolog)"
    echo "  - All configuration files"
    echo "  - All log files"
    echo "  - The robolog command"
    echo ""
    read -p "Are you sure you want to continue? (yes/no): " -r
    echo
    if [[ ! $REPLY =~ ^[Yy]es$ ]]; then
        print_message "Uninstallation cancelled." "$GREEN"
        exit 0
    fi
}

# Function to stop and disable systemd services
stop_services() {
    print_message "Stopping Robolog services..." "$YELLOW"
    
    # List of services to stop
    services=("robolog-analyzer" "robolog-app" "robolog-fluent-bit" "ollama")
    
    for service in "${services[@]}"; do
        if systemctl list-units --full -all 2>/dev/null | grep -Fq "$service.service"; then
            print_message "  Stopping $service..." "$NC"
            systemctl stop "$service" 2>/dev/null || true
            systemctl disable "$service" 2>/dev/null || true
        fi
    done
}

# Function to kill remaining processes
kill_processes() {
    print_message "Killing any remaining Robolog processes..." "$YELLOW"
    
    # Kill Node.js processes
    pkill -f "analyzer.js" 2>/dev/null || true
    pkill -f "next start" 2>/dev/null || true
    pkill -f "npm run" 2>/dev/null || true
    
    # Kill Fluent Bit
    pkill -f "fluent-bit" 2>/dev/null || true
    
    # Kill Ollama if it was installed by Robolog
    if [ -f "/opt/robolog/.ollama_installed" ]; then
        pkill -f "ollama" 2>/dev/null || true
    fi
    
    # Kill any processes using port 9880 (analyzer)
    if command -v lsof >/dev/null 2>&1; then
        if lsof -i :9880 >/dev/null 2>&1; then
            kill -9 $(lsof -t -i:9880) 2>/dev/null || true
        fi
    fi
    
    # Kill any processes using port 3000 (Next.js app)
    if command -v lsof >/dev/null 2>&1; then
        if lsof -i :3000 >/dev/null 2>&1; then
            kill -9 $(lsof -t -i:3000) 2>/dev/null || true
        fi
    fi
    
    sleep 2
}

# Function to remove systemd service files
remove_systemd_files() {
    print_message "Removing systemd service files..." "$YELLOW"
    
    rm -f /etc/systemd/system/robolog-*.service
    rm -f /etc/systemd/system/ollama.service 2>/dev/null || true
    
    systemctl daemon-reload 2>/dev/null || true
}

# Function to remove Nginx configuration
remove_nginx_config() {
    if command -v nginx >/dev/null 2>&1; then
        print_message "Removing Nginx configuration..." "$YELLOW"
        
        # Remove Nginx sites config
        rm -f /etc/nginx/sites-available/robolog
        rm -f /etc/nginx/sites-enabled/robolog
        
        # Reload Nginx if it's running
        if systemctl is-active --quiet nginx 2>/dev/null; then
            nginx -t 2>/dev/null && systemctl reload nginx 2>/dev/null || true
        fi
    fi
}

# Function to remove installation directories
remove_directories() {
    print_message "Removing Robolog directories..." "$YELLOW"
    
    # Remove main installation directory
    rm -rf /opt/robolog
    
    # Remove log directories
    rm -rf /var/log/robolog
    
    # Remove Fluent Bit config if it was created
    rm -rf /etc/fluent-bit/robolog
    
    # Remove local data directory
    rm -rf /usr/local/share/robolog
}

# Function to remove the robolog command
remove_command() {
    print_message "Removing robolog command..." "$YELLOW"
    
    rm -f /usr/local/bin/robolog
    rm -f /usr/bin/robolog
}

# Function to remove Ollama if it was installed by Robolog
remove_ollama() {
    if [ -f "/opt/robolog/.ollama_installed" ] || [ -f "/usr/local/share/robolog/.ollama_installed" ]; then
        print_message "Removing Ollama (installed by Robolog)..." "$YELLOW"
        
        # Stop Ollama service
        systemctl stop ollama 2>/dev/null || true
        systemctl disable ollama 2>/dev/null || true
        
        # Remove Ollama binary
        rm -f /usr/local/bin/ollama
        rm -f /usr/bin/ollama
        
        # Remove Ollama data (optional - ask user)
        read -p "Do you want to remove Ollama models and data? This will free up several GB (yes/no): " -r
        echo
        if [[ $REPLY =~ ^[Yy]es$ ]]; then
            rm -rf /usr/share/ollama
            rm -rf /root/.ollama
            rm -rf ~/.ollama
        fi
    fi
}

# Function to clean up Node.js dependencies (optional)
cleanup_node_modules() {
    if command -v npm >/dev/null 2>&1; then
        read -p "Do you want to remove globally installed Node.js packages used by Robolog? (yes/no): " -r
        echo
        if [[ $REPLY =~ ^[Yy]es$ ]]; then
            print_message "Cleaning up Node.js packages..." "$YELLOW"
            npm uninstall -g pm2 2>/dev/null || true
            npm uninstall -g nodemon 2>/dev/null || true
        fi
    fi
}

# Function to clean up Docker containers if any exist
cleanup_docker() {
    if command -v docker >/dev/null 2>&1; then
        print_message "Checking for Docker containers..." "$YELLOW"
        
        # Stop and remove Robolog Docker containers
        docker stop robolog-analyzer robolog-app robolog-fluent-bit ollama 2>/dev/null || true
        docker rm robolog-analyzer robolog-app robolog-fluent-bit ollama 2>/dev/null || true
        
        # Remove Robolog Docker images (optional)
        if docker images | grep -q robolog 2>/dev/null; then
            read -p "Do you want to remove Robolog Docker images? (yes/no): " -r
            echo
            if [[ $REPLY =~ ^[Yy]es$ ]]; then
                docker rmi robolog-analyzer robolog-app 2>/dev/null || true
            fi
        fi
        
        # Clean up Docker volumes
        docker volume rm robolog_logs 2>/dev/null || true
    fi
}

# Function to display final cleanup suggestions
final_cleanup() {
    print_message "Robolog has been successfully uninstalled!" "$GREEN"
    print_message "Optional manual cleanup steps:" "$YELLOW"
    echo "  1. Remove any custom webhook configurations from your Discord/Slack/Teams"
    echo "  2. Check and remove any firewall rules that were added for Robolog"
    echo "  3. If you modified /etc/hosts for Robolog, you may want to review it"
    
    if command -v docker >/dev/null 2>&1; then
        echo "  4. Run 'docker system prune' to clean up unused Docker resources"
    fi
    
    print_message "To reinstall Robolog, run:" "$GREEN"
    echo "  curl -fsSL https://raw.githubusercontent.com/Hilo-Inc/robolog/main/install-native.sh | sudo bash"
}

# Main uninstallation process
main() {
    clear
    print_message "Robolog Uninstaller" "$GREEN"
    print_message "===================" "$GREEN"
    
    # Check if running as root
    check_root
    
    # Confirm uninstallation
    confirm_uninstall
    
    # Stop services
    stop_services
    
    # Kill remaining processes
    kill_processes
    
    # Remove systemd files
    remove_systemd_files
    
    # Remove Nginx configuration
    remove_nginx_config
    
    # Remove directories
    remove_directories
    
    # Remove command
    remove_command
    
    # Remove Ollama if installed by Robolog
    remove_ollama
    
    # Clean up Docker if present
    cleanup_docker
    
    # Optional: Clean up Node.js packages
    cleanup_node_modules
    
    # Display final message
    final_cleanup
}

# Run the main function
main "$@"