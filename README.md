# iamhere Backend

PostgreSQL database and PostgREST API for the iamhere desk check-in/check-out system.

## Overview

The backend consists of:
- **PostgreSQL 17**: Database with schema, stored procedures, views, and RLS policies
- **PostgREST**: RESTful API layer that exposes the database via HTTP

## Requirements

- Docker and Docker Compose

## Quick Start

```bash
# Start the backend (PostgreSQL + PostgREST)
docker-compose up -d

# View logs
docker-compose logs -f

# Stop the backend
docker-compose down

# Reset database (destroys all data)
docker-compose down -v && docker-compose up -d
```

## Architecture

The backend is a self-contained Docker Compose stack with:
- **PostgreSQL 17**: Database on port 5433 (host) / 5432 (container)
- **PostgREST**: RESTful API on port 3001

All services run in their own containers with persistent data storage via Docker volumes.

## API Endpoints

The API is available at `http://localhost:3001`

### Authentication
- `POST /rpc/register_user` - Register a new user
- `POST /rpc/login_user` - Login and get JWT token

### Check-in/Check-out
- `POST /rpc/check_in_user` - Check in to a desk
- `POST /rpc/check_out_user` - Check out from current desk
- `POST /rpc/get_user_status` - Get current check-in status

### Data Access
- `GET /desks` - List all desks
- `GET /users` - List all users (admin only)
- `GET /zones` - List all zones
- `GET /v_active_check_ins` - View active check-ins
- `GET /v_check_in_history` - View check-in history
- `GET /audit_logs` - View audit logs (admin only)

## Database Schema

### Tables
- `users` - User accounts with roles (user/admin)
- `desks` - Physical desk locations
- `zones` - Logical groupings of desks
- `check_ins` - Check-in/check-out records
- `audit_logs` - System audit trail

### Views
- `v_active_check_ins` - Currently active check-ins with user/desk details
- `v_check_in_history` - Historical check-ins with user/desk details

## Test Credentials

| Username | Password | Role |
|----------|----------|------|
| admin | your-password | admin |

## Configuration

Environment variables in `docker-compose.yml`:

| Variable | Description |
|----------|-------------|
| `POSTGRES_DB` | Database name (iamhere) |
| `POSTGRES_USER` | Database user (iamhere_api) |
| `POSTGRES_PASSWORD` | Database password (${POSTGRES_PASSWORD}) |
| `PGRST_JWT_SECRET` | JWT signing secret (min 32 chars) |
| `PGRST_DB_SCHEMA` | Schema to expose (public) |
| `PGRST_DB_ANON_ROLE` | Anonymous role (iamhere_api) |

To override the JWT secret, set the `JWT_SECRET` environment variable before running `docker-compose up`.

## License

MIT
