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
	})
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
