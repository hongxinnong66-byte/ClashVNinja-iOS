package ninjacore

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"sync"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/executor"
	"gopkg.in/yaml.v3"
)

var (
	coreMu      sync.Mutex
	coreRunning bool
	coreBooted  bool
)

// memoryStats is unexported so gobind only binds clean primitive-signature functions.
type memoryStats struct {
	AllocMB      float64 `json:"allocMB"`
	SysMB        float64 `json:"sysMB"`
	NumGoroutine int     `json:"numGoroutine"`
	Running      bool    `json:"running"`
}

func init() {
	// Strict memory guard for iOS NetworkExtension (50MB hard Jetsam ceiling).
	debug.SetMemoryLimit(36 * 1024 * 1024)
	debug.SetGCPercent(30)
}

// StartEngine initializes or reloads the embedded Mihomo engine.
// Returns "" on success, or an error description string on failure (100% deterministic across Xcode Swift versions).
func StartEngine(homeDir string, configYAML string, tunFd int) string {
	coreMu.Lock()
	defer coreMu.Unlock()

	if err := os.MkdirAll(homeDir, 0o755); err != nil {
		return fmt.Sprintf("mkdir homeDir failed: %v", err)
	}

	finalYAML, err := injectRuntimeTunOptions(configYAML, tunFd)
	if err != nil {
		return fmt.Sprintf("inject tun options failed: %v", err)
	}

	configPath := filepath.Join(homeDir, "config.yaml")
	if err := os.WriteFile(configPath, finalYAML, 0o600); err != nil {
		return fmt.Sprintf("write config.yaml failed: %v", err)
	}

	constant.SetHomeDir(homeDir)
	constant.SetConfig(configPath)

	if !coreBooted {
		if err := hub.Parse(finalYAML); err != nil {
			return fmt.Sprintf("mihomo hub.Parse failed: %v", err)
		}
		coreBooted = true
	} else {
		cfg, err := executor.ParseWithBytes(finalYAML)
		if err != nil {
			return fmt.Sprintf("mihomo ParseWithBytes failed: %v", err)
		}
		executor.ApplyConfig(cfg, true)
	}

	coreRunning = true
	runtime.GC()
	return ""
}

// ReloadEngine hot-reloads YAML configuration without dropping the active iOS VPN tunnel.
// Returns "" on success, or an error message string on failure.
func ReloadEngine(configYAML string, tunFd int) string {
	coreMu.Lock()
	defer coreMu.Unlock()

	finalYAML, err := injectRuntimeTunOptions(configYAML, tunFd)
	if err != nil {
		return err.Error()
	}
	cfg, err := executor.ParseWithBytes(finalYAML)
	if err != nil {
		return fmt.Sprintf("parse config failed: %v", err)
	}
	executor.ApplyConfig(cfg, true)
	runtime.GC()
	return ""
}

// StopEngine gracefully shuts down Mihomo listeners and releases OS memory back to iOS.
func StopEngine() {
	coreMu.Lock()
	defer coreMu.Unlock()

	if coreRunning {
		executor.Shutdown()
		coreRunning = false
	}
	runtime.GC()
	debug.FreeOSMemory()
}

// ForceGC aggressively reclaims heap pages when iOS signals memory pressure.
func ForceGC() {
	runtime.GC()
	debug.FreeOSMemory()
}

// IsRunning returns whether the Mihomo core is currently active.
func IsRunning() bool {
	coreMu.Lock()
	defer coreMu.Unlock()
	return coreRunning
}

// GetMemoryStatsJSON returns JSON telemetry for the SwiftUI dashboard & PacketTunnel watchdog.
func GetMemoryStatsJSON() string {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	stats := memoryStats{
		AllocMB:      float64(m.Alloc) / (1024.0 * 1024.0),
		SysMB:        float64(m.Sys) / (1024.0 * 1024.0),
		NumGoroutine: runtime.NumGoroutine(),
		Running:      IsRunning(),
	}
	b, _ := json.Marshal(stats)
	return string(b)
}

func injectRuntimeTunOptions(rawYAML string, tunFd int) ([]byte, error) {
	var doc map[string]any
	if err := yaml.Unmarshal([]byte(rawYAML), &doc); err != nil {
		return nil, err
	}
	if doc == nil {
		doc = make(map[string]any)
	}

	// Disable heavy GeoIP/GeoSite auto-loading inside iOS PacketTunnel to stay well under 50MB RAM.
	doc["geodata-mode"] = false
	doc["geox-url"] = map[string]string{}

	if tunFd > 0 {
		// The packet tunnel directs system DNS to the virtual interface.
		// Supply the app's DNS defaults when the imported document omits DNS.
		if doc["dns"] == nil {
			ipv6, _ := doc["ipv6"].(bool)
			doc["dns"] = defaultIOSDNS(ipv6)
		}
		doc["tun"] = map[string]any{
			"enable":                true,
			"stack":                 "gvisor", // Must use gvisor on iOS fd-backed utun (avoids system/mixed TCP SYN-ACK drop)
			"file-descriptor":       tunFd,
			"auto-route":            false,
			"auto-detect-interface": false,
			"mtu":                   1500,
			"dns-hijack": []string{
				"any:53",
				"tcp://any:53",
			},
		}
	} else {
		doc["tun"] = map[string]any{
			"enable": false,
		}
	}

	return yaml.Marshal(doc)
}
