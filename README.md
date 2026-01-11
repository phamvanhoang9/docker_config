# Docker Database Management Scripts

This directory contains comprehensive management scripts for running MongoDB and Neo4j databases in Docker containers on Windows.

## Table of Contents
- [Prerequisites](#prerequisites)
- [Configuration](#configuration)
- [MongoDB Management](#mongodb-management)
- [Neo4j Management](#neo4j-management)
- [Troubleshooting](#troubleshooting)

---

## Prerequisites

1. **Docker Desktop** installed and running on Windows
2. **Git Bash** (comes with Git for Windows)
3. At least **4GB** of free disk space for each database
4. Ports available:
   - MongoDB: `27017`
   - Neo4j: `7245` (HTTP), `7269` (Bolt)

## Configuration

### 1. Environment Variables

The `.env` file contains passwords for both databases:

```bash
NEO4J_PASSWORD=your_neo4j_password
MONGODB_ROOT_PASSWORD=your_mongodb_password
```

**Important:** Never commit `.env` to version control!

### 2. Make Scripts Executable

Open Git Bash in this directory and run:

```bash
chmod +x mongodb_manage.sh
chmod +x neo4j_manage.sh
```

---

## MongoDB Management

### Quick Start

```bash
# Start MongoDB
./mongodb_manage.sh start

# Check status
./mongodb_manage.sh status
```

### Connection Details

- **Host:** `localhost:27017`
- **Username:** `admin`
- **Password:** (from `.env` file)
- **Connection URI:** `mongodb://admin:<password>@localhost:27017`

### Available Commands

#### Container Management
```bash
./mongodb_manage.sh start          # Start MongoDB container
./mongodb_manage.sh stop           # Stop MongoDB container
./mongodb_manage.sh restart        # Restart MongoDB container
./mongodb_manage.sh remove         # Remove container (keeps data)
```

#### Backup & Restore
```bash
# Backup all databases
./mongodb_manage.sh dump

# Backup specific database
./mongodb_manage.sh dump myapp

# Restore from backup
./mongodb_manage.sh load /c/Users/hoang/mongodb/backups/mongodb_backup_20260111.tar.gz

# Restore specific database
./mongodb_manage.sh load /c/Users/hoang/mongodb/backups/mongodb_backup_20260111.tar.gz mydb

# List all backups
./mongodb_manage.sh backups
```

#### Database Operations
```bash
# List all databases
./mongodb_manage.sh list

# Create new database with collection
./mongodb_manage.sh create myapp users

# Drop database (requires confirmation)
./mongodb_manage.sh empty myapp

# Check database status
./mongodb_manage.sh check
```

#### Maintenance
```bash
# View logs (last 50 lines)
./mongodb_manage.sh logs

# View last 100 lines
./mongodb_manage.sh logs 100

# Open MongoDB shell
./mongodb_manage.sh shell

# Show server statistics
./mongodb_manage.sh stats

# Show complete status
./mongodb_manage.sh status
```

### Data Storage

MongoDB data is stored in:
```
C:\Users\hoang\mongodb\
├── data/           # Database files
├── logs/           # Log files
├── config/         # Configuration files
└── backups/        # Backup archives
```

---

## Neo4j Management

### Quick Start

```bash
# Start Neo4j
./neo4j_manage.sh start

# Check status
./neo4j_manage.sh status
```

### Connection Details

- **Web Interface:** `http://localhost:7245`
- **Bolt Connection:** `bolt://localhost:7269`
- **Username:** `neo4j`
- **Password:** (from `.env` file)

### Available Commands

#### Container Management
```bash
./neo4j_manage.sh start            # Start Neo4j container
./neo4j_manage.sh stop             # Stop Neo4j container
./neo4j_manage.sh restart          # Restart Neo4j container
./neo4j_manage.sh remove           # Remove container (keeps data)
```

#### Backup & Restore
```bash
# Create database dump
./neo4j_manage.sh dump

# Restore from dump
./neo4j_manage.sh load /c/Users/hoang/neo4j/backups/neo4j_20260111.dump

# List all backups
./neo4j_manage.sh list
```

#### Database Operations
```bash
# Empty database (requires confirmation)
./neo4j_manage.sh empty

# Check database status
./neo4j_manage.sh check
```

#### Maintenance
```bash
# View logs (last 50 lines)
./neo4j_manage.sh logs

# View last 100 lines
./neo4j_manage.sh logs 100

# Show complete status
./neo4j_manage.sh status

# Reset authentication
./neo4j_manage.sh reset-auth
```

### Data Storage

Neo4j data is stored in:
```
C:\Users\hoang\neo4j\
├── data/           # Database files
├── logs/           # Log files
├── import/         # Import directory
├── plugins/        # Plugin files (APOC included)
├── conf/           # Configuration files
└── backups/        # Backup dumps
```

---

## Common Workflows

### Daily Development

```bash
# Morning: Start both databases
./mongodb_manage.sh start
./neo4j_manage.sh start

# Check everything is running
./mongodb_manage.sh status
./neo4j_manage.sh status

# Evening: Stop databases
./mongodb_manage.sh stop
./neo4j_manage.sh stop
```

### Before Major Changes

```bash
# Backup MongoDB
./mongodb_manage.sh dump

# Backup Neo4j
./neo4j_manage.sh dump

# List backups to verify
./mongodb_manage.sh backups
./neo4j_manage.sh list
```

### After Data Corruption

```bash
# For MongoDB
./mongodb_manage.sh stop
./mongodb_manage.sh load /path/to/backup.tar.gz
./mongodb_manage.sh start

# For Neo4j
./neo4j_manage.sh stop
./neo4j_manage.sh load /path/to/backup.dump
./neo4j_manage.sh start
```

---

## Troubleshooting

### Container Won't Start

1. Check if Docker Desktop is running
2. Check if ports are already in use:
   ```bash
   netstat -ano | findstr :27017    # MongoDB
   netstat -ano | findstr :7245     # Neo4j HTTP
   netstat -ano | findstr :7269     # Neo4j Bolt
   ```
3. View container logs:
   ```bash
   ./mongodb_manage.sh logs 100
   ./neo4j_manage.sh logs 100
   ```

### Permission Errors

On Windows with Git Bash, permission issues are rare. If you encounter them:

1. Ensure Docker Desktop has proper permissions
2. Run Git Bash as Administrator
3. Check that directories are not read-only

### Out of Disk Space

Check disk usage:
```bash
./mongodb_manage.sh status
./neo4j_manage.sh status
```

Clean up old backups:
```bash
# List backups
./mongodb_manage.sh backups
./neo4j_manage.sh list

# Manually delete old backups
rm /c/Users/hoang/mongodb/backups/mongodb_backup_old.tar.gz
rm /c/Users/hoang/neo4j/backups/neo4j_old.dump
```

### Can't Connect to Database

**MongoDB:**
```bash
# Test connection
docker exec mongodb-local mongosh --eval "db.adminCommand('ping')"

# Check if container is running
docker ps | grep mongodb-local
```

**Neo4j:**
```bash
# Test connection
curl http://localhost:7245

# Check if container is running
docker ps | grep neoxiv-agent-rag
```

### Forgot Password

**MongoDB:**
The password is in the `.env` file as `MONGODB_ROOT_PASSWORD`

**Neo4j:**
The password is in the `.env` file as `NEO4J_PASSWORD`. If you need to reset:
```bash
./neo4j_manage.sh reset-auth
./neo4j_manage.sh start
```

---

## Best Practices

### Security
- ✅ Keep `.env` file secure and never commit it
- ✅ Use strong passwords
- ✅ Don't expose databases to the internet
- ✅ Regular backups (at least daily)

### Performance
- ✅ Allocate sufficient memory (2GB+ per database)
- ✅ Use SSD storage for better performance
- ✅ Monitor disk space regularly
- ✅ Archive old backups to free space

### Maintenance
- ✅ Regular backups before major operations
- ✅ Monitor logs for errors
- ✅ Keep Docker Desktop updated
- ✅ Test restore procedures periodically

---

## Quick Reference

### MongoDB Commands
| Command | Description |
|---------|-------------|
| `start` | Start container |
| `stop` | Stop container |
| `dump` | Create backup |
| `load` | Restore backup |
| `shell` | Open MongoDB shell |
| `list` | List databases |
| `status` | Show full status |

### Neo4j Commands
| Command | Description |
|---------|-------------|
| `start` | Start container |
| `stop` | Stop container |
| `dump` | Create backup |
| `load` | Restore backup |
| `check` | Check database status |
| `logs` | View logs |
| `status` | Show full status |

---

## Support

For issues or questions:
1. Check the logs: `./mongodb_manage.sh logs` or `./neo4j_manage.sh logs`
2. Check Docker Desktop is running
3. Verify `.env` file exists and contains passwords
4. Ensure ports are not in use by other applications

## Version Information

- **MongoDB Version:** 7.0
- **Neo4j Version:** 2025.09.0 Enterprise (with APOC plugin)
- **Script Version:** 1.0
- **Last Updated:** January 2026
