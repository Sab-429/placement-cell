"""
Single place for all environment variable reads.
Every other file imports from here instead of calling os.getenv directly.

── Active database: AWS RDS ─────────────────────────────────────────────────
DB_HOST, DB_USER, DB_PASSWORD, DB_NAME, DB_PORT, DB_SSLMODE come from the
Kubernetes Secret (placement-secrets) and ConfigMap (placement-config).

── Fallback: Neon PostgreSQL (commented out) ────────────────────────────────
To switch to Neon when RDS is stopped, update placement-secrets with:
  DB_HOST     = ep-wispy-unit-bdvha26j-pooler.c-8.us-east-2.aws.neon.tech
  DB_USER     = neondb_owner
  DB_PASSWORD = <neon-password>
  DB_NAME     = neondb
  DB_PORT     = 5432
  DB_SSLMODE  = require
Then restart the pods — no code change needed:
  kubectl rollout restart deployment/api deployment/worker -n placement
─────────────────────────────────────────────────────────────────────────────
"""

import os
from dotenv import load_dotenv

# In production (APP_ENV=production) env vars come from Kubernetes secrets/configmap.
# In local dev, fall back to .env.global one directory up.
if os.getenv("APP_ENV") != "production":
    load_dotenv(
        dotenv_path=os.path.join(os.path.dirname(__file__), "..", ".env.global"),
        override=False,
    )

# ── Database ──────────────────────────────────────────────────────────────────
# Active: AWS RDS PostgreSQL
# To switch to Neon: update the env vars in placement-secrets (see header above).
DB_CONFIG = {
    "host":     os.getenv("DB_HOST"),
    "port":     int(os.getenv("DB_PORT", "5432")),
    "user":     os.getenv("DB_USER"),
    "password": os.getenv("DB_PASSWORD"),
    "dbname":   os.getenv("DB_NAME"),
    "sslmode":  os.getenv("DB_SSLMODE", "require"),
}

# ── Neon DB config (commented out — swap in by updating placement-secrets) ───
# NEON_DB_CONFIG = {
#     "host":     "ep-wispy-unit-bdvha26j-pooler.c-8.us-east-2.aws.neon.tech",
#     "port":     5432,
#     "user":     os.getenv("DB_USER"),       # set DB_USER=neondb_owner in secret
#     "password": os.getenv("DB_PASSWORD"),   # set DB_PASSWORD=<neon-pw> in secret
#     "dbname":   os.getenv("DB_NAME"),       # set DB_NAME=neondb in secret
#     "sslmode":  "require",
# }

# ── Redis (AWS ElastiCache) ───────────────────────────────────────────────────
REDIS_URL = os.getenv("REDIS_URL") or "redis://localhost:6379/0"
QUEUE_KEY = "tasks:worker"

# ── Storage ───────────────────────────────────────────────────────────────────
STORAGE_PATH = os.getenv("STORAGE_PATH", "/app/storage")

# ── Resend (email) ────────────────────────────────────────────────────────────
# RESEND_API_KEY comes from placement-secrets — never hard-coded here.
RESEND_API_KEY = os.getenv("RESEND_API_KEY")
EMAIL_FROM     = os.getenv("EMAIL_FROM", "Auth <auth@sabyasachisaha.portal.in>")
APP_URL        = os.getenv("APP_URL", "https://sabyasachisaha.portal.in")
