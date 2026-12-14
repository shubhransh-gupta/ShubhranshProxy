//go:build !windows

package sysproxy

func enablePlatform(addr string) error {
	return nil
}

func disablePlatform() error {
	return nil
}
