import boto3
import os
import json
from datetime import datetime

# Initialize EC2 client
ec2 = boto3.client('ec2')

def lambda_handler(event, context):
    """
    Lambda function to start or stop EC2 instances based on EventBridge schedule
    
    Event structure from EventBridge:
    {
        "action": "start" | "stop",
        "instance_ids": ["i-1234567890abcdef0"],  # Optional, uses env var if not provided
        "dry_run": false  # Optional, for testing
    }
    """
    
    # Get instance IDs from event or environment variable
    instance_ids = event.get('instance_ids')
    if not instance_ids:
        # Get from environment variable (comma-separated)
        instance_ids_str = os.environ.get('INSTANCE_IDS', '')
        if not instance_ids_str:
            return {
                'statusCode': 400,
                'body': json.dumps('No instance IDs provided in event or environment variables')
            }
        instance_ids = [id.strip() for id in instance_ids_str.split(',')]
    
    # Get action from event
    action = event.get('action', '').lower()
    if action not in ['start', 'stop']:
        return {
            'statusCode': 400,
            'body': json.dumps('Invalid action. Must be "start" or "stop"')
        }
    
    # Check for dry run mode
    dry_run = event.get('dry_run', False)
    
    # Response data
    response_data = {
        'action': action,
        'timestamp': datetime.utcnow().isoformat(),
        'instance_ids': instance_ids,
        'results': []
    }
    
    try:
        if action == 'stop':
            # Get current instance states before stopping
            instances_info = ec2.describe_instances(InstanceIds=instance_ids)
            
            # Check which instances are running
            running_instances = []
            for reservation in instances_info['Reservations']:
                for instance in reservation['Instances']:
                    instance_id = instance['InstanceId']
                    state = instance['State']['Name']
                    
                    response_data['results'].append({
                        'instance_id': instance_id,
                        'previous_state': state,
                        'name': get_instance_name(instance)
                    })
                    
                    if state == 'running':
                        running_instances.append(instance_id)
            
            if running_instances:
                if not dry_run:
                    # Stop the running instances
                    stop_response = ec2.stop_instances(
                        InstanceIds=running_instances,
                        DryRun=False
                    )
                    
                    # Update results with new states
                    for i, result in enumerate(response_data['results']):
                        if result['instance_id'] in running_instances:
                            result['new_state'] = 'stopping'
                            result['action_taken'] = 'stopped'
                        else:
                            result['action_taken'] = 'skipped - not running'
                else:
                    for result in response_data['results']:
                        result['action_taken'] = 'dry_run - would stop'
                
                print(f"Successfully initiated stop for instances: {running_instances}")
            else:
                print("No running instances to stop")
                for result in response_data['results']:
                    result['action_taken'] = 'skipped - already stopped'
        
        elif action == 'start':
            # Get current instance states before starting
            instances_info = ec2.describe_instances(InstanceIds=instance_ids)
            
            # Check which instances are stopped
            stopped_instances = []
            for reservation in instances_info['Reservations']:
                for instance in reservation['Instances']:
                    instance_id = instance['InstanceId']
                    state = instance['State']['Name']
                    
                    response_data['results'].append({
                        'instance_id': instance_id,
                        'previous_state': state,
                        'name': get_instance_name(instance)
                    })
                    
                    if state == 'stopped':
                        stopped_instances.append(instance_id)
            
            if stopped_instances:
                if not dry_run:
                    # Start the stopped instances
                    start_response = ec2.start_instances(
                        InstanceIds=stopped_instances,
                        DryRun=False
                    )
                    
                    # Update results with new states
                    for result in response_data['results']:
                        if result['instance_id'] in stopped_instances:
                            result['new_state'] = 'pending'
                            result['action_taken'] = 'started'
                        else:
                            result['action_taken'] = 'skipped - not stopped'
                else:
                    for result in response_data['results']:
                        result['action_taken'] = 'dry_run - would start'
                
                print(f"Successfully initiated start for instances: {stopped_instances}")
            else:
                print("No stopped instances to start")
                for result in response_data['results']:
                    result['action_taken'] = 'skipped - already running'
        
        # Add summary
        response_data['summary'] = {
            'total_instances': len(instance_ids),
            'instances_affected': len([r for r in response_data['results'] 
                                      if 'started' in r.get('action_taken', '') 
                                      or 'stopped' in r.get('action_taken', '')])
        }
        
        return {
            'statusCode': 200,
            'body': json.dumps(response_data, default=str)
        }
        
    except ec2.exceptions.ClientError as e:
        error_code = e.response['Error']['Code']
        error_message = e.response['Error']['Message']
        
        print(f"AWS Error: {error_code} - {error_message}")
        
        return {
            'statusCode': 500,
            'body': json.dumps({
                'error': error_code,
                'message': error_message,
                'action': action,
                'instance_ids': instance_ids
            })
        }
    except Exception as e:
        print(f"Unexpected error: {str(e)}")
        
        return {
            'statusCode': 500,
            'body': json.dumps({
                'error': 'InternalError',
                'message': str(e),
                'action': action,
                'instance_ids': instance_ids
            })
        }

def get_instance_name(instance):
    """Extract instance name from tags"""
    for tag in instance.get('Tags', []):
        if tag['Key'] == 'Name':
            return tag['Value']
    return 'unnamed'