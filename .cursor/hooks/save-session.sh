#!/bin/bash
# Cursor Session Logger
# Saves session data to both:
# 1. Project folder: .cursor/conversations/
# 2. Home folder: $HOME/.agent-session/cursor/

set -e

# Read JSON payload from stdin
payload=$(cat)

# Extract key fields
conv_id=$(echo "$payload" | jq -r '.conversation_id // "unknown"')
gen_id=$(echo "$payload" | jq -r '.generation_id // "unknown"')
event=$(echo "$payload" | jq -r '.hook_event_name // "unknown"')
workspace=$(echo "$payload" | jq -r '.workspace_roots[0] // ""')
timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
date_folder=$(date +"%Y-%m-%d")
file_timestamp=$(date +"%Y%m%d_%H%M%S")

# Define save locations
HOME_DIR="$HOME/.agent-session/cursor/$date_folder"
if [ -n "$workspace" ]; then
    PROJECT_DIR="$workspace/.cursor/conversations/$date_folder"
else
    PROJECT_DIR=""
fi

# Create directories
mkdir -p "$HOME_DIR"
[ -n "$PROJECT_DIR" ] && mkdir -p "$PROJECT_DIR"

# Short conversation ID (first 8 chars)
conv_short="${conv_id:0:8}"

# Check if this conversation already has a file (to maintain same timestamp prefix)
find_existing_file() {
    local dir="$1"
    if [ -d "$dir" ]; then
        ls "$dir" 2>/dev/null | grep "_${conv_short}.jsonl$" | head -1
    fi
}

existing_file=$(find_existing_file "$HOME_DIR")

if [ -n "$existing_file" ]; then
    # Use existing filename
    SESSION_FILE="$existing_file"
else
    # Create new filename with timestamp prefix: YYYYMMDD_HHMMSS_<conv_id_short>.jsonl
    SESSION_FILE="${file_timestamp}_${conv_short}.jsonl"
fi

# Build log entry as JSON
log_entry=$(jq -n \
    --arg ts "$timestamp" \
    --arg event "$event" \
    --arg conv "$conv_id" \
    --arg gen "$gen_id" \
    --argjson payload "$payload" \
    '{
        timestamp: $ts,
        event: $event,
        conversation_id: $conv,
        generation_id: $gen,
        payload: $payload
    }')

# Save to home directory
echo "$log_entry" >> "$HOME_DIR/$SESSION_FILE"

# Save to project directory (if workspace exists)
if [ -n "$PROJECT_DIR" ]; then
    echo "$log_entry" >> "$PROJECT_DIR/$SESSION_FILE"
fi

# Create/update index file for easy navigation
update_index() {
    local dir="$1"
    local index_file="$dir/index.json"
    
    # Read existing index or create empty object
    if [ -f "$index_file" ]; then
        existing=$(cat "$index_file")
    else
        existing='{"sessions":{}}'
    fi
    
    # Extract prompt if this is a beforeSubmitPrompt event
    prompt=""
    if [ "$event" = "beforeSubmitPrompt" ]; then
        prompt=$(echo "$payload" | jq -r '.prompt // ""' | head -c 100)
    fi
    
    # Update index with session info
    updated=$(echo "$existing" | jq \
        --arg conv "$conv_id" \
        --arg ts "$timestamp" \
        --arg event "$event" \
        --arg prompt "$prompt" \
        --arg file "$SESSION_FILE" \
        '.sessions[$conv] = {
            file: $file,
            last_updated: $ts,
            last_event: $event,
            first_prompt: (if .sessions[$conv].first_prompt then .sessions[$conv].first_prompt else (if $prompt != "" then $prompt else null end) end)
        }')
    
    echo "$updated" > "$index_file"
}

update_index "$HOME_DIR"
[ -n "$PROJECT_DIR" ] && update_index "$PROJECT_DIR"

# Output empty JSON to indicate success (required for some hooks)
echo '{}'