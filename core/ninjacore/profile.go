package ninjacore

import (
	"fmt"
	"io"
	"strings"

	"gopkg.in/yaml.v3"
)

// Keep the embedded controller and listeners independent of imported desktop settings.
func configureProfile(cfg map[string]any, req relayBuildRequest, defaults []string) ([]string, []string, error) {
	groups := []string{}
	if req.Profile == "" || req.Profile == "default" {
		return defaults, groups, nil
	}
	if len(req.Source) > 4<<20 {
		return nil, nil, fmt.Errorf("配置超过 4 MB")
	}
	dec := yaml.NewDecoder(strings.NewReader(req.Source))
	var raw any
	if err := dec.Decode(&raw); err != nil {
		return nil, nil, fmt.Errorf("YAML 解析失败：%w", err)
	}
	if dec.Decode(new(any)) != io.EOF {
		return nil, nil, fmt.Errorf("请只导入一份 YAML 文档")
	}
	doc, ok := raw.(map[string]any)
	if !ok && req.Profile == "rules" {
		doc = map[string]any{"rules": raw}
	}
	if doc == nil {
		return nil, nil, fmt.Errorf("完整配置应为 YAML 映射")
	}
	list, ok := doc["rules"].([]any)
	if !ok || len(list) == 0 {
		return nil, nil, fmt.Errorf("需要非空的 rules 列表")
	}
	rules := make([]string, 0, len(list))
	for i, item := range list {
		rule, ok := item.(string)
		if !ok || !strings.Contains(rule, ",") || strings.HasSuffix(strings.TrimSpace(rule), ",") {
			return nil, nil, fmt.Errorf("第 %d 条规则缺少类型或策略", i+1)
		}
		rules = append(rules, strings.TrimSpace(rule))
	}
	switch req.Profile {
	case "rules":
		for _, k := range []string{"rule-providers", "sub-rules"} {
			if v, exists := doc[k]; exists {
				cfg[k] = v
			}
		}
	case "full":
		baseDNS := cfg["dns"]
		for k := range cfg {
			delete(cfg, k)
		}
		for k, v := range doc {
			cfg[k] = v
		}
		for _, k := range []string{"port", "redir-port", "tproxy-port", "listeners", "tunnels", "tun", "external-controller-tls", "external-controller-unix", "external-controller-pipe", "external-ui", "external-ui-url", "external-ui-name", "external-controller-cors", "interface-name", "routing-mark", "authentication", "lan-allowed-ips", "lan-disallowed-ips", "tls", "iptables", "ebpf", "auto-redir", "global-client-fingerprint-override", "hosts-file", "ntp"} {
			delete(cfg, k)
		}
		cfg["allow-lan"] = false
		cfg["bind-address"] = "127.0.0.1"
		cfg["mixed-port"] = req.MixedPort
		cfg["socks-port"] = req.SocksPort
		cfg["external-controller"] = req.ControllerAddr
		cfg["secret"] = req.ControllerSecret
		cfg["mode"] = req.Mode
		if _, exists := cfg["dns"]; !exists {
			cfg["dns"] = baseDNS
		}
		dns, ok := cfg["dns"].(map[string]any)
		if !ok {
			return nil, nil, fmt.Errorf("dns 应为映射")
		}
		dns["listen"] = "127.0.0.1:1053"
		if gs, exists := cfg["proxy-groups"]; exists {
			a, ok := gs.([]any)
			if !ok {
				return nil, nil, fmt.Errorf("proxy-groups 应为列表")
			}
			for i, g := range a {
				obj, _ := g.(map[string]any)
				name, _ := obj["name"].(string)
				if name == "" {
					return nil, nil, fmt.Errorf("第 %d 个代理组缺少名称", i+1)
				}
				groups = append(groups, name)
			}
		}
	default:
		return nil, nil, fmt.Errorf("未知配置类型")
	}
	names := map[string]bool{"DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS": true, "COMPATIBLE": true, "GLOBAL": true}
	for _, key := range []string{"proxy-groups", "proxies"} {
		add := func(item map[string]any) {
			name, _ := item["name"].(string)
			names[name] = true
		}
		switch items := cfg[key].(type) {
		case []map[string]any:
			for _, item := range items {
				add(item)
			}
		case []any:
			for _, item := range items {
				obj, _ := item.(map[string]any)
				typ, _ := obj["type"].(string)
				if key == "proxies" && strings.EqualFold(strings.TrimSpace(typ), "ninja") && !normalizeNinja(obj) {
					return nil, nil, fmt.Errorf("Ninja 节点缺少有效的 node-password，请检查订阅格式")
				}
				add(obj)
			}
		}
	}
	for i, line := range rules {
		parts := strings.Split(line, ",")
		switch strings.TrimSpace(parts[0]) {
		case "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "PROCESS-NAME", "IP-CIDR", "IP-CIDR6", "MATCH":
			idx := 2
			if strings.TrimSpace(parts[0]) == "MATCH" {
				idx = 1
			}
			if len(parts) <= idx {
				continue
			}
			target := strings.TrimSpace(parts[idx])
			if !names[target] {

				return nil, nil, fmt.Errorf("第 %d 条规则引用了不存在的「%s」。使用内置组请选「仅规则」，并核对组名。完整配置需在 proxy-groups 中定义该组", i+1, target)
			}
		}
	}
	cfg["rules"] = rules
	return rules, groups, nil
}
