#!/bin/bash
# For Git Bash on Windows
# Make executable: chmod +x neo4j-manage.sh

set -Eeuo pipefail

# ============================================================================
# CONFIGURATION - WINDOWS PATHS
# ============================================================================
CONTAINER_NAME="neoxiv-agent-rag"
NEO4J_VERSION="2025.09.0-enterprise"
NEO4J_USER="neo4j"
DATABASE_NAME="neo4j"

# Windows-compatible paths (Git Bash format: /c/Users/...)
NEO4J_BASE_DIR="/c/Users/hoang/neo4j"
NEO4J_DATA_DIR="${NEO4J_BASE_DIR}/data"
NEO4J_LOGS_DIR="${NEO4J_BASE_DIR}/logs"
NEO4J_IMPORT_DIR="${NEO4J_BASE_DIR}/import"
NEO4J_PLUGINS_DIR="${NEO4J_BASE_DIR}/plugins"
NEO4J_CONF_DIR="${NEO4J_BASE_DIR}/conf"
BACKUP_DIR="${NEO4J_BASE_DIR}/backups"

# ============================================================================
# LOAD ENVIRONMENT
# ============================================================================
if [ -f ".env" ]; then
    set -a
    source .env
    set +a

    if [ -z "${NEO4J_PASSWORD:-}" ]; then
        echo -e "\033[0;31m[ERROR]\033[0m NEO4J_PASSWORD is empty in .env" >&2
        exit 1
    fi
else
    echo -e "\033[0;31m[ERROR]\033[0m .env file not found. Please create it with NEO4J_PASSWORD variable." >&2
    echo "Example: echo 'NEO4J_PASSWORD=your_password' > .env"
    exit 1
fi

# ============================================================================
# COLORS & LOGGING
# ============================================================================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }
log_debug() { echo -e "${BLUE}[DEBUG]${NC} $1"; }

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================

# Check if Docker is running
check_docker() {
    if ! docker info >/dev/null 2>&1; then
        log_error "Docker is not running. Please start Docker Desktop."
        exit 1
    fi
}

# Create directories (Windows-compatible)
create_directories() {
    log_info "Creating Neo4j directories..."
    mkdir -p "${NEO4J_DATA_DIR}" "${NEO4J_LOGS_DIR}" "${NEO4J_IMPORT_DIR}" \
             "${NEO4J_PLUGINS_DIR}" "${NEO4J_CONF_DIR}" "${BACKUP_DIR}"
}

# ============================================================================
# CONTAINER MANAGEMENT
# ============================================================================

start_neo4j() {
    check_docker
    log_info "Starting Neo4j container..."
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker start ${CONTAINER_NAME}
        log_info "Neo4j container started"
    else
        log_info "Creating new Neo4j container..."
        create_directories
        
        # Docker run without --user flag (not needed on Windows)
        docker run -d \
            --name ${CONTAINER_NAME} \
            --restart unless-stopped \
            -p 7245:7474 \
            -p 7269:7687 \
            -e NEO4J_AUTH=neo4j/${NEO4J_PASSWORD} \
            -e NEO4J_ACCEPT_LICENSE_AGREEMENT=yes \
            -e NEO4J_EDITION=ENTERPRISE \
            -e NEO4J_server_default__listen__address=0.0.0.0 \
            -e NEO4J_server_bolt_listen__address=0.0.0.0:7687 \
            -e NEO4J_server_http_listen__address=0.0.0.0:7474 \
            -e NEO4J_server_memory_pagecache_size=2G \
            -e NEO4J_server_memory_heap_initial__size=1G \
            -e NEO4J_server_memory_heap_max__size=1G \
            -e NEO4J_initial_dbms_default__database=${DATABASE_NAME} \
            -e NEO4J_PLUGINS='["apoc"]' \
            -e NEO4J_dbms_security_procedures_unrestricted="apoc.*" \
            -e NEO4J_dbms_security_procedures_allowlist="apoc.*" \
            -v "${NEO4J_DATA_DIR}:/data" \
            -v "${NEO4J_LOGS_DIR}:/logs" \
            -v "${NEO4J_IMPORT_DIR}:/var/lib/neo4j/import" \
            -v "${NEO4J_PLUGINS_DIR}:/plugins" \
            -v "${NEO4J_CONF_DIR}:/conf" \
            neo4j:${NEO4J_VERSION}
        
        log_info "✓ Neo4j container created and started"
        log_info "✓ Web interface: http://localhost:7245"
        log_info "✓ Bolt connection: bolt://localhost:7269"
        log_info "✓ Username: neo4j"
        log_info "✓ Password: (from .env file)"
    fi
}

stop_neo4j() {
    log_info "Stopping Neo4j container..."
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker stop ${CONTAINER_NAME}
        log_info "Neo4j container stopped"
    else
        log_warn "Neo4j container is not running"
    fi
}

restart_neo4j() {
    stop_neo4j
    sleep 2
    start_neo4j
}

remove_container() {
    log_warn "This will remove the Neo4j container (data will be preserved)"
    read -p "Continue? (yes/no): " confirm
    
    if [ "$confirm" != "yes" ]; then
        log_info "Operation cancelled"
        return 0
    fi
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker stop ${CONTAINER_NAME} 2>/dev/null || true
        docker rm ${CONTAINER_NAME}
        log_info "Container removed. Data preserved in ${NEO4J_BASE_DIR}"
    else
        log_warn "Container does not exist"
    fi
}

# ============================================================================
# BACKUP & RESTORE
# ============================================================================

dump_database() {
    log_info "Creating database dump..."
    mkdir -p "${BACKUP_DIR}"
    
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    DUMP_FILE="${DATABASE_NAME}_${TIMESTAMP}.dump"
    
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "Neo4j container is not running. Start it with: $0 start"
        return 1
    fi
    
    # Step 1: Stop database
    log_info "Step 1/3: Stopping database '${DATABASE_NAME}'..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "STOP DATABASE ${DATABASE_NAME};" 2>/dev/null || {
        log_warn "Database may already be stopped"
    }
    sleep 2
    
    # Step 2: Create dump
    log_info "Step 2/3: Creating dump..."
    docker exec ${CONTAINER_NAME} neo4j-admin database dump ${DATABASE_NAME} \
        --to-path=/data/backups/
    
    if [ $? -ne 0 ]; then
        log_error "Failed to create dump"
        docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
            -d system "START DATABASE ${DATABASE_NAME};"
        return 1
    fi
    
    # Copy dump file (no sudo needed on Windows)
    docker cp ${CONTAINER_NAME}:/data/backups/${DATABASE_NAME}.dump \
        "${BACKUP_DIR}/${DUMP_FILE}"
    
    # Step 3: Start database
    log_info "Step 3/3: Restarting database..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "START DATABASE ${DATABASE_NAME};" || {
        log_error "Failed to start database"
        return 1
    }
    
    log_info "✓ Dump created: ${BACKUP_DIR}/${DUMP_FILE}"
    log_info "✓ Size: $(du -h "${BACKUP_DIR}/${DUMP_FILE}" 2>/dev/null | cut -f1 || echo 'unknown')"
}

load_dump() {
    local DUMP_FILE=$1
    
    if [ -z "$DUMP_FILE" ]; then
        log_error "Usage: $0 load <dump-file>"
        log_error "Example: $0 load ${BACKUP_DIR}/neo4j_20251216.dump"
        return 1
    fi
    
    if [ ! -f "$DUMP_FILE" ]; then
        log_error "Dump file not found: $DUMP_FILE"
        return 1
    fi
    
    log_info "Loading dump: $DUMP_FILE"
    
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "Neo4j container is not running. Start it with: $0 start"
        return 1
    fi
    
    # Step 1: Copy to import directory
    log_info "Step 1/4: Copying dump file..."
    cp "$DUMP_FILE" "${NEO4J_IMPORT_DIR}/${DATABASE_NAME}.dump"
    
    # Step 2: Stop database
    log_info "Step 2/4: Stopping database..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "STOP DATABASE ${DATABASE_NAME};" 2>/dev/null || {
        log_warn "Database may already be stopped"
    }
    sleep 2
    
    # Step 3: Load dump
    log_info "Step 3/4: Loading dump (this may take a while)..."
    docker exec ${CONTAINER_NAME} neo4j-admin database load ${DATABASE_NAME} \
        --from-path=/var/lib/neo4j/import --overwrite-destination=true
    
    if [ $? -ne 0 ]; then
        log_error "Failed to load dump"
        return 1
    fi
    
    # Step 4: Start database
    log_info "Step 4/4: Starting database..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "START DATABASE ${DATABASE_NAME};"
    
    log_info "✓ Dump loaded successfully"
    log_info "✓ Access at: http://localhost:7245"
}

# ============================================================================
# DATABASE OPERATIONS
# ============================================================================

empty_database() {
    log_warn "WARNING: This will DELETE ALL DATA in the Neo4j database!"
    read -p "Type 'DELETE' to confirm: " confirm
    
    if [ "$confirm" != "DELETE" ]; then
        log_info "Operation cancelled"
        return 0
    fi
    
    log_info "Step 1/5: Stopping container..."
    docker stop ${CONTAINER_NAME}
    sleep 2
    
    log_info "Step 2/5: Removing database files..."
    rm -rf "${NEO4J_DATA_DIR}/databases/${DATABASE_NAME}"/*
    
    log_info "Step 3/5: Starting container..."
    docker start ${CONTAINER_NAME}
    sleep 10
    
    log_info "Step 4/5: Recreating database..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "CREATE DATABASE ${DATABASE_NAME};" 2>/dev/null || {
        log_warn "Database may already exist"
    }
    
    log_info "Step 5/5: Restarting container..."
    docker restart ${CONTAINER_NAME}
    sleep 10
    
    log_info "✓ Database emptied and recreated"
}

check_status() {
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "Neo4j container is not running"
        return 1
    fi
    
    log_info "Checking database status..."
    docker exec ${CONTAINER_NAME} cypher-shell -u ${NEO4J_USER} -p ${NEO4J_PASSWORD} \
        -d system "SHOW DATABASES;"
}

# ============================================================================
# MAINTENANCE
# ============================================================================

show_logs() {
    local LINES=${1:-50}
    log_info "Showing last ${LINES} lines..."
    docker logs ${CONTAINER_NAME} --tail=${LINES} -f
}

list_backups() {
    log_info "Backups in ${BACKUP_DIR}:"
    if [ -d "$BACKUP_DIR" ]; then
        if ls "${BACKUP_DIR}"/*.dump 2>/dev/null | head -20; then
            echo ""
            log_info "Total backups: $(ls "${BACKUP_DIR}"/*.dump 2>/dev/null | wc -l)"
        else
            log_warn "No backups found"
        fi
    else
        log_warn "Backup directory does not exist"
    fi
}

show_status() {
    log_info "=== Neo4j Container Status ==="
    docker ps -a --filter "name=${CONTAINER_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" 2>/dev/null || log_warn "Container not found"
    
    echo ""
    log_info "=== Configuration ==="
    log_info "Base Directory: ${NEO4J_BASE_DIR}"
    log_info "Data Directory: ${NEO4J_DATA_DIR}"
    log_info "Backup Directory: ${BACKUP_DIR}"
    
    echo ""
    log_info "=== Disk Usage ==="
    du -sh "${NEO4J_DATA_DIR}" 2>/dev/null || echo "Data: N/A"
    du -sh "${BACKUP_DIR}" 2>/dev/null || echo "Backups: N/A"
    
    echo ""
    list_backups
}

reset_auth() {
    log_warn "Resetting authentication..."
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker stop ${CONTAINER_NAME} 2>/dev/null || true
        docker rm ${CONTAINER_NAME} 2>/dev/null || true
    fi
    
    rm -rf "${NEO4J_DATA_DIR}/dbms/auth"*
    log_info "✓ Authentication reset"
    log_info "Run '$0 start' to create container with fresh auth"
}

# ============================================================================
# MAIN COMMAND HANDLER
# ============================================================================

case "${1:-}" in
    start)
        start_neo4j
        ;;
    stop)
        stop_neo4j
        ;;
    restart)
        restart_neo4j
        ;;
    remove)
        remove_container
        ;;
    dump|backup)
        dump_database
        ;;
    load|restore)
        load_dump "$2"
        ;;
    empty)
        empty_database
        ;;
    check|status-db)
        check_status
        ;;
    logs)
        show_logs "$2"
        ;;
    list)
        list_backups
        ;;
    status)
        show_status
        ;;
    reset-auth)
        reset_auth
        ;;
    *)
        echo "╔════════════════════════════════════════════════════════════╗"
        echo "║                  Neo4j Docker Management                   ║"
        echo "╚════════════════════════════════════════════════════════════╝"
        echo ""
        echo "CONTAINER MANAGEMENT:"
        echo "  start              Start Neo4j container"
        echo "  stop               Stop Neo4j container"
        echo "  restart            Restart Neo4j container"
        echo "  remove             Remove container (keeps data)"
        echo ""
        echo "BACKUP & RESTORE:"
        echo "  dump               Create database dump"
        echo "  load <file>        Restore from dump file"
        echo "  list               List available backups"
        echo ""
        echo "DATABASE OPERATIONS:"
        echo "  empty              Empty database (deletes all data!)"
        echo "  check              Check database status"
        echo ""
        echo "MAINTENANCE:"
        echo "  logs [lines]       Show container logs (default: 50)"
        echo "  status             Show complete status"
        echo "  reset-auth         Reset authentication"
        echo ""
        echo "EXAMPLES:"
        echo "  $0 start"
        echo "  $0 dump"
        echo "  $0 load /c/Users/hoang/neo4j/backups/neo4j_20251216.dump"
        echo "  $0 logs 100"
        echo "  $0 status"
        echo ""
        echo "CONFIGURATION:"
        echo "  Base directory: ${NEO4J_BASE_DIR}"
        echo "  Create .env file with: NEO4J_PASSWORD=your_password"
        echo ""
        exit 1
        ;;
esac