package sysproxy

type State struct {
	Enabled bool   `json:"enabled"`
	Server  string `json:"server"`
}

func Enable(addr string) error {
	return enablePlatform(addr)
}

func Disable() error {
	return disablePlatform()
}
