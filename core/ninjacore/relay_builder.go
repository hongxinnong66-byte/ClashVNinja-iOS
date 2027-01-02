package ninjacore

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/url"
	"strconv"
	"strings"

	"gopkg.in/yaml.v3"
)

// socks5Endpoint defines a static residential SOCKS5 exit proxy (unexported for gobind safety).
type socks5Endpoint struct {
	Name           string `json:"name"`
	Server         string `json:"server"`
	Port           int    `json:"port"`
	Username       string `json:"username"`
	Password       string `json:"password"`
	TLS            bool   `json:"tls"`
	SkipCertVerify bool   `json:"skipCertVerify"`
	UDP            bool   `json:"udp"`
}

// relayBuildRequest is passed as JSON from SwiftUI to build an optimized Mihomo YAML.
type relayBuildRequest struct {
	Mode              string           `json:"mode"`              // "rule", "global", "direct"
	MixedPort         int              `json:"mixedPort"`         // default 7890
	SocksPort         int              `json:"socksPort"`         // default 1080
	ControllerAddr    string           `json:"controllerAddr"`    // default "127.0.0.1:9090"
	ControllerSecret  string           `json:"controllerSecret"`  // optional REST API secret
	SubscriptionRaw   string           `json:"subscriptionRaw"`   // Clash YAML or Base64 URI lines
	StaticEndpoints   []socks5Endpoint `json:"staticEndpoints"`   // One or more static residential SOCKS5 nodes
	ActiveStaticName  string           `json:"activeStaticName"`  // Preferred static node
	BlockQuicUDP      bool             `json:"blockQuicUDP"`      // Eliminates 3-10s HTTP/3 QUIC fallback lag on non-UDP SOCKS5
	DisableIPv6       bool             `json:"disableIPv6"`       // Prevents IPv6 AAAA timeout on IPv4-only residential SOCKS5
	EnableTCPFast     bool             `json:"enableTCPFast"`     // tcp-concurrent + unified-delay
	EnableAutoFastHop bool             `json:"enableAutoFastHop"` // Adds url-test auto-failover front-hop group
	CustomDirectText  string           `json:"customDirectText"`  // Extra direct domains (comma/newline separated)
	CustomProxyText   string           `json:"customProxyText"`   // Extra residential-proxied domains
}

// relayBuildResponse is returned via CompileRelayJSON so SwiftUI never hits NSError** pointer bridging differences.
type relayBuildResponse struct {
	OK                  bool     `json:"ok"`
	Error               string   `json:"error,omitempty"`
	ValidNodeNames      []string `json:"validNodeNames"`
	SkippedNinjaNodes   []string `json:"skippedNinjaNodes"`
	TotalParsed         int      `json:"totalParsed"`
	FrontGroup          string   `json:"frontGroup,omitempty"`
	ImportedConfig      bool     `json:"importedConfig,omitempty"`
	GeneratedConfigYAML string   `json:"generatedConfigYAML"`
}

var supportedMihomoTypes = map[string]bool{
	"ninja":     true,
	"x365":      true,
	"miu":       true,
	"iwan":      true,
	"ss":        true,
	"ssr":       true,
	"vmess":     true,
	"vless":     true,
	"trojan":    true,
	"hysteria":  true,
	"hysteria2": true,
	"tuic":      true,
	"wireguard": true,
	"http":      true,
	"socks5":    true,
	"snell":     true,
	"anytls":    true,
	"mieru":     true,
	"ssh":       true,
}

// CompileRelayJSON compiles an iOS memory-safe, zero-QUIC-lag SOCKS5 chained Mihomo configuration
// and always returns a JSON envelope (`relayBuildResponse`) for 100% deterministic Swift bridging.
func CompileRelayJSON(requestJSON string) string {
	resp, err := buildRelayInternal(requestJSON)
	if err != nil {
		b, _ := json.Marshal(relayBuildResponse{
			OK:    false,
			Error: err.Error(),
		})
		return string(b)
	}
	resp.OK = true
	b, _ := json.Marshal(resp)
	return string(b)
}

// IsSubscriptionConfig checks whether an HTTP response contains usable subscription data.
func IsSubscriptionConfig(raw string) bool {
	var full map[string]any
	if yaml.Unmarshal([]byte(raw), &full) == nil && full["rules"] != nil {
		_, err := buildImportedConfig(relayBuildRequest{Mode: "rule"}, full)
		return err == nil
	}
	_, names, _ := parseSubscriptionProxies(raw)
	return len(names) > 0
}

func buildRelayInternal(requestJSON string) (*relayBuildResponse, error) {
	var req relayBuildRequest
	if err := json.Unmarshal([]byte(requestJSON), &req); err != nil {
		return nil, fmt.Errorf("invalid request JSON: %w", err)
	}

	if req.MixedPort <= 0 {
		req.MixedPort = 7890
	}
	if req.SocksPort <= 0 {
		req.SocksPort = 1080
	}
	if req.ControllerAddr == "" {
		req.ControllerAddr = "127.0.0.1:9090"
	}
	if req.Mode == "" {
		req.Mode = "rule"
	}

	var imported map[string]any
	if yaml.Unmarshal([]byte(req.SubscriptionRaw), &imported) == nil && imported["rules"] != nil {
		return buildImportedConfig(req, imported)
	}

	frontProxies, frontNames, skippedNinja := parseSubscriptionProxies(req.SubscriptionRaw)
	if strings.TrimSpace(req.SubscriptionRaw) != "" && len(frontNames) == 0 {
		return nil, fmt.Errorf("订阅没有可用节点，请检查响应格式")
	}

	// Build front-hop selector group ("⚡ 前置中转专线")
	frontGroupChoices := make([]string, 0, len(frontNames)+2)
	if req.EnableAutoFastHop && len(frontNames) > 0 {
		frontGroupChoices = append(frontGroupChoices, "🚀 自动最快专线")
	}
	frontGroupChoices = append(frontGroupChoices, frontNames...)
	if len(frontGroupChoices) == 0 {
		// Allow direct SOCKS5 connection if user's residential SOCKS5 has a domestic entry IP
		frontGroupChoices = append(frontGroupChoices, "DIRECT")
	}

	allProxies := make([]map[string]any, 0, len(frontProxies)+len(req.StaticEndpoints))
	allProxies = append(allProxies, frontProxies...)

	// Append Static Residential SOCKS5 proxies chained via dialer-proxy -> "⚡ 前置中转专线"
	staticNames := make([]string, 0, len(req.StaticEndpoints))
	for i, ep := range req.StaticEndpoints {
		server := strings.TrimSpace(ep.Server)
		if server == "" || ep.Port <= 0 {
			continue
		}
		name := strings.TrimSpace(ep.Name)
		if name == "" {
			if i == 0 {
				name = "静态住宅代理"
			} else {
				name = fmt.Sprintf("静态住宅代理-%d", i+1)
			}
		}

		socksNode := map[string]any{
			"name":         name,
			"type":         "socks5",
			"server":       server,
			"port":         ep.Port,
			"udp":          ep.UDP,
			"dialer-proxy": "⚡ 前置中转专线",
		}
		if strings.TrimSpace(ep.Username) != "" {
			socksNode["username"] = strings.TrimSpace(ep.Username)
			socksNode["password"] = ep.Password
		}
		if ep.TLS {
			socksNode["tls"] = true
			socksNode["skip-cert-verify"] = ep.SkipCertVerify
		}
		allProxies = append(allProxies, socksNode)
		staticNames = append(staticNames, name)
	}

	// Reorder staticNames so ActiveStaticName is first (default selected)
	if req.ActiveStaticName != "" && len(staticNames) > 1 {
		for idx, n := range staticNames {
			if n == req.ActiveStaticName && idx > 0 {
				staticNames[0], staticNames[idx] = staticNames[idx], staticNames[0]
				break
			}
		}
	}

	// Build proxy-groups matching Clash V-Ninja workflow
	proxyGroups := make([]map[string]any, 0, 5)

	aiGroupProxies := make([]string, 0, len(staticNames)+2)
	aiGroupProxies = append(aiGroupProxies, staticNames...)
	aiGroupProxies = append(aiGroupProxies, "⚡ 前置中转专线", "DIRECT")

	proxyGroups = append(proxyGroups, map[string]any{
		"name":    "🤖 AI 与住宅出口",
		"type":    "select",
		"proxies": aiGroupProxies,
	})

	proxyGroups = append(proxyGroups, map[string]any{
		"name":    "⚡ 前置中转专线",
		"type":    "select",
		"proxies": frontGroupChoices,
	})

	if req.EnableAutoFastHop && len(frontNames) > 0 {
		proxyGroups = append(proxyGroups, map[string]any{
			"name":      "🚀 自动最快专线",
			"type":      "url-test",
			"url":       "http://www.gstatic.com/generate_204",
			"interval":  180,
			"tolerance": 35,
			"lazy":      true,
			"proxies":   frontNames,
		})
	}

	tgChoices := make([]string, 0, len(frontNames)+len(staticNames)+1)
	tgChoices = append(tgChoices, "⚡ 前置中转专线")
	tgChoices = append(tgChoices, staticNames...)
	tgChoices = append(tgChoices, "DIRECT")
	proxyGroups = append(proxyGroups, map[string]any{
		"name":    "📲 Telegram 通讯",
		"type":    "select",
		"proxies": tgChoices,
	})

	// Build memory-light, zero-GeoDB ruleset optimized for iOS
	rules := buildOptimizedIOSRules(req)

	cfg := map[string]any{
		"mixed-port":          req.MixedPort,
		"socks-port":          req.SocksPort,
		"allow-lan":           false,
		"mode":                req.Mode,
		"log-level":           "warning",
		"ipv6":                !req.DisableIPv6,
		"tcp-concurrent":      req.EnableTCPFast,
		"unified-delay":       req.EnableTCPFast,
		"keep-alive-interval": 15,
		"find-process-mode":   "off", // Disabled on iOS sandbox for faster packet dispatch & lower CPU
		"external-controller": req.ControllerAddr,
		"profile": map[string]any{
			"store-selected": true,
			"store-fake-ip":  true,
		},
		"dns":          defaultIOSDNS(!req.DisableIPv6),
		"proxies":      allProxies,
		"proxy-groups": proxyGroups,
		"rules":        rules,
	}

	if req.ControllerSecret != "" {
		cfg["secret"] = req.ControllerSecret
	}

	outBytes, err := yaml.Marshal(cfg)
	if err != nil {
		return nil, fmt.Errorf("marshal yaml failed: %w", err)
	}

	return &relayBuildResponse{
		OK:                  true,
		ValidNodeNames:      frontNames,
		SkippedNinjaNodes:   skippedNinja,
		TotalParsed:         len(frontNames),
		GeneratedConfigYAML: string(outBytes),
	}, nil
}

func defaultIOSDNS(ipv6 bool) map[string]any {
	return map[string]any{
		"enable":        true,
		"ipv6":          ipv6,
		"listen":        "127.0.0.1:1053",
		"enhanced-mode": "fake-ip",
		"fake-ip-range": "198.18.0.1/16",
		"fake-ip-filter": []string{
			"*.lan",
			"*.local",
			"localhost",
			"ip6-localhost",
			"ip6-loopback",
			"localhost.ptlogin2.qq.com",
			"+.srv.nintendo.net",
			"+.stun.playstation.net",
			"xbox.*.microsoft.com",
			"+.msftconnecttest.com",
			"+.msftncsi.com",
			"time.*.com",
			"time.*.gov",
			"time.*.apple.com",
			"ntp.*.com",
			"+.pool.ntp.org",
			"+.push.apple.com",
		},
		"default-nameserver": []string{
			"223.5.5.5",
			"119.29.29.29",
		},
		"proxy-server-nameserver": []string{
			"https://223.5.5.5/dns-query",
			"https://120.53.53.53/dns-query",
		},
		"nameserver": []string{
			"https://223.5.5.5/dns-query",
			"https://120.53.53.53/dns-query",
		},
	}
}

func buildOptimizedIOSRules(req relayBuildRequest) []string {
	rules := make([]string, 0, 120)

	// 1. Local & Private LAN immediate bypass
	rules = append(rules, loopbackDirectRules...)
	rules = append(rules,
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
		"IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
		"IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
		"IP-CIDR,100.64.0.0/10,DIRECT,no-resolve",
		"DOMAIN-SUFFIX,local,DIRECT",
		"DOMAIN-SUFFIX,lan,DIRECT",
	)

	// 2. Apple Push Notifications & Critical iOS System Services direct
	rules = append(rules,
		"DOMAIN-SUFFIX,push.apple.com,DIRECT",
		"DOMAIN-SUFFIX,icloud.com.cn,DIRECT",
		"DOMAIN,captive.apple.com,DIRECT",
		"DOMAIN,time.apple.com,DIRECT",
	)

	// 3. User Custom Direct Domains
	for _, d := range splitUserLines(req.CustomDirectText) {
		rules = append(rules, fmt.Sprintf("DOMAIN-SUFFIX,%s,DIRECT", d))
	}

	// 4. Core Speedup #1: Block IPv6 probes when residential SOCKS5 is IPv4-only
	if req.DisableIPv6 {
		rules = append(rules, "IP-CIDR6,::/0,REJECT,no-resolve")
	}

	// 5. Core Speedup #2: Reject HTTP/3 QUIC (UDP 443) & WebRTC STUN UDP blackholes
	// Residential SOCKS5 proxies almost never support UDP ASSOCIATE; rejecting UDP:443 makes iOS
	// Safari / URLSession / ChatGPT / TikTok instantly use TCP:443 in <1ms instead of hanging 3-10s!
	if req.BlockQuicUDP {
		rules = append(rules,
			"AND,((NETWORK,UDP),(DST-PORT,443)),REJECT",
			"AND,((NETWORK,UDP),(DST-PORT,8443)),REJECT",
			"AND,((NETWORK,UDP),(DST-PORT,3478)),REJECT",
			"AND,((NETWORK,UDP),(DST-PORT,19302)),REJECT",
		)
	}

	// 6. User Custom Residential-Proxied Domains
	for _, d := range splitUserLines(req.CustomProxyText) {
		rules = append(rules, fmt.Sprintf("DOMAIN-SUFFIX,%s,🤖 AI 与住宅出口", d))
	}

	// 7. Domestic High-Frequency CN Domains Direct (zero memory footprint compared to 25MB geosite.dat)
	cnSuffixes := []string{
		"cn", "baidu.com", "bdstatic.com", "qq.com", "weixin.qq.com", "wechat.com",
		"gtimg.cn", "qpic.cn", "tencent.com", "myqcloud.com", "taobao.com", "tmall.com",
		"alicdn.com", "aliyun.com", "aliyuncs.com", "alipay.com", "1688.com",
		"jd.com", "360buyimg.com", "bilibili.com", "bilivideo.com", "hdslb.com",
		"douyin.com", "iesdouyin.com", "amemv.com", "snssdk.com", "toutiao.com",
		"bytedance.com", "xiaohongshu.com", "xhscdn.com", "meituan.com", "dianping.com",
		"163.com", "126.net", "netease.com", "weibo.com", "sinaimg.cn", "zhihu.com",
		"zhimg.com", "pinduoduo.com", "yangkeduo.com", "kuaishou.com", "mi.com",
		"xiaomi.com", "huawei.com", "vmall.com", "ctrip.com", "12306.cn",
	}
	for _, s := range cnSuffixes {
		rules = append(rules, fmt.Sprintf("DOMAIN-SUFFIX,%s,DIRECT", s))
	}

	// 8. Telegram -> Dedicated fast group (can select front-hop专线 or residential IP)
	tgDomains := []string{
		"t.me", "tdesktop.com", "telegra.ph", "telegram.me", "telegram.org", " telesco.pe",
	}
	for _, d := range tgDomains {
		rules = append(rules, fmt.Sprintf("DOMAIN-SUFFIX,%s,📲 Telegram 通讯", strings.TrimSpace(d)))
	}
	rules = append(rules,
		"IP-CIDR,91.108.4.0/22,📲 Telegram 通讯,no-resolve",
		"IP-CIDR,91.108.8.0/22,📲 Telegram 通讯,no-resolve",
		"IP-CIDR,91.108.12.0/22,📲 Telegram 通讯,no-resolve",
		"IP-CIDR,91.108.16.0/22,📲 Telegram 通讯,no-resolve",
		"IP-CIDR,91.108.56.0/22,📲 Telegram 通讯,no-resolve",
		"IP-CIDR,149.154.160.0/20,📲 Telegram 通讯,no-resolve",
	)

	// 9. AI, Residential-Sensitive Platforms & Global Traffic -> Static Residential SOCKS5 Exit
	aiAndResidentialSuffixes := []string{
		"openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
		"anthropic.com", "claude.ai", "claudeusercontent.com",
		"gemini.google.com", "aistudio.google.com", "googleapis.com", "google.com",
		"gstatic.com", "googleusercontent.com", "youtube.com", "ytimg.com", "googlevideo.com",
		"perplexity.ai", "x.ai", "grok.com", "x.com", "twitter.com", "twimg.com",
		"cursor.sh", "cursor.com", "github.com", "githubcopilot.com", "githubusercontent.com",
		"tiktok.com", "tiktokv.com", "tiktokcdn.com", "musical.ly", "byteoversea.com",
		"instagram.com", "cdninstagram.com", "facebook.com", "fbcdn.net", "threads.net",
		"reddit.com", "redd.it", "discord.com", "discordapp.com",
		"netflix.com", "nflxvideo.net", "spotify.com",
		"ipinfo.io", "ipapi.co", "ip-api.com", "ifconfig.me", "ping0.cc", "whoer.net", "browserleaks.com",
	}
	for _, s := range aiAndResidentialSuffixes {
		rules = append(rules, fmt.Sprintf("DOMAIN-SUFFIX,%s,🤖 AI 与住宅出口", s))
	}

	// 10. Final catch-all routes through Static Residential Exit (just like Clash V-Ninja rule mode)
	rules = append(rules, "MATCH,🤖 AI 与住宅出口")
	return rules
}

var loopbackDirectRules = []string{
	"IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
	"IP-CIDR6,::1/128,DIRECT,no-resolve",
	"DOMAIN,localhost,DIRECT",
	"DOMAIN,ip6-localhost,DIRECT",
	"DOMAIN,ip6-loopback,DIRECT",
}

func buildImportedConfig(req relayBuildRequest, cfg map[string]any) (*relayBuildResponse, error) {
	raw, err := yaml.Marshal(cfg)
	if err != nil {
		return nil, err
	}
	var doc struct {
		Groups []map[string]any `yaml:"proxy-groups"`
		Nodes  []map[string]any `yaml:"proxies"`
		Rules  []string         `yaml:"rules"`
	}
	if err := yaml.Unmarshal(raw, &doc); err != nil {
		return nil, fmt.Errorf("完整配置格式无效")
	}
	cfg["rules"] = append(append([]string(nil), loopbackDirectRules...), doc.Rules...)
	cfg["mode"] = req.Mode
	cfg["mixed-port"] = req.MixedPort
	cfg["socks-port"] = req.SocksPort
	cfg["allow-lan"] = false
	cfg["external-controller"] = req.ControllerAddr
	delete(cfg, "external-controller-tls")
	delete(cfg, "external-controller-unix")
	delete(cfg, "external-controller-pipe")
	delete(cfg, "listeners")
	cfg["secret"] = req.ControllerSecret

	// Populate the front-hop UI from the group referenced by the imported SOCKS5 exit.
	resp := &relayBuildResponse{ImportedConfig: true}
	for _, node := range doc.Nodes {
		if node["type"] == "socks5" && strField(node, "dialer-proxy") != "" {
			resp.FrontGroup = strField(node, "dialer-proxy")
			break
		}
	}
	for _, group := range doc.Groups {
		if strField(group, "name") != resp.FrontGroup || group["type"] != "select" {
			continue
		}
		choices, _ := group["proxies"].([]any)
		for _, choice := range choices {
			if name, ok := choice.(string); ok {
				resp.ValidNodeNames = append(resp.ValidNodeNames, name)
			}
		}
		break
	}
	resp.TotalParsed = len(doc.Nodes)
	out, err := yaml.Marshal(cfg)
	resp.GeneratedConfigYAML = string(out)
	return resp, err
}

func parseSubscriptionProxies(raw string) ([]map[string]any, []string, []string) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, nil, nil
	}

	// Strip Clash managed comments (#!MANAGED-CONFIG / #!PASS-INFO) if present
	cleanLines := make([]string, 0)
	for _, line := range strings.Split(trimmed, "\n") {
		l := strings.TrimSpace(line)
		if strings.HasPrefix(l, "#!") {
			continue
		}
		cleanLines = append(cleanLines, line)
	}
	cleanedYAML := strings.Join(cleanLines, "\n")

	// Attempt 1: Parse as Clash YAML (either full config with `proxies:` or bare list)
	var fullDoc struct {
		Proxies []map[string]any `yaml:"proxies"`
	}
	if err := yaml.Unmarshal([]byte(cleanedYAML), &fullDoc); err == nil && len(fullDoc.Proxies) > 0 {
		deobfuscateNinjaSubscription(fullDoc.Proxies, trimmed)
		return filterAndDedupeProxies(fullDoc.Proxies)
	}

	var listDoc []map[string]any
	if err := yaml.Unmarshal([]byte(cleanedYAML), &listDoc); err == nil && len(listDoc) > 0 {
		deobfuscateNinjaSubscription(listDoc, trimmed)
		return filterAndDedupeProxies(listDoc)
	}

	// Attempt 2: Try Base64 decoding (standard V2Ray / Shadowrocket subscription payload)
	if decoded, err := tryBase64Decode(trimmed); err == nil && decoded != "" {
		uris := parseShareURIs(decoded)
		if len(uris) > 0 {
			return filterAndDedupeProxies(uris)
		}
	}

	// Attempt 3: Plaintext URI list (ss://, trojan://, vless://, hysteria2://, socks5://)
	uris := parseShareURIs(trimmed)
	return filterAndDedupeProxies(uris)
}

func filterAndDedupeProxies(items []map[string]any) ([]map[string]any, []string, []string) {
	valid := make([]map[string]any, 0, len(items))
	names := make([]string, 0, len(items))
	skippedNinja := make([]string, 0)
	seen := make(map[string]int)

	for _, p := range items {
		rawName, _ := p["name"].(string)
		rawType, _ := p["type"].(string)
		pType := strings.ToLower(strings.TrimSpace(rawType))
		name := strings.TrimSpace(rawName)
		if name == "" || pType == "" {
			continue
		}

		// Reserved group names safeguard
		if name == "⚡ 前置中转专线" || name == "🤖 AI 与住宅出口" || name == "🚀 自动最快专线" {
			name = name + "-节点"
		}

		if !supportedMihomoTypes[pType] {
			continue
		}
		if pType == "ninja" {
			normalizeNinjaNodePassword(p)
		}

		if count, exists := seen[name]; exists {
			seen[name] = count + 1
			name = fmt.Sprintf("%s (%d)", name, count+1)
		} else {
			seen[name] = 1
		}
		p["name"] = name
		p["type"] = pType
		// Remove any existing dialer-proxy on front-hop airport nodes to prevent circular relay loops
		delete(p, "dialer-proxy")

		valid = append(valid, p)
		names = append(names, name)
	}
	return valid, names, skippedNinja
}

func tryBase64Decode(input string) (string, error) {
	compact := strings.ReplaceAll(strings.ReplaceAll(strings.TrimSpace(input), "\r", ""), "\n", "")
	for _, enc := range []*base64.Encoding{
		base64.StdEncoding,
		base64.RawStdEncoding,
		base64.URLEncoding,
		base64.RawURLEncoding,
	} {
		if b, err := enc.DecodeString(compact); err == nil && len(b) > 0 {
			return string(b), nil
		}
	}
	return "", fmt.Errorf("not base64")
}

func parseShareURIs(text string) []map[string]any {
	out := make([]map[string]any, 0)
	for idx, rawLine := range strings.Split(text, "\n") {
		line := strings.TrimSpace(rawLine)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		u, err := url.Parse(line)
		if err != nil {
			continue
		}
		scheme := strings.ToLower(u.Scheme)
		name := strings.TrimSpace(u.Fragment)
		if decodedName, err := url.QueryUnescape(name); err == nil && decodedName != "" {
			name = decodedName
		}
		if name == "" {
			name = fmt.Sprintf("节点-%d", idx+1)
		}
		port, _ := strconv.Atoi(u.Port())
		host := u.Hostname()

		switch scheme {
		case "trojan":
			if host == "" || port == 0 {
				continue
			}
			q := u.Query()
			node := map[string]any{
				"name":     name,
				"type":     "trojan",
				"server":   host,
				"port":     port,
				"password": u.User.Username(),
				"udp":      true,
			}
			if sni := q.Get("sni"); sni != "" {
				node["sni"] = sni
			}
			if q.Get("allowInsecure") == "1" {
				node["skip-cert-verify"] = true
			}
			out = append(out, node)

		case "hysteria2", "hy2":
			if host == "" || port == 0 {
				continue
			}
			q := u.Query()
			node := map[string]any{
				"name":     name,
				"type":     "hysteria2",
				"server":   host,
				"port":     port,
				"password": u.User.Username(),
				"udp":      true,
			}
			if sni := q.Get("sni"); sni != "" {
				node["sni"] = sni
			}
			if q.Get("insecure") == "1" {
				node["skip-cert-verify"] = true
			}
			out = append(out, node)

		case "vless":
			if host == "" || port == 0 {
				continue
			}
			q := u.Query()
			node := map[string]any{
				"name":       name,
				"type":       "vless",
				"server":     host,
				"port":       port,
				"uuid":       u.User.Username(),
				"udp":        true,
				"tls":        q.Get("security") == "tls" || q.Get("security") == "reality",
				"network":    firstNonEmpty(q.Get("type"), "tcp"),
				"servername": firstNonEmpty(q.Get("sni"), host),
			}
			if flow := q.Get("flow"); flow != "" {
				node["flow"] = flow
			}
			if q.Get("security") == "reality" {
				node["reality-opts"] = map[string]any{
					"public-key": q.Get("pbk"),
					"short-id":   q.Get("sid"),
				}
				node["client-fingerprint"] = firstNonEmpty(q.Get("fp"), "chrome")
			}
			out = append(out, node)

		case "ss":
			if node := parseSSURI(u, name); node != nil {
				out = append(out, node)
			}

		case "socks5", "socks", "http", "https":
			if host == "" || port == 0 {
				continue
			}
			pw, _ := u.User.Password()
			proxyType := "socks5"
			if scheme == "http" || scheme == "https" {
				proxyType = "http"
			}
			node := map[string]any{
				"name":     name,
				"type":     proxyType,
				"server":   host,
				"port":     port,
				"username": u.User.Username(),
				"password": pw,
			}
			if scheme == "https" {
				node["tls"] = true
			}
			out = append(out, node)
		}
	}
	return out
}

func parseSSURI(u *url.URL, name string) map[string]any {
	host := u.Hostname()
	port, _ := strconv.Atoi(u.Port())
	userInfo := u.User.String()

	// SIP002 format: ss://base64(method:password)@host:port#name
	if host != "" && port > 0 && userInfo != "" {
		decoded := userInfo
		if b, err := tryBase64Decode(userInfo); err == nil {
			decoded = b
		} else if unesc, err := url.QueryUnescape(userInfo); err == nil {
			decoded = unesc
		}
		parts := strings.SplitN(decoded, ":", 2)
		if len(parts) == 2 {
			return map[string]any{
				"name":     name,
				"type":     "ss",
				"server":   host,
				"port":     port,
				"cipher":   parts[0],
				"password": parts[1],
				"udp":      true,
			}
		}
	}
	return nil
}

func splitUserLines(raw string) []string {
	out := make([]string, 0)
	replacer := strings.NewReplacer(",", "\n", ";", "\n", " ", "\n", "\r", "\n")
	for _, item := range strings.Split(replacer.Replace(raw), "\n") {
		d := strings.TrimSpace(strings.TrimPrefix(item, "*."))
		d = strings.TrimPrefix(d, ".")
		if d != "" && strings.Contains(d, ".") {
			out = append(out, d)
		}
	}
	return out
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}
