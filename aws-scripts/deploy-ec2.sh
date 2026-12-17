#!/bin/bash

#################################################################
# Robolog EC2 Deployment Script
# 
# This script automates the deployment of Robolog on EC2
# Tested on Ubuntu 22.04 LTS and Amazon Linux 2023
#
# Usage: ./deploy-ec2.sh [options]
#   -d DOMAIN    : Domain name for SSL (optional)
#   -e EMAIL     : Email for SSL certificate (optional)
#   -w WEBHOOK   : Webhook URL for notifications
#   -p PLATFORM  : Webhook platform (discord/slack/teams/telegram)
#   -m MODEL     : Ollama model (default: gemma3n:e2b)
#   -h           : Show help
#################################################################

set -e  # Exit on error

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Default values
DOMAIN=""
EMAIL=""
WEBHOOK_URL=""
WEBHOOK_PLATFORM="discord"
MODEL_NAME="gemma3n:e2b"
INSTALL_DIR="/opt/robolog"
REPO_URL="https://github.com/yourusername/robolog.git"

# Function to print colored output
print_status() {
    echo -e "${GREEN}[✓]${NC} $1"
}

print_error() {
    echo -e "${RED}[✗]${NC} $1"
    exit 1
}

print_warning() {
    echo -e "${YELLOW}[!]${NC} $1"
}

print_info() {
    echo -e "${BLUE}[i]${NC} $1"
}

# Parse command line arguments
while getopts "d:e:w:p:m:h" opt; do
    case $opt in
        d) DOMAIN="$OPTARG" ;;
        e) EMAIL="$OPTARG" ;;
        w) WEBHOOK_URL="$OPTARG" ;;
        p) WEBHOOK_PLATFORM="$OPTARG" ;;
        m) MODEL_NAME="$OPTARG" ;;
        h) 
            echo "Usage: $0 [options]"
            echo "  -d DOMAIN    : Domain name for SSL (optional)"
            echo "  -e EMAIL     : Email for SSL certificate (optional)"
            echo "  -w WEBHOOK   : Webhook URL for notifications"
            echo "  -p PLATFORM  : Webhook platform (discord/slack/teams/telegram)"
            echo "  -m MODEL     : Ollama model (default: gemma3n:e2b)"
            echo "  -h           : Show help"
            exit 0
            ;;
        \?) print_error "Invalid option: -$OPTARG" ;;
    esac
done

# Header
echo "================================================"
echo "       Robolog EC2 Deployment Script           "
echo "================================================"
echo ""

# Detect OS
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$ID
    OS_VERSION=$VERSION_ID
else
    print_error "Cannot detect OS"
fi

print_info "Detected OS: $OS $OS_VERSION"

# Function to install packages based on OS
install_packages() {
    if [ "$OS" = "ubuntu" ] || [ "$OS" = "debian" ]; then
        print_status "Updating package lists..."
        sudo apt-get update -qq
        
        print_status "Installing required packages..."
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
            curl \
            git \
            wget \
            nginx \
            certbot \
            python3-certbot-nginx \
            jq \
            htop \
            net-tools \
            unzip
    elif [ "$OS" = "amzn" ] || [ "$OS" = "rhel" ] || [ "$OS" = "centos" ]; then
        print_status "Updating package lists..."
        sudo yum update -y -q
        
        print_status "Installing required packages..."
        sudo yum install -y -q \
            curl \
            git \
            wget \
            nginx \
            jq \
            htop \
            net-tools \
            unzip
    else
        print_error "Unsupported OS: $OS"
    fi
}

# Function to install Docker
install_docker() {
    if command -v docker &> /dev/null; then
        print_status "Docker is already installed"
    else
        print_status "Installing Docker..."
        curl -fsSL https://get.docker.com -o get-docker.sh
        sudo sh get-docker.sh
        rm get-docker.sh
        
        # Add current user to docker group
        sudo usermod -aG docker $USER
        print_warning "You may need to log out and back in for docker group changes to take effect"
    fi
    
    # Install Docker Compose
    if command -v docker-compose &> /dev/null; then
        print_status "Docker Compose is already installed"
    else
        print_status "Installing Docker Compose..."
        sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" \
            -o /usr/local/bin/docker-compose
        sudo chmod +x /usr/local/bin/docker-compose
    fi
    
    # Start Docker service
    sudo systemctl enable docker
    sudo systemctl start docker
}

# Function to install Ollama
install_ollama() {
    if command -v ollama &> /dev/null; then
        print_status "Ollama is already installed"
    else
        print_status "Installing Ollama..."
        curl -fsSL https://ollama.ai/install.sh | sh
    fi
    
    # Start Ollama service
    sudo systemctl enable ollama
    sudo systemctl start ollama
    
    # Wait for Ollama to be ready
    print_status "Waiting for Ollama to start..."
    sleep 5
    
    # Pull models
    print_status "Pulling Ollama models (this may take a while)..."
    ollama pull $MODEL_NAME || print_warning "Failed to pull model $MODEL_NAME"
    
    # Pull additional models
    for model in "qwen3:8b" "llama3.2:1b" "phi3:mini"; do
        print_info "Pulling model: $model"
        ollama pull $model || print_warning "Failed to pull model $model"
    done
}

# Function to setup Robolog
setup_robolog() {
    print_status "Setting up Robolog..."
    
    # Create installation directory
    sudo mkdir -p $INSTALL_DIR
    sudo chown $USER:$USER $INSTALL_DIR
    cd /opt
    
    # Clone or update repository
    if [ -d "$INSTALL_DIR/.git" ]; then
        print_status "Updating existing Robolog installation..."
        cd $INSTALL_DIR
        git pull origin main
    else
        print_status "Cloning Robolog repository..."
        git clone $REPO_URL robolog
        cd $INSTALL_DIR
    fi
    
    # Create required directories
    mkdir -p logs data backups
    
    # Setup environment file
    if [ ! -f .env ]; then
        print_status "Creating environment configuration..."
        cp .env.example .env
        
        # Update webhook URL if provided
        if [ -n "$WEBHOOK_URL" ]; then
            sed -i "s|WEBHOOK_URL=.*|WEBHOOK_URL=$WEBHOOK_URL|" .env
            sed -i "s|DISCORD_WEBHOOK_URL=.*|DISCORD_WEBHOOK_URL=$WEBHOOK_URL|" .env
        fi
        
        # Update platform
        sed -i "s|WEBHOOK_PLATFORM=.*|WEBHOOK_PLATFORM=$WEBHOOK_PLATFORM|" .env
        
        # Update model
        sed -i "s|MODEL_NAME=.*|MODEL_NAME=$MODEL_NAME|" .env
        
        # Get EC2 metadata
        EC2_INSTANCE_ID=$(ec2-metadata --instance-id 2>/dev/null | cut -d " " -f 2) || EC2_INSTANCE_ID=""
        EC2_PUBLIC_IP=$(ec2-metadata --public-ipv4 2>/dev/null | cut -d " " -f 2) || EC2_PUBLIC_IP=$(curl -s ifconfig.me)
        EC2_PRIVATE_IP=$(ec2-metadata --local-ipv4 2>/dev/null | cut -d " " -f 2) || EC2_PRIVATE_IP=""
        
        # Update EC2 configuration
        if [ -n "$EC2_INSTANCE_ID" ]; then
            sed -i "s|EC2_INSTANCE_ID=.*|EC2_INSTANCE_ID=$EC2_INSTANCE_ID|" .env
        fi
        if [ -n "$EC2_PUBLIC_IP" ]; then
            sed -i "s|EC2_PUBLIC_IP=.*|EC2_PUBLIC_IP=$EC2_PUBLIC_IP|" .env
        fi
        if [ -n "$EC2_PRIVATE_IP" ]; then
            sed -i "s|EC2_PRIVATE_IP=.*|EC2_PRIVATE_IP=$EC2_PRIVATE_IP|" .env
        fi
        
        # Update domain if provided
        if [ -n "$DOMAIN" ]; then
            sed -i "s|DOMAIN_NAME=.*|DOMAIN_NAME=$DOMAIN|" .env
        fi
        if [ -n "$EMAIL" ]; then
            sed -i "s|SSL_CERT_EMAIL=.*|SSL_CERT_EMAIL=$EMAIL|" .env
        fi
        
        # Generate secure JWT secret
        JWT_SECRET=$(openssl rand -base64 32)
        sed -i "s|JWT_SECRET=.*|JWT_SECRET=$JWT_SECRET|" .env
        
        print_status "Environment configuration created"
    else
        print_warning "Environment file already exists, skipping configuration"
    fi
}

# Function to configure Nginx
configure_nginx() {
    print_status "Configuring Nginx..."
    
    # Get public IP if not set
    if [ -z "$EC2_PUBLIC_IP" ]; then
        EC2_PUBLIC_IP=$(curl -s ifconfig.me)
    fi
    
    # Create Nginx configuration
    sudo tee /etc/nginx/sites-available/robolog > /dev/null << EOF
server {
    listen 80;
    server_name ${DOMAIN:-$EC2_PUBLIC_IP};
    
    client_max_body_size 10M;
    
    # Gzip compression
    gzip on;
    gzip_vary on;
    gzip_min_length 1024;
    gzip_types text/plain text/css text/xml text/javascript application/json application/javascript application/xml+rss application/rss+xml application/atom+xml image/svg+xml text/javascript application/vnd.ms-fontobject application/x-font-ttf font/opentype;
    
    location / {
        proxy_pass http://localhost:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_cache_bypass \$http_upgrade;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        
        # Timeouts
        proxy_connect_timeout 60s;
        proxy_send_timeout 60s;
        proxy_read_timeout 60s;
    }
    
    location /api/analyzer {
        proxy_pass http://localhost:9880;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_cache_bypass \$http_upgrade;
    }
    
    location /ws {
        proxy_pass http://localhost:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
    }
    
    # Health check endpoint
    location /health {
        access_log off;
        return 200 "healthy\n";
        add_header Content-Type text/plain;
    }
}
EOF
    
    # Enable site
    sudo ln -sf /etc/nginx/sites-available/robolog /etc/nginx/sites-enabled/
    
    # Remove default site if exists
    sudo rm -f /etc/nginx/sites-enabled/default
    
    # Test Nginx configuration
    sudo nginx -t
    
    # Restart Nginx
    sudo systemctl enable nginx
    sudo systemctl restart nginx
    
    print_status "Nginx configured successfully"
}

# Function to setup SSL
setup_ssl() {
    if [ -n "$DOMAIN" ] && [ -n "$EMAIL" ]; then
        print_status "Setting up SSL certificate for $DOMAIN..."
        sudo certbot --nginx -d $DOMAIN --non-interactive --agree-tos -m $EMAIL
        
        # Setup auto-renewal
        echo "0 0 * * * /usr/bin/certbot renew --quiet" | sudo crontab -
        
        print_status "SSL certificate installed successfully"
    else
        print_warning "Skipping SSL setup (no domain/email provided)"
    fi
}

# Function to build and start services
start_services() {
    print_status "Building and starting Docker services..."
    cd $INSTALL_DIR
    
    # Build services
    sudo docker-compose build
    
    # Start services
    sudo docker-compose up -d
    
    # Wait for services to start
    print_status "Waiting for services to start..."
    sleep 10
    
    # Check service health
    if curl -f http://localhost:9880/health > /dev/null 2>&1; then
        print_status "Analyzer service is healthy"
    else
        print_warning "Analyzer service health check failed"
    fi
    
    if curl -f http://localhost:3000/api/health > /dev/null 2>&1; then
        print_status "Web interface is healthy"
    else
        print_warning "Web interface health check failed"
    fi
}

# Function to create systemd service
create_systemd_service() {
    print_status "Creating systemd service..."
    
    sudo tee /etc/systemd/system/robolog.service > /dev/null << EOF
[Unit]
Description=Robolog AI Log Monitoring
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$INSTALL_DIR
ExecStart=/usr/local/bin/docker-compose up -d
ExecStop=/usr/local/bin/docker-compose down
User=$USER

[Install]
WantedBy=multi-user.target
EOF
    
    sudo systemctl daemon-reload
    sudo systemctl enable robolog
    
    print_status "Systemd service created"
}

# Function to setup firewall
setup_firewall() {
    if command -v ufw &> /dev/null; then
        print_status "Configuring firewall..."
        sudo ufw allow 22/tcp
        sudo ufw allow 80/tcp
        sudo ufw allow 443/tcp
        sudo ufw --force enable
        print_status "Firewall configured"
    else
        print_warning "UFW not found, skipping firewall configuration"
    fi
}

# Function to display completion message
show_completion() {
    echo ""
    echo "================================================"
    echo "       Robolog Deployment Complete!            "
    echo "================================================"
    echo ""
    print_status "Installation Summary:"
    echo "  • Installation Directory: $INSTALL_DIR"
    echo "  • Web Interface: http://${DOMAIN:-$EC2_PUBLIC_IP}"
    if [ -n "$DOMAIN" ]; then
        echo "  • Secure URL: https://$DOMAIN"
    fi
    echo "  • Analyzer API: http://${EC2_PUBLIC_IP}:9880"
    echo ""
    print_status "Service Management:"
    echo "  • Start services: sudo systemctl start robolog"
    echo "  • Stop services: sudo systemctl stop robolog"
    echo "  • View logs: docker-compose logs -f"
    echo "  • Service status: docker-compose ps"
    echo ""
    print_status "Next Steps:"
    echo "  1. Edit configuration: nano $INSTALL_DIR/.env"
    echo "  2. Test webhook: docker-compose exec analyzer node /app/test-errors.js"
    echo "  3. Monitor logs: tail -f $INSTALL_DIR/logs/all.log"
    echo ""
    if [ -z "$WEBHOOK_URL" ]; then
        print_warning "Remember to configure your webhook URL in $INSTALL_DIR/.env"
    fi
    echo ""
}

# Main installation flow
main() {
    print_info "Starting Robolog deployment..."
    
    # Check if running as root
    if [ "$EUID" -eq 0 ]; then
        print_error "Please run this script as a regular user (not root)"
    fi
    
    # Install required packages
    install_packages
    
    # Install Docker
    install_docker
    
    # Install Ollama
    install_ollama
    
    # Setup Robolog
    setup_robolog
    
    # Configure Nginx
    configure_nginx
    
    # Setup SSL if domain provided
    setup_ssl
    
    # Start services
    start_services
    
    # Create systemd service
    create_systemd_service
    
    # Setup firewall
    setup_firewall
    
    # Show completion message
    show_completion
}

# Run main function
main

# Exit successfully
exit 0