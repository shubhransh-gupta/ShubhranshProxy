package ui

import (
	_ "embed"
	"encoding/json"
	"net/http"
	"strconv"

	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/cert"
	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/proxy"
	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/sysproxy"
)

//go:embed index.html
var indexHTML []byte

type Server struct {
	engine    *proxy.Engine
	certs     *cert.Manager
	proxyAddr string
}

func NewServer(engine *proxy.Engine, certs *cert.Manager, proxyAddr string) *Server {
	return &Server{engine: engine, certs: certs, proxyAddr: proxyAddr}
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write(indexHTML)
	})
	mux.HandleFunc("/api/status", func(w http.ResponseWriter, r *http.Request) {
		running, addr, decryptAll, hosts := s.engine.Status()
		writeJSON(w, map[string]any{
			"running":      running,
			"addr":         addr,
			"decryptAll":   decryptAll,
			"decryptHosts": hosts,
		})
	})
	mux.HandleFunc("/api/sessions", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, s.engine.Sessions())
	})
	mux.HandleFunc("/api/start", func(w http.ResponseWriter, r *http.Request) {
		if err := s.engine.Start(s.proxyAddr); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		_ = sysproxy.Enable("127.0.0.1:8888")
		writeJSON(w, map[string]any{"ok": true})
	})
	mux.HandleFunc("/api/stop", func(w http.ResponseWriter, r *http.Request) {
		_ = sysproxy.Disable()
		_ = s.engine.Stop()
		writeJSON(w, map[string]any{"ok": true})
	})
	mux.HandleFunc("/api/clear", func(w http.ResponseWriter, r *http.Request) {
		s.engine.ClearSessions()
		writeJSON(w, map[string]any{"ok": true})
	})
	mux.HandleFunc("/api/decrypt", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Host string `json:"host"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err == nil && body.Host != "" {
			s.engine.AddDecryptHost(body.Host)
		}
		writeJSON(w, map[string]any{"ok": true})
	})
	mux.HandleFunc("/api/trust-ca", func(w http.ResponseWriter, r *http.Request) {
		msg, err := s.certs.InstallWindowsRootCA()
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		writeJSON(w, map[string]any{"ok": true, "message": msg})
	})
	mux.HandleFunc("/api/export/har", func(w http.ResponseWriter, r *http.Request) {
		data, err := proxy.ExportHAR(s.engine.Sessions())
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Content-Disposition", `attachment; filename="shubhransh-proxy.har"`)
		_, _ = w.Write(data)
	})
	mux.HandleFunc("/api/export/curl", func(w http.ResponseWriter, r *http.Request) {
		id, _ := strconv.ParseInt(r.URL.Query().Get("id"), 10, 64)
		for _, sess := range s.engine.Sessions() {
			if sess.ID == id {
				_, _ = w.Write([]byte(proxy.ExportCURL(sess)))
				return
			}
		}
		http.NotFound(w, r)
	})
	return mux
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}
