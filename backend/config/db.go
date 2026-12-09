package config

import (
	"backend/models"
	"fmt"
	"log"
	"os"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

var DB *gorm.DB

// ConnectDB opens a Postgres connection using env vars injected by the
// Kubernetes Secret (placement-secrets) and ConfigMap (placement-config).
//
// ── Active database: AWS RDS ──────────────────────────────────────────────
// DB_HOST     → RDS endpoint  (from placement-secrets)
// DB_USER     → portaladmin   (from placement-config)
// DB_PASSWORD → RDS password  (from placement-secrets)
// DB_NAME     → placement     (from placement-config)
// DB_PORT     → 5432          (from placement-config)
// DB_SSLMODE  → require       (from placement-config)
//
// ── Fallback: Neon PostgreSQL (commented out) ─────────────────────────────
// To switch to Neon, stop the RDS instance and set these env vars:
//   DB_HOST     = ep-wispy-unit-bdvha26j-pooler.c-8.us-east-2.aws.neon.tech
//   DB_USER     = neondb_owner
//   DB_PASSWORD = <neon-password>
//   DB_NAME     = neondb
//   DB_PORT     = 5432
//   DB_SSLMODE  = require
//
// No code change is needed — just update placement-secrets and restart pods:
//   kubectl rollout restart deployment/api -n placement
//   kubectl rollout restart deployment/worker -n placement  (worker uses same vars)
func ConnectDB() {
	sslMode := os.Getenv("DB_SSLMODE")
	if sslMode == "" {
		sslMode = "disable"
	}

	dsn := fmt.Sprintf(
		"host=%s user=%s password=%s dbname=%s port=%s sslmode=%s TimeZone=Asia/Kolkata",
		os.Getenv("DB_HOST"),
		os.Getenv("DB_USER"),
		os.Getenv("DB_PASSWORD"),
		os.Getenv("DB_NAME"),
		os.Getenv("DB_PORT"),
		sslMode,
	)

	db, err := gorm.Open(postgres.Open(dsn), &gorm.Config{})
	if err != nil {
		log.Fatalf("database connection failed: %v", err)
	}

	err = db.AutoMigrate(
		&models.Student{},
		&models.Recruiter{},
		&models.Admin{},
		&models.Listing{},
		&models.Application{},
	)
	if err != nil {
		log.Fatalf("migration failed: %v", err)
	}

	DB = db
	log.Println("database connected and migrated successfully")
}
