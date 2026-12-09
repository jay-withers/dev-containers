// The placeholder app answers 200 on every path, since it can't know the app's health path.
// Arguments are ignored, and in a Container Apps job it exits 0 at once.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
	"time"
)

const body = "Placeholder: this app's first release has not been deployed yet.\n"

func main() {
	if job := os.Getenv("CONTAINER_APP_JOB_NAME"); job != "" {
		log.Printf("placeholder: job %s has no release deployed yet; exiting", job)
		return
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	server := &http.Server{
		Addr: ":" + port,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Content-Type", "text/plain; charset=utf-8")
			fmt.Fprint(w, body)
		}),
		ReadHeaderTimeout: 5 * time.Second,
	}

	log.Printf("placeholder listening on :%s", port)
	log.Fatal(server.ListenAndServe())
}
