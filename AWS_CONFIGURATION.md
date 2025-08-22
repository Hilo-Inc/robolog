# AWS-Specific Configuration for Robolog

## EC2 Instance Requirements

### Recommended Instance Types

| Use Case | Instance Type | vCPUs | Memory | Network | Cost/Hour* |
|----------|--------------|-------|--------|---------|------------|
| Development | t3.medium | 2 | 4 GB | Up to 5 Gbps | ~$0.042 |
| Small Production | t3.large | 2 | 8 GB | Up to 5 Gbps | ~$0.084 |
| Medium Production | c7g.xlarge | 4 | 8 GB | Up to 10 Gbps | ~$0.145 |
| **High Performance** | **c7g.2xlarge** | 8 | 16 GB | Up to 15 Gbps | ~$0.289 |
| Enterprise | c7g.4xlarge | 16 | 32 GB | Up to 15 Gbps | ~$0.578 |

*Prices are approximate and vary by region

### Storage Configuration

```yaml
Root Volume: 
  - Type: gp3
  - Size: 30 GB minimum
  - IOPS: 3000
  - Throughput: 125 MB/s

Data Volume (optional):
  - Type: gp3
  - Size: 100 GB
  - Mount: /opt/robolog/logs
  - IOPS: 3000
  - Throughput: 125 MB/s
```

## Security Group Configuration

Create a security group with the following rules:

### Inbound Rules

| Type | Protocol | Port Range | Source | Description |
|------|----------|------------|--------|-------------|
| SSH | TCP | 22 | Your IP | Management access |
| HTTP | TCP | 80 | 0.0.0.0/0 | Web interface |
| HTTPS | TCP | 443 | 0.0.0.0/0 | Secure web interface |
| Custom TCP | TCP | 3000 | VPC CIDR | Next.js app (internal) |
| Custom TCP | TCP | 9880 | VPC CIDR | Analyzer (internal) |
| Custom TCP | TCP | 11434 | VPC CIDR | Ollama API (internal) |

### Outbound Rules

| Type | Protocol | Port Range | Destination | Description |
|------|----------|------------|-------------|-------------|
| All traffic | All | All | 0.0.0.0/0 | Allow all outbound |

### Security Group Terraform Example

```hcl
resource "aws_security_group" "robolog" {
  name        = "robolog-sg"
  description = "Security group for Robolog monitoring system"
  vpc_id      = var.vpc_id

  ingress {
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_ip]
    description = "SSH access"
  }

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "HTTP access"
  }

  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "HTTPS access"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound"
  }

  tags = {
    Name        = "robolog-security-group"
    Environment = "production"
  }
}
```

## IAM Role Configuration

### Create IAM Role for EC2

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Service": "ec2.amazonaws.com"
      },
      "Action": "sts:AssumeRole"
    }
  ]
}
```

### Attach Policies

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "s3:GetObject",
        "s3:PutObject",
        "s3:DeleteObject"
      ],
      "Resource": "arn:aws:s3:::robolog-backups/*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "cloudwatch:PutMetricData",
        "cloudwatch:GetMetricStatistics",
        "cloudwatch:ListMetrics"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "logs:CreateLogGroup",
        "logs:CreateLogStream",
        "logs:PutLogEvents"
      ],
      "Resource": "arn:aws:logs:*:*:*"
    },
    {
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue"
      ],
      "Resource": "arn:aws:secretsmanager:*:*:secret:robolog/*"
    }
  ]
}
```

## CloudWatch Integration

### Enable CloudWatch Monitoring

```bash
# Install CloudWatch agent
wget https://s3.amazonaws.com/amazoncloudwatch-agent/ubuntu/amd64/latest/amazon-cloudwatch-agent.deb
sudo dpkg -i amazon-cloudwatch-agent.deb

# Configure CloudWatch agent
sudo nano /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json
```

### CloudWatch Configuration

```json
{
  "metrics": {
    "namespace": "Robolog",
    "metrics_collected": {
      "cpu": {
        "measurement": [
          "cpu_usage_idle",
          "cpu_usage_iowait"
        ],
        "metrics_collection_interval": 60
      },
      "disk": {
        "measurement": [
          "used_percent"
        ],
        "metrics_collection_interval": 60,
        "resources": [
          "/",
          "/opt/robolog"
        ]
      },
      "mem": {
        "measurement": [
          "mem_used_percent"
        ],
        "metrics_collection_interval": 60
      }
    }
  },
  "logs": {
    "logs_collected": {
      "files": {
        "collect_list": [
          {
            "file_path": "/opt/robolog/logs/all.log",
            "log_group_name": "/aws/ec2/robolog",
            "log_stream_name": "{instance_id}/all-logs"
          },
          {
            "file_path": "/var/log/nginx/error.log",
            "log_group_name": "/aws/ec2/robolog",
            "log_stream_name": "{instance_id}/nginx-error"
          }
        ]
      }
    }
  }
}
```

### Start CloudWatch Agent

```bash
sudo systemctl start amazon-cloudwatch-agent
sudo systemctl enable amazon-cloudwatch-agent
```

## S3 Backup Configuration

### Create S3 Bucket

```bash
aws s3 mb s3://robolog-backups-youraccountid
aws s3api put-bucket-versioning --bucket robolog-backups-youraccountid --versioning-configuration Status=Enabled
aws s3api put-bucket-lifecycle-configuration --bucket robolog-backups-youraccountid --lifecycle-configuration file://lifecycle.json
```

### Lifecycle Policy (lifecycle.json)

```json
{
  "Rules": [
    {
      "Id": "DeleteOldBackups",
      "Status": "Enabled",
      "Expiration": {
        "Days": 30
      },
      "NoncurrentVersionExpiration": {
        "NoncurrentDays": 7
      }
    },
    {
      "Id": "TransitionToIA",
      "Status": "Enabled",
      "Transitions": [
        {
          "Days": 7,
          "StorageClass": "STANDARD_IA"
        }
      ]
    }
  ]
}
```

### Automated Backup Script

```bash
#!/bin/bash
# /opt/robolog/scripts/backup-to-s3.sh

BUCKET="robolog-backups-youraccountid"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_DIR="/tmp/robolog-backup-$TIMESTAMP"

# Create backup directory
mkdir -p $BACKUP_DIR

# Backup Docker volumes
docker run --rm \
  -v robolog_logs:/logs \
  -v $BACKUP_DIR:/backup \
  alpine tar czf /backup/logs.tar.gz /logs

# Backup configuration
cp /opt/robolog/.env $BACKUP_DIR/
cp /opt/robolog/docker-compose.yml $BACKUP_DIR/

# Create archive
tar czf /tmp/robolog-backup-$TIMESTAMP.tar.gz -C $BACKUP_DIR .

# Upload to S3
aws s3 cp /tmp/robolog-backup-$TIMESTAMP.tar.gz s3://$BUCKET/backups/

# Clean up
rm -rf $BACKUP_DIR /tmp/robolog-backup-$TIMESTAMP.tar.gz

# Keep only last 5 local backups
ls -t /opt/robolog/backups/*.tar.gz | tail -n +6 | xargs rm -f
```

## Load Balancer Configuration (Optional)

### Application Load Balancer

```yaml
Target Groups:
  - Name: robolog-web
    Protocol: HTTP
    Port: 80
    Health Check Path: /api/health
    
  - Name: robolog-analyzer
    Protocol: HTTP
    Port: 9880
    Health Check Path: /health

Listeners:
  - Port: 80
    Protocol: HTTP
    Action: Redirect to HTTPS
    
  - Port: 443
    Protocol: HTTPS
    Certificate: ACM Certificate
    Rules:
      - Path: /api/analyzer/*
        Target: robolog-analyzer
      - Default:
        Target: robolog-web
```

## Auto Scaling Configuration

### Launch Template

```json
{
  "LaunchTemplateName": "robolog-template",
  "VersionDescription": "Robolog auto-scaling template",
  "LaunchTemplateData": {
    "ImageId": "ami-07041441b708acbd6",
    "InstanceType": "c7g.xlarge",
    "KeyName": "your-key-pair",
    "SecurityGroupIds": ["sg-xxx"],
    "IamInstanceProfile": {
      "Arn": "arn:aws:iam::123456789012:instance-profile/role-ec2-admin-access"
    },
    "UserData": "base64-encoded-startup-script",
    "BlockDeviceMappings": [
      {
        "DeviceName": "/dev/sda1",
        "Ebs": {
          "VolumeSize": 30,
          "VolumeType": "gp3",
          "DeleteOnTermination": true
        }
      }
    ],
    "TagSpecifications": [
      {
        "ResourceType": "instance",
        "Tags": [
          {
            "Key": "Name",
            "Value": "robolog-asg-instance"
          }
        ]
      }
    ]
  }
}
```

### Auto Scaling Group

```yaml
Auto Scaling Group:
  Name: robolog-asg
  Launch Template: robolog-template
  Min Size: 1
  Desired Capacity: 2
  Max Size: 5
  
  Target Tracking Policies:
    - CPU Utilization: 70%
    - Request Count: 1000/min
    
  Health Check:
    Type: ELB
    Grace Period: 300 seconds
```

## Cost Optimization

### Reserved Instances

For production deployments, consider:
- 1-year term: ~30% savings
- 3-year term: ~50% savings

### Spot Instances (Development)

```bash
aws ec2 request-spot-instances \
  --instance-count 1 \
  --type "persistent" \
  --launch-specification file://spot-spec.json \
  --spot-price "0.10"
```

### Savings Plans

- Compute Savings Plans: Up to 66% discount
- EC2 Instance Savings Plans: Up to 72% discount

## Monitoring and Alerts

### CloudWatch Alarms

```bash
# High CPU usage
aws cloudwatch put-metric-alarm \
  --alarm-name robolog-high-cpu \
  --alarm-description "Alert when CPU exceeds 80%" \
  --metric-name CPUUtilization \
  --namespace AWS/EC2 \
  --statistic Average \
  --period 300 \
  --threshold 80 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=InstanceId,Value=i-0123456789abcdef0

# Disk space
aws cloudwatch put-metric-alarm \
  --alarm-name robolog-disk-space \
  --alarm-description "Alert when disk usage exceeds 90%" \
  --metric-name disk_used_percent \
  --namespace Robolog \
  --statistic Average \
  --period 300 \
  --threshold 90 \
  --comparison-operator GreaterThanThreshold
```

### SNS Notifications

```bash
# Create SNS topic
aws sns create-topic --name robolog-alerts

# Subscribe email
aws sns subscribe \
  --topic-arn arn:aws:sns:us-east-1:123456789012:robolog-alerts \
  --protocol email \
  --notification-endpoint admin@yourdomain.com
```

## Disaster Recovery

### Backup Strategy

1. **Daily Backups**: Automated to S3
2. **Cross-Region Replication**: For critical data
3. **AMI Snapshots**: Weekly system snapshots
4. **Database Backups**: If using RDS, enable automated backups

### Recovery Time Objectives

- **RTO (Recovery Time Objective)**: < 1 hour
- **RPO (Recovery Point Objective)**: < 24 hours

### Disaster Recovery Script

```bash
#!/bin/bash
# /opt/robolog/scripts/disaster-recovery.sh

# Restore from S3 backup
LATEST_BACKUP=$(aws s3 ls s3://robolog-backups-youraccountid/backups/ | sort | tail -n 1 | awk '{print $4}')
aws s3 cp s3://robolog-backups-youraccountid/backups/$LATEST_BACKUP /tmp/

# Extract backup
tar xzf /tmp/$LATEST_BACKUP -C /opt/robolog/

# Restore Docker volumes
docker-compose down
docker-compose up -d

# Verify services
sleep 30
curl http://localhost/api/health
```

## Network Architecture

### VPC Configuration

```yaml
VPC:
  CIDR: 10.0.0.0/16
  
Subnets:
  Public:
    - 10.0.1.0/24 (us-east-1a)
    - 10.0.2.0/24 (us-east-1b)
  
  Private:
    - 10.0.10.0/24 (us-east-1a)
    - 10.0.11.0/24 (us-east-1b)
    
Internet Gateway: Attached to VPC
NAT Gateway: In public subnet for private subnet access
```

### Route 53 Configuration

```yaml
Hosted Zone: robolog.yourdomain.com

Records:
  - Type: A
    Name: robolog.yourdomain.com
    Value: ALB DNS or Elastic IP
    
  - Type: CNAME
    Name: www.robolog.yourdomain.com
    Value: robolog.yourdomain.com
    
Health Checks:
  - Protocol: HTTPS
    Path: /api/health
    Interval: 30 seconds
  - Failure Threshold: 3
```

## Performance Benchmarks

### Expected Performance Metrics

| Metric | Value | Notes |
|--------|-------|-------|
| Log Processing Rate | 10,000 logs/min | With batching |
| API Response Time | < 200ms | p95 latency |
| WebSocket Latency | < 50ms | Real-time updates |
| Ollama Inference | 2-5 seconds | Depends on model |
| Memory Usage | < 8 GB | Normal operation |
| CPU Usage | < 40% | Average load |

### Optimization Tips

1. **Enable HTTP/2** in Nginx
2. **Use CloudFront** for static assets
3. **Implement Redis** for caching
4. **Use RDS** for persistent storage
5. **Enable gzip compression**
6. **Optimize Docker images**
7. **Use multi-stage builds**

## Compliance and Security

### AWS Well-Architected Framework

- **Operational Excellence**: Automated deployments, monitoring
- **Security**: IAM roles, VPC isolation, encryption
- **Reliability**: Auto-scaling, health checks, backups
- **Performance**: Right-sized instances, caching
- **Cost Optimization**: Reserved instances, auto-scaling

### Security Best Practices

1. Enable AWS GuardDuty
2. Use AWS Secrets Manager for sensitive data
3. Enable VPC Flow Logs
4. Implement AWS WAF for web protection
5. Use AWS Systems Manager for patch management
6. Enable AWS Config for compliance monitoring
7. Implement least privilege IAM policies

## Support Resources

- AWS Support: https://console.aws.amazon.com/support/
- AWS Documentation: https://docs.aws.amazon.com/
- Robolog Issues: https://github.com/yourusername/robolog/issues
- Community Forum: https://forum.robolog.io