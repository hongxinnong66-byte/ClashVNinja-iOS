package ninjacore

import (
    "encoding/json"
    "reflect"
    "testing"
    "gopkg.in/yaml.v3"
)

func TestSwitch(t *testing.T) {
    req:=relayBuildRequest{Mode:"rule",Profile:"default"}
    compile:=func() map[string]any {
        input,_:=json.Marshal(req)
        r,e:=buildRelayInternal(string(input))
        if e!=nil {t.Fatal(e)}
        var doc map[string]any
        if e=yaml.Unmarshal([]byte(r.GeneratedConfigYAML),&doc);e!=nil{t.Fatal(e)}
        return doc
    }
    first:=compile()
    req.Profile="rules"
    req.Source="- MATCH,REJECT"
    second:=compile()
    if !reflect.DeepEqual(second["rules"],[]any{"MATCH,REJECT"}) || !reflect.DeepEqual(second["proxy-groups"],first["proxy-groups"]) {t.Fatal("rules merge")}
    req.Profile="full"
    req.Source="rules: ['MATCH,DIRECT']\nallow-lan: true\nexternal-controller: ':8080'\ntun: {enable: true}"
    third:=compile()
    if third["proxy-groups"]!=nil || third["tun"]!=nil || third["allow-lan"]!=false || third["external-controller"]!="127.0.0.1:9090" {t.Fatal("profile isolation")}
    req.Profile="default"
    if !reflect.DeepEqual(compile(),first) {t.Fatal("default changed")}
    for _, source:=range []string{"","rules: [","rules: []","rules: [5]","rules: [bad]","rules: ['MATCH,DIRECT']\n---\nrules: []"} {
        req.Profile="rules"
        req.Source=source
        input,_:=json.Marshal(req)
        if _,err:=buildRelayInternal(string(input));err==nil {t.Fatal("accepted malformed YAML")}
    }
}

func TestDNS(t *testing.T) {
    r:=relayBuildRequest{DNSOverride:"nameserver: [1.1.1.1]"}
    b,_:=json.Marshal(r)
    if _,err:=buildRelayInternal(string(b));err!=nil{t.Fatal(err)}
    r.DNSOverride="bad: true"
    b,_=json.Marshal(r)
    if _,err:=buildRelayInternal(string(b));err==nil{t.Fatal("missing nameserver")}
}
