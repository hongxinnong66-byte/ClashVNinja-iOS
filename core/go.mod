module github.com/clashvninja/ios-core

go 1.24.0

require (
	github.com/metacubex/mihomo v0.0.0-00010101000000-000000000000
	golang.org/x/mobile v0.0.0-20250218145049-c468b43106f6
	gopkg.in/yaml.v3 v3.0.1
)

replace github.com/metacubex/mihomo => ./mihomo-ninja-src

replace google.golang.org/protobuf => github.com/metacubex/protobuf-go v0.0.0-20260306035419-7ceee0674686
