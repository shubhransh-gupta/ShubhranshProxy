package proxy

import (
	"crypto/tls"
	"crypto/x509"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/cert"
)

func TestHTTPAndHTTPSMITMCaptureAndMapLocal(t *testing.T) {
	dir := t.TempDir()
	certs, err := cert.NewManager(dir)
	if err != nil {
		t.Fatalf("NewManager: %v", err)
	}

	engine := NewEngine(certs)
	if err := engine.Start("127.0.0.1:0"); err != nil {
		t.Fatalf("engine.Start: %v", err)
	}
	defer engine.Stop()

	_, proxyAddr, _, _ := engine.Status()
	proxyURL, _ := url.Parse("http://" + proxyAddr)

	// 1. Plain HTTP target
	httpTarget := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"hello":"windows","items":[1,2,3]}`))
	}))
	defer httpTarget.Close()

	client := &http.Client{
		Transport: &http.Transport{Proxy: http.ProxyURL(proxyURL)},
		Timeout:   5 * time.Second,
	}
	resp, err := client.Get(httpTarget.URL + "/v1/ping")
	if err != nil {
		t.Fatalf("HTTP GET via proxy: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(body), `"hello":"windows"`) {
		t.Fatalf("unexpected HTTP body: %s", string(body))
	}

	// 2. HTTPS target with explicit SSL opt-in
	httpsTarget := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"secure":true,"nested":{"ok":1}}`))
	}))
	defer httpsTarget.Close()

	// Trust httpsTarget's test cert in engine's upstream transport
	upstreamPool := x509.NewCertPool()
	upstreamPool.AddCert(httpsTarget.Certificate())
	engine.SetUpstreamTLSConfig(&tls.Config{RootCAs: upstreamPool})

	// Trust ShubhranshProxy Root CA in client
	caPEM, _ := os.ReadFile(certs.CAPath())
	caPool := x509.NewCertPool()
	caPool.AppendCertsFromPEM(caPEM)
	mitmClient := &http.Client{
		Transport: &http.Transport{
			Proxy:           http.ProxyURL(proxyURL),
			TLSClientConfig: &tls.Config{RootCAs: caPool},
		},
		Timeout: 5 * time.Second,
	}

	u, _ := url.Parse(httpsTarget.URL)
	engine.AddDecryptHost(u.Hostname())

	sResp, err := mitmClient.Get(httpsTarget.URL + "/v1/secret")
	if err != nil {
		t.Fatalf("HTTPS GET via MITM proxy: %v", err)
	}
	sBody, _ := io.ReadAll(sResp.Body)
	sResp.Body.Close()
	if !strings.Contains(string(sBody), `"secure":true`) {
		t.Fatalf("unexpected HTTPS MITM body: %s", string(sBody))
	}

	// 3. Verify captured sessions
	sessions := engine.Sessions()
	if len(sessions) < 2 {
		t.Fatalf("expected >= 2 captured sessions, got %d", len(sessions))
	}

	// 4. Map Local rule
	engine.SetMapLocalRules([]MapLocalRule{{
		ID:          "r1",
		URLContains: "/v1/mock",
		Status:      201,
		ContentType: "application/json",
		Body:        `{"mocked":true}`,
		Enabled:     true,
	}})
	mResp, err := client.Get(httpTarget.URL + "/v1/mock")
	if err != nil {
		t.Fatalf("MapLocal GET: %v", err)
	}
	mBody, _ := io.ReadAll(mResp.Body)
	mResp.Body.Close()
	if mResp.StatusCode != 201 || !strings.Contains(string(mBody), `"mocked":true`) {
		t.Fatalf("MapLocal mismatch: status=%d body=%s", mResp.StatusCode, string(mBody))
	}
}
