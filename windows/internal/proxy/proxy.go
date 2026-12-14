package proxy

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/cert"
)

const (
	maxSessions = 500
	maxBodySize = 2 * 1024 * 1024 // 2 MB cap per body
)

type Session struct {
	ID              int64             `json:"id"`
	Method          string            `json:"method"`
	URL             string            `json:"url"`
	Host            string            `json:"host"`
	Path            string            `json:"path"`
	IsHTTPS         bool              `json:"isHttps"`
	IsCONNECT       bool              `json:"isConnect"`
	SSLDecrypted    bool              `json:"sslDecrypted"`
	Status          int               `json:"status"`
	DurationMs      int64             `json:"durationMs"`
	Timestamp       string            `json:"timestamp"`
	RequestHeaders  map[string]string `json:"requestHeaders"`
	RequestBody     string            `json:"requestBody"`
	ResponseHeaders map[string]string `json:"responseHeaders"`
	ResponseBody    string            `json:"responseBody"`
	ResponseSize    int               `json:"responseSize"`
	Error           string            `json:"error,omitempty"`
}

type MapLocalRule struct {
	ID          string `json:"id"`
	URLContains string `json:"urlContains"`
	Status      int    `json:"status"`
	ContentType string `json:"contentType"`
	Body        string `json:"body"`
	Enabled     bool   `json:"enabled"`
}

type Engine struct {
	certs        *cert.Manager
	mu           sync.RWMutex
	listener     net.Listener
	running      bool
	listenAddr   string
	sessions     []Session
	nextID       atomic.Int64
	decryptHosts map[string]bool
	decryptAll   bool
	mapLocal     []MapLocalRule
	transport    *http.Transport
	upstreamTLS  *tls.Config
}

func NewEngine(certs *cert.Manager) *Engine {
	return &Engine{
		certs:        certs,
		decryptHosts: make(map[string]bool),
		transport: &http.Transport{
			Proxy:                 nil,
			DisableCompression:    false,
			TLSHandshakeTimeout:   15 * time.Second,
			ResponseHeaderTimeout: 30 * time.Second,
			MaxIdleConns:          64,
			IdleConnTimeout:       60 * time.Second,
		},
	}
}

// SetUpstreamTLSConfig allows tests to supply a custom root CA for local HTTPS servers.
func (e *Engine) SetUpstreamTLSConfig(cfg *tls.Config) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.upstreamTLS = cfg
	e.transport.TLSClientConfig = cfg
}

func (e *Engine) Start(addr string) error {
	e.mu.Lock()
	if e.running {
		e.mu.Unlock()
		return nil
	}
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		e.mu.Unlock()
		return err
	}
	e.listener = ln
	e.listenAddr = ln.Addr().String()
	e.running = true
	e.mu.Unlock()

	srv := &http.Server{
		Handler:           e,
		ReadHeaderTimeout: 30 * time.Second,
	}
	go func() {
		_ = srv.Serve(ln)
	}()
	return nil
}

func (e *Engine) Stop() error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.running {
		return nil
	}
	e.running = false
	if e.listener != nil {
		err := e.listener.Close()
		e.listener = nil
		return err
	}
	return nil
}

func (e *Engine) Status() (running bool, addr string, decryptAll bool, decryptHosts []string) {
	e.mu.RLock()
	defer e.mu.RUnlock()
	hosts := make([]string, 0, len(e.decryptHosts))
	for h := range e.decryptHosts {
		hosts = append(hosts, h)
	}
	return e.running, e.listenAddr, e.decryptAll, hosts
}

func (e *Engine) AddDecryptHost(host string) {
	host = normalizeHost(host)
	if host == "" {
		return
	}
	e.mu.Lock()
	e.decryptHosts[host] = true
	e.mu.Unlock()
}

func (e *Engine) RemoveDecryptHost(host string) {
	host = normalizeHost(host)
	e.mu.Lock()
	delete(e.decryptHosts, host)
	e.mu.Unlock()
}

func (e *Engine) SetDecryptAll(v bool) {
	e.mu.Lock()
	e.decryptAll = v
	e.mu.Unlock()
}

func (e *Engine) IsDecryptEnabled(host string) bool {
	host = normalizeHost(host)
	e.mu.RLock()
	defer e.mu.RUnlock()
	if e.decryptAll || e.decryptHosts[host] {
		return true
	}
	for pattern := range e.decryptHosts {
		if strings.HasPrefix(pattern, "*.") && strings.HasSuffix(host, pattern[1:]) {
			return true
		}
	}
	return false
}

func (e *Engine) SetMapLocalRules(rules []MapLocalRule) {
	e.mu.Lock()
	e.mapLocal = append([]MapLocalRule(nil), rules...)
	e.mu.Unlock()
}

func (e *Engine) MapLocalRules() []MapLocalRule {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return append([]MapLocalRule(nil), e.mapLocal...)
}

func (e *Engine) Sessions() []Session {
	e.mu.RLock()
	defer e.mu.RUnlock()
	out := make([]Session, len(e.sessions))
	copy(out, e.sessions)
	return out
}

func (e *Engine) ClearSessions() {
	e.mu.Lock()
	e.sessions = nil
	e.mu.Unlock()
}

func (e *Engine) record(sess Session) {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.sessions = append(e.sessions, sess)
	if len(e.sessions) > maxSessions {
		e.sessions = append([]Session(nil), e.sessions[len(e.sessions)-maxSessions:]...)
	}
}

func (e *Engine) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodConnect {
		e.handleConnect(w, r)
		return
	}
	e.handleHTTP(w, r, false)
}

func (e *Engine) handleHTTP(w http.ResponseWriter, r *http.Request, isHTTPS bool) {
	start := time.Now()
	targetURL := r.URL.String()
	if isHTTPS && !strings.HasPrefix(targetURL, "http") {
		targetURL = "https://" + r.Host + r.URL.RequestURI()
	} else if !isHTTPS && !strings.HasPrefix(targetURL, "http") {
		targetURL = "http://" + r.Host + r.URL.RequestURI()
	}

	reqBodyBytes, _ := io.ReadAll(io.LimitReader(r.Body, maxBodySize))
	_ = r.Body.Close()

	reqHeaders := flattenHeaders(r.Header)
	host := normalizeHost(r.Host)
	path := r.URL.RequestURI()

	// Check Map Local rules
	if rule, ok := e.matchMapLocal(targetURL); ok {
		status := rule.Status
		if status == 0 {
			status = http.StatusOK
		}
		ct := rule.ContentType
		if ct == "" {
			ct = "application/json"
		}
		w.Header().Set("Content-Type", ct)
		w.Header().Set("X-ShubhranshProxy-MapLocal", "true")
		w.WriteHeader(status)
		_, _ = w.Write([]byte(rule.Body))

		e.record(Session{
			ID:              e.nextID.Add(1),
			Method:          r.Method,
			URL:             targetURL,
			Host:            host,
			Path:            path,
			IsHTTPS:         isHTTPS,
			SSLDecrypted:    isHTTPS,
			Status:          status,
			DurationMs:      time.Since(start).Milliseconds(),
			Timestamp:       start.Format("15:04:05.000"),
			RequestHeaders:  reqHeaders,
			RequestBody:     string(reqBodyBytes),
			ResponseHeaders: map[string]string{"Content-Type": ct, "X-ShubhranshProxy-MapLocal": "true"},
			ResponseBody:    rule.Body,
			ResponseSize:    len(rule.Body),
		})
		return
	}

	outReq, err := http.NewRequestWithContext(r.Context(), r.Method, targetURL, bytes.NewReader(reqBodyBytes))
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	copyHeaders(outReq.Header, r.Header)
	outReq.Header.Del("Proxy-Connection")
	outReq.Header.Del("Proxy-Authenticate")
	outReq.Header.Del("Proxy-Authorization")

	resp, err := e.transport.RoundTrip(outReq)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		e.record(Session{
			ID:             e.nextID.Add(1),
			Method:         r.Method,
			URL:            targetURL,
			Host:           host,
			Path:           path,
			IsHTTPS:        isHTTPS,
			SSLDecrypted:   isHTTPS,
			Status:         http.StatusBadGateway,
			DurationMs:     time.Since(start).Milliseconds(),
			Timestamp:      start.Format("15:04:05.000"),
			RequestHeaders: reqHeaders,
			RequestBody:    string(reqBodyBytes),
			Error:          err.Error(),
		})
		return
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, maxBodySize))
	copyHeaders(w.Header(), resp.Header)
	w.WriteHeader(resp.StatusCode)
	_, _ = w.Write(respBytes)

	displayBody := decodeBodyForDisplay(respBytes, resp.Header.Get("Content-Encoding"))
	e.record(Session{
		ID:              e.nextID.Add(1),
		Method:          r.Method,
		URL:             targetURL,
		Host:            host,
		Path:            path,
		IsHTTPS:         isHTTPS,
		SSLDecrypted:    isHTTPS,
		Status:          resp.StatusCode,
		DurationMs:      time.Since(start).Milliseconds(),
		Timestamp:       start.Format("15:04:05.000"),
		RequestHeaders:  reqHeaders,
		RequestBody:     string(reqBodyBytes),
		ResponseHeaders: flattenHeaders(resp.Header),
		ResponseBody:    displayBody,
		ResponseSize:    len(respBytes),
	})
}

func (e *Engine) handleConnect(w http.ResponseWriter, r *http.Request) {
	start := time.Now()
	hj, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "hijacking not supported", http.StatusInternalServerError)
		return
	}
	clientConn, _, err := hj.Hijack()
	if err != nil {
		return
	}

	target := r.Host
	if !strings.Contains(target, ":") {
		target += ":443"
	}
	host := normalizeHost(target)

	if !e.IsDecryptEnabled(host) {
		upstreamConn, err := net.DialTimeout("tcp", target, 15*time.Second)
		if err != nil {
			_, _ = clientConn.Write([]byte("HTTP/1.1 502 Bad Gateway\r\n\r\n"))
			_ = clientConn.Close()
			return
		}
		_, _ = clientConn.Write([]byte("HTTP/1.1 200 Connection Established\r\n\r\n"))
		e.record(Session{
			ID:           e.nextID.Add(1),
			Method:       http.MethodConnect,
			URL:          "https://" + host,
			Host:         host,
			Path:         "/",
			IsHTTPS:      true,
			IsCONNECT:    true,
			SSLDecrypted: false,
			Status:       200,
			DurationMs:   time.Since(start).Milliseconds(),
			Timestamp:    start.Format("15:04:05.000"),
		})
		go relay(upstreamConn, clientConn)
		go relay(clientConn, upstreamConn)
		return
	}

	leafCert, err := e.certs.CertificateForHost(host)
	if err != nil {
		_, _ = clientConn.Write([]byte("HTTP/1.1 502 Bad Gateway\r\n\r\n"))
		_ = clientConn.Close()
		return
	}
	_, _ = clientConn.Write([]byte("HTTP/1.1 200 Connection Established\r\n\r\n"))

	tlsConn := tls.Server(clientConn, &tls.Config{
		Certificates: []tls.Certificate{*leafCert},
		NextProtos:   []string{"http/1.1"},
	})
	if err := tlsConn.Handshake(); err != nil {
		_ = tlsConn.Close()
		return
	}

	go func() {
		defer tlsConn.Close()
		reader := bufio.NewReader(tlsConn)
		for {
			req, err := http.ReadRequest(reader)
			if err != nil {
				return
			}
			if req.Host == "" {
				req.Host = target
			}
			rw := newBufferedResponseWriter(tlsConn)
			e.handleHTTP(rw, req, true)
			if err := rw.Flush(); err != nil {
				return
			}
		}
	}()
}

func (e *Engine) matchMapLocal(url string) (MapLocalRule, bool) {
	e.mu.RLock()
	defer e.mu.RUnlock()
	for _, r := range e.mapLocal {
		if r.Enabled && r.URLContains != "" && strings.Contains(url, r.URLContains) {
			return r, true
		}
	}
	return MapLocalRule{}, false
}

func relay(dst io.WriteCloser, src io.ReadCloser) {
	defer dst.Close()
	defer src.Close()
	_, _ = io.Copy(dst, src)
}

func normalizeHost(h string) string {
	if host, _, err := net.SplitHostPort(h); err == nil {
		return strings.ToLower(host)
	}
	return strings.ToLower(h)
}

func flattenHeaders(h http.Header) map[string]string {
	out := make(map[string]string, len(h))
	for k, v := range h {
		out[k] = strings.Join(v, ", ")
	}
	return out
}

func copyHeaders(dst, src http.Header) {
	for k, vals := range src {
		for _, v := range vals {
			dst.Add(k, v)
		}
	}
}

func decodeBodyForDisplay(raw []byte, encoding string) string {
	if strings.Contains(strings.ToLower(encoding), "gzip") {
		if gr, err := gzip.NewReader(bytes.NewReader(raw)); err == nil {
			defer gr.Close()
			if unz, err := io.ReadAll(io.LimitReader(gr, maxBodySize)); err == nil {
				return string(unz)
			}
		}
	}
	return string(raw)
}

func ExportCURL(s Session) string {
	var b strings.Builder
	b.WriteString(fmt.Sprintf("curl -X %s '%s'", s.Method, strings.ReplaceAll(s.URL, "'", "'\\''")))
	for k, v := range s.RequestHeaders {
		if strings.EqualFold(k, "Host") || strings.EqualFold(k, "Content-Length") {
			continue
		}
		b.WriteString(fmt.Sprintf(" \\\n  -H '%s: %s'", k, strings.ReplaceAll(v, "'", "'\\''")))
	}
	if s.RequestBody != "" {
		b.WriteString(fmt.Sprintf(" \\\n  --data-raw '%s'", strings.ReplaceAll(s.RequestBody, "'", "'\\''")))
	}
	return b.String()
}

func ExportHAR(sessions []Session) ([]byte, error) {
	entries := make([]map[string]any, 0, len(sessions))
	for _, s := range sessions {
		entries = append(entries, map[string]any{
			"startedDateTime": time.Now().UTC().Format(time.RFC3339),
			"time":            s.DurationMs,
			"request": map[string]any{
				"method":      s.Method,
				"url":         s.URL,
				"httpVersion": "HTTP/1.1",
				"headers":     mapToHARHeaders(s.RequestHeaders),
				"bodySize":    len(s.RequestBody),
				"postData": map[string]any{
					"mimeType": s.RequestHeaders["Content-Type"],
					"text":     s.RequestBody,
				},
			},
			"response": map[string]any{
				"status":      s.Status,
				"statusText":  http.StatusText(s.Status),
				"httpVersion": "HTTP/1.1",
				"headers":     mapToHARHeaders(s.ResponseHeaders),
				"content": map[string]any{
					"size":     s.ResponseSize,
					"mimeType": s.ResponseHeaders["Content-Type"],
					"text":     s.ResponseBody,
				},
			},
		})
	}
	har := map[string]any{
		"log": map[string]any{
			"version": "1.2",
			"creator": map[string]string{
				"name":    "ShubhranshProxy Windows",
				"version": "3.12.0",
			},
			"entries": entries,
		},
	}
	return json.MarshalIndent(har, "", "  ")
}

func mapToHARHeaders(m map[string]string) []map[string]string {
	out := make([]map[string]string, 0, len(m))
	for k, v := range m {
		out = append(out, map[string]string{"name": k, "value": v})
	}
	return out
}

type bufferedResponseWriter struct {
	conn        net.Conn
	header      http.Header
	buf         bytes.Buffer
	statusCode  int
	wroteHeader bool
}

func newBufferedResponseWriter(conn net.Conn) *bufferedResponseWriter {
	return &bufferedResponseWriter{
		conn:       conn,
		header:     make(http.Header),
		statusCode: http.StatusOK,
	}
}

func (b *bufferedResponseWriter) Header() http.Header { return b.header }

func (b *bufferedResponseWriter) WriteHeader(code int) {
	if !b.wroteHeader {
		b.statusCode = code
		b.wroteHeader = true
	}
}

func (b *bufferedResponseWriter) Write(p []byte) (int, error) {
	if !b.wroteHeader {
		b.WriteHeader(http.StatusOK)
	}
	return b.buf.Write(p)
}

func (b *bufferedResponseWriter) Flush() error {
	var head bytes.Buffer
	fmt.Fprintf(&head, "HTTP/1.1 %d %s\r\n", b.statusCode, http.StatusText(b.statusCode))
	b.header.Del("Transfer-Encoding")
	b.header.Set("Content-Length", fmt.Sprintf("%d", b.buf.Len()))
	_ = b.header.Write(&head)
	head.WriteString("\r\n")
	if _, err := b.conn.Write(head.Bytes()); err != nil {
		return err
	}
	if b.buf.Len() > 0 {
		_, err := b.conn.Write(b.buf.Bytes())
		return err
	}
	return nil
}
