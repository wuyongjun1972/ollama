#!/bin/bash

# ==============================================================================
# Ollama Sync Engine (Enhanced)
# Description: Synchronizes local Ollama models with a manifest file.
# Features: Parallel updates, Server health checks, Automatic pruning,
#           Robust logging, Network retries, and Dry-run mode.
# ==============================================================================

# --- Default Configuration ---
DEFAULT_MANIFEST="$HOME/Desktop/models.txt"
LOG_FILE="$HOME/.ollama_sync.log"
MAX_CONCURRENT=3
PRUNE_MODELS=false
DRY_RUN=false
MANIFEST_PATH="$DEFAULT_MANIFEST"
MIN_FREE_SPACE_GB=20
MAX_LOG_SIZE_KB=1024
SHOW_STATUS=false

# --- Helper: Usage ---
usage() {
    echo "Usage: $0 [options]"
    echo ""
    echo "Options:"
    echo "  --manifest <path/url>  Path to the models manifest file (default: $DEFAULT_MANIFEST)"
    echo "  --dry-run              Show what would happen without making changes"
    echo "  --prune                Enable automatic removal of obsolete models"
    echo "  --status               Audit local models vs manifest and exit"
    echo "  --help                 Display this help message"
    echo ""
    echo "Example:"
    echo "  $0 --manifest https://gist.githubusercontent.com/.../models.txt --prune"
    exit 0
}

# --- Argument Parsing ---
while [[ $# -gt 0 ]]; do
    case "$1" in
        --manifest)
            MANIFEST_PATH="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --prune)
            PRUNE_MODELS=true
            shift
            ;;
        --status)
            SHOW_STATUS=true
            shift
            ;;
        --help)
            usage
            ;;
        *)
            echo "Unknown option: $1"
            usage
            ;;
    esac
done

# --- Logging Function ---
log() {
    local level="$1"
    local message="$2"
    echo "[$(date "+%Y-%m-%d %H:%M:%S")] [$level] $message" | tee -a "$LOG_FILE"
}

rotate_logs() {
    if [ -f "$LOG_FILE" ]; then
        local size=$(du -k "$LOG_FILE" | awk '{print $1}')
        if [ "$size" -gt "$MAX_LOG_SIZE_KB" ]; then
            mv "$LOG_FILE" "$LOG_FILE.old"
            log "INFO" "Log rotated. Previous log saved as $LOG_FILE.old"
        fi
    fi
}

send_notification() {
    local title="$1"
    local message="$2"
    osascript -e "display notification \"$message\" with title \"$title\"" > /dev/null 2>&1
}

check_disk_space() {
    # Get available space in KB for the root partition
    local available_kb=$(df -k / | awk 'NR==2 {print $4}')
    local min_kb=$((MIN_FREE_SPACE_GB * 1024 * 1024))

    if [ "$available_kb" -lt "$min_kb" ]; then
        log "ERROR" "Insufficient disk space. Available: $((available_kb / 1024 / 1024))GB, Required: ${MIN_FREE_SPACE_GB}GB."
        send_notification "Ollama Sync Error" "Insufficient disk space to update models."
        exit 1
    fi
}

# --- Pre-flight Checks ---
check_health() {
    # 1. Check if Ollama CLI is installed
    if ! command -v ollama &> /dev/null; then
        log "ERROR" "Ollama CLI not found. Please install Ollama."
        exit 1
    fi

    # 2. Check if Ollama Server is running
    if ! curl -s http://localhost:11434 > /dev/null; then
        log "ERROR" "Ollama server is not responding at localhost:11434. Please start the Ollama app."
        exit 1
    fi
}

# --- Manifest Loader ---
load_manifest() {
    local target_path="$1"
    local tmp_manifest=$(mktemp)

    if [[ "$target_path" == http* ]]; then
        log "INFO" "Fetching remote manifest from $target_path..."
        if ! curl -sL "$target_path" -o "$tmp_manifest"; then
            log "ERROR" "Failed to fetch remote manifest."
            rm -f "$tmp_manifest"
            exit 1
        fi
    else
        if [ ! -f "$target_path" ]; then
            log "ERROR" "Manifest file not found at $target_path"
            exit 1
        fi
        cp "$target_path" "$tmp_manifest"
    fi

    # Extract valid models, remove comments, empty lines, and trailing whitespace
    # We create a temporary file for the cleaned manifest
    local clean_manifest_file=$(mktemp)

    while read -r line; do
        # Skip comments and empty lines
        [[ "$line" =~ ^# ]] && continue
        [[ -z "$line" ]] && continue

        # Linting: Must contain a colon and not start with a colon
        if [[ "$line" != *:* ]] || [[ "$line" == :* ]]; then
            log "WARN" "Malformed model entry skipped: '$line' (Expected format: name:tag)"
            continue
        fi

        echo "$line" >> "$clean_manifest_file"
    done < "$tmp_manifest"

    if [ ! -s "$clean_manifest_file" ]; then
        log "WARN" "Manifest is empty or contains only invalid entries. Nothing to update."
        rm -f "$tmp_manifest" "$clean_manifest_file"
        return 1
    fi

    cat "$clean_manifest_file"
    rm -f "$tmp_manifest" "$clean_manifest_file"
}

# --- Core Logic ---

audit_models() {
    local manifest_models="$1"
    log "INFO" "Performing model audit..."
    echo "------------------------------------------------------------------"
    printf "%-30s | %-15s\n" "MODEL" "STATUS"
    echo "------------------------------------------------------------------"

    local local_models=$(ollama list | awk 'NR>1 {print $1}')
    local clean_manifest=$(echo "$manifest_models" | sed 's/^!//')

    # 1. Check for Up-to-date and Obsolete
    for model in $local_models; do
        if echo "$clean_manifest" | grep -Fxq "$model"; then
            printf "%-30s | \e[32m[Up-to-Date]\e[0m\n" "$model"
        else
            printf "%-30s | \e[33m[Obsolete]\e[0m\n" "$model"
        fi
    done

    # 2. Check for Missing (in manifest but not local)
    while read -r line; do
        [ -z "$line" ] && continue
        model=${line#!}
        if ! echo "$local_models" | grep -Fxq "$model"; then
            printf "%-30s | \e[31m[Missing]\e[0m\n" "$model"
        fi
    done <<< "$manifest_models"

    echo "------------------------------------------------------------------"
}

dedup_models() {
    local manifest_models="$1"
    log "INFO" "Checking for duplicate models (same ID, different tags)..."

    # Get list of models: NAME and ID
    local model_data=$(ollama list | awk 'NR>1 {print $1 ":" $2}')

    if [ -z "$model_data" ]; then
        return
    fi

    # We use a portable sorting approach to find duplicate IDs
    local duplicates=$(echo "$model_data" | awk -F: '{print $2}' | sort | uniq -d)

    if [ -z "$duplicates" ]; then
        log "INFO" "No duplicate models found."
        return
    fi

    # Normalize manifest (remove protection prefixes)
    local clean_manifest=$(echo "$manifest_models" | sed 's/^!//')

    for id in $duplicates; do
        # Find all tags associated with this ID
        local tags=$(echo "$model_data" | grep ":$id$" | cut -d: -f1)

        # Determine which tag to keep
        # Priority: 1. Tag in manifest, 2. First tag found
        local keep_tag=""

        for tag in $tags; do
            if echo "$clean_manifest" | grep -Fxq "$tag"; then
                keep_tag="$tag"
                break
            fi
        done

        # Fallback to first tag if none are in manifest
        if [ -z "$keep_tag" ]; then
            keep_tag=$(echo "$tags" | head -n 1)
        fi

        # Remove all other tags
        for tag in $tags; do
            if [ "$tag" != "$keep_tag" ]; then
                if [ "$DRY_RUN" = true ]; then
                    log "INFO" "[DRY RUN] Would remove redundant tag $tag (duplicate of $keep_tag)"
                else
                    log "INFO" "Removing redundant tag $tag (duplicate of $keep_tag)..."
                    ollama rm "$tag" || log "ERROR" "Failed to remove $tag"
                fi
            fi
        done
    done
}

sync_models() {
    local models="$1"
    log "INFO" "Updating models in parallel (Max: $MAX_CONCURRENT)..."

    if [ "$DRY_RUN" = true ]; then
        log "INFO" "[DRY RUN] The following models would be pulled:"
        echo "$models" | while read -r m; do log "INFO" "  - $m"; done
        return
    fi

    # Use a native Bash job pool to avoid xargs "command line too long" errors on macOS
    while read -r line; do
        [ -z "$line" ] && continue

        # Check if model is protected (starts with !)
        if [[ "$line" == !* ]]; then
            model=${line#!}
            log "INFO" "Skipping update for protected model: $model"
            continue
        fi

        model="$line"

        # Launch pull in background
        (
            max_retries=3
            attempt=1
            success=false

            while [ $attempt -le $max_retries ]; do
                if ollama pull "$model" > /dev/null 2>&1; then
                    log "INFO" "Successfully updated $model"
                    success=true
                    break
                else
                    log "WARN" "Attempt $attempt failed for $model. Retrying in 5s..."
                    sleep 5
                    attempt=$((attempt + 1))
                fi
            done

            if [ "$success" = false ]; then
                log "ERROR" "Failed to update $model after $max_retries attempts"
            fi
        ) &

        # Concurrency control: wait if we have too many background jobs
        while [ $(jobs -p | wc -l) -ge "$MAX_CONCURRENT" ]; do
            sleep 1
        done
    done <<< "$models"
    wait
}

prune_local_models() {
    local manifest_models="$1"
    log "INFO" "Checking for obsolete models..."

    # Get list of locally installed models, ensuring we only get the NAME column
    # We use awk to print the first field, and grep to avoid the header
    local local_models=$(ollama list | awk 'NR>1 {print $1}')

    for model in $local_models; do
        # Strip protection prefix from manifest for the match check
        local clean_manifest=$(echo "$manifest_models" | sed 's/^!//')

        if ! echo "$clean_manifest" | grep -Fxq "$model"; then
            if [ "$PRUNE_MODELS" = true ]; then
                if [ "$DRY_RUN" = true ]; then
                    log "INFO" "[DRY RUN] Would prune obsolete model: $model"
                else
                    log "INFO" "Pruning obsolete model: $model ..."
                    ollama rm "$model" || log "ERROR" "Failed to remove $model"
                fi
            else
                # Interactive prompt if running in a terminal
                if [ -t 0 ]; then
                    if [ "$DRY_RUN" = true ]; then
                        log "INFO" "[DRY RUN] Would ask to prune obsolete model: $model"
                    else
                        echo -n "Obsolete model found: $model. Delete it? (y/N): "
                        read -r choice
                        if [[ "$choice" =~ ^[Yy]$ ]]; then
                            log "INFO" "Pruning obsolete model: $model ..."
                            ollama rm "$model" || log "ERROR" "Failed to remove $model"
                        else
                            log "INFO" "Keeping obsolete model: $model"
                        fi
                    fi
                else
                    log "WARN" "Obsolete model found: $model (Use --prune to auto-remove)"
                fi
            fi
        fi
    done
}

# --- Execution ---
rotate_logs
check_health
check_disk_space
MODELS_LIST=$(load_manifest "$MANIFEST_PATH")

if [ $? -eq 0 ]; then
    if [ "$SHOW_STATUS" = true ]; then
        audit_models "$MODELS_LIST"
        exit 0
    fi

    sync_models "$MODELS_LIST"
    dedup_models "$MODELS_LIST"
    prune_local_models "$MODELS_LIST"

    send_notification "Ollama Sync Complete" "Your models have been synchronized and deduped."
fi

log "INFO" "Sync process completed."
