package main

import (
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"runtime"
	"syscall"

	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/cert"
	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/proxy"
	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/sysproxy"
	"github.com/shubhransh-gupta/ShubhranshProxy/windows/internal/ui"
)

func main() {
	dataDir, err := cert.DefaultDataDir()
	if err != nil {
		log.Fatalf("data dir: %v", err)
	}
	certs, err := cert.NewManager(dataDir)
	if err != nil {
		log.Fatalf("cert manager: %v", err)
	}

	proxyAddr := "0.0.0.0:8888"
	engine := proxy.NewEngine(certs)
	if err := engine.Start(proxyAddr); err != nil {
		log.Printf("proxy start warning: %v", err)
	} else {
		_ = sysproxy.Enable("127.0.0.1:8888")
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatalf("ui listen: %v", err)
	}
	uiURL := fmt.Sprintf("http://%s", ln.Addr().String())
	srv := ui.NewServer(engine, certs, proxyAddr)
	go func() {
		_ = http.Serve(ln, srv.Handler())
	}()

	log.Printf("ShubhranshProxy Windows running (proxy %s, UI %s)", proxyAddr, uiURL)
	openDesktopWindow(uiURL)

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	<-sig

	_ = sysproxy.Disable()
	_ = engine.Stop()
}

func openDesktopWindow(url string) {
	if runtime.GOOS == "windows" {
		// Launch Edge in chromeless app window mode (built into Windows 10/11)
		if err := exec.Command("cmd", "/c", "start", "", "msedge", "--app="+url).Start(); err == nil {
			return
		}
		_ = exec.Command("cmd", "/c", "start", "", url).Start()
		return
	}
	if runtime.GOOS == "darwin" {
		_ = exec.Command("open", url).Start()
	}
}
