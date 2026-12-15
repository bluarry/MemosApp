package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func TestGatewayRoutes(t *testing.T) {
	handler := webHandler(fstest.MapFS{
		"index.html":    {Data: []byte("Moe Memos")},
		"sqflite_sw.js": {Data: []byte("worker")},
	}, &connectionStore{directory: t.TempDir()})
	for _, tc := range []struct {
		path string
		user string
		code int
		body string
	}{
		{"/app/moememos", "", 307, "/app/moememos/"},
		{"/app/moememos/", "", 200, "Moe Memos"},
		{"/app/moememos/sqflite_sw.js", "", 200, "worker"},
		{"/app/moememos/missing.js", "", 404, ""},
		{"/app/moememos/session.json", "", 401, ""},
		{"/session.json", "not-a-user", 401, ""},
		{"/session.json", "1001", 200, `"user":"1001"`},
	} {
		req := httptest.NewRequest(http.MethodGet, tc.path, nil)
		req.Header.Set("X-Trim-Userid", tc.user)
		out := httptest.NewRecorder()
		handler.ServeHTTP(out, req)
		if out.Code != tc.code || !strings.Contains(out.Body.String(), tc.body) {
			t.Errorf("%s (%s): got %d %s", tc.path, tc.user, out.Code, out.Body.String())
		}
	}
}

func TestConnectionsPersistByGatewayUser(t *testing.T) {
	dir := t.TempDir()
	newHandler := func() http.Handler {
		return webHandler(fstest.MapFS{}, &connectionStore{directory: dir})
	}
	check := func(handler http.Handler, method, user, header, body string, status int) string {
		t.Helper()
		req := httptest.NewRequest(method, gateway+"/connections.json", strings.NewReader(body))
		req.Header.Set("X-Trim-Userid", user)
		req.Header.Set("X-Moe-Memos-Config", header)
		out := httptest.NewRecorder()
		handler.ServeHTTP(out, req)
		if out.Code != status || out.Header().Get("Cache-Control") != "no-store" {
			t.Fatalf("%s %s: got %d %s", method, user, out.Code, out.Body.String())
		}
		return strings.TrimSpace(out.Body.String())
	}
	handler := newHandler()
	change := `{"id":"account-a","connection":{"account":{"id":"account-a"},"token":"test-token"}}`
	check(handler, http.MethodPost, "", "1", change, 401)
	check(handler, http.MethodPost, "1001", "", change, 403)
	check(handler, http.MethodPost, "1001", "1", change, 204)
	if got := check(newHandler(), http.MethodGet, "1001", "1", "", 200); !strings.Contains(got, "test-token") {
		t.Fatal("saved configuration did not survive restart")
	}
	if got := check(handler, http.MethodGet, "1002", "1", "", 200); got != "{}" {
		t.Fatal("another user can see the connection")
	}
	check(handler, http.MethodPost, "1001", "1", `{"id":"account-a"}`, 204)
	if got := check(handler, http.MethodGet, "1001", "1", "", 200); got != "{}" {
		t.Fatal("disconnected account is still saved")
	}
}
