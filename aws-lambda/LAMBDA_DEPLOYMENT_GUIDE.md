# AWS Lambda EC2 Scheduler Deployment Guide

This guide explains how to deploy and configure the Lambda function and EventBridge rules to automatically start and stop your Robolog EC2 instance on a schedule, helping you save costs.

## Overview

The Lambda function can:
- **Start** EC2 instances at 8 AM EST on weekdays
- **Stop** EC2 instances at 7 PM PST every day
- Save approximately 60% on EC2 costs by running only during business hours

## Cost Savings Example

For your **c7g.2xlarge** instance:
- On-demand cost: ~$0.289/hour × 24 hours × 30 days = **~$208/month**
- With scheduler (11 hours/day, weekdays only): ~$0.289/hour × 11 hours × 22 days = **~$70/month**
- **Monthly savings: ~$138 (66% reduction)**

## Prerequisites

- AWS CLI configured with appropriate credentials
- Your EC2 instance ID (e.g., `i-0123456789abcdef0`)
- AWS account with permissions to create Lambda functions and IAM roles

## Step-by-Step Deployment

### Step 1: Create IAM Role for Lambda

```bash
# Create the trust policy role
aws iam create-role \
  --role-name ec2-scheduler-lambda-role \
  --assume-role-policy-document file://trust-policy.json \
  --description "Role for EC2 scheduler Lambda function"

# Attach the execution policy
aws iam put-role-policy \
  --role-name ec2-scheduler-lambda-role \
  --policy-name ec2-scheduler-policy \
  --policy-document file://iam-policy.json

# Wait for role to propagate
sleep 10
```

### Step 2: Create Lambda Function

```bash
# Package the Lambda function
zip ec2-scheduler.zip ec2-scheduler.py

# Create the Lambda function
aws lambda create-function \
  --function-name ec2-scheduler \
  --runtime python3.11 \
  --role arn:aws:iam::123456789012:role/ec2-scheduler-lambda-role \
  --handler ec2-scheduler.lambda_handler \
  --description "Start and stop EC2 instances on schedule" \
  --timeout 60 \
  --memory-size 128 \
  --zip-file fileb://ec2-scheduler.zip \
  --environment Variables={INSTANCE_IDS=i-0123456789abcdef0}
```

### Step 3: Create EventBridge Rules

#### Create STOP Rule (7 PM PST Daily)

```bash
# Create the stop rule
aws events put-rule \
  --name ec2-stop-schedule \
  --schedule-expression "cron(0 3 * * ? *)" \
  --description "Stop EC2 instances at 7 PM PST daily" \
  --state ENABLED

# Add Lambda permission for EventBridge
aws lambda add-permission \
  --function-name ec2-scheduler \
  --statement-id ec2-stop-schedule-permission \
  --action lambda:InvokeFunction \
  --principal events.amazonaws.com \
  --source-arn arn:aws:events:us-east-1:123456789012:rule/ec2-stop-schedule

# Add Lambda target to the rule
aws events put-targets \
  --rule ec2-stop-schedule \
  --targets "Id"="1","Arn"="arn:aws:lambda:us-east-1:123456789012:function:ec2-scheduler","Input"="{\"action\": \"stop\", \"instance_ids\": [\"i-0123456789abcdef0\"]}"
```

#### Create START Rule (8 AM EST Weekdays)

```bash
# Create the start rule
aws events put-rule \
  --name ec2-start-schedule \
  --schedule-expression "cron(0 13 ? * MON-FRI *)" \
  --description "Start EC2 instances at 8 AM EST weekdays only" \
  --state ENABLED

# Add Lambda permission for EventBridge
aws lambda add-permission \
  --function-name ec2-scheduler \
  --statement-id ec2-start-schedule-permission \
  --action lambda:InvokeFunction \
  --principal events.amazonaws.com \
  --source-arn arn:aws:events:us-east-1:123456789012:rule/ec2-start-schedule

# Add Lambda target to the rule
aws events put-targets \
  --rule ec2-start-schedule \
  --targets "Id"="1","Arn"="arn:aws:lambda:us-east-1:123456789012:function:ec2-scheduler","Input"="{\"action\": \"start\", \"instance_ids\": [\"i-0123456789abcdef0\"]}"
```

### Step 4: Test the Lambda Function

#### Test STOP action

```bash
# Create test event
cat > test-stop.json << EOF
{
  "action": "stop",
  "instance_ids": ["i-0123456789abcdef0"],
  "dry_run": true
}
EOF

# Invoke Lambda function
aws lambda invoke \
  --function-name ec2-scheduler \
  --payload file://test-stop.json \
  --cli-binary-format raw-in-base64-out \
  response.json

# Check response
cat response.json | python -m json.tool
```

#### Test START action

```bash
# Create test event
cat > test-start.json << EOF
{
  "action": "start",
  "instance_ids": ["i-0123456789abcdef0"],
  "dry_run": true
}
EOF

# Invoke Lambda function
aws lambda invoke \
  --function-name ec2-scheduler \
  --payload file://test-start.json \
  --cli-binary-format raw-in-base64-out \
  response.json

# Check response
cat response.json | python -m json.tool
```

### Step 5: Monitor and Verify

#### Check Lambda Logs

```bash
# View recent Lambda executions
aws logs tail /aws/lambda/ec2-scheduler --follow

# Get specific log stream
aws logs describe-log-streams \
  --log-group-name /aws/lambda/ec2-scheduler \
  --order-by LastEventTime \
  --descending \
  --limit 1
```

#### Check EventBridge Rule Status

```bash
# List all rules
aws events list-rules

# Check specific rule
aws events describe-rule --name ec2-stop-schedule
aws events describe-rule --name ec2-start-schedule

# List targets for a rule
aws events list-targets-by-rule --rule ec2-stop-schedule
```

## Alternative: One-Command Deployment Script

Create `deploy-scheduler.sh`:

```bash
#!/bin/bash

# Configuration
INSTANCE_ID="i-0123456789abcdef0"
REGION="us-east-1"
ACCOUNT_ID="123456789012"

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
```

Run deployment:

```bash
chmod +x deploy-scheduler.sh
./deploy-scheduler.sh
```

## Customizing Schedules

### Common Schedule Patterns

| Schedule | Cron Expression | Description |
|----------|----------------|-------------|
| Every hour | `cron(0 * * * ? *)` | Run at the top of every hour |
| Business hours only | `cron(0 9-17 ? * MON-FRI *)` | 9 AM - 5 PM weekdays |
| Twice daily | `cron(0 6,18 * * ? *)` | 6 AM and 6 PM |
| Weekend nights | `cron(0 22 ? * FRI-SAT *)` | 10 PM Friday and Saturday |

### Timezone Conversions

EventBridge uses UTC time. Common conversions:

| Your Time | UTC Time (Winter) | UTC Time (Summer DST) |
|-----------|------------------|----------------------|
| 8 AM EST | 1 PM UTC | 12 PM UTC |
| 7 PM PST | 3 AM UTC (next day) | 2 AM UTC (next day) |
| 12 PM CST | 6 PM UTC | 5 PM UTC |

## Managing the Scheduler

### Disable Scheduling Temporarily

```bash
# Disable rules
aws events disable-rule --name ec2-stop-schedule
aws events disable-rule --name ec2-start-schedule

# Re-enable when ready
aws events enable-rule --name ec2-stop-schedule
aws events enable-rule --name ec2-start-schedule
```

### Update Instance IDs

```bash
# Update Lambda environment variable
aws lambda update-function-configuration \
  --function-name ec2-scheduler \
  --environment Variables={INSTANCE_IDS="i-0123456789abcdef0,i-xxxxxxxxxxxxx"}

# Or update EventBridge target
aws events put-targets \
  --rule ec2-stop-schedule \
  --targets "Id"="1","Arn"="arn:aws:lambda:us-east-1:123456789012:function:ec2-scheduler","Input"="{\"action\": \"stop\", \"instance_ids\": [\"i-0123456789abcdef0\", \"i-newinstance\"]}"
```

### Delete Everything

```bash
# Delete EventBridge rules
aws events remove-targets --rule ec2-stop-schedule --ids 1
aws events remove-targets --rule ec2-start-schedule --ids 1
aws events delete-rule --name ec2-stop-schedule
aws events delete-rule --name ec2-start-schedule

# Delete Lambda function
aws lambda delete-function --function-name ec2-scheduler

# Delete IAM role
aws iam delete-role-policy --role-name ec2-scheduler-lambda-role --policy-name ec2-scheduler-policy
aws iam delete-role --role-name ec2-scheduler-lambda-role
```

## Monitoring and Alerts

### Set Up CloudWatch Alarm for Failed Executions

```bash
aws cloudwatch put-metric-alarm \
  --alarm-name ec2-scheduler-failures \
  --alarm-description "Alert when EC2 scheduler Lambda fails" \
  --metric-name Errors \
  --namespace AWS/Lambda \
  --statistic Sum \
  --period 300 \
  --threshold 1 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=FunctionName,Value=ec2-scheduler \
  --evaluation-periods 1 \
  --treat-missing-data notBreaching
```

### View Execution History

```bash
# Get last 10 Lambda invocations
aws logs filter-log-events \
  --log-group-name /aws/lambda/ec2-scheduler \
  --start-time $(date -d '1 day ago' +%s)000 \
  --filter-pattern "Successfully" \
  --max-items 10
```

## Troubleshooting

### Lambda Function Not Triggering

1. Check EventBridge rule is enabled:
```bash
aws events describe-rule --name ec2-stop-schedule | grep State
```

2. Verify Lambda permissions:
```bash
aws lambda get-policy --function-name ec2-scheduler | python -m json.tool
```

3. Check CloudWatch Logs for errors:
```bash
aws logs tail /aws/lambda/ec2-scheduler
```

### Instance Not Starting/Stopping

1. Verify IAM permissions:
```bash
aws iam get-role-policy --role-name ec2-scheduler-lambda-role --policy-name ec2-scheduler-policy
```

2. Test Lambda directly:
```bash
aws lambda invoke \
  --function-name ec2-scheduler \
  --payload '{"action":"stop","instance_ids":["i-0123456789abcdef0"]}' \
  response.json
```

3. Check instance state:
```bash
aws ec2 describe-instances --instance-ids i-0123456789abcdef0 --query 'Reservations[0].Instances[0].State'
```

## Best Practices

1. **Always test with dry_run first** before deploying to production
2. **Set up CloudWatch alarms** for failed executions
3. **Use tags** to manage multiple instances with the same scheduler
4. **Document your schedule** in your team's runbook
5. **Consider holidays** - you may want to disable the scheduler during company holidays
6. **Monitor costs** regularly to ensure savings are being realized

## Cost Optimization Tips

1. **Right-size your instance**: Use AWS Compute Optimizer recommendations
2. **Consider Spot instances** for development environments
3. **Use Reserved Instances** for always-on production workloads
4. **Implement auto-scaling** for variable workloads
5. **Review CloudWatch metrics** to optimize your schedule

## Support

For issues or questions:
- Check CloudWatch Logs: `/aws/lambda/ec2-scheduler`
- Review EventBridge rules: `aws events list-rules`
- Verify IAM permissions are correct
- Test with dry_run mode first