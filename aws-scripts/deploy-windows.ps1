#################################################################
# Robolog Windows 11 Deployment Script
# 
# This script automates the deployment of Robolog on Windows 11
# Requires PowerShell 7+ and Administrator privileges
#
# Usage: .\deploy-windows.ps1 [options]
#   -Domain      : Domain name for SSL (optional)
#   -Email       : Email for SSL certificate (optional)
#   -WebhookUrl  : Webhook URL for notifications
#   -Platform    : Webhook platform (discord/slack/teams/telegram)
#   -ModelName   : Ollama model (default: gemma3n:e2b)
#   -InstallPath : Installation directory (default: C:\robolog)
#################################################################

param(
    [string]$Domain = "",
    [string]$Email = "",
    [string]$WebhookUrl = "",
    [string]$Platform = "discord",
    [string]$ModelName = "gemma3n:e2b",
    [string]$InstallPath = "C:\robolog",
    [string]$RepoUrl = "https://github.com/yourusername/robolog.git",
    [switch]$Help
)

# Requires PowerShell 7+
#Requires -Version 7.0

# Script configuration
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# Color functions for output
function Write-Status {
    param([string]$Message)
    Write-Host "[✓] " -ForegroundColor Green -NoNewline
    Write-Host $Message
}

function Write-Error-Custom {
    param([string]$Message)
    Write-Host "[✗] " -ForegroundColor Red -NoNewline
    Write-Host $Message
    exit 1
}

function Write-Warning-Custom {
    param([string]$Message)
    Write-Host "[!] " -ForegroundColor Yellow -NoNewline
    Write-Host $Message
}

function Write-Info {
    param([string]$Message)
    Write-Host "[i] " -ForegroundColor Blue -NoNewline
    Write-Host $Message
}

# Show help if requested
if ($Help) {
    Write-Host @"
Robolog Windows 11 Deployment Script

Usage: .\deploy-windows.ps1 [options]

Options:
  -Domain       : Domain name for SSL (optional)
  -Email        : Email for SSL certificate (optional)
  -WebhookUrl   : Webhook URL for notifications
  -Platform     : Webhook platform (discord/slack/teams/telegram)
  -ModelName    : Ollama model (default: gemma3n:e2b)
  -InstallPath  : Installation directory (default: C:\robolog)
  -Help         : Show this help message

Examples:
  .\deploy-windows.ps1 -WebhookUrl "https://discord.com/api/webhooks/..." -Platform discord
  .\deploy-windows.ps1 -Domain "robolog.example.com" -Email "admin@example.com"
"@
    exit 0
}

# Header
Write-Host ""
Write-Host "================================================" -ForegroundColor Cyan
Write-Host "     Robolog Windows 11 Deployment Script      " -ForegroundColor Cyan
Write-Host "================================================" -ForegroundColor Cyan
Write-Host ""

# Check for administrator privileges
function Test-Administrator {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Administrator)) {
    Write-Error-Custom "This script must be run as Administrator. Please restart PowerShell as Administrator."
}

Write-Info "Running as Administrator"

# Check PowerShell version
if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Error-Custom "PowerShell 7 or higher is required. Please install from: https://aka.ms/powershell"
}

Write-Info "PowerShell version: $($PSVersionTable.PSVersion)"

# Function to check if a command exists
function Test-Command {
    param([string]$Command)
    return $null -ne (Get-Command $Command -ErrorAction SilentlyContinue)
}

# Function to download file with progress
function Download-FileWithProgress {
    param(
        [string]$Url,
        [string]$OutputPath
    )
    
    Write-Info "Downloading from $Url..."
    
    try {
        $response = Invoke-WebRequest -Uri $Url -OutFile $OutputPath -UseBasicParsing
        Write-Status "Download completed"
    }
    catch {
        Write-Error-Custom "Failed to download: $_"
    }
}

# Function to install Chocolatey
function Install-Chocolatey {
    if (Test-Command choco) {
        Write-Status "Chocolatey is already installed"
    }
    else {
        Write-Status "Installing Chocolatey package manager..."
        Set-ExecutionPolicy Bypass -Scope Process -Force
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
        Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
        
        # Refresh PATH
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
        
        if (Test-Command choco) {
            Write-Status "Chocolatey installed successfully"
        }
        else {
            Write-Error-Custom "Failed to install Chocolatey"
        }
    }
}

# Function to install Git
function Install-Git {
    if (Test-Command git) {
        Write-Status "Git is already installed"
        git --version
    }
    else {
        Write-Status "Installing Git..."
        choco install git -y --no-progress
        
        # Refresh PATH
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
        
        if (Test-Command git) {
            Write-Status "Git installed successfully"
        }
        else {
            Write-Error-Custom "Failed to install Git"
        }
    }
}

# Function to install Docker Desktop
function Install-Docker {
    if (Test-Command docker) {
        Write-Status "Docker is already installed"
        docker --version
    }
    else {
        Write-Status "Installing Docker Desktop..."
        
        # Check for WSL2
        Write-Info "Checking WSL2 status..."
        $wslStatus = wsl --status 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Status "Installing WSL2..."
            wsl --install --no-distribution
            Write-Warning-Custom "WSL2 installed. A system restart may be required."
        }
        
        # Download Docker Desktop installer
        $dockerUrl = "https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe"
        $dockerInstaller = "$env:TEMP\DockerDesktopInstaller.exe"
        
        Download-FileWithProgress -Url $dockerUrl -OutputPath $dockerInstaller
        
        Write-Status "Installing Docker Desktop (this may take a few minutes)..."
        Start-Process -FilePath $dockerInstaller -ArgumentList "install", "--quiet", "--accept-license" -Wait
        
        # Clean up installer
        Remove-Item $dockerInstaller -Force -ErrorAction SilentlyContinue
        
        Write-Status "Docker Desktop installed"
        Write-Warning-Custom "Please start Docker Desktop manually if it's not running"
        
        # Wait for Docker to start
        Write-Info "Waiting for Docker to start..."
        $maxAttempts = 30
        $attempt = 0
        while ($attempt -lt $maxAttempts) {
            if (Test-Command docker) {
                try {
                    docker version | Out-Null
                    Write-Status "Docker is running"
                    break
                }
                catch {
                    Start-Sleep -Seconds 2
                    $attempt++
                }
            }
            else {
                Start-Sleep -Seconds 2
                $attempt++
            }
        }
        
        if ($attempt -eq $maxAttempts) {
            Write-Warning-Custom "Docker is not responding. Please start Docker Desktop manually."
        }
    }
}

# Function to install Docker Compose
function Install-DockerCompose {
    if (Test-Command docker-compose) {
        Write-Status "Docker Compose is already installed"
        docker-compose --version
    }
    else {
        Write-Info "Docker Compose is included with Docker Desktop"
        
        # Verify docker-compose is available
        docker compose version | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Status "Docker Compose is available"
        }
        else {
            Write-Warning-Custom "Docker Compose not found. Please ensure Docker Desktop is properly installed."
        }
    }
}

# Function to install Ollama
function Install-Ollama {
    if (Test-Command ollama) {
        Write-Status "Ollama is already installed"
        ollama --version
    }
    else {
        Write-Status "Installing Ollama..."
        
        # Download Ollama installer
        $ollamaUrl = "https://ollama.ai/download/OllamaSetup.exe"
        $ollamaInstaller = "$env:TEMP\OllamaSetup.exe"
        
        Download-FileWithProgress -Url $ollamaUrl -OutputPath $ollamaInstaller
        
        Write-Status "Running Ollama installer..."
        Start-Process -FilePath $ollamaInstaller -ArgumentList "/S" -Wait
        
        # Clean up installer
        Remove-Item $ollamaInstaller -Force -ErrorAction SilentlyContinue
        
        # Refresh PATH
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
        
        if (Test-Command ollama) {
            Write-Status "Ollama installed successfully"
            
            # Start Ollama service
            Write-Status "Starting Ollama service..."
            Start-Process "ollama" -ArgumentList "serve" -WindowStyle Hidden
            Start-Sleep -Seconds 5
        }
        else {
            Write-Error-Custom "Failed to install Ollama"
        }
    }
    
    # Pull models
    Write-Status "Pulling Ollama models (this may take a while)..."
    
    try {
        & ollama pull $ModelName
        Write-Status "Model $ModelName pulled successfully"
    }
    catch {
        Write-Warning-Custom "Failed to pull model $ModelName"
    }
    
    # Pull additional models
    $additionalModels = @("qwen3:8b", "llama3.2:1b", "phi3:mini")
    foreach ($model in $additionalModels) {
        Write-Info "Pulling model: $model"
        try {
            & ollama pull $model
        }
        catch {
            Write-Warning-Custom "Failed to pull model $model"
        }
    }
}

# Function to install Node.js
function Install-NodeJS {
    if (Test-Command node) {
        Write-Status "Node.js is already installed"
        node --version
    }
    else {
        Write-Status "Installing Node.js..."
        choco install nodejs -y --no-progress
        
        # Refresh PATH
        $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
        
        if (Test-Command node) {
            Write-Status "Node.js installed successfully"
        }
        else {
            Write-Error-Custom "Failed to install Node.js"
        }
    }
}

# Function to install Nginx (using nginx-winservice)
function Install-Nginx {
    $nginxPath = "C:\nginx"
    
    if (Test-Path "$nginxPath\nginx.exe") {
        Write-Status "Nginx is already installed"
    }
    else {
        Write-Status "Installing Nginx..."
        
        # Download Nginx for Windows
        $nginxUrl = "https://nginx.org/download/nginx-1.24.0.zip"
        $nginxZip = "$env:TEMP\nginx.zip"
        
        Download-FileWithProgress -Url $nginxUrl -OutputPath $nginxZip
        
        # Extract Nginx
        Write-Info "Extracting Nginx..."
        Expand-Archive -Path $nginxZip -DestinationPath "C:\" -Force
        Move-Item "C:\nginx-*" $nginxPath -Force -ErrorAction SilentlyContinue
        
        # Clean up
        Remove-Item $nginxZip -Force -ErrorAction SilentlyContinue
        
        # Add Nginx to PATH
        $currentPath = [Environment]::GetEnvironmentVariable("Path", "Machine")
        if ($currentPath -notlike "*$nginxPath*") {
            [Environment]::SetEnvironmentVariable("Path", "$currentPath;$nginxPath", "Machine")
            $env:Path = [System.Environment]::GetEnvironmentVariable("Path","Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path","User")
        }
        
        Write-Status "Nginx installed successfully"
    }
}

# Function to setup Robolog
function Setup-Robolog {
    Write-Status "Setting up Robolog..."
    
    # Create installation directory
    if (-not (Test-Path $InstallPath)) {
        New-Item -ItemType Directory -Path $InstallPath -Force | Out-Null
        Write-Status "Created installation directory: $InstallPath"
    }
    
    Set-Location $InstallPath
    
    # Clone or update repository
    if (Test-Path "$InstallPath\.git") {
        Write-Status "Updating existing Robolog installation..."
        git pull origin main
    }
    else {
        Write-Status "Cloning Robolog repository..."
        git clone $RepoUrl .
    }
    
    # Create required directories
    $directories = @("logs", "data", "backups")
    foreach ($dir in $directories) {
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
    }
    
    # Setup environment file
    if (-not (Test-Path ".env")) {
        Write-Status "Creating environment configuration..."
        
        if (Test-Path ".env.example") {
            Copy-Item ".env.example" ".env"
            
            # Read the file
            $envContent = Get-Content ".env" -Raw
            
            # Update webhook URL if provided
            if ($WebhookUrl) {
                $envContent = $envContent -replace 'WEBHOOK_URL=.*', "WEBHOOK_URL=$WebhookUrl"
                $envContent = $envContent -replace 'DISCORD_WEBHOOK_URL=.*', "DISCORD_WEBHOOK_URL=$WebhookUrl"
            }
            
            # Update platform
            $envContent = $envContent -replace 'WEBHOOK_PLATFORM=.*', "WEBHOOK_PLATFORM=$Platform"
            
            # Update model
            $envContent = $envContent -replace 'MODEL_NAME=.*', "MODEL_NAME=$ModelName"
            
            # Get system information
            $computerName = $env:COMPUTERNAME
            $localIP = (Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias "Ethernet*", "Wi-Fi*" | Where-Object { $_.IPAddress -notlike "169.254.*" } | Select-Object -First 1).IPAddress
            
            # Try to get public IP
            try {
                $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org" -UseBasicParsing)
                $envContent = $envContent -replace 'EC2_PUBLIC_IP=.*', "EC2_PUBLIC_IP=$publicIP"
            }
            catch {
                Write-Warning-Custom "Could not determine public IP"
            }
            
            $envContent = $envContent -replace 'EC2_PRIVATE_IP=.*', "EC2_PRIVATE_IP=$localIP"
            
            # Update domain if provided
            if ($Domain) {
                $envContent = $envContent -replace 'DOMAIN_NAME=.*', "DOMAIN_NAME=$Domain"
            }
            if ($Email) {
                $envContent = $envContent -replace 'SSL_CERT_EMAIL=.*', "SSL_CERT_EMAIL=$Email"
            }
            
            # Generate secure JWT secret
            $jwtSecret = [System.Convert]::ToBase64String((1..32 | ForEach-Object { Get-Random -Maximum 256 }))
            $envContent = $envContent -replace 'JWT_SECRET=.*', "JWT_SECRET=$jwtSecret"
            
            # Write the updated content
            Set-Content ".env" $envContent
            
            Write-Status "Environment configuration created"
        }
        else {
            Write-Warning-Custom ".env.example not found, creating minimal .env file"
            @"
WEBHOOK_URL=$WebhookUrl
WEBHOOK_PLATFORM=$Platform
MODEL_NAME=$ModelName
NODE_ENV=production
"@ | Set-Content ".env"
        }
    }
    else {
        Write-Warning-Custom "Environment file already exists, skipping configuration"
    }
}

# Function to configure Nginx
function Configure-Nginx {
    Write-Status "Configuring Nginx..."
    
    $nginxPath = "C:\nginx"
    $nginxConf = "$nginxPath\conf\nginx.conf"
    
    # Get public IP or use localhost
    try {
        $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org" -UseBasicParsing)
    }
    catch {
        $publicIP = "localhost"
    }
    
    $serverName = if ($Domain) { $Domain } else { $publicIP }
    
    # Create Nginx configuration
    $nginxConfig = @"
worker_processes  1;

events {
    worker_connections  1024;
}

http {
    include       mime.types;
    default_type  application/octet-stream;
    
    sendfile        on;
    keepalive_timeout  65;
    
    # Gzip compression
    gzip on;
    gzip_vary on;
    gzip_min_length 1024;
    gzip_types text/plain text/css text/xml text/javascript application/json application/javascript application/xml+rss application/rss+xml application/atom+xml image/svg+xml text/javascript application/vnd.ms-fontobject application/x-font-ttf font/opentype;
    
    server {
        listen       80;
        server_name  $serverName;
        
        client_max_body_size 10M;
        
        location / {
            proxy_pass http://localhost:3000;
            proxy_http_version 1.1;
            proxy_set_header Upgrade `$http_upgrade;
            proxy_set_header Connection 'upgrade';
            proxy_set_header Host `$host;
            proxy_cache_bypass `$http_upgrade;
            proxy_set_header X-Real-IP `$remote_addr;
            proxy_set_header X-Forwarded-For `$proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto `$scheme;
            
            # Timeouts
            proxy_connect_timeout 60s;
            proxy_send_timeout 60s;
            proxy_read_timeout 60s;
        }
        
        location /api/analyzer {
            proxy_pass http://localhost:9880;
            proxy_http_version 1.1;
            proxy_set_header Upgrade `$http_upgrade;
            proxy_set_header Connection 'upgrade';
            proxy_set_header Host `$host;
            proxy_cache_bypass `$http_upgrade;
        }
        
        location /ws {
            proxy_pass http://localhost:3000;
            proxy_http_version 1.1;
            proxy_set_header Upgrade `$http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_set_header Host `$host;
            proxy_set_header X-Real-IP `$remote_addr;
        }
        
        # Health check endpoint
        location /health {
            access_log off;
            return 200 "healthy\n";
            add_header Content-Type text/plain;
        }
    }
}
"@
    
    # Backup existing configuration
    if (Test-Path $nginxConf) {
        Copy-Item $nginxConf "$nginxConf.backup" -Force
    }
    
    # Write new configuration
    Set-Content $nginxConf $nginxConfig
    
    Write-Status "Nginx configured successfully"
}

# Function to start services
function Start-Services {
    Write-Status "Starting Docker services..."
    
    Set-Location $InstallPath
    
    # Build services
    Write-Info "Building Docker services..."
    docker-compose build
    
    if ($LASTEXITCODE -ne 0) {
        Write-Error-Custom "Failed to build Docker services"
    }
    
    # Start services
    Write-Info "Starting Docker services..."
    docker-compose up -d
    
    if ($LASTEXITCODE -ne 0) {
        Write-Error-Custom "Failed to start Docker services"
    }
    
    # Wait for services to start
    Write-Info "Waiting for services to start..."
    Start-Sleep -Seconds 10
    
    # Check service health
    try {
        $analyzerHealth = Invoke-RestMethod -Uri "http://localhost:9880/health" -Method Get -UseBasicParsing
        Write-Status "Analyzer service is healthy"
    }
    catch {
        Write-Warning-Custom "Analyzer service health check failed"
    }
    
    try {
        $appHealth = Invoke-RestMethod -Uri "http://localhost:3000/api/health" -Method Get -UseBasicParsing
        Write-Status "Web interface is healthy"
    }
    catch {
        Write-Warning-Custom "Web interface health check failed"
    }
}

# Function to create Windows service for Nginx
function Create-NginxService {
    Write-Status "Creating Nginx Windows service..."
    
    $nginxPath = "C:\nginx"
    $nssm = "$env:TEMP\nssm.exe"
    
    # Download NSSM (Non-Sucking Service Manager)
    if (-not (Test-Path $nssm)) {
        $nssmUrl = "https://nssm.cc/release/nssm-2.24.zip"
        $nssmZip = "$env:TEMP\nssm.zip"
        
        Download-FileWithProgress -Url $nssmUrl -OutputPath $nssmZip
        
        Expand-Archive -Path $nssmZip -DestinationPath "$env:TEMP" -Force
        Move-Item "$env:TEMP\nssm-*\win64\nssm.exe" $nssm -Force
        Remove-Item $nssmZip -Force -ErrorAction SilentlyContinue
        Remove-Item "$env:TEMP\nssm-*" -Recurse -Force -ErrorAction SilentlyContinue
    }
    
    # Install Nginx as a service
    & $nssm install nginx "$nginxPath\nginx.exe"
    & $nssm set nginx AppDirectory $nginxPath
    & $nssm set nginx Start SERVICE_AUTO_START
    
    # Start the service
    Start-Service nginx -ErrorAction SilentlyContinue
    
    Write-Status "Nginx service created and started"
    
    # Clean up
    Remove-Item $nssm -Force -ErrorAction SilentlyContinue
}

# Function to configure Windows Firewall
function Configure-Firewall {
    Write-Status "Configuring Windows Firewall..."
    
    # Add firewall rules
    $rules = @(
        @{Name="Robolog-HTTP"; Protocol="TCP"; LocalPort=80; Direction="Inbound"},
        @{Name="Robolog-HTTPS"; Protocol="TCP"; LocalPort=443; Direction="Inbound"},
        @{Name="Robolog-App"; Protocol="TCP"; LocalPort=3000; Direction="Inbound"},
        @{Name="Robolog-Analyzer"; Protocol="TCP"; LocalPort=9880; Direction="Inbound"}
    )
    
    foreach ($rule in $rules) {
        $existingRule = Get-NetFirewallRule -Name $rule.Name -ErrorAction SilentlyContinue
        if ($existingRule) {
            Write-Info "Firewall rule '$($rule.Name)' already exists"
        }
        else {
            New-NetFirewallRule @rule -Action Allow -Enabled True | Out-Null
            Write-Status "Created firewall rule: $($rule.Name)"
        }
    }
    
    Write-Status "Firewall configured successfully"
}

# Function to create scheduled task for auto-start
function Create-ScheduledTask {
    Write-Status "Creating scheduled task for auto-start..."
    
    $taskName = "Robolog-AutoStart"
    $taskPath = "\"
    
    # Check if task already exists
    $existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($existingTask) {
        Write-Info "Scheduled task already exists"
        return
    }
    
    # Create PowerShell script for startup
    $startupScript = @"
Set-Location '$InstallPath'
docker-compose up -d
"@
    
    $scriptPath = "$InstallPath\startup.ps1"
    Set-Content $scriptPath $startupScript
    
    # Create scheduled task
    $action = New-ScheduledTaskAction -Execute "PowerShell.exe" -Argument "-ExecutionPolicy Bypass -File `"$scriptPath`""
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
    
    Write-Status "Scheduled task created successfully"
}

# Function to display completion message
function Show-Completion {
    Write-Host ""
    Write-Host "================================================" -ForegroundColor Green
    Write-Host "     Robolog Deployment Complete!              " -ForegroundColor Green
    Write-Host "================================================" -ForegroundColor Green
    Write-Host ""
    
    Write-Status "Installation Summary:"
    Write-Host "  • Installation Directory: $InstallPath"
    
    try {
        $publicIP = (Invoke-RestMethod -Uri "https://api.ipify.org" -UseBasicParsing)
    }
    catch {
        $publicIP = "localhost"
    }
    
    Write-Host "  • Web Interface: http://$publicIP"
    if ($Domain) {
        Write-Host "  • Domain URL: http://$Domain"
    }
    Write-Host "  • Analyzer API: http://$publicIP`:9880"
    Write-Host ""
    
    Write-Status "Service Management:"
    Write-Host "  • View Docker status: docker-compose ps"
    Write-Host "  • View logs: docker-compose logs -f"
    Write-Host "  • Restart services: docker-compose restart"
    Write-Host "  • Stop services: docker-compose down"
    Write-Host ""
    
    Write-Status "Next Steps:"
    Write-Host "  1. Edit configuration: notepad $InstallPath\.env"
    Write-Host "  2. Test webhook: docker-compose exec analyzer node /app/test-errors.js"
    Write-Host "  3. Monitor logs: Get-Content $InstallPath\logs\all.log -Wait"
    Write-Host ""
    
    if (-not $WebhookUrl) {
        Write-Warning-Custom "Remember to configure your webhook URL in $InstallPath\.env"
    }
    
    Write-Host ""
    Write-Info "Access the dashboard at: http://localhost"
    Write-Host ""
}

# Main installation flow
function Main {
    Write-Info "Starting Robolog deployment for Windows 11..."
    
    # Install package manager
    Install-Chocolatey
    
    # Install required software
    Install-Git
    Install-NodeJS
    Install-Docker
    Install-DockerCompose
    Install-Ollama
    Install-Nginx
    
    # Setup Robolog
    Setup-Robolog
    
    # Configure services
    Configure-Nginx
    Create-NginxService
    
    # Start services
    Start-Services
    
    # Configure system
    Configure-Firewall
    Create-ScheduledTask
    
    # Show completion message
    Show-Completion
}

# Error handling
try {
    Main
}
catch {
    Write-Error-Custom "An error occurred: $_"
}

# Exit successfully
exit 0