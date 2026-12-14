package cert

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"fmt"
	"math/big"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sync"
	"time"
)

type Manager struct {
	mu      sync.RWMutex
	caCert  *x509.Certificate
	caKey   *rsa.PrivateKey
	caPath  string
	leafMap map[string]*tls.Certificate
}

func DefaultDataDir() (string, error) {
	if runtime.GOOS == "windows" {
		if appData := os.Getenv("APPDATA"); appData != "" {
			return filepath.Join(appData, "ShubhranshProxy"), nil
		}
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(home, ".shubhranshproxy"), nil
}

func NewManager(dataDir string) (*Manager, error) {
	if err := os.MkdirAll(dataDir, 0o700); err != nil {
		return nil, err
	}
	certPath := filepath.Join(dataDir, "ShubhranshProxyCA.crt")
	keyPath := filepath.Join(dataDir, "ShubhranshProxyCA.key")

	m := &Manager{
		caPath:  certPath,
		leafMap: make(map[string]*tls.Certificate),
	}

	if err := m.loadCA(certPath, keyPath); err == nil {
		return m, nil
	}
	if err := m.generateCA(certPath, keyPath); err != nil {
		return nil, err
	}
	return m, nil
}

func (m *Manager) CAPath() string {
	return m.caPath
}

func (m *Manager) CACertPEM() ([]byte, error) {
	return os.ReadFile(m.caPath)
}

func (m *Manager) loadCA(certPath, keyPath string) error {
	certPEM, err := os.ReadFile(certPath)
	if err != nil {
		return err
	}
	keyPEM, err := os.ReadFile(keyPath)
	if err != nil {
		return err
	}
	cBlock, _ := pem.Decode(certPEM)
	kBlock, _ := pem.Decode(keyPEM)
	if cBlock == nil || kBlock == nil {
		return fmt.Errorf("invalid CA PEM")
	}
	caCert, err := x509.ParseCertificate(cBlock.Bytes)
	if err != nil {
		return err
	}
	caKey, err := x509.ParsePKCS1PrivateKey(kBlock.Bytes)
	if err != nil {
		return err
	}
	m.caCert = caCert
	m.caKey = caKey
	return nil
}

func (m *Manager) generateCA(certPath, keyPath string) error {
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return err
	}
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName:   "ShubhranshProxy Root CA",
			Organization: []string{"ShubhranshProxy"},
		},
		NotBefore:             time.Now().Add(-24 * time.Hour),
		NotAfter:              time.Now().Add(10 * 365 * 24 * time.Hour),
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageCRLSign | x509.KeyUsageDigitalSignature,
		BasicConstraintsValid: true,
		IsCA:                  true,
		MaxPathLen:            1,
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		return err
	}
	caCert, err := x509.ParseCertificate(der)
	if err != nil {
		return err
	}
	certOut := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyOut := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(priv)})
	if err := os.WriteFile(certPath, certOut, 0o644); err != nil {
		return err
	}
	if err := os.WriteFile(keyPath, keyOut, 0o600); err != nil {
		return err
	}
	m.caCert = caCert
	m.caKey = priv
	return nil
}

func (m *Manager) CertificateForHost(host string) (*tls.Certificate, error) {
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	m.mu.RLock()
	if cached, ok := m.leafMap[host]; ok {
		m.mu.RUnlock()
		return cached, nil
	}
	m.mu.RUnlock()

	m.mu.Lock()
	defer m.mu.Unlock()
	if cached, ok := m.leafMap[host]; ok {
		return cached, nil
	}

	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return nil, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return nil, err
	}

	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName:   host,
			Organization: []string{"ShubhranshProxy"},
		},
		NotBefore:   time.Now().Add(-24 * time.Hour),
		NotAfter:    time.Now().Add(365 * 24 * time.Hour),
		KeyUsage:    x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	if ip := net.ParseIP(host); ip != nil {
		tmpl.IPAddresses = []net.IP{ip}
	} else {
		tmpl.DNSNames = []string{host}
	}

	der, err := x509.CreateCertificate(rand.Reader, tmpl, m.caCert, &priv.PublicKey, m.caKey)
	if err != nil {
		return nil, err
	}
	leaf := &tls.Certificate{
		Certificate: [][]byte{der, m.caCert.Raw},
		PrivateKey:  priv,
	}
	if len(m.leafMap) > 512 {
		m.leafMap = make(map[string]*tls.Certificate)
	}
	m.leafMap[host] = leaf
	return leaf, nil
}

func (m *Manager) InstallWindowsRootCA() (string, error) {
	if runtime.GOOS != "windows" {
		return "Root CA generated at " + m.caPath + " (Windows certutil runs on Windows hosts).", nil
	}
	cmd := exec.Command("certutil", "-user", "-addstore", "Root", m.caPath)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return string(out), fmt.Errorf("certutil failed: %w: %s", err, string(out))
	}
	return string(out), nil
}
