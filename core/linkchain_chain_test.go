package core

import (
	"os"
	"path/filepath"
	"testing"
)

// Chain configs in exactly the shape the Dart chain generator emits:
// hop 1 nodes dial directly, later hops are clones whose dialer-proxy
// names the previous hop's select wrapper, each wrapper's first member
// is its url-test subgroup, and the last hop forms CHAIN-OUT. Each
// document goes through the same config validation the core runs for
// profile files, so a generated shape the core would reject fails here.
func TestValidateChainConfigFixtures(t *testing.T) {
	cases := map[string]string{
		"two hop":   chainFixtureTwoHop,
		"three hop": chainFixtureThreeHop,
		"five hop":  chainFixtureFiveHop,
	}
	for name, doc := range cases {
		t.Run(name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "config.yaml")
			if err := os.WriteFile(path, []byte(doc), 0o644); err != nil {
				t.Fatal(err)
			}
			if issue := handleValidateConfig(PathParams{Path: path}); issue != nil {
				t.Fatalf("core rejected the %s chain fixture: %s", name, *issue)
			}
		})
	}
}

const chainFixtureTwoHop = `proxies:
  - {name: R1, type: ss, server: r1.example.com, port: 8388, cipher: aes-128-gcm, password: pw}
  - {name: R2, type: ss, server: r2.example.com, port: 8388, cipher: aes-128-gcm, password: pw}
  - {name: "L1 ⟵链", type: ss, server: l1.example.com, port: 443, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP1}
  - {name: "L2 ⟵链", type: ss, server: l2.example.com, port: 443, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP1}
proxy-groups:
  - {name: HOP1-AUTO, type: url-test, proxies: [R1, R2], url: "https://www.gstatic.com/generate_204", interval: 180, tolerance: 100}
  - {name: HOP1, type: select, proxies: [HOP1-AUTO, R1, R2]}
  - {name: CHAIN-AUTO, type: url-test, proxies: ["L1 ⟵链", "L2 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 300, tolerance: 200}
  - {name: CHAIN-OUT, type: select, proxies: [CHAIN-AUTO, "L1 ⟵链", "L2 ⟵链"]}
rules:
  - MATCH,CHAIN-OUT
`

const chainFixtureThreeHop = `proxies:
  - {name: R1, type: ss, server: r1.example.com, port: 8388, cipher: aes-128-gcm, password: pw}
  - {name: "M1 ⟵链", type: ss, server: m1.example.com, port: 8388, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP1}
  - {name: "L1 ⟵链", type: ss, server: l1.example.com, port: 443, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP2}
proxy-groups:
  - {name: HOP1-AUTO, type: url-test, proxies: [R1], url: "https://www.gstatic.com/generate_204", interval: 180, tolerance: 100}
  - {name: HOP1, type: select, proxies: [HOP1-AUTO, R1]}
  - {name: HOP2-AUTO, type: url-test, proxies: ["M1 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 300, tolerance: 200}
  - {name: HOP2, type: select, proxies: [HOP2-AUTO, "M1 ⟵链"]}
  - {name: CHAIN-AUTO, type: url-test, proxies: ["L1 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 600, tolerance: 300}
  - {name: CHAIN-OUT, type: select, proxies: [CHAIN-AUTO, "L1 ⟵链"]}
rules:
  - MATCH,CHAIN-OUT
`

const chainFixtureFiveHop = `proxies:
  - {name: N1, type: ss, server: n1.example.com, port: 1001, cipher: aes-128-gcm, password: pw}
  - {name: "N2 ⟵链", type: ss, server: n2.example.com, port: 1002, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP1}
  - {name: "N3 ⟵链", type: ss, server: n3.example.com, port: 1003, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP2}
  - {name: "N4 ⟵链", type: ss, server: n4.example.com, port: 1004, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP3}
  - {name: "N5 ⟵链", type: ss, server: n5.example.com, port: 1005, cipher: aes-128-gcm, password: pw, dialer-proxy: HOP4}
proxy-groups:
  - {name: HOP1-AUTO, type: url-test, proxies: [N1], url: "https://www.gstatic.com/generate_204", interval: 180, tolerance: 100}
  - {name: HOP1, type: select, proxies: [HOP1-AUTO, N1]}
  - {name: HOP2-AUTO, type: url-test, proxies: ["N2 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 300, tolerance: 200}
  - {name: HOP2, type: select, proxies: [HOP2-AUTO, "N2 ⟵链"]}
  - {name: HOP3-AUTO, type: url-test, proxies: ["N3 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 600, tolerance: 300}
  - {name: HOP3, type: select, proxies: [HOP3-AUTO, "N3 ⟵链"]}
  - {name: HOP4-AUTO, type: url-test, proxies: ["N4 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 600, tolerance: 300}
  - {name: HOP4, type: select, proxies: [HOP4-AUTO, "N4 ⟵链"]}
  - {name: CHAIN-AUTO, type: url-test, proxies: ["N5 ⟵链"], url: "https://www.gstatic.com/generate_204", interval: 600, tolerance: 300}
  - {name: CHAIN-OUT, type: select, proxies: [CHAIN-AUTO, "N5 ⟵链"]}
rules:
  - MATCH,CHAIN-OUT
`
