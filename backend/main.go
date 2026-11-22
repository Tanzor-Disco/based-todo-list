package main

import (
	"log"
	"os"

	"github.com/Tanzor-Disco/based-todo-list/backend/server"
	"github.com/joho/godotenv"
)

func main() {
	err := godotenv.Load()
	if err != nil && !os.IsNotExist(err) {
		log.Fatalf("godotenv.Load: %v", err)
	}
	URI := os.Getenv("URI")
	if URI == "" {
		log.Fatal("URI must contain the PostgreSQL connection string")
	}
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	instanceID := os.Getenv("INSTANCE_ID")
	if instanceID == "" {
		instanceID = "backend-1"
	}

	if err := server.Run(URI, addr, instanceID); err != nil {
		log.Fatal(err)
	}
}
