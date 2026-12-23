package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"strconv"

	"github.com/jackc/pgx/v5/pgxpool"
)

func main() {
	poolConfig, err := pgxpool.ParseConfig(requireEnv("DATABASE_URL"))
	if err != nil {
		log.Fatal(err)
	}
	poolSize, err := strconv.ParseInt(envOr("POOL_SIZE", "16"), 10, 32)
	if err != nil {
		log.Fatal(err)
	}
	poolConfig.MaxConns = int32(poolSize)
	db, err := pgxpool.NewWithConfig(context.Background(), poolConfig)
	if err != nil {
		log.Fatal(err)
	}
	a := &app{db: db, secret: requireEnv("AUTH_SECRET")}
	log.Fatal(http.ListenAndServe(":"+envOr("PORT", "8080"), a.routes()))
}

func requireEnv(name string) string {
	value := os.Getenv(name)
	if value == "" {
		log.Fatalf("%s is not set", name)
	}
	return value
}

func envOr(name, fallback string) string {
	if value := os.Getenv(name); value != "" {
		return value
	}
	return fallback
}
