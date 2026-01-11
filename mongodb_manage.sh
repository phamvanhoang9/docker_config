#!/bin/bash
# For Git Bash on Windows
# Make executable: chmod +x mongodb_manage.sh

set -Eeuo pipefail

# ============================================================================
# CONFIGURATION - WINDOWS PATHS
# ============================================================================
CONTAINER_NAME="mongodb-arxiv"
MONGODB_VERSION="7.0"
MONGODB_USER="stevehoang"
DATABASE_NAME="arxiv_db"

# Windows-compatible paths (Git Bash format: /c/Users/...)
MONGODB_BASE_DIR="/c/Users/hoang/mongodb"
MONGODB_DATA_DIR="${MONGODB_BASE_DIR}/data"
MONGODB_LOGS_DIR="${MONGODB_BASE_DIR}/logs"
MONGODB_CONFIG_DIR="${MONGODB_BASE_DIR}/config"
BACKUP_DIR="${MONGODB_BASE_DIR}/backups"

# ============================================================================
# LOAD ENVIRONMENT
# ============================================================================
if [ -f ".env" ]; then
    set -a
    source .env
    set +a

    if [ -z "${MONGODB_ROOT_PASSWORD:-}" ]; then
        echo -e "\033[0;31m[ERROR]\033[0m MONGODB_ROOT_PASSWORD is empty in .env" >&2
        exit 1
    fi
else
    echo -e "\033[0;31m[ERROR]\033[0m .env file not found. Please create it with MONGODB_ROOT_PASSWORD variable." >&2
    echo "Example: echo 'MONGODB_ROOT_PASSWORD=your_password' > .env"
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
    log_info "Creating MongoDB directories..."
    mkdir -p "${MONGODB_DATA_DIR}" "${MONGODB_LOGS_DIR}" \
             "${MONGODB_CONFIG_DIR}" "${BACKUP_DIR}"
}

# ============================================================================
# CONTAINER MANAGEMENT
# ============================================================================

start_mongodb() {
    check_docker
    log_info "Starting MongoDB container..."
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker start ${CONTAINER_NAME}
        log_info "MongoDB container started"
    else
        log_info "Creating new MongoDB container..."
        create_directories
        
        docker run -d \
            --name ${CONTAINER_NAME} \
            --restart unless-stopped \
            -p 27017:27017 \
            -e MONGO_INITDB_ROOT_USERNAME=stevehoang \
            -e MONGO_INITDB_ROOT_PASSWORD=${MONGODB_ROOT_PASSWORD} \
            -e MONGO_INITDB_DATABASE=${DATABASE_NAME} \
            -v "${MONGODB_DATA_DIR}:/data/db" \
            -v "${MONGODB_LOGS_DIR}:/var/log/mongodb" \
            -v "${MONGODB_CONFIG_DIR}:/etc/mongo" \
            mongo:${MONGODB_VERSION}
        
        log_info "✓ MongoDB container created and started"
        log_info "✓ Connection URI: mongodb://stevehoang:****@localhost:27017"
        log_info "✓ Username: stevehoang"
        log_info "✓ Password: (from .env file)"
        log_info "✓ Waiting for MongoDB to be ready..."
        sleep 5
        
        # Test connection
        if docker exec ${CONTAINER_NAME} mongosh --eval "db.adminCommand('ping')" >/dev/null 2>&1; then
            log_info "✓ MongoDB is ready and accepting connections"
        else
            log_warn "MongoDB may still be initializing. Check logs with: $0 logs"
        fi
    fi
}

stop_mongodb() {
    log_info "Stopping MongoDB container..."
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker stop ${CONTAINER_NAME}
        log_info "MongoDB container stopped"
    else
        log_warn "MongoDB container is not running"
    fi
}

restart_mongodb() {
    stop_mongodb
    sleep 2
    start_mongodb
}

remove_container() {
    log_warn "This will remove the MongoDB container (data will be preserved)"
    read -p "Continue? (yes/no): " confirm
    
    if [ "$confirm" != "yes" ]; then
        log_info "Operation cancelled"
        return 0
    fi
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        docker stop ${CONTAINER_NAME} 2>/dev/null || true
        docker rm ${CONTAINER_NAME}
        log_info "Container removed. Data preserved in ${MONGODB_BASE_DIR}"
    else
        log_warn "Container does not exist"
    fi
}

# ============================================================================
# BACKUP & RESTORE
# ============================================================================

dump_database() {
    local DB_NAME=${1:-all}
    
    log_info "Creating MongoDB backup..."
    
    # Ensure backup directory exists
    mkdir -p "${BACKUP_DIR}"
    
    # Generate timestamp for backup file
    TIMESTAMP=$(date +%Y%m%d_%H%M%S)
    
    # Check if container is running
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running. Please start it first."
        return 1
    fi
    
    if [ -z "$DB_NAME" ]; then
        # Backup all databases
        BACKUP_NAME="mongodb_all_${TIMESTAMP}"
        log_info "Backing up all databases to ${BACKUP_NAME}..."
        
        docker exec ${CONTAINER_NAME} mongodump \
            --username=${MONGO_USER} \
            --password=${MONGO_PASSWORD} \
            --authenticationDatabase=admin \
            --out=/backups/${BACKUP_NAME}
    else
        # Backup specific database
        BACKUP_NAME="${DB_NAME}_${TIMESTAMP}"
        log_info "Backing up database '${DB_NAME}' to ${BACKUP_NAME}..."
        
        docker exec ${CONTAINER_NAME} mongodump \
            --username=${MONGO_USER} \
            --password=${MONGO_PASSWORD} \
            --authenticationDatabase=admin \
            --db=${DB_NAME} \
            --out=/backups/${BACKUP_NAME}
    fi
    
    if [ $? -eq 0 ]; then
        # Create compressed archive
        log_info "Compressing backup..."
        tar -czf "${BACKUP_DIR}/${BACKUP_NAME}.tar.gz" -C "${BACKUP_DIR}" "${BACKUP_NAME}"
        
        # Remove uncompressed backup
        rm -rf "${BACKUP_DIR}/${BACKUP_NAME}"
        
        log_info "Backup created successfully: ${BACKUP_DIR}/${BACKUP_NAME}.tar.gz"
        log_info "File size: $(du -h "${BACKUP_DIR}/${BACKUP_NAME}.tar.gz" | cut -f1)"
        
        echo "${BACKUP_DIR}/${BACKUP_NAME}.tar.gz"
    else
        log_error "Backup failed"
        return 1
    fi
}

# Function: Restore from backup using mongorestore
load_dump() {
    local BACKUP_FILE=$1
    local DB_NAME=${2:-}
    
    if [ -z "$BACKUP_FILE" ]; then
        log_error "Usage: $0 load <backup-file> [database-name]"
        log_error "Example: $0 load ${BACKUP_DIR}/mongodb_backup_20260111.tar.gz"
        log_error "Example: $0 load ${BACKUP_DIR}/mongodb_backup_20260111.tar.gz mydb"
        return 1
    fi
    
    if [ ! -f "$BACKUP_FILE" ]; then
        log_error "Backup file not found: $BACKUP_FILE"
        return 1
    fi
    
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running. Start it with: $0 start"
        return 1
    fi
    
    log_info "Restoring backup: $BACKUP_FILE"
    
    # Extract archive
    TEMP_DIR=$(mktemp -d)
    tar -xzf "$BACKUP_FILE" -C "$TEMP_DIR"
    DUMP_DIR=$(ls "$TEMP_DIR")
    
    # Copy to container
    log_info "Step 1/3: Copying backup to container..."
    docker cp "$TEMP_DIR/$DUMP_DIR" ${CONTAINER_NAME}:/data/restore/
    
    # Restore
    log_info "Step 2/3: Restoring database (this may take a while)..."
    if [ -z "$DB_NAME" ]; then
        # Restore all databases
        docker exec ${CONTAINER_NAME} mongorestore \
            --username=admin \
            --password=${MONGODB_ROOT_PASSWORD} \
            --authenticationDatabase=admin \
            --drop \
            /data/restore/${DUMP_DIR}
    else
        # Restore specific database
        docker exec ${CONTAINER_NAME} mongorestore \
            --username=admin \
            --password=${MONGODB_ROOT_PASSWORD} \
            --authenticationDatabase=admin \
            --db=${DB_NAME} \
            --drop \
            /data/restore/${DUMP_DIR}/${DB_NAME}
    fi
    
    if [ $? -ne 0 ]; then
        log_error "Failed to restore backup"
        rm -rf "$TEMP_DIR"
        return 1
    fi
    
    # Cleanup
    log_info "Step 3/3: Cleaning up..."
    docker exec ${CONTAINER_NAME} rm -rf /data/restore/${DUMP_DIR}
    rm -rf "$TEMP_DIR"
    
    log_info "✓ Backup restored successfully"
}

# ============================================================================
# DATABASE OPERATIONS
# ============================================================================

empty_database() {
    local DB_NAME=$1
    
    if [ -z "$DB_NAME" ]; then
        log_error "Usage: $0 empty <database-name>"
        log_error "Example: $0 empty mydb"
        return 1
    fi
    
    log_warn "WARNING: This will DELETE ALL DATA in database: ${DB_NAME}!"
    read -p "Type 'DELETE' to confirm: " confirm
    
    if [ "$confirm" != "DELETE" ]; then
        log_info "Operation cancelled"
        return 0
    fi
    
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running. Start it with: $0 start"
        return 1
    fi
    
    log_info "Dropping database: ${DB_NAME}..."
    docker exec ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin \
        --eval "db.getSiblingDB('${DB_NAME}').dropDatabase()"
    
    log_info "✓ Database '${DB_NAME}' dropped"
}

list_databases() {
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running"
        return 1
    fi
    
    log_info "Listing databases..."
    docker exec ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin \
        --quiet \
        --eval "db.adminCommand('listDatabases').databases.forEach(function(db){print(db.name + ' (' + (db.sizeOnDisk/1024/1024).toFixed(2) + ' MB)')})"
}

check_status() {
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running"
        return 1
    fi
    
    log_info "Checking MongoDB status..."
    docker exec ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin \
        --quiet \
        --eval "db.serverStatus().version" 2>/dev/null || {
        log_error "Failed to connect to MongoDB"
        return 1
    }
    
    echo ""
    list_databases
}

create_database() {
    local DB_NAME=$1
    local COLLECTION_NAME=${2:-temp_collection}
    
    if [ -z "$DB_NAME" ]; then
        log_error "Usage: $0 create <database-name> [collection-name]"
        log_error "Example: $0 create mydb mycollection"
        return 1
    fi
    
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running. Start it with: $0 start"
        return 1
    fi
    
    log_info "Creating database '${DB_NAME}' with collection '${COLLECTION_NAME}'..."
    docker exec ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin \
        --quiet \
        --eval "db.getSiblingDB('${DB_NAME}').createCollection('${COLLECTION_NAME}')"
    
    log_info "✓ Database '${DB_NAME}' created with collection '${COLLECTION_NAME}'"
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
        if ls "${BACKUP_DIR}"/*.tar.gz 2>/dev/null | head -20; then
            echo ""
            log_info "Total backups: $(ls "${BACKUP_DIR}"/*.tar.gz 2>/dev/null | wc -l)"
        else
            log_warn "No backups found"
        fi
    else
        log_warn "Backup directory does not exist"
    fi
}

show_status() {
    log_info "=== MongoDB Container Status ==="
    docker ps -a --filter "name=${CONTAINER_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" 2>/dev/null || log_warn "Container not found"
    
    echo ""
    log_info "=== Configuration ==="
    log_info "Base Directory: ${MONGODB_BASE_DIR}"
    log_info "Data Directory: ${MONGODB_DATA_DIR}"
    log_info "Backup Directory: ${BACKUP_DIR}"
    log_info "MongoDB Version: ${MONGODB_VERSION}"
    
    echo ""
    log_info "=== Disk Usage ==="
    du -sh "${MONGODB_DATA_DIR}" 2>/dev/null || echo "Data: N/A"
    du -sh "${BACKUP_DIR}" 2>/dev/null || echo "Backups: N/A"
    
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        echo ""
        check_status
    fi
    
    echo ""
    list_backups
}

enter_shell() {
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running"
        return 1
    fi
    
    log_info "Connecting to MongoDB shell..."
    log_info "Tip: Type 'exit' to quit the shell"
    docker exec -it ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin
}

show_stats() {
    if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log_error "MongoDB container is not running"
        return 1
    fi
    
    log_info "MongoDB Server Statistics..."
    docker exec ${CONTAINER_NAME} mongosh \
        --username stevehoang \
        --password ${MONGODB_ROOT_PASSWORD} \
        --authenticationDatabase admin \
        --quiet \
        --eval "
            var stats = db.serverStatus();
            print('Version: ' + stats.version);
            print('Uptime: ' + (stats.uptime / 3600).toFixed(2) + ' hours');
            print('Connections: ' + stats.connections.current + ' current, ' + stats.connections.available + ' available');
            print('Memory: ' + (stats.mem.resident) + ' MB resident');
            print('Network In: ' + (stats.network.bytesIn / 1024 / 1024).toFixed(2) + ' MB');
            print('Network Out: ' + (stats.network.bytesOut / 1024 / 1024).toFixed(2) + ' MB');
        "
}

# ============================================================================
# MAIN COMMAND HANDLER
# ============================================================================

case "${1:-}" in
    start)
        start_mongodb
        ;;
    stop)
        stop_mongodb
        ;;
    restart)
        restart_mongodb
        ;;
    remove)
        remove_container
        ;;
    dump|backup)
        dump_database "${2:-all}"
        ;;
    load|restore)
        load_dump "$2" "$3"
        ;;
    empty)
        empty_database "$2"
        ;;
    create)
        create_database "$2" "$3"
        ;;
    list|databases)
        list_databases
        ;;
    check|status-db)
        check_status
        ;;
    logs)
        show_logs "${2:-50}"
        ;;
    backups)
        list_backups
        ;;
    status)
        show_status
        ;;
    shell)
        enter_shell
        ;;
    stats)
        show_stats
        ;;
    *)
        echo "╔════════════════════════════════════════════════════════════╗"
        echo "║                MongoDB Docker Management                   ║"
        echo "╚════════════════════════════════════════════════════════════╝"
        echo ""
        echo "CONTAINER MANAGEMENT:"
        echo "  start              Start MongoDB container"
        echo "  stop               Stop MongoDB container"
        echo "  restart            Restart MongoDB container"
        echo "  remove             Remove container (keeps data)"
        echo ""
        echo "BACKUP & RESTORE:"
        echo "  dump [db]          Create database backup (default: all)"
        echo "  load <file> [db]   Restore from backup file"
        echo "  backups            List available backups"
        echo ""
        echo "DATABASE OPERATIONS:"
        echo "  create <db> [col]  Create new database with collection"
        echo "  empty <db>         Drop database (deletes all data!)"
        echo "  list               List all databases"
        echo "  check              Check database status"
        echo ""
        echo "MAINTENANCE:"
        echo "  logs [lines]       Show container logs (default: 50)"
        echo "  status             Show complete status"
        echo "  shell              Open MongoDB shell"
        echo "  stats              Show server statistics"
        echo ""
        echo "EXAMPLES:"
        echo "  $0 start"
        echo "  $0 create myapp users"
        echo "  $0 dump myapp"
        echo "  $0 load /c/Users/hoang/mongodb/backups/mongodb_backup_20260111.tar.gz"
        echo "  $0 shell"
        echo "  $0 logs 100"
        echo "  $0 status"
        echo ""
        echo "CONFIGURATION:"
        echo "  Base directory: ${MONGODB_BASE_DIR}"
        echo "  Create .env file with: MONGODB_ROOT_PASSWORD=your_password"
        echo ""
        exit 1
        ;;
esac
        echo ""
        echo "Backup & Restore:"
        echo "  dump [db]          - Create backup (all DBs or specific DB)"
        echo "  load <file> [db]   - Restore from backup file"
        echo "  transfer <file> <host> [path] - Transfer backup to remote server"
        echo "  list               - List available backups"
        echo ""
        echo "Database Operations:"
        echo "  shell [db]         - Open MongoDB shell (default: admin)"
        echo "  databases          - List all databases"
        echo "  collections <db>   - List collections in a database"
        echo "  stats [db]         - Show database statistics"
        echo "  drop <db>          - Drop a database (WARNING: deletes all data!)"
        echo ""
        echo "Debug & Maintenance:"
        echo "  logs [lines]       - Show MongoDB logs (default: 50 lines)"
        echo "  fix-permissions    - Fix directory permissions and ownership"
        echo "  status             - Show container and database status"
        echo ""
        echo "Examples:"
        echo "  $0 start"
        echo "  $0 dump                    # Backup all databases"
        echo "  $0 dump mydb               # Backup specific database"
        echo "  $0 load ./backups/mongodb_all_20251210.tar.gz"
        echo "  $0 shell mydb"
        echo "  $0 databases"
        echo "  $0 collections mydb"
        echo "  $0 drop testdb"
        echo "  $0 logs 100"
        exit 1
        ;;
esac