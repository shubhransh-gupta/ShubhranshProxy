//go:build windows

package sysproxy

import (
	"fmt"
	"os/exec"
	"strings"
	"syscall"
)

const (
	internetSettingsKey       = `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`
	internetOptionSettingsChg = 39
	internetOptionRefresh     = 37
)

var (
	wininet               = syscall.NewLazyDLL("wininet.dll")
	procInternetSetOption = wininet.NewProc("InternetSetOptionW")
	savedPrevEnable       string
	savedPrevServer       string
	hasSavedState         bool
)

func notifyWinINet() {
	_, _, _ = procInternetSetOption.Call(0, internetOptionSettingsChg, 0, 0)
	_, _, _ = procInternetSetOption.Call(0, internetOptionRefresh, 0, 0)
}

func readRegValue(name string) string {
	out, err := exec.Command("reg", "query", internetSettingsKey, "/v", name).Output()
	if err != nil {
		return ""
	}
	fields := strings.Fields(string(out))
	if len(fields) == 0 {
		return ""
	}
	return fields[len(fields)-1]
}

func enablePlatform(addr string) error {
	if !hasSavedState {
		savedPrevEnable = readRegValue("ProxyEnable")
		savedPrevServer = readRegValue("ProxyServer")
		hasSavedState = true
	}

	if out, err := exec.Command("reg", "add", internetSettingsKey, "/v", "ProxyEnable", "/t", "REG_DWORD", "/d", "1", "/f").CombinedOutput(); err != nil {
		return fmt.Errorf("reg add ProxyEnable: %w: %s", err, string(out))
	}
	if out, err := exec.Command("reg", "add", internetSettingsKey, "/v", "ProxyServer", "/t", "REG_SZ", "/d", addr, "/f").CombinedOutput(); err != nil {
		return fmt.Errorf("reg add ProxyServer: %w: %s", err, string(out))
	}
	_, _ = exec.Command("reg", "add", internetSettingsKey, "/v", "ProxyOverride", "/t", "REG_SZ", "/d", "<local>", "/f").CombinedOutput()
	notifyWinINet()
	return nil
}

func disablePlatform() error {
	enableVal := "0"
	if hasSavedState && (savedPrevEnable == "0x1" || savedPrevEnable == "1") {
		enableVal = "1"
	}
	if out, err := exec.Command("reg", "add", internetSettingsKey, "/v", "ProxyEnable", "/t", "REG_DWORD", "/d", enableVal, "/f").CombinedOutput(); err != nil {
		return fmt.Errorf("reg restore ProxyEnable: %w: %s", err, string(out))
	}
	if hasSavedState && savedPrevServer != "" {
		_, _ = exec.Command("reg", "add", internetSettingsKey, "/v", "ProxyServer", "/t", "REG_SZ", "/d", savedPrevServer, "/f").CombinedOutput()
	}
	hasSavedState = false
	notifyWinINet()
	return nil
}
