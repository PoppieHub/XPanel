package main

import (
	"fmt"
	"net/netip"
	"strings"
	"testing"
)

func r(s string) Range { x, _ := parseRange(s); return x }

func TestPrefixRange(t *testing.T) {
	if got := r("185.224.228.0/22").String(); got != "185.224.228.0-185.224.231.255" {
		t.Fatal(got)
	}
	if got := r("2a0c:a9c7:156::/48").String(); got != "2a0c:a9c7:156::-2a0c:a9c7:156:ffff:ffff:ffff:ffff:ffff" {
		t.Fatal(got)
	}
}

func TestRIPERange(t *testing.T) {
	if got := r("185.224.228.0-185.224.231.255"); got.String() != "185.224.228.0-185.224.231.255" || !got.Lo.IsValid() {
		t.Fatal(got)
	}
	if _, ok := parseRange("1.2.3.9-1.2.3.1"); ok {
		t.Fatal("reversed range")
	}
	if _, ok := parseRange("1.2.3.4-::1"); ok {
		t.Fatal("mixed families")
	}
}

func TestMergeAndSubtract(t *testing.T) {
	m := merge([]Range{r("10.0.1.0/24"), r("10.0.0.0/24"), r("10.0.0.128/25"), r("10.0.3.0/24")})
	if len(m) != 2 || m[0].String() != "10.0.0.0-10.0.1.255" {
		t.Fatal(m)
	}
	parts := subtract(r("1.2.3.0/24"), []Range{r("1.2.3.7")})
	if len(parts) != 2 || parts[0].String() != "1.2.3.0-1.2.3.6" || parts[1].String() != "1.2.3.8-1.2.3.255" {
		t.Fatal(parts)
	}
	if len(subtract(r("1.2.3.0/24"), []Range{r("1.0.0.0/8")})) != 0 {
		t.Fatal("covered range must vanish")
	}
	if !tooWide(r("1.0.0.0/7")) || tooWide(r("1.0.0.0/8")) {
		t.Fatal("tooWide")
	}
}

func lists() Lists {
	return Lists{Sources: map[string]SourceList{
		"rkn":  {Labels: []string{"CMU_GRCHC"}, Nets: [][2]any{{"185.224.228.0/24", float64(0)}, {"2a0c:a9c7:156::/48", float64(0)}}},
		"scan": {Labels: []string{"censys"}, Nets: [][2]any{{"167.94.138.0/24", float64(0)}}},
	}}
}

func TestRender(t *testing.T) {
	c := defaultConfig()
	keep := protected(&c, []string{"185.224.228.10"})
	e := elements(&c, lists(), keep, []int{22, 443}, []int{443})
	out := render(&c, e)
	for _, want := range []string{
		"delete table inet xpanel_scan",
		"elements = { 185.224.228.0-185.224.228.9, 185.224.228.11-185.224.228.255 }",
		"ip6 saddr @rkn6 jump rkn",
		"ct state != new return",
		"ip saddr @keep4 return",
		`log prefix "XPS rkn drop "`,
		"update @lograte4 { ip saddr limit rate 30/minute burst 30 packets }",
		"update @lograte4 { ip saddr limit rate 4/minute burst 4 packets }",
		"counter name scan_drop drop",
		"tcp dport { 80, 443 } counter name rkn_web return",
		"set open_tcp { type inet_service; elements = { 22, 443 } }",
		"meta nfproto ipv4 tcp dport != @open_tcp update @probe4 { ip saddr limit rate over 10/minute burst 10 packets } add @auto4 { ip saddr } jump auto",
		"set auto6 { type ipv6_addr; size 65535; flags dynamic,timeout; timeout 1d; }",
		"udp dport < ",
	} {
		if !strings.Contains(out, want) {
			t.Fatalf("missing %q in\n%s", want, out)
		}
	}
	c.Block, c.Web = false, false
	out = render(&c, e)
	if strings.Contains(out, " drop\n") || strings.Contains(out, "dport { 80") || !strings.Contains(out, "counter name rkn_pass return") {
		t.Fatal(out)
	}
	c.Enabled = false
	if out = render(&c, e); strings.Contains(out, "chain") {
		t.Fatal(out)
	}
	c = defaultConfig()
	c.RKN, c.Auto = false, false
	if out = render(&c, elements(&c, lists(), keep, nil, nil)); strings.Contains(out, "rkn") || strings.Contains(out, "probe") {
		t.Fatal(out)
	}
}

func TestRefreshKeepsLearned(t *testing.T) {
	c := defaultConfig()
	out := refresh(&c, elements(&c, lists(), protected(&c, nil), []int{22}, nil))
	if strings.Contains(out, "auto4") || strings.Contains(out, "delete") || !strings.Contains(out, "flush set inet xpanel_scan rkn4") ||
		!strings.Contains(out, "add element inet xpanel_scan open_tcp { 22 }") {
		t.Fatal(out)
	}
}

func TestParseLineAndLookup(t *testing.T) {
	line := "1796415890.921816 kernel: XPS rkn drop IN=ens3 OUT= MAC=aa SRC=185.224.228.17 DST=1.1.1.1 LEN=40 PROTO=TCP SPT=4 DPT=22 WINDOW=1"
	ts, src, act, f, ok := parseLine(line)
	if !ok || src != "rkn" || act != "drop" || f["DPT"] != "22" || f["PROTO"] != "TCP" || ts < 1796415890 {
		t.Fatal(src, act, f)
	}
	if _, _, _, _, ok := parseLine("1796415890.9 kernel: [UFW BLOCK] IN=ens3 SRC=1.2.3.4"); ok {
		t.Fatal("foreign lines must be skipped")
	}
	lk := newLookup(lists())
	cidr, label := lk.find("rkn", netip.MustParseAddr("185.224.228.17"))
	if cidr != "185.224.228.0-185.224.228.255" || label != "CMU_GRCHC" {
		t.Fatal(cidr, label)
	}
	if c, _ := lk.find("rkn", netip.MustParseAddr("8.8.8.8")); c != "" {
		t.Fatal(c)
	}
}

func TestCommentedLabels(t *testing.T) {
	f := found{}
	f.addCommented("# Networks announced by AS8371\n# AS-Name: AA-NES\n# FGUP Ohrana of MVD of RF\n# City\n195.98.43.104/29\n", "gov")
	if f["195.98.43.104/29"] != "FGUP Ohrana of MVD of RF" {
		t.Fatal(f)
	}
}

func TestUserRules(t *testing.T) {
	c := defaultConfig()
	c.Block = false
	rule(&c, "deny", "203.0.113.5")
	rule(&c, "allow", "185.224.228.20")
	out := render(&c, elements(&c, lists(), protected(&c, nil), nil, nil))
	if !strings.Contains(out, "set manual4 { type ipv4_addr; flags interval; elements = { 203.0.113.5 } }") ||
		!strings.Contains(out, "counter name manual_drop drop") || !strings.Contains(out, "185.224.228.0-185.224.228.19, 185.224.228.21-185.224.228.255") {
		t.Fatal(out)
	}
	rule(&c, "allow", "203.0.113.5")
	if len(c.Deny) != 0 || len(c.Allow) != 2 {
		t.Fatal(c.Allow, c.Deny)
	}
	rule(&c, "forget", "203.0.113.5")
	if len(c.Allow) != 1 {
		t.Fatal(c.Allow)
	}
}

func TestNtfyMessage(t *testing.T) {
	n := &Ntfy{Lang: "ru", Name: "Нидерланды"}
	one := &digest{addrs: map[string]bool{"1.2.3.4": true}, ports: map[int]bool{22: true}, acts: map[string]bool{"drop": true}, label: "CMU_GRCHC"}
	title, body := message(n, "rkn", one)
	if title != "РКН (ГРЧЦ): Нидерланды" || !strings.Contains(body, "CMU_GRCHC") || !strings.Contains(body, "заблокирован") {
		t.Fatal(title, body)
	}
	many := &digest{addrs: map[string]bool{"1.2.3.4": true, "5.6.7.8": true}, ports: map[int]bool{}, acts: map[string]bool{}, label: "censys"}
	if _, body := message(n, "scan", many); strings.Contains(body, "censys") {
		t.Fatal("owner of one address must not label several", body)
	}
}

func TestWatchOnlySource(t *testing.T) {
	c := defaultConfig()
	c.Watch = []string{"gov"}
	l := lists()
	l.Sources["gov"] = SourceList{Labels: []string{"x"}, Nets: [][2]any{{"83.242.155.160/28", float64(0)}}}
	out := render(&c, elements(&c, l, protected(&c, nil), nil, nil))
	if !strings.Contains(out, "counter name gov_pass return") || strings.Contains(out, "counter name gov_drop drop") {
		t.Fatal("watch-only source must not block", out)
	}
	if !strings.Contains(out, "counter name rkn_drop drop") {
		t.Fatal("other sources still block", out)
	}
	d := defaultConfig()
	if c.layout() == d.layout() {
		t.Fatal("watch list changes the layout")
	}
}

func TestParsePorts(t *testing.T) {
	out := "tcp LISTEN 0 4096 0.0.0.0:22 0.0.0.0:*\n" +
		"tcp LISTEN 0 4096 127.0.0.1:56432 0.0.0.0:*\n" +
		"tcp LISTEN 0 4096 [::]:443 [::]:*\n" +
		"tcp LISTEN 0 4096 *:443 *:*\n" +
		"udp UNCONN 0 0 *:443 *:*\n" +
		"udp UNCONN 0 0 *:41234 *:*\n" +
		"udp UNCONN 0 0 [::1]:53 [::]:*\n"
	tcp, udp := parsePorts(out, 32768, 60999)
	if fmt.Sprint(tcp) != "[22 443]" || fmt.Sprint(udp) != "[443]" {
		t.Fatal(tcp, udp, "loopback-only and ephemeral UDP listeners are not services")
	}
}

func TestParsePeers(t *testing.T) {
	peers, ok := parsePeers([]byte(`["185.88.36.114", "10.0.0.0/8", "2a0c::1", "junk"]`))
	if !ok || fmt.Sprint(peers) != "[185.88.36.114 2a0c::1]" {
		t.Fatal(peers, "networks and junk are dropped: a network would exempt strangers")
	}
	if _, ok := parsePeers([]byte("not json")); ok {
		t.Fatal("bad json")
	}
}

func TestValidNtfy(t *testing.T) {
	good := Ntfy{URL: "https://ntfy.sh", Topic: "xpanel-abc_1", Name: "Нидерланды"}
	if !validNtfy(&good) {
		t.Fatal("valid settings refused")
	}
	for _, bad := range []Ntfy{
		{URL: "ftp://ntfy.sh", Topic: "a"}, {URL: "https://ntfy.sh", Topic: "a/b"}, {URL: "https://ntfy.sh", Topic: ""},
		{URL: "https://ntfy.sh", Topic: "a", Name: "x\ny"},
	} {
		if validNtfy(&bad) {
			t.Fatal("accepted", bad)
		}
	}
}

func TestRememberClient(t *testing.T) {
	c := defaultConfig()
	for i := 0; i < 12; i++ {
		t.Setenv("SSH_CLIENT", fmt.Sprintf("192.0.2.%d 5000 22", i))
		rememberClient(&c)
	}
	t.Setenv("SSH_CLIENT", "192.0.2.11 6000 22")
	rememberClient(&c)
	if len(c.Keep) != 10 || c.Keep[9] != "192.0.2.11" || c.Keep[0] != "192.0.2.2" {
		t.Fatal(c.Keep, "last 10 distinct admin addresses")
	}
}
