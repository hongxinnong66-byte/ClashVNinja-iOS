package ninjacore

import (
	"bytes"
	"compress/flate"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"hash/crc32"
	"io"
	"sort"
	"strconv"
	"strings"
)

const (
	deobfAlpha36 = "0123456789abcdefghijklmnopqrstuvwxyz"
	deobfAlpha69 = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ@#$%^&*"
	deobfPassKey = "ninja-pass-info"
)

type parsedPassInfo struct {
	Set     map[string]any   `json:"set"`
	Replace []map[string]any `json:"replace"`
}

// deobfuscateNinjaSubscription decodes MUNIUCLOUD / Ninja 2.0 obfuscated nodes
// (including 5-char `cname01a-` / `cname01b-` prefixes, nodes without raw `tls: true`,
// `#!PASS-INFO` transport/pass layer injection, and `node_password` -> `node-password` normalization).
func deobfuscateNinjaSubscription(proxies []map[string]any, rawText string) {
	hasNinja := false
	for _, p := range proxies {
		t := strings.ToLower(strings.TrimSpace(strField(p, "type")))
		if t != "ninja" {
			continue
		}
		hasNinja = true
		if looksObfuscatedNinjaServer(strField(p, "server")) {
			_ = decodeSingleNinjaProxy(p)
		}
		normalizeNinjaNodePassword(p)
	}
	if !hasNinja {
		return
	}

	if info, ok := decodePassInfoComment(rawText); ok {
		for _, p := range proxies {
			if strings.ToLower(strings.TrimSpace(strField(p, "type"))) != "ninja" {
				continue
			}
			for k, v := range info.Set {
				p[k] = v
			}
			curServer := strField(p, "server")
			for _, r := range info.Replace {
				matchMap, _ := r["match"].(map[string]any)
				replMap, _ := r["replace"].(map[string]any)
				if matchMap != nil && replMap != nil && strField(matchMap, "server") == curServer {
					for k, v := range replMap {
						p[k] = v
					}
				}
			}
			normalizeNinjaNodePassword(p)
		}
	}
}

func normalizeNinjaNodePassword(p map[string]any) {
	if v := strField(p, "node_password"); v != "" {
		if strField(p, "node-password") == "" {
			p["node-password"] = v
		}
		delete(p, "node_password")
	}
}

func looksObfuscatedNinjaServer(server string) bool {
	dot := strings.IndexByte(server, '.')
	if dot < 4 {
		return false
	}
	label := server[:dot]
	dash := strings.IndexByte(label, '-')
	if dash < 3 || dash+1 >= len(label) {
		return false
	}
	tag := label[dash-3 : dash]
	switch tag {
	case "01a", "01b", "01c", "02a", "02b", "02c":
		return true
	default:
		return false
	}
}

func decodeSingleNinjaProxy(m map[string]any) error {
	pwd := strField(m, "password")
	server := strField(m, "server")
	rawPort, ok := intField(m, "port")
	if pwd == "" || server == "" || !ok {
		return fmt.Errorf("missing fields")
	}

	nodePwd := strField(m, "node_password")
	if nodePwd == "" {
		nodePwd = strField(m, "node-password")
	}
	if nodePwd == "" {
		return fmt.Errorf("missing node password")
	}

	dot := strings.IndexByte(server, '.')
	if dot < 0 {
		return fmt.Errorf("bad host")
	}
	label, rest := server[:dot], server[dot+1:]
	dash := strings.IndexByte(label, '-')
	if dash < 3 {
		return fmt.Errorf("bad label")
	}
	key := label[dash+1:]
	tag := label[dash-3 : dash] // Fixes upstream hardcoded label[4:7] bug on `cname01a-` prefixes

	a36 := shuffleAlphabet(deobfAlpha36, pwd)
	a69 := shuffleAlphabet(deobfAlpha69, pwd)

	decodedPwd, err := baseNToBytes(nodePwd, a69)
	if err != nil {
		return err
	}
	pt, err := rawInflate(xorBytesWithKey(decodedPwd, key))
	if err != nil {
		return err
	}
	sep := bytes.IndexByte(pt, 0x1f)
	if sep < 0 {
		return fmt.Errorf("invalid payload separator")
	}
	realNodePwd := string(pt[:sep])
	rest2 := string(pt[sep+1:])
	field2, tail := rest2, ""
	if idx := strings.IndexByte(rest2, '#'); idx >= 0 {
		field2, tail = rest2[:idx], rest2[idx+1:]
	}
	mul, _ := strconv.Atoi(field2)
	xorKey := pwd + ":" + strconv.Itoa(rawPort)

	hostPart, err := decodeObfHost(tag, key+tail, a36, xorKey, pwd, rawPort)
	if err != nil {
		return err
	}
	fullHost := hostPart
	if rest != "" {
		fullHost = hostPart + "." + rest
	}

	m["server"] = strings.ToLower(fullHost)
	m["port"] = unmapNinjaPort(rawPort, pwd, 10000, 20000, mul)
	m["node-password"] = realNodePwd
	delete(m, "node_password")
	delete(m, "tls")
	return nil
}

func decodeObfHost(tag, cand string, a36 []byte, xorKey, pwd string, rawPort int) (string, error) {
	raw, err := baseNToBytes(cand, a36)
	if err != nil {
		return "", err
	}
	switch tag {
	case "01a", "01b":
		return string(xorBytesWithKey(raw, xorKey)), nil
	case "01c":
		b, err := rawInflate(xorBytesWithKey(raw, xorKey))
		if err != nil {
			return "", err
		}
		return string(b), nil
	case "02a":
		if len(raw) != 4 {
			return "", fmt.Errorf("invalid ipv4 length")
		}
		v := binary.BigEndian.Uint32(raw) ^ crc32.ChecksumIEEE([]byte(pwd)) ^ uint32(rawPort)
		return fmt.Sprintf("%d.%d.%d.%d", byte(v>>24), byte(v>>16), byte(v>>8), byte(v)), nil
	case "02b", "02c":
		return strings.ToLower(string(xorBytesWithKey(raw, xorKey))), nil
	default:
		return "", fmt.Errorf("unsupported tag %s", tag)
	}
}

func decodePassInfoComment(rawText string) (*parsedPassInfo, bool) {
	for _, line := range strings.Split(rawText, "\n") {
		idx := strings.Index(line, "#!PASS-INFO")
		if idx < 0 {
			continue
		}
		b64 := strings.TrimSpace(line[idx+len("#!PASS-INFO"):])
		if b64 == "" {
			continue
		}
		decoded, err := base64.StdEncoding.DecodeString(b64)
		if err != nil {
			continue
		}
		var info parsedPassInfo
		if err := json.Unmarshal(xorBytesWithKey(decoded, deobfPassKey), &info); err != nil {
			continue
		}
		return &info, true
	}
	return nil, false
}

func shuffleAlphabet(alpha, salt string) []byte {
	type item struct {
		ch  byte
		sum [32]byte
	}
	list := make([]item, len(alpha))
	for i := 0; i < len(alpha); i++ {
		list[i] = item{
			ch:  alpha[i],
			sum: sha256.Sum256([]byte(salt + "|" + string(alpha[i]))),
		}
	}
	sort.SliceStable(list, func(i, j int) bool {
		return bytes.Compare(list[i].sum[:], list[j].sum[:]) < 0
	})
	out := make([]byte, len(list))
	for i, it := range list {
		out[i] = it.ch
	}
	return out
}

func baseNToBytes(s string, alpha []byte) ([]byte, error) {
	if s == "" {
		return nil, fmt.Errorf("empty input")
	}
	lookup := make(map[byte]int, len(alpha))
	for i, c := range alpha {
		lookup[c] = i
	}
	base := len(alpha)
	acc := []byte{0}
	for i := 0; i < len(s); i++ {
		d, ok := lookup[s[i]]
		if !ok {
			return nil, fmt.Errorf("invalid char %q", s[i])
		}
		carry := d
		for j := 0; j < len(acc); j++ {
			v := int(acc[j])*base + carry
			acc[j] = byte(v & 0xff)
			carry = v >> 8
		}
		for carry > 0 {
			acc = append(acc, byte(carry&0xff))
			carry >>= 8
		}
	}
	for len(acc) > 1 && acc[len(acc)-1] == 0 {
		acc = acc[:len(acc)-1]
	}
	out := make([]byte, len(acc))
	for i := range acc {
		out[i] = acc[len(acc)-1-i]
	}
	return out, nil
}

func xorBytesWithKey(data []byte, key string) []byte {
	k := sha256.Sum256([]byte(key))
	out := make([]byte, len(data))
	for i := range data {
		out[i] = data[i] ^ k[i&0x1f]
	}
	return out
}

func rawInflate(b []byte) ([]byte, error) {
	r := flate.NewReader(bytes.NewReader(b))
	defer r.Close()
	return io.ReadAll(r)
}

func unmapNinjaPort(port int, salt string, lo, hi, mul int) int {
	crc := int(crc32.ChecksumIEEE([]byte(salt)))
	if lo > hi {
		lo, hi = hi, lo
	}
	span := hi - lo + 1
	v := span*mul + (port - lo) - crc
	if v < 0 {
		v = 0
	}
	if v > 0xffff {
		v &= 0xffff
	}
	return v
}

func strField(m map[string]any, key string) string {
	if v, ok := m[key]; ok {
		if s, ok := v.(string); ok {
			return s
		}
	}
	return ""
}

func intField(m map[string]any, key string) (int, bool) {
	v, ok := m[key]
	if !ok {
		return 0, false
	}
	switch n := v.(type) {
	case int:
		return n, true
	case int64:
		return int(n), true
	case float64:
		return int(n), true
	case string:
		i, err := strconv.Atoi(n)
		return i, err == nil
	default:
		return 0, false
	}
}
