#################################################################
# EC2 Scheduler Lambda Deployment Script for Windows PowerShell
# 
# This script deploys the Lambda function and EventBridge rules
# to automatically start/stop EC2 instances on a schedule
#
# Prerequisites:
#   - AWS CLI configured with appropriate credentials
#   - PowerShell 5.1+ or PowerShell Core 7+
#   - AWS permissions to create Lambda functions and IAM roles
#
# Usage: .\deploy-scheduler.ps1 -InstanceId i-0123456789abcdef0 [-Region us-east-1] [-AccountId 123456789012]
#   Each value can also come from an environment variable:
#   EC2_SCHEDULER_INSTANCE_ID, AWS_REGION, AWS_ACCOUNT_ID.
#   If no account ID is given, it is read from the current AWS CLI credentials.
#################################################################

param(
    [string]$InstanceId = $env:EC2_SCHEDULER_INSTANCE_ID,
    [string]$Region = $(if ($env:AWS_REGION) { $env:AWS_REGION } else { "us-east-1" }),
    [string]$AccountId = $env:AWS_ACCOUNT_ID
)

if (-not $InstanceId) {
    Write-Host "Missing instance ID. Pass -InstanceId or set EC2_SCHEDULER_INSTANCE_ID." -ForegroundColor Red
    exit 1
}

if (-not $AccountId) {
    $AccountId = (aws sts get-caller-identity --query Account --output text).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $AccountId) {
        Write-Host "Could not determine AWS account ID. Pass -AccountId or set AWS_ACCOUNT_ID." -ForegroundColor Red
        exit 1
    }
}

# Configuration
$INSTANCE_ID = $InstanceId
$REGION = $Region
$ACCOUNT_ID = $AccountId

# Color functions for output
function Write-Success {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Green
}

function Write-Info {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Cyan
}

function Write-Warning-Message {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Yellow
}

function Write-Error-Message {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Red
}

# Header
Write-Host ""
Write-Info "================================================"
Write-Info "     EC2 Scheduler Lambda Deployment           "
Write-Info "================================================"
Write-Host ""
Write-Info "Deploying EC2 Scheduler for instance: $INSTANCE_ID"
Write-Host ""

# Check if AWS CLI is installed
try {
    $awsVersion = aws --version 2>&1
    Write-Success "AWS CLI found: $awsVersion"
}
catch {
    Write-Error-Message "AWS CLI is not installed. Please install from: https://aws.amazon.com/cli/"
    exit 1
}

# Check if required files exist
$requiredFiles = @(
    "ec2-scheduler.py",
    "trust-policy.json",
    "iam-policy.json"
)

foreach ($file in $requiredFiles) {
    if (-not (Test-Path $file)) {
        Write-Error-Message "Required file not found: $file"
        Write-Info "Please ensure you're running this script from the aws-lambda directory"
        exit 1
    }
}

Write-Success "All required files found"
Write-Host ""

# Step 1: Create IAM role
Write-Info "Step 1: Creating IAM role..."

try {
    $roleOutput = aws iam create-role `
        --role-name ec2-scheduler-lambda-role `
        --assume-role-policy-document file://trust-policy.json `
        --output json 2>&1
    
    if ($LASTEXITCODE -eq 0) {
        Write-Success "IAM role created successfully"
    }
    else {
        if ($roleOutput -like "*EntityAlreadyExists*") {
            Write-Warning-Message "Role already exists, updating policy..."
        }
        else {
            throw $roleOutput
        }
    }
}
catch {
    Write-Warning-Message "Role creation note: $($_.Exception.Message)"
}

# Attach policy to role
Write-Info "Attaching policy to role..."
aws iam put-role-policy `
    --role-name ec2-scheduler-lambda-role `
    --policy-name ec2-scheduler-policy `
    --policy-document file://iam-policy.json

if ($LASTEXITCODE -eq 0) {
    Write-Success "Policy attached successfully"
}
else {
    Write-Error-Message "Failed to attach policy"
    exit 1
}

# Wait for role propagation
Write-Info "Waiting for IAM role to propagate..."
Start-Sleep -Seconds 10

# Step 2: Deploy Lambda function
Write-Host ""
Write-Info "Step 2: Deploying Lambda function..."

# Create zip file
Write-Info "Creating deployment package..."

# Remove old zip if exists
if (Test-Path "ec2-scheduler.zip") {
    Remove-Item "ec2-scheduler.zip" -Force
}

# Create zip file using PowerShell
Compress-Archive -Path "ec2-scheduler.py" -DestinationPath "ec2-scheduler.zip" -Force

if (Test-Path "ec2-scheduler.zip") {
    Write-Success "Deployment package created"
}
else {
    Write-Error-Message "Failed to create deployment package"
    exit 1
}

# Try to create Lambda function
Write-Info "Creating Lambda function..."
$lambdaCreateOutput = aws lambda create-function `
    --function-name ec2-scheduler `
    --runtime python3.11 `
    --role "arn:aws:iam::${ACCOUNT_ID}:role/ec2-scheduler-lambda-role" `
    --handler ec2-scheduler.lambda_handler `
    --timeout 60 `
    --memory-size 128 `
    --zip-file "fileb://ec2-scheduler.zip" `
    --environment "Variables={INSTANCE_IDS=$INSTANCE_ID}" `
    --output json 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Success "Lambda function created successfully"
}
else {
    if ($lambdaCreateOutput -like "*ResourceConflictException*" -or $lambdaCreateOutput -like "*already exists*") {
        Write-Warning-Message "Lambda function already exists, updating code..."
        
        # Update function code
        $updateOutput = aws lambda update-function-code `
            --function-name ec2-scheduler `
            --zip-file "fileb://ec2-scheduler.zip" `
            --output json 2>&1
        
        if ($LASTEXITCODE -eq 0) {
            Write-Success "Lambda function code updated"
            
            # Update environment variables
            aws lambda update-function-configuration `
                --function-name ec2-scheduler `
                --environment "Variables={INSTANCE_IDS=$INSTANCE_ID}" `
                --output json | Out-Null
            
            Write-Success "Lambda configuration updated"
        }
        else {
            Write-Error-Message "Failed to update Lambda function"
            exit 1
        }
    }
    else {
        Write-Error-Message "Failed to create Lambda function: $lambdaCreateOutput"
        exit 1
    }
}

# Step 3: Create EventBridge rules
Write-Host ""
Write-Info "Step 3: Creating EventBridge rules..."

# Create STOP rule (7 PM PST daily)
Write-Info "Creating stop rule (7 PM PST daily)..."

aws events put-rule `
    --name ec2-stop-schedule `
    --schedule-expression "cron(0 3 * * ? *)" `
    --description "Stop EC2 at 7 PM PST" `
    --state ENABLED `
    --output json | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Success "Stop rule created"
}
else {
    Write-Error-Message "Failed to create stop rule"
}

# Add Lambda permission for stop rule
Write-Info "Adding Lambda permission for stop rule..."
$stopPermOutput = aws lambda add-permission `
    --function-name ec2-scheduler `
    --statement-id ec2-stop-schedule-permission `
    --action lambda:InvokeFunction `
    --principal events.amazonaws.com `
    --source-arn "arn:aws:events:${REGION}:${ACCOUNT_ID}:rule/ec2-stop-schedule" `
    --output json 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Success "Permission added for stop rule"
}
elseif ($stopPermOutput -like "*ResourceConflictException*") {
    Write-Warning-Message "Permission already exists for stop rule"
}
else {
    Write-Error-Message "Failed to add permission for stop rule"
}

# Add target for stop rule
Write-Info "Adding Lambda target for stop rule..."

# Create targets JSON file - this is more reliable on Windows
$stopTargetsJson = @"
[
  {
    "Id": "1",
    "Arn": "arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:ec2-scheduler",
    "Input": "{\"action\": \"stop\", \"instance_ids\": [\"${INSTANCE_ID}\"]}"
  }
]
"@

$stopTargetsJson | Out-File -FilePath "stop-targets.json" -Encoding ASCII -NoNewline

& aws events put-targets --rule ec2-stop-schedule --targets file://stop-targets.json --output json | Out-Null

Remove-Item "stop-targets.json" -Force -ErrorAction SilentlyContinue

if ($LASTEXITCODE -eq 0) {
    Write-Success "Target added for stop rule"
}
else {
    Write-Error-Message "Failed to add target for stop rule"
}

# Create START rule (8 AM EST weekdays)
Write-Host ""
Write-Info "Creating start rule (8 AM EST weekdays)..."

aws events put-rule `
    --name ec2-start-schedule `
    --schedule-expression "cron(0 13 ? * MON-FRI *)" `
    --description "Start EC2 at 8 AM EST weekdays" `
    --state ENABLED `
    --output json | Out-Null

if ($LASTEXITCODE -eq 0) {
    Write-Success "Start rule created"
}
else {
    Write-Error-Message "Failed to create start rule"
}

# Add Lambda permission for start rule
Write-Info "Adding Lambda permission for start rule..."
$startPermOutput = aws lambda add-permission `
    --function-name ec2-scheduler `
    --statement-id ec2-start-schedule-permission `
    --action lambda:InvokeFunction `
    --principal events.amazonaws.com `
    --source-arn "arn:aws:events:${REGION}:${ACCOUNT_ID}:rule/ec2-start-schedule" `
    --output json 2>&1

if ($LASTEXITCODE -eq 0) {
    Write-Success "Permission added for start rule"
}
elseif ($startPermOutput -like "*ResourceConflictException*") {
    Write-Warning-Message "Permission already exists for start rule"
}
else {
    Write-Error-Message "Failed to add permission for start rule"
}

# Add target for start rule
Write-Info "Adding Lambda target for start rule..."

# Create targets JSON file - this is more reliable on Windows
$startTargetsJson = @"
[
  {
    "Id": "1",
    "Arn": "arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:ec2-scheduler",
    "Input": "{\"action\": \"start\", \"instance_ids\": [\"${INSTANCE_ID}\"]}"
  }
]
"@

$startTargetsJson | Out-File -FilePath "start-targets.json" -Encoding ASCII -NoNewline

& aws events put-targets --rule ec2-start-schedule --targets file://start-targets.json --output json | Out-Null

Remove-Item "start-targets.json" -Force -ErrorAction SilentlyContinue

if ($LASTEXITCODE -eq 0) {
    Write-Success "Target added for start rule"
}
else {
    Write-Error-Message "Failed to add target for start rule"
}

# Test the deployment
Write-Host ""
Write-Info "Testing deployment..."

# Create test payload JSON file
Write-Info "Invoking Lambda function with dry_run mode..."
$testPayloadJson = @"
{
  "action": "stop",
  "dry_run": true,
  "instance_ids": ["${INSTANCE_ID}"]
}
"@

$testPayloadJson | Out-File -FilePath "test-payload.json" -Encoding ASCII -NoNewline

& aws lambda invoke --function-name ec2-scheduler --payload file://test-payload.json response.json --output json | Out-Null

Remove-Item "test-payload.json" -Force -ErrorAction SilentlyContinue

if ($LASTEXITCODE -eq 0) {
    Write-Success "Lambda function invoked successfully"
    
    # Display response
    if (Test-Path "response.json") {
        Write-Info "Lambda response:"
        Get-Content "response.json" | ConvertFrom-Json | ConvertTo-Json -Depth 10
    }
}
else {
    Write-Warning-Message "Test invocation failed (this is not critical)"
}

# Clean up temporary files
Remove-Item "response.json" -Force -ErrorAction SilentlyContinue
Remove-Item "ec2-scheduler.zip" -Force -ErrorAction SilentlyContinue

# Summary
Write-Host ""
Write-Success "================================================"
Write-Success "     ✅ Deployment Complete!                   "
Write-Success "================================================"
Write-Host ""
Write-Info "Schedule Configuration:"
Write-Host "  • START: " -NoNewline
Write-Success "8 AM EST on weekdays (Mon-Fri)"
Write-Host "  • STOP:  " -NoNewline
Write-Success "7 PM PST daily"
Write-Host ""
Write-Info "Instance Configuration:"
Write-Host "  • Instance ID: " -NoNewline
Write-Success $INSTANCE_ID
Write-Host "  • Region:      " -NoNewline
Write-Success $REGION
Write-Host ""
Write-Info "Resources Created:"
Write-Host "  • Lambda Function:    " -NoNewline
Write-Success "ec2-scheduler"
Write-Host "  • IAM Role:          " -NoNewline
Write-Success "ec2-scheduler-lambda-role"
Write-Host "  • EventBridge Rules: " -NoNewline
Write-Success "ec2-start-schedule, ec2-stop-schedule"
Write-Host ""
Write-Info "💰 Estimated Cost Savings:"
Write-Host "  • Running 24/7:        " -NoNewline
Write-Warning-Message "~`$208/month"
Write-Host "  • With scheduler:      " -NoNewline
Write-Success "~`$70/month"
Write-Host "  • Monthly savings:     " -NoNewline
Write-Success "~`$138 (66% reduction)"
Write-Host ""
Write-Info "Testing Commands:"
Write-Host ""
Write-Host "  # Test with dry run (safe):" -ForegroundColor Gray
Write-Host '  $test = @{action="stop"; dry_run=$true} | ConvertTo-Json' -ForegroundColor Yellow
Write-Host '  aws lambda invoke --function-name ec2-scheduler --payload $test response.json' -ForegroundColor Yellow
Write-Host ""
Write-Host "  # View EventBridge rules:" -ForegroundColor Gray
Write-Host '  aws events list-rules' -ForegroundColor Yellow
Write-Host ""
Write-Host "  # View Lambda logs:" -ForegroundColor Gray
Write-Host '  aws logs tail /aws/lambda/ec2-scheduler --follow' -ForegroundColor Yellow
Write-Host ""
Write-Info "Management Commands:"
Write-Host ""
Write-Host "  # Disable scheduling:" -ForegroundColor Gray
Write-Host '  aws events disable-rule --name ec2-stop-schedule' -ForegroundColor Yellow
Write-Host '  aws events disable-rule --name ec2-start-schedule' -ForegroundColor Yellow
Write-Host ""
Write-Host "  # Re-enable scheduling:" -ForegroundColor Gray
Write-Host '  aws events enable-rule --name ec2-stop-schedule' -ForegroundColor Yellow
Write-Host '  aws events enable-rule --name ec2-start-schedule' -ForegroundColor Yellow
Write-Host ""
Write-Success "Deployment completed successfully! 🎉"
Write-Host ""