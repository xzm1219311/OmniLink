package core

import (
	"encoding/base64"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"testing"
)

// Real-world share-link forms for the protocols the core converter
// carries. Each link is decoded through the same entry point the app
// uses, checked field by field, and then passed through the core's own
// proxy parser, so a conversion the core itself would reject fails here.
func TestShareLinkProtocolFixtures(t *testing.T) {
	userinfo := base64.RawURLEncoding.EncodeToString(
		[]byte("aes-256-gcm:password"),
	)
	publicKey := base64.RawURLEncoding.EncodeToString(
		[]byte("0123456789abcdefghijklmnopqrstuv"),
	)
	vmessJSON := base64.StdEncoding.EncodeToString([]byte(`{
		"v": "2", "ps": "VMess WS", "add": "vm.example.com", "port": "443",
		"id": "11111111-2222-3333-4444-555555555555", "aid": "0",
		"scy": "auto", "net": "ws", "type": "none",
		"host": "cdn.example.com", "path": "/ws",
		"tls": "tls", "sni": "vm.example.com"
	}`))
	ssrInner := "ssr.example.com:443:auth_aes128_md5:aes-256-cfb:" +
		"tls1.2_ticket_auth:" +
		base64.RawURLEncoding.EncodeToString([]byte("ssr-password")) +
		"/?remarks=" +
		base64.RawURLEncoding.EncodeToString([]byte("SSR Node")) +
		"&protoparam=" +
		base64.RawURLEncoding.EncodeToString([]byte("proto-p")) +
		"&obfsparam=" +
		base64.RawURLEncoding.EncodeToString([]byte("obfs-p"))
	ssrLink := "ssr://" + base64.RawURLEncoding.EncodeToString(
		[]byte(ssrInner),
	)

	cases := []struct {
		name string
		link string
		want map[string]string
	}{
		{
			name: "ss with obfs plugin",
			link: fmt.Sprintf(
				"ss://%s@ss.example.com:8388/?plugin=%s#SS-Obfs",
				userinfo,
				url.QueryEscape(
					"obfs-local;obfs=tls;obfs-host=cdn.example.com",
				),
			),
			want: map[string]string{
				"name": "SS-Obfs", "type": "ss",
				"server": "ss.example.com", "port": "8388",
				"cipher": "aes-256-gcm", "password": "password",
				"plugin": "obfs",
				"plugin-opts.mode": "tls",
				"plugin-opts.host": "cdn.example.com",
			},
		},
		{
			name: "ss with v2ray-plugin",
			link: fmt.Sprintf(
				"ss://%s@ss.example.com:443/?plugin=%s#SS-V2Ray",
				userinfo,
				url.QueryEscape(
					"v2ray-plugin;mode=websocket;tls;"+
						"host=cdn.example.com;path=/ws",
				),
			),
			want: map[string]string{
				"name": "SS-V2Ray", "type": "ss",
				"server": "ss.example.com", "port": "443",
				"plugin": "v2ray-plugin",
				"plugin-opts.mode": "websocket",
				"plugin-opts.host": "cdn.example.com",
				"plugin-opts.path": "/ws",
				"plugin-opts.tls":  "true",
			},
		},
		{
			name: "vmess json websocket",
			link: "vmess://" + vmessJSON,
			want: map[string]string{
				"name": "VMess WS", "type": "vmess",
				"server": "vm.example.com", "port": "443",
				"uuid":     "11111111-2222-3333-4444-555555555555",
				"network":  "ws",
				"ws-opts.path": "/ws",
				"tls":        "true",
				"servername": "vm.example.com",
			},
		},
		{
			name: "vmess grpc",
			link: "vmess://11111111-2222-3333-4444-555555555555" +
				"@vm2.example.com:443?encryption=auto&security=tls" +
				"&type=grpc&serviceName=vm-grpc&sni=vm2.example.com" +
				"#VMess-gRPC",
			want: map[string]string{
				"name": "VMess-gRPC", "type": "vmess",
				"server": "vm2.example.com", "port": "443",
				"network": "grpc",
				"grpc-opts.grpc-service-name": "vm-grpc",
			},
		},
		{
			name: "vless reality vision",
			link: fmt.Sprintf(
				"vless://11111111-2222-3333-4444-555555555555"+
					"@vl.example.com:443?encryption=none&security=reality"+
					"&pbk=%s&sid=ab12&fp=chrome&sni=www.example.com"+
					"&type=tcp&flow=xtls-rprx-vision#VLESS-Reality",
				publicKey,
			),
			want: map[string]string{
				"name": "VLESS-Reality", "type": "vless",
				"server": "vl.example.com", "port": "443",
				"flow": "xtls-rprx-vision",
				"tls":  "true",
				"reality-opts.public-key": publicKey,
				"reality-opts.short-id":   "ab12",
				"servername":              "www.example.com",
			},
		},
		{
			name: "vless xhttp",
			link: "vless://11111111-2222-3333-4444-555555555555" +
				"@xh.example.com:443?encryption=none&security=tls" +
				"&type=xhttp&path=%2Fxh&host=cdn.example.com" +
				"&sni=xh.example.com#VLESS-XHTTP",
			want: map[string]string{
				"name": "VLESS-XHTTP", "type": "vless",
				"server": "xh.example.com", "port": "443",
				"network":       "xhttp",
				"xhttp-opts.path": "/xh",
				"xhttp-opts.host": "cdn.example.com",
			},
		},
		{
			name: "trojan websocket",
			link: "trojan://password@tr.example.com:443?security=tls" +
				"&type=ws&path=%2Fws&sni=tr.example.com#Trojan-WS",
			want: map[string]string{
				"name": "Trojan-WS", "type": "trojan",
				"server": "tr.example.com", "port": "443",
				"password":   "password",
				"network":    "ws",
				"ws-opts.path": "/ws",
				"sni":          "tr.example.com",
			},
		},
		{
			name: "hysteria2 salamander",
			link: "hysteria2://password@hy.example.com:443" +
				"?obfs=salamander&obfs-password=obfs-pw" +
				"&sni=hy.example.com#HY2",
			want: map[string]string{
				"name": "HY2", "type": "hysteria2",
				"server": "hy.example.com", "port": "443",
				"password":     "password",
				"obfs":         "salamander",
				"obfs-password": "obfs-pw",
				"sni":           "hy.example.com",
			},
		},
		{
			name: "tuic",
			link: "tuic://11111111-2222-3333-4444-555555555555:password" +
				"@tu.example.com:443?congestion_control=bbr" +
				"&udp_relay_mode=native&alpn=h3&sni=tu.example.com#TUIC",
			want: map[string]string{
				"name": "TUIC", "type": "tuic",
				"server": "tu.example.com", "port": "443",
				"uuid":     "11111111-2222-3333-4444-555555555555",
				"password": "password",
				"congestion-controller": "bbr",
				"udp-relay-mode":        "native",
				"alpn":                  "[h3]",
				"sni":                   "tu.example.com",
			},
		},
		{
			name: "ssr",
			link: ssrLink,
			want: map[string]string{
				"name": "SSR Node", "type": "ssr",
				"server": "ssr.example.com", "port": "443",
				"cipher":   "aes-256-cfb",
				"password": "ssr-password",
				"protocol": "auth_aes128_md5",
				"obfs":     "tls1.2_ticket_auth",
				"protocol-param": "proto-p",
				"obfs-param":     "obfs-p",
			},
		},
		{
			name: "mieru",
			link: "mierus://user:password@mi.example.com" +
				"?port=12345&protocol=TCP#Mieru",
			want: map[string]string{
				"type": "mieru",
				"server": "mi.example.com", "port": "12345",
				"transport": "TCP",
				"username":  "user",
				"password":  "password",
			},
		},
		{
			name: "anytls",
			link: "anytls://user:password@at.example.com:443" +
				"?sni=at.example.com&insecure=1#AnyTLS",
			want: map[string]string{
				"name": "AnyTLS", "type": "anytls",
				"server": "at.example.com", "port": "443",
				"username":         "user",
				"password":         "password",
				"sni":              "at.example.com",
				"skip-cert-verify": "true",
			},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			results := handleDecodeShareLinks(
				LinesParams{Lines: []string{tc.link}},
			)
			if len(results) != 1 || len(results[0]) != 1 {
				t.Fatalf("decoded %v proxies, want exactly 1", results)
			}
			proxy := results[0][0]
			for path, want := range tc.want {
				if got := fmt.Sprint(lookupField(proxy, path)); got != want {
					t.Errorf(
						"field %s = %q, want %q (proxy %v)",
						path, got, want, proxy,
					)
				}
			}
			issues := handleValidateProxies(
				ProxiesParams{Proxies: []map[string]any{proxy}},
			)
			if len(issues) > 0 {
				t.Errorf("core validation issues: %v", issues)
			}
		})
	}
}

// Proxy types that have no share-link form (or whose canonical form is a
// config entry) are validated in config form, through the same config
// load the core runs for subscription files. The shadowsocks entries use
// the exact shapes the app's own converters emit.
func TestValidateConfigNativeProtocolFixtures(t *testing.T) {
	wgPrivate := base64.StdEncoding.EncodeToString(
		[]byte("0123456789abcdefghijklmnopqrstuv"),
	)
	wgPublic := base64.StdEncoding.EncodeToString(
		[]byte("abcdefghijklmnopqrstuvwxyz012345"),
	)
	doc := fmt.Sprintf(`proxies:
  - {name: Snell, type: snell, server: sn.example.com, port: 443, psk: psk-secret, version: 3}
  - {name: SSH, type: ssh, server: ssh.example.com, port: 22, username: root, password: pw}
  - {name: Mieru, type: mieru, server: mi.example.com, port: 12345, transport: TCP, username: user, password: pass}
  - {name: SSR, type: ssr, server: ssr.example.com, port: 443, cipher: aes-256-cfb, password: pw, protocol: auth_aes128_md5, obfs: tls1.2_ticket_auth, protocol-param: pp, obfs-param: op}
  - name: WG
    type: wireguard
    server: wg.example.com
    port: 51820
    ip: 172.16.0.2
    private-key: %s
    public-key: %s
    allowed-ips: ['0.0.0.0/0']
    udp: true
  - name: SS-V2Ray
    type: ss
    server: ss.example.com
    port: 443
    cipher: aes-128-gcm
    password: pw
    plugin: v2ray-plugin
    plugin-opts: {mode: websocket, tls: true, host: cdn.example.com, path: /ws}
  - name: SS-ShadowTLS
    type: ss
    server: ss2.example.com
    port: 8443
    cipher: aes-128-gcm
    password: pw
    plugin: shadow-tls
    plugin-opts: {host: front.example.com, password: stls-secret, version: 3}
`, wgPrivate, wgPublic)

	path := filepath.Join(t.TempDir(), "config.yaml")
	if err := os.WriteFile(path, []byte(doc), 0o644); err != nil {
		t.Fatal(err)
	}
	if issue := handleValidateConfig(PathParams{Path: path}); issue != nil {
		t.Fatalf("core rejected the fixture config: %s", *issue)
	}
}

// OpenVPN entries carry PEM material, so this fixture goes through the
// per-proxy parser with mappings instead of a YAML document. The
// certificates are throwaway test material generated for this fixture.
func TestValidateProxiesOpenVPNFixture(t *testing.T) {
	proxy := map[string]any{
		"name":     "OVPN",
		"type":     "openvpn",
		"server":   "ovpn.example.com",
		"port":     1194,
		"proto":    "udp",
		"username": "user",
		"password": "pass",
		"ca":       fixtureCAPEM,
		"cert":     fixtureClientCertPEM,
		"key":      fixtureClientKeyPEM,
	}
	issues := handleValidateProxies(
		ProxiesParams{Proxies: []map[string]any{proxy}},
	)
	if len(issues) > 0 {
		t.Fatalf("core validation issues: %v", issues)
	}
}

const fixtureCAPEM = `-----BEGIN CERTIFICATE-----
MIIDGTCCAgGgAwIBAgIUOAMjI6Jg1hN6cpxlD4b5MscG4eswDQYJKoZIhvcNAQEL
BQAwHDEaMBgGA1UEAwwRbGlua2NoYWluLXRlc3QtY2EwHhcNMjYxMjA2MjEwOTA0
WhcNMzYxMjAzMjEwOTA0WjAcMRowGAYDVQQDDBFsaW5rY2hhaW4tdGVzdC1jYTCC
ASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBALVcVMO1vp11s6o1tCQ+zgRs
0cUxBPsne0ecx8am+4WW6iFsaJL6I1WMRX9hyTTP/wCAgBkmb1HA3Vq9V7tPMgQc
06HmYA8EQKrXFQWPObmCv6vy2w0GCsXm/XVi39xn6yD1vIm1tzsCL4dMhQX6YyH7
ETlSGLRjXGyb693+7vNmU9lLMiRl2Q+b3ABccCgT4DNvzrl1Q2PsKwKe1SGpJAqk
MoqwgFK6iLh1mJzxwtNrmlzvV+zpvVSK33GD9RrsW+/GW6nFRKAwb91wxfswkwEg
7D5FpVm3jJme0k1YT24NcX7nYkW+Vq426umrprPHD952Xd9fGIvvogS5z17eE9cC
AwEAAaNTMFEwHQYDVR0OBBYEFD1fvdNti20yYWPwff8vA2NmqlSnMB8GA1UdIwQY
MBaAFD1fvdNti20yYWPwff8vA2NmqlSnMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZI
hvcNAQELBQADggEBAH73wiqW5sfo79BTE/tqzUR6ueg07Wyu3cMGjURFIS6othlU
zPDyG/2cdDpe/m8barzKM6+VDWc+KG0tydCdqHp1uxJZoEUN9wRSgHV4FJh7JChN
ne+IfOJZu+IEwoHrRzKXE7gkQ2qRwRKwF6nXwrTqnxDKCz1OQRVkT80YmHjl9ufS
URKF8boU7q9BbiOR5702Wkvfjh15o3Roh0GsZTVvpI5j3ICYn5UsY/+0teHOfjuG
4g05IjEdJylrLWVOn2Xx8RH153rim+HmaeUnKsnz7bwheFFwNiXfFvG5w0+dHk4B
1pEAfToAnxCBLObMGZIxYzu2UMAGJbSj+A/1NEk=
-----END CERTIFICATE-----`

const fixtureClientCertPEM = `-----BEGIN CERTIFICATE-----
MIICwzCCAasCFGSymr7LW8tjynTtr6K/IXGFpXxRMA0GCSqGSIb3DQEBCwUAMBwx
GjAYBgNVBAMMEWxpbmtjaGFpbi10ZXN0LWNhMB4XDTI2MTIwNjIxMDkwNFoXDTM2
MTIwMzIxMDkwNFowIDEeMBwGA1UEAwwVbGlua2NoYWluLXRlc3QtY2xpZW50MIIB
IjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAyvdTDEjSSS+i6RWTOJ5WU2+D
sBlxjUux6ILJnwt+mX6pdtdHvUTXLdzGZTJ//mifWkqjJMNSVP4iccPauQeKu6kw
p+4+RxTNHjU1jzpjr/eQn3o+FrdqPXp4WIk4L912uEIX/JyXbfhcp67LcaKbhKmd
2VXJwww1xwcDqt8w7PCAzPNFxfvMzM9GA0DVvEz5VZxGfxERgz6J/Tm0X3oDmdBF
UYDgjWtwmeV7J+bouXQNxyWaaB+o+9lMUQ4HSb8KqmEwjBD4MQO+hwg1w8iNCk2c
0Z8njeRFp6rkibLGLdKfED7l5U3HmmYnjKO7IVJcsPmLs957NDBdUhb1weq54wID
AQABMA0GCSqGSIb3DQEBCwUAA4IBAQAjS1lrG4mLsIATB2rnDQwcgA8V46a1y2kT
wjc0wKGzdqAlJeJieGGsrXwrUAqTxzwagEUMF10hXknQBlwMEPKHPmdgPYH3zMAp
LzXLfKksEFFb/ipaCarDm47HsLdWd/ROsReaWq0DvVjzN/C4CgG/j2mprXyU9QLk
OrQEUiz/rUP3qN4w817aNf46j33uWRBnm9QG9wAGsmd22WKkERNdLUqgTaJPkCk1
d9vuhBmUTvOvIA3E/tXQ/PzfZEYl7m1suB6BdZIlErLM3mARubz1JdEQXCJuxoIL
qeBY5z1oM2f4H6rcMEOt1zZpvf5otK/1e3OXiv7dV+AcboPTQwoo
-----END CERTIFICATE-----`

const fixtureClientKeyPEM = `-----BEGIN PRIVATE KEY-----
MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQDK91MMSNJJL6Lp
FZM4nlZTb4OwGXGNS7HogsmfC36Zfql210e9RNct3MZlMn/+aJ9aSqMkw1JU/iJx
w9q5B4q7qTCn7j5HFM0eNTWPOmOv95Cfej4Wt2o9enhYiTgv3Xa4Qhf8nJdt+Fyn
rstxopuEqZ3ZVcnDDDXHBwOq3zDs8IDM80XF+8zMz0YDQNW8TPlVnEZ/ERGDPon9
ObRfegOZ0EVRgOCNa3CZ5Xsn5ui5dA3HJZpoH6j72UxRDgdJvwqqYTCMEPgxA76H
CDXDyI0KTZzRnyeN5EWnquSJssYt0p8QPuXlTceaZieMo7shUlyw+Yuz3ns0MF1S
FvXB6rnjAgMBAAECggEAO3+9bMB8RNAeJc4ZVmO0UslCBYGv9AfYo5yTlng8KKsk
6p25fhaMLfmmf0wKkX4CGOoAYWqQ3DGTz13m5I79cH3ssY3528SRTOW0ScSILLGa
R+YCBY7HKjaYyPuQ6Rc3ElTtyzPsgGRqZQ2svic5B+7hQzEO8IrHyQyZWqILKang
5nPRBK+ezhxIbLOfm5Qs8M17YQVyFmDBJf+7f1TsBLKNYmPJ0zbFvPRNKqRGKTyT
FmEUsGPkwYkAWPNAv+wbYg8DruWZGgDon20G6B7qZ+fE3D6EK6K3P3CEW8+r/i+/
zHigrCEAoBW/nQJCGahhY6ouYztJ4IAyVqwiurUpIQKBgQD+RKv+DCNb08kfEMKC
eCcIyiQ0HQKm7PHw60APvbaGztfC/OqJnlXWhBfFUfXfiNmhZIMtdAnAfAs2dbm+
Yp4nywbLcmOymkQFsRvgGmoPEOA7/J8M4u3ffUUybFd9QqCNWELtizTQM1z8CuMx
3cRAL51ZIfnI1Juwh6A45WNpRwKBgQDMWTR46klkDRO1uZGCVzuE60Uq+WrZuFHv
KpaJ1Z5z3sOblQLoq2KpOdxJRxQLFqm3Vsy0dmV4SJ23mKf/F+L1+nNsN4+jFRiy
s6EY4mA3ok5Y8YYzlWQNVsye7BthdxyQFxDZNvNTmNb3ISXDydaPC+SC+xXTGjW1
tQEV/pa4hQKBgQDfsBw7IASPSU77NGxaCUgV1HdrHUZzAaqLDvrJnlWQXTG1iXjv
3sqXMJgU8FjE8Yi8EkfQ2e+mVbori///PJT0Xwk4PAb3Xf2PoFLsoXBCls8eFsz5
sj4gSf1xMZz6Rn4mOsqOXdP1gepAlXdwLC/1Y64iduBfTKM29un+g9ckCwKBgE3j
opCEHL06Ds0xkjjwLwuW8aJTt1qNWw2iWgbnmaHowv5GafltegmuuDxmD0m6ta3g
M96FUl/qrdMRKNeery+66svQ0bsDi4px1XG6t5n9D4fvZ4u54Y0EDLJ2pGkeEZEK
ea2RuGWg2C8SP2bFRDb5/Xu/YK46S0abW3Kau7BRAoGBAOOuRqPWU02WwVMQ1eZ9
SeNLs5zU4hWn4KAFiF5ZGFhntzh397rqx3WxEhBBfhwRx5bWUtnPxWJH07UNHpFw
RpGQSVcax1LGXqI6KQQ4gCaX8z5fGTcmwo3b7llwcZedhoY64M0Qd3lSJP0k8tSS
xldT18xl05FWENpK/AlfFY8R
-----END PRIVATE KEY-----`
