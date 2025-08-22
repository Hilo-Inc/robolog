# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Robolog is an AI-powered log monitoring system that uses Ollama with various models (Gemma 3n, Qwen 3, LLaMA 3.2, Phi-3) to analyze system logs and send intelligent notifications via webhooks to multiple platforms (Discord, Slack, Teams, Telegram, etc.).

## Key Architecture Components

### Core Services
- **Fluent Bit**: Log collector that aggregates logs from system/containers to `/opt/robolog/logs/all.log`
- **Analyzer** (`analyzer/analyzer.js`): Node.js service that processes logs, filters by severity, and communicates with Ollama
- **Ollama**: Local AI model server for intelligent log analysis
- **Next.js Dashboard** (`app/`): Web interface with real-time monitoring and configuration

### Service Communication
- Analyzer runs on port 9880 (internal Docker network)
- Ollama API on port 11434
- Next.js app on port 3000 (served via Nginx on port 80)
- WebSocket communication between dashboard and analyzer for real-time updates

## Development Commands

### Next.js Dashboard (in `app/` directory)
```bash
npm run dev       # Start development server
npm run build     # Build production bundle
npm run start     # Start production server
npm run lint      # Run ESLint
```

### Analyzer Service (in `analyzer/` directory)
```bash
npm start         # Start analyzer service
npm run dev       # Start with nodemon for hot reload
```

### Docker Compose Operations
```bash
docker-compose up -d                 # Start all services
docker-compose down                  # Stop all services
docker-compose logs -f analyzer      # View analyzer logs
docker-compose exec analyzer node /app/test-errors.js  # Generate test errors
```

### Make Commands (from root directory)
```bash
make dev-start    # Start in development mode with live mounting
make dev-rebuild  # Rebuild and restart for development
make test-errors  # Generate realistic test errors
make logs         # Show logs from all services
make health       # Health check for all services
```

### System Management (Native Installation)
```bash
robolog start         # Start all services
robolog stop          # Stop all services
robolog restart       # Restart all services
robolog status        # Show service status
robolog logs          # View all logs
robolog test-errors   # Generate test errors
robolog config        # Edit configuration
```

## API Routes Structure

All API routes are in `app/src/app/api/`:
- `/api/health` - Health check endpoint
- `/api/reports` - Fetch analysis reports
- `/api/generate-realistic-errors` - Generate test errors
- `/api/generate-specific-error` - Generate specific error type
- `/api/chat` - Chat interface with Ollama
- `/api/ask-details` - Get details about specific errors
- `/api/set-webhook` - Configure webhook URL
- `/api/test-analyzer` - Test analyzer connectivity

## Configuration

### Environment Variables
- `WEBHOOK_URL`: Target webhook URL for notifications
- `WEBHOOK_PLATFORM`: Platform type (discord, slack, teams, telegram, etc.)
- `MODEL_NAME`: Ollama model to use (gemma3n:e2b, qwen3:8b, llama3.2:1b, phi3:mini)
- `LANGUAGE`: Response language preference
- `ANALYZER_INTERNAL_URL`: Internal analyzer service URL (default: http://analyzer:9880)

### Configuration Files
- `.env` - Environment configuration (created from `.env.example`)
- `docker-compose.yml` - Production Docker configuration
- `docker-compose.dev.yml` - Development overrides with volume mounts
- `fluent-bit/fluent-bit.conf` - Log collection configuration

## Testing

### Generate Test Errors
```bash
# Via Make
make test-errors

# Via Docker
docker-compose exec analyzer node /app/test-errors.js

# Via API (when running)
curl http://localhost/api/generate-realistic-errors
```

### Test Specific Error Types
```bash
curl -X POST http://localhost/api/generate-specific-error \
  -H "Content-Type: application/json" \
  -d '{"errorType": "nginx", "severity": "ERROR"}'
```

## Component Communication Flow

1. **Log Collection**: System/container logs → Fluent Bit → `/logs/all.log`
2. **Processing**: Analyzer polls logs → filters by severity → batches for analysis
3. **AI Analysis**: Analyzer → Ollama API → receives structured analysis
4. **Notification**: Analyzer → formats for platform → sends to webhook
5. **Dashboard Updates**: Analyzer → WebSocket → real-time UI updates

## Key Implementation Details

- Analyzer polls logs every 60 seconds by default
- Implements exponential backoff for webhook failures
- Batches multiple errors for efficient AI analysis
- Supports multiple webhook platforms with platform-specific formatting
- Dashboard uses Socket.IO for real-time updates
- All components run as systemd services in native installation