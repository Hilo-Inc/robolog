#!/bin/bash
#
# Usage: ./deploy-scheduler.sh <instance-id> [region] [account-id]
#   Each value can also come from an environment variable:
#   EC2_SCHEDULER_INSTANCE_ID, AWS_REGION, AWS_ACCOUNT_ID.
#   If no account ID is given, it is read from the current AWS CLI credentials.

# Configuration
INSTANCE_ID="${1:-$EC2_SCHEDULER_INSTANCE_ID}"
REGION="${2:-${AWS_REGION:-us-east-1}}"
ACCOUNT_ID="${3:-$AWS_ACCOUNT_ID}"

if [ -z "$INSTANCE_ID" ]; then
  echo "Missing instance ID. Pass it as the first argument or set EC2_SCHEDULER_INSTANCE_ID." >&2
  exit 1
fi

if [ -z "$ACCOUNT_ID" ]; then
  ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
  if [ $? -ne 0 ] || [ -z "$ACCOUNT_ID" ]; then
    echo "Could not determine AWS account ID. Pass it as the third argument or set AWS_ACCOUNT_ID." >&2
    exit 1
  fi
fi

echo "Deploying EC2 Scheduler for instance: $INSTANCE_ID"

# Step 1: Create IAM role
echo "Creating IAM role..."
aws iam create-role \
  --role-name ec2-scheduler-lambda-role \
  --assume-role-policy-document file://trust-policy.json 2>/dev/null || echo "Role already exists"

aws iam put-role-policy \
  --role-name ec2-scheduler-lambda-role \
  --policy-name ec2-scheduler-policy \
  --policy-document file://iam-policy.json

sleep 5

# Step 2: Deploy Lambda
echo "Deploying Lambda function..."
zip -q ec2-scheduler.zip ec2-scheduler.py

aws lambda create-function \
  --function-name ec2-scheduler \
  --runtime python3.11 \
  --role arn:aws:iam::${ACCOUNT_ID}:role/ec2-scheduler-lambda-role \
  --handler ec2-scheduler.lambda_handler \
  --timeout 60 \
  --memory-size 128 \
  --zip-file fileb://ec2-scheduler.zip \
  --environment Variables={INSTANCE_IDS=$INSTANCE_ID} 2>/dev/null || \
aws lambda update-function-code \
  --function-name ec2-scheduler \
  --zip-file fileb://ec2-scheduler.zip

# Step 3: Create EventBridge rules
echo "Creating EventBridge rules..."

# Stop rule
aws events put-rule \
  --name ec2-stop-schedule \
  --schedule-expression "cron(0 3 * * ? *)" \
  --description "Stop EC2 at 7 PM PST" \
  --state ENABLED

aws lambda add-permission \
  --function-name ec2-scheduler \
  --statement-id ec2-stop-schedule-permission \
  --action lambda:InvokeFunction \
  --principal events.amazonaws.com \
  --source-arn arn:aws:events:${REGION}:${ACCOUNT_ID}:rule/ec2-stop-schedule 2>/dev/null

aws events put-targets \
  --rule ec2-stop-schedule \
  --targets "Id"="1","Arn"="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:ec2-scheduler","Input"="{\"action\": \"stop\", \"instance_ids\": [\"$INSTANCE_ID\"]}"

# Start rule
aws events put-rule \
  --name ec2-start-schedule \
  --schedule-expression "cron(0 13 ? * MON-FRI *)" \
  --description "Start EC2 at 8 AM EST weekdays" \
  --state ENABLED

aws lambda add-permission \
  --function-name ec2-scheduler \
  --statement-id ec2-start-schedule-permission \
  --action lambda:InvokeFunction \
  --principal events.amazonaws.com \
  --source-arn arn:aws:events:${REGION}:${ACCOUNT_ID}:rule/ec2-start-schedule 2>/dev/null

aws events put-targets \
  --rule ec2-start-schedule \
  --targets "Id"="1","Arn"="arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:ec2-scheduler","Input"="{\"action\": \"start\", \"instance_ids\": [\"$INSTANCE_ID\"]}"

echo "✅ Deployment complete!"
echo ""
echo "Schedule:"
echo "  - START: 8 AM EST on weekdays"
echo "  - STOP: 7 PM PST daily"
echo ""
echo "To test: aws lambda invoke --function-name ec2-scheduler --payload '{\"action\":\"stop\",\"dry_run\":true}' response.json"
