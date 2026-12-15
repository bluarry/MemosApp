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
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"
)

const gateway = "/app/moememos"

var userID = regexp.MustCompile("^[0-9]{1,32}$")

type savedConnection struct {
	Account json.RawMessage `json:"account"`
	Token   string          `json:"token"`
}

type connectionStore struct {
	directory string
	mu        sync.Mutex
}

func (s *connectionStore) serve(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	user := r.Header.Get("X-Trim-Userid")
	if !userID.MatchString(user) {
		http.Error(w, "Open the app through the fnOS desktop", http.StatusUnauthorized)
		return
	}
	// Cross-origin sites cannot send this header without a successful preflight.
	if r.Header.Get("X-Moe-Memos-Config") != "1" {
		http.Error(w, "Missing configuration request header", http.StatusForbidden)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	name := filepath.Join(s.directory, user+".json")
	connections := make(map[string]savedConnection)
	data, err := os.ReadFile(name)
	if err == nil {
		err = json.Unmarshal(data, &connections)
	}
	if (err != nil && !errors.Is(err, os.ErrNotExist)) || connections == nil {
		http.Error(w, "Could not read saved connections", http.StatusInternalServerError)
		return
	}
	if r.Method == http.MethodGet {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(connections)
		return
	}
	if r.Method != http.MethodPost {
		w.Header().Set("Allow", "GET, POST")
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var change struct {
		ID         string           `json:"id"`
		Connection *savedConnection `json:"connection"`
	}
	r.Body = http.MaxBytesReader(w, r.Body, 24<<10)
	if json.NewDecoder(r.Body).Decode(&change) != nil || change.ID == "" || len(change.ID) > 4096 {
		http.Error(w, "Invalid connection", http.StatusBadRequest)
		return
	}
	if change.Connection == nil {
		delete(connections, change.ID)
	} else {
		var account struct {
			ID string `json:"id"`
		}
		if json.Unmarshal(change.Connection.Account, &account) != nil || account.ID != change.ID ||
			change.Connection.Token == "" || len(change.Connection.Token) > 8192 {
			http.Error(w, "Invalid connection", http.StatusBadRequest)
			return
		}
		connections[change.ID] = *change.Connection
		if len(connections) > 32 {
			http.Error(w, "Too many saved connections", http.StatusBadRequest)
			return
		}
	}
	if err := s.write(name, connections); err != nil {
		http.Error(w, "Could not save connections", http.StatusInternalServerError)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *connectionStore) write(name string, connections map[string]savedConnection) error {
	temp, err := os.CreateTemp(s.directory, ".connections-*")
	if err != nil {
		return err
	}
	defer os.Remove(temp.Name())
	encodeErr := json.NewEncoder(temp).Encode(connections)
	closeErr := temp.Close()
	if err := errors.Join(encodeErr, closeErr); err != nil {
		return err
	}
	return os.Rename(temp.Name(), name)
}

func webHandler(files fs.FS, connections *connectionStore) http.Handler {
	static := http.FileServerFS(files)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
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
		if r.URL.Path == "/connections.json" {
			connections.serve(w, r)
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			w.Header().Set("Allow", "GET, HEAD")
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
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
	state := flag.String("state", "", "Persistent fnOS application state directory")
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
	if *assets == "" || *state == "" {
		log.Fatal("Missing -assets or -state")
	}
	connections := &connectionStore{directory: filepath.Join(*state, "connections")}
	if err := os.MkdirAll(connections.directory, 0700); err != nil {
		log.Fatal(err)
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
		Handler: webHandler(root.FS(), connections), ReadHeaderTimeout: 5 * time.Second,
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
