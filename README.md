# iamhere-backend

PostgreSQL database and PostgREST API for the iamhere desk check-in system.

The iOS/iPadOS/macOS client and the Deno/Fresh web app both talk to this API. This back end is a separate project; it is not embedded in the apps.

## Clients

- [iamhere-swiftapp](https://github.com/vernonstinebaker/iamhere-swiftapp) — SwiftUI client
- [iamhere-frontend](https://github.com/vernonstinebaker/iamhere-frontend) — Deno/Fresh web app

GitHub links are placeholders until those repositories are published.

## Requirements

- Docker and Docker Compose

## Quick start

```bash
cp .env.example .env
# Edit .env and set POSTGRES_PASSWORD and a long random JWT_SECRET.

docker compose up -d
```

The API listens on port 3001 by default. Postgres is published on host port 5433.

Copy `database/seed.example.sql` if you want local sample desks, and create users through `register_user` — do not commit credentials.

## Architecture

A self-contained Docker Compose stack:

- PostgreSQL 17 — schema, stored procedures, views, and row-level security
- PostgREST — REST API over that database

Data is stored in a Docker volume.

## Configuration

Runtime secrets come from a gitignored `.env` file. See `.env.example` for the required variable names. Do not put passwords or JWT secrets in `docker-compose.yml`, `postgrest/config`, or this README.

## API

Authentication and check-in are exposed as PostgREST RPC functions, including `register_user`, `login_user`, `check_in_user`, `check_out_user`, and `get_user_status`. Tables and views such as `desks`, `zones`, `v_active_check_ins`, and `v_check_in_history` are available according to the role in the JWT.

## License and support

This project is licensed under the MIT License (see LICENSE). The software is provided "as is", without warranty of any kind, including merchantability or fitness for a particular purpose. There is no guarantee of ongoing development, maintenance, or support.
