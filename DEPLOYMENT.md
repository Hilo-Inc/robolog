# Robolog EC2 Deployment Guide

## Prerequisites

- AWS EC2 instance (tested on c7g.2xlarge with ARM architecture)
- Ubuntu 22.04 LTS or Amazon Linux 2023
- Minimum 4GB RAM, 20GB storage
- Security group with ports 80, 443, 3000, 9880 open
- IAM role with necessary permissions (if using AWS services)

## Quick Deploy Script

```bash
# Download and run the deployment script
curl -o deploy.sh https://raw.githubusercontent.com/yourusername/robolog/main/scripts/deploy-ec2.sh
chmod +x deploy.sh
./deploy.sh
```

## Manual Deployment Steps

### 1. Connect to EC2 Instance

```bash
ssh -i your-key.pem ubuntu@203.0.113.10
# or for Amazon Linux
ssh -i your-key.pem ec2-user@203.0.113.10
```

### 2. System Updates and Dependencies

```bash
# Update system
sudo apt update && sudo apt upgrade -y  # Ubuntu
# or
sudo yum update -y  # Amazon Linux

# Install required packages
sudo apt install -y curl git docker.io docker-compose nginx certbot python3-certbot-nginx
# or for Amazon Linux
sudo yum install -y curl git docker nginx
sudo usermod -aG docker $USER
newgrp docker
```

### 3. Install Docker and Docker Compose (if not installed)

```bash
# Docker installation
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Docker Compose
sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
sudo chmod +x /usr/local/bin/docker-compose
```

### 4. Install Ollama

```bash
# Install Ollama
curl -fsSL https://ollama.ai/install.sh | sh

# Start Ollama service
sudo systemctl enable ollama
sudo systemctl start ollama

# Pull required models
ollama pull gemma3n:e2b
ollama pull qwen3:8b
ollama pull llama3.2:1b
ollama pull phi3:mini
```

### 5. Clone and Setup Robolog

```bash
# Create application directory
sudo mkdir -p /opt/robolog
sudo chown $USER:$USER /opt/robolog
cd /opt

# Clone repository
git clone https://github.com/yourusername/robolog.git
cd robolog

# Create required directories
mkdir -p logs
mkdir -p data
mkdir -p backups

# Copy and configure environment
cp .env.example .env
nano .env  # Edit with your configuration
```

### 6. Configure Environment Variables

Update the `.env` file with your specific values:

```bash
# Essential configurations
WEBHOOK_URL=your-webhook-url
WEBHOOK_PLATFORM=discord
MODEL_NAME=gemma3n:e2b
LANGUAGE=en

# AWS specific
EC2_INSTANCE_ID=i-0123456789abcdef0
EC2_PUBLIC_IP=203.0.113.10
EC2_PRIVATE_IP=172.31.0.10
AWS_REGION=us-east-1

# Domain (optional)
DOMAIN_NAME=robolog.yourdomain.com
SSL_CERT_EMAIL=admin@yourdomain.com
```

### 7. Configure Nginx Reverse Proxy

```bash
sudo nano /etc/nginx/sites-available/robolog
```

Add the following configuration:

```nginx
server {
    listen 80;
    server_name 203.0.113.10;  # Replace with your domain if available

    location / {
        proxy_pass http://localhost:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_cache_bypass $http_upgrade;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }

    location /api/analyzer {
        proxy_pass http://localhost:9880;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_cache_bypass $http_upgrade;
    }

    location /ws {
        proxy_pass http://localhost:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
}
```

Enable the site:

```bash
sudo ln -s /etc/nginx/sites-available/robolog /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl restart nginx
```

### 8. SSL Configuration (Optional but Recommended)

If you have a domain name:

```bash
sudo certbot --nginx -d robolog.yourdomain.com
```

### 9. Build and Start Services

```bash
cd /opt/robolog

# Build services
docker-compose build

# Start services in detached mode
docker-compose up -d

# Check service status
docker-compose ps

# View logs
docker-compose logs -f
```

### 10. Create Systemd Service (Optional)

Create a systemd service for automatic startup:

```bash
sudo nano /etc/systemd/system/robolog.service
```

Add:

```ini
[Unit]
Description=Robolog AI Log Monitoring
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/opt/robolog
ExecStart=/usr/local/bin/docker-compose up -d
ExecStop=/usr/local/bin/docker-compose down
User=ubuntu

[Install]
WantedBy=multi-user.target
```

Enable the service:

```bash
sudo systemctl daemon-reload
sudo systemctl enable robolog
sudo systemctl start robolog
```

## Post-Deployment Configuration

### 1. Verify Installation

```bash
# Check all services are running
docker-compose ps

# Test analyzer health
curl http://localhost:9880/health

# Test web interface
curl http://localhost:3000/api/health

# Generate test errors
docker-compose exec analyzer node /app/test-errors.js
```

### 2. Configure Security Group

Ensure your EC2 security group allows:
- Port 80 (HTTP)
- Port 443 (HTTPS)
- Port 22 (SSH)
- Port 3000 (Next.js app - only if needed for direct access)
- Port 9880 (Analyzer - only if needed for direct access)

### 3. Set Up Monitoring

```bash
# View real-time logs
docker-compose logs -f

# Check disk usage
df -h

# Monitor memory usage
free -m

# Check Docker stats
docker stats
```

### 4. Configure Backups

```bash
# Create backup script
nano /opt/robolog/backup.sh
```

Add:

```bash
#!/bin/bash
BACKUP_DIR="/opt/robolog/backups"
DATE=$(date +%Y%m%d_%H%M%S)

# Backup configuration
cp /opt/robolog/.env $BACKUP_DIR/env_$DATE.bak

# Backup logs
tar -czf $BACKUP_DIR/logs_$DATE.tar.gz /opt/robolog/logs/

# Clean old backups (keep last 7 days)
find $BACKUP_DIR -type f -mtime +7 -delete

# Optional: Upload to S3
# aws s3 cp $BACKUP_DIR/logs_$DATE.tar.gz s3://your-backup-bucket/robolog/
```

Make executable and add to cron:

```bash
chmod +x /opt/robolog/backup.sh
crontab -e
# Add: 0 2 * * * /opt/robolog/backup.sh
```

## Maintenance Commands

### Update Application

```bash
cd /opt/robolog
git pull origin main
docker-compose down
docker-compose build
docker-compose up -d
```

### View Logs

```bash
# All services
docker-compose logs

# Specific service
docker-compose logs analyzer
docker-compose logs app

# Follow logs
docker-compose logs -f
```

### Restart Services

```bash
# All services
docker-compose restart

# Specific service
docker-compose restart analyzer
docker-compose restart app
```

### Clean Up

```bash
# Remove stopped containers
docker container prune

# Remove unused images
docker image prune

# Clean logs
truncate -s 0 /opt/robolog/logs/all.log
```

## Troubleshooting

### Service Won't Start

```bash
# Check port conflicts
sudo netstat -tulpn | grep -E '(3000|9880|80)'

# Check Docker status
systemctl status docker

# Check disk space
df -h

# Check memory
free -m
```

### Analyzer Not Processing Logs

```bash
# Check Fluent Bit
docker-compose logs fluent-bit

# Check log file
tail -f /opt/robolog/logs/all.log

# Test Ollama
curl http://localhost:11434/api/generate -d '{
  "model": "gemma3n:e2b",
  "prompt": "Test"
}'
```

### Webhook Not Working

```bash
# Test webhook manually
curl -X POST your-webhook-url \
  -H "Content-Type: application/json" \
  -d '{"content": "Test message from Robolog"}'

# Check analyzer logs for webhook errors
docker-compose logs analyzer | grep -i webhook
```

## Performance Tuning

### For High-Volume Logs

Edit `docker-compose.yml`:

```yaml
services:
  analyzer:
    environment:
      - LOG_POLL_INTERVAL=30  # Faster polling
      - MAX_BATCH_SIZE=20      # Larger batches
    deploy:
      resources:
        limits:
          memory: 2G
          cpus: '2'
```

### For ARM Architecture (c7g instances)

Ensure using ARM-compatible images:

```yaml
services:
  app:
    platform: linux/arm64
  analyzer:
    platform: linux/arm64
```

## Security Hardening

### 1. Enable Firewall

```bash
sudo ufw allow 22/tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw enable
```

### 2. Secure Docker

```bash
# Limit Docker daemon exposure
sudo nano /etc/docker/daemon.json
```

Add:

```json
{
  "icc": false,
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "10m",
    "max-file": "3"
  }
}
```

### 3. Regular Updates

```bash
# Create update script
nano /opt/robolog/update.sh
```

Add:

```bash
#!/bin/bash
sudo apt update && sudo apt upgrade -y
docker system prune -af
cd /opt/robolog && git pull && docker-compose pull
docker-compose up -d
```

## Support

- Check logs: `docker-compose logs`
- Health status: `curl http://localhost/api/health`
- Generate test errors: `make test-errors`
- Documentation: `/opt/robolog/CLAUDE.md`

For issues, check the [GitHub repository](https://github.com/yourusername/robolog/issues).