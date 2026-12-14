package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"io/fs"
	"log"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"regexp"
	"strings"
	"syscall"
	"time"
)

const gateway = "/app/moememos"

var userID = regexp.MustCompile("^[0-9]{1,32}$")

func webHandler(files fs.FS) http.Handler {
	static := http.FileServerFS(files)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Cache-Control", "no-cache")
		if r.URL.Path == gateway {
			http.Redirect(w, r, gateway+"/", http.StatusTemporaryRedirect)
			return
		}
		if strings.HasPrefix(r.URL.Path, gateway+"/") {
			r.URL.Path = strings.TrimPrefix(r.URL.Path, gateway)
			r.URL.RawPath = ""
		}
		if r.URL.Path == "/healthz" {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if r.URL.Path == "/session.json" {
			if !userID.MatchString(r.Header.Get("X-Trim-Userid")) {
				http.Error(w, "Open the app through the fnOS desktop", http.StatusUnauthorized)
				return
			}
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]string{"user": r.Header.Get("X-Trim-Userid")})
			return
		}
		// Serve packaged files only. A real missing asset must return 404.
		path := strings.TrimPrefix(r.URL.Path, "/")
		if path != "" {
			entry, err := fs.Stat(files, path)
			if err != nil || entry.IsDir() {
				http.NotFound(w, r)
				return
			}
		}
		static.ServeHTTP(w, r)
	})
}

func main() {
	socket := flag.String("socket", "", "Unix socket used by the fnOS gateway")
	assets := flag.String("assets", "", "Compiled Flutter Web directory")
	health := flag.Bool("health", false, "Check the local gateway socket")
	flag.Parse()
	if *socket == "" {
		log.Fatal("Missing -socket")
	}
	if *health {
		client := http.Client{
			Timeout: time.Second,
			Transport: &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{}).DialContext(ctx, "unix", *socket)
			}},
		}
		response, err := client.Get("http://unix/healthz")
		if err != nil {
			log.Fatal(err)
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusNoContent {
			log.Fatal("Unexpected health status: ", response.Status)
		}
		return
	}
	if *assets == "" {
		log.Fatal("Missing -assets")
	}
	root, err := os.OpenRoot(*assets)
	if err != nil {
		log.Fatal(err)
	}
	defer root.Close()
	if _, err := root.Stat("index.html"); err != nil {
		log.Fatal(err)
	}
	_ = mime.AddExtensionType(".wasm", "application/wasm")
	listener, err := net.Listen("unix", *socket)
	if err != nil {
		log.Fatal(err)
	}
	defer listener.Close()
	if err := os.Chmod(*socket, 0660); err != nil {
		log.Fatal(err)
	}
	server := &http.Server{
		Handler: webHandler(root.FS()), ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout: time.Minute,
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer cancel()
	go func() {
		<-ctx.Done()
		shutdown, stop := context.WithTimeout(context.Background(), 4*time.Second)
		defer stop()
		_ = server.Shutdown(shutdown)
	}()
	if err := server.Serve(listener); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
