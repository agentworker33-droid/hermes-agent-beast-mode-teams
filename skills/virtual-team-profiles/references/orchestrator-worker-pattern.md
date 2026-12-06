# Orchestrator + Worker Pattern

For automated multi-agent pipelines (e.g., AI girls posting to Fanvue):

## Architecture
- **Orchestrator** (`orchestrator` profile): Runs gateway, receives Telegram commands, dispatches work
- **Workers** (`ai_girl_emma`, `ai_girl_sophia`): Run as bare Hermes processes, receive tasks via kanban

## Communication Flow
```
You → Telegram → Orchestrator → kanban board → Worker → Result back
```

## Key Rules
1. Workers do NOT need Telegram tokens
2. Workers use `--skills kanban-worker` to poll the board
3. Orchestrator uses `send_message` to dispatch tasks
4. Shared `~/.hermes/kanban.json` coordinates state
5. Orchestrator must run `gateway run` in background

## Orchestrator Config
```bash
echo "TELEGRAM_BOT_TOKEN=xxx" >> ~/.hermes/profiles/orchestrator/.env
echo "TELEGRAM_ALLOWED_USERS=YOUR_USER_ID" >> ~/.hermes/profiles/orchestrator/.env
```

## Starting the System
```bash
# Terminal 1: Start orchestrator gateway
hermes -p orchestrator gateway run

# Terminal 2: Start Emma (after orchestrator loads)
hermes -p ai_girl_emma --skills kanban-worker chat

# Terminal 3: Kill Emma, then start Sophia (12GB RAM limit)
# Each Nemotron instance uses ~4GB RAM
```