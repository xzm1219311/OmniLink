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
MIIDGTCCAgGgAwIBAgIUBbx7yt9rPJZaLVo5XloI2c5XKG4wDQYJKoZIhvcNAQEL
BQAwHDEaMBgGA1UEAwwRbGlua2NoYWluLXRlc3QtY2EwHhcNMjYxMjA2MTUzOTA3
WhcNMzYxMjAzMTUzOTA3WjAcMRowGAYDVQQDDBFsaW5rY2hhaW4tdGVzdC1jYTCC
ASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAL8qSZfTK4cuOoiK4mb9gYdU
0Cg3QTC4pfN8VgCySQhnarVRyyVpffIxWbCpTNw95m4cQZrUs/pN842a8c7pTcrh
I/hYzrqolHIuRKWJXMtMUUb7QD+iasnHw/l1xO6QiLA+2ueHRSR2aSN80d2bfFHv
A64g0k5UeCzmsfKHyD+EDqKgmqw9wJmCnbtLnSy+iEFgeXZxeX2OLxA7WPOzOZsD
noxwqtfcxpQOhkZF7UQGcaAJSfg9q2GxLni9q7Ufr+SZaiaO41HLWHRn08Es3zvl2
yfZ5lrswNQwfNuFyjsLQd8YH98txpXUi5/GrsG6MIfeetKLxujy1Yzqfh1JLlW0C
AwEAAaNTMFEwHQYDVR0OBBYEFOfU3xZKMURICVANhjZzESzTNcn6MB8GA1UdIwQY
MBaAFOfU3xZKMURICVANhjZzESzTNcn6MA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZI
hvcNAQELBQADggEBAI+ac+b0vaWLQ1tRHjCrlayQKaRB7fxrQSkjGEE2yH2jSoBw
T051YeiTpNdtJZHC5jOxEp2bXubzngQZoFSFNfwuA2jyf7trt9152Rp9EhjSQvkx
yb94u3sr9oqXa7vrJ2CdcDG7uZrk2CytoCOjqwCw9SfPiD7GcHTeySNaqH/P1mU6
X+RXCle9dPb1ItWcnIEGEeYNaaMJuMGwRC9zy+pPV1qqonaurnqi32tzX51XI7D2
E8W8ZzyewBf8W6PSwW4ouzWvDHZpPCDAf+ECLxdEvkCWsaqHoW79vvMBBsBpkqNG
ESBuxlFO6ZyyXwdtBfgaTfuPWZczzLdIQaZn4Lg=
-----END CERTIFICATE-----
`

const fixtureClientCertPEM = `-----BEGIN CERTIFICATE-----
MIICtDCCAZwCFB/V3xx5anOdBePY9aYCaE1iAbBCMA0GCSqGSIb3DQEBCwUAMBwx
GjAYBgNVBAMMEWxpbmtjaGFpbi10ZXN0LWNhMB4XDTI2MTIwNjE1MzkwOFoXDTM2
MTIwMzE1MzkwOFowETEPMA0GA1UEAwwGY2xpZW50MIIBIjANBgkqhkiG9w0BAQEF
AAOCAQ8AMIIBCgKCAQEAwJOnBS9KjlNy3N1yMe5PsljMH5shO/aNDJpcqsibRnhz
dvDfClhLSP3T30k3PTXHxotUXUH37FjYSeCTW3cA5W4jizMY9pscnfoXp3udkDq
TMYNzTBCy+wypc4RKJu2PxCiKY/+k9xDY36ZnKAB1Flpkf3VL+oUuWcwDpPyTUCZ
ZA4UOg9J+kKFAseW3HcsKEj1xCRHy2ro0xgwsyNGi9H0CmMLL5pXsrGHTx/Yvp9n
hU1bQI5muqCBQpZE5euLgrs5K2JrfqpXd6qhpOsYGOvN0tidDcvPZE51yPl+qR9l
Wa09wMRNISaHXhiK9oNFTT2hyiOv8O+V6ds5L/yqZQIDAQABMA0GCSqGSIb3DQEB
CwUAA4IBAQCfS5Wyao+qnAv7/nDJFEa8gYNumBP0NPYLmJxhXnoZyKSZjClibhmv
lbzPhIXZOQO2HIJLeYhbV6gxa7NbaUAD/OlILzMkWfd3098zb1ky5lwS8Y5uwdsz
Hq/E8nN+kWmqMCaJ5GjvkY8w3OufSWYyVUzwRvEGRNm4IqnFwNhJdKf+b4+4GtqT
/lzdW0Cnn5iycwDvKOGAUCAe2JSFuRViaYbl6h3FvvAPjrctLcd2vP73bV5tlyiw
jRym4aci4NcX7IQyi2hqog97xU+y3JlXaApqIpANS3FS4nen/egw9fKc+Im+HHyK
wcvgPPCKmWkeTk0vHqN2yU1NRbuAlbsk
-----END CERTIFICATE-----
`

const fixtureClientKeyPEM = `-----BEGIN PRIVATE KEY-----
MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQDAk6cFL0qOU3Lc
3XIx7k+yWMwfmyE79o0MmlyqyJtGeHN28N8KWEtI/dPfSTc9NcfGi1RdQffsWNhJ
4JNbdwDlbiOLMxj2mxyd+helje52QOpMxg3NMELL7DKlzhEom7Y/EKIpj/6T3ENj
fpmcoAHUWWmR/dUv6hS5ZzAOk/JNQJlkDhQ6D0n6QoUCx5bcdywoSPXEJEfLaujT
GDCzI0aL0fQKYwsvmleysYdPH9i+n2eFTVtAjma6oIFClkTl64uCuzkrYmt+qld3
qqGk6xgY683S2J0Ny89kTnXI+X6pH2VZrT3AxE0hJodeGIr2g0VNPaHKI6/w75Xp
2zkv/KplAgMBAAECggEAFhnL6P0qrAdZLw5OAPt104S71mO+Dmzm9puPh30SzuVb
cPrHSh9kcnnI8z7qk0CFDxzl33cG7i2rEt1uY+iWJn57n0nLs1+NSvcM+C+//nvI
N+vh4RrJC7CthlhOIVAve/Dbf3QaVhtI85XvqKk3VIi3ZC0SppdRbg6w1fd2LxXH
qk9nYK4ExUqh2GaFGhFPZAqVb88KNGs0okkhmYS+zckhp9Ozq7ASxDeGBKDWhW1S
rnyqcJJGM/dEtrPS4xlScMtp6JpAdBgBGAz5FjKQPk4R8AxxRsYXapbHxGHMxYlX
PKzvcR9DMa6XS8NYeawzeZJ7iGCClYR23sCDU6UokQKBgQD9pp5rAqQ1rrz0khNa
Ss68Sw6tUrD4F9lx9Gc5hd48DaMQBUmW5z9+tvxLiiq779jYexmgfMfFkMr0S9ku
1yLRNg84KwagOWBkekzNfF2JRd3F/0S4swFicvY1CM4P//6jlJNzw5om2R19wwdf
/pgNRhL4QOAHZUEqFHNCjXSuFQKBgQDCXDujQdZMFFWPHJhPKsr+jUjM6x25oCuU
5Aaqc9vmB6KGSKIsCNnKLQJPf0E7ICVoSWwbDAvEIvw4DSAHQ0mSs72V51yMqBLp
5DgwEbnibGxDEEuLRdHqbBELTHercGj/2khoNR1F2A+s63Lp6AJTK++7eEuiAnW+
v6bpdzpvEQKBgQCqGA2r3P2ZMjBsIXjw17GC+yJAgG9EL1oV3LtMC8VXqB1tJN6Q
X0ppAvR1A5ZcqR5VLVemE4czqUEwSZy+mG40tXfHRrMOxuso9gqC0Z836q4plGDV
KtUG2+jW76yfdh+gOoYW31iELJxmNV7AtM3qOM+Hwpl43CGywjv4qTtRcQKBgANi
QbOM8OMwM3EjaU9viks2QH841LKnpDqaYbdT/w8ZMO4vk4s6uDf54qFpsMQLwjr3
lEdARXArv8JmEBmwRTalpHZYqdbVEkc6LvQ/SsIzawsb3ITXOVlgekd9FFRKx7k0
nrAZxKGzqkozazPBU1EJYcocxQxUCKLCiXBlIAJRAoGBAKkd9VvqbSByFDXY7Ehi
Qt4rCsfTctX/xatIEhQJdlE+Hk36JlblUTA7Hlyp8pSX3CKoVL5Ompkj+ea3kJcv
/jY60k41SDItdjhP/qKr/eDfhqbJk8GIAc0Hkojlrm7BWayKiBI/PM8/yVrJK7DT
qRG+C4LqTKKmxf4NQE4cbNWU
-----END PRIVATE KEY-----
`
