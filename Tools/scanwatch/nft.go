package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"sort"
	"strconv"
	"strings"
)

var alwaysKeep = []string{
	"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "100.64.0.0/10", "169.254.0.0/16",
	"::1/128", "fc00::/7", "fe80::/10",
}

// probeRate: more new connections than this to closed ports from one address marks it as a scanner for a day.
const probeRate = "limit rate over 10/minute burst 10 packets"

func ownAddresses() []string {
	out, err := exec.Command("ip", "-j", "addr").Output()
	if err != nil {
		return nil
	}
	var ifs []struct {
		AddrInfo []struct{ Local string } `json:"addr_info"`
	}
	if json.Unmarshal(out, &ifs) != nil {
		return nil
	}
	var res []string
	for _, i := range ifs {
		for _, a := range i.AddrInfo {
			res = append(res, a.Local)
		}
	}
	return res
}

func protected(c *Config, own []string) []Range {
	var keep []Range
	all := append(append(append(append([]string{}, alwaysKeep...), c.Keep...), c.Peers...), own...)
	for _, s := range append(all, c.Allow...) {
		if r, ok := parseRange(s); ok {
			keep = append(keep, r)
		}
	}
	return keep
}

// openPorts lists ports reachable from outside: listeners bound to loopback count as closed.
func openPorts() (tcp, udp []int) {
	out, err := exec.Command("ss", "-Hlntu").Output()
	if err != nil {
		return nil, nil
	}
	lo, hi := ephemeralRange()
	return parsePorts(string(out), lo, hi)
}

// parsePorts reads "ss -Hlntu"; UDP listeners in the ephemeral range lo..hi are outgoing sockets, not services.
func parsePorts(out string, lo, hi int) (tcp, udp []int) {
	seen := map[string]bool{}
	for _, line := range strings.Split(out, "\n") {
		f := strings.Fields(line)
		if len(f) < 5 {
			continue
		}
		i := strings.LastIndex(f[4], ":")
		host, port := f[4][:i+1], f[4][i+1:]
		if strings.HasPrefix(host, "127.") || strings.HasPrefix(host, "[::1]") {
			continue
		}
		p, err := strconv.Atoi(port)
		if err != nil || seen[f[0]+port] || f[0] == "udp" && p >= lo && p <= hi {
			continue
		}
		seen[f[0]+port] = true
		if f[0] == "tcp" {
			tcp = append(tcp, p)
		} else if f[0] == "udp" {
			udp = append(udp, p)
		}
	}
	sort.Ints(tcp)
	sort.Ints(udp)
	return tcp, udp
}

// ephemeralRange: outgoing UDP sockets (xray, DNS) churn there; they are not services and would rewrite the set every poll.
func ephemeralRange() (int, int) {
	data, err := os.ReadFile("/proc/sys/net/ipv4/ip_local_port_range")
	if f := strings.Fields(string(data)); err == nil && len(f) == 2 {
		lo, e1 := strconv.Atoi(f[0])
		hi, e2 := strconv.Atoi(f[1])
		if e1 == nil && e2 == nil {
			return lo, hi
		}
	}
	return 32768, 60999
}

// blockable turns a source list into merged per-family ranges without protected addresses.
func blockable(rs []Range, keep []Range) (v4, v6 []Range) {
	for _, r := range rs {
		if tooWide(r) {
			continue
		}
		for _, p := range subtract(r, keep) {
			if p.Lo.Is4() {
				v4 = append(v4, p)
			} else {
				v6 = append(v6, p)
			}
		}
	}
	return merge(v4), merge(v6)
}

func split(rs []Range) (v4, v6 []Range) {
	for _, r := range rs {
		if r.Lo.Is4() {
			v4 = append(v4, r)
		} else {
			v6 = append(v6, r)
		}
	}
	return merge(v4), merge(v6)
}

// Elements are the contents of the static sets; the layout (chains, rules) depends only on the config.
type Elements map[string][]string

func elements(c *Config, lists Lists, keep []Range, tcp, udp []int) Elements {
	e := Elements{}
	k4, k6 := split(keep)
	e["keep4"], e["keep6"] = strs(k4), strs(k6)
	e["open_tcp"], e["open_udp"] = ints(tcp), ints(udp)
	d4, d6 := blockable(parseAll(c.Deny), keep)
	e["manual4"], e["manual6"] = strs(d4), strs(d6)
	for _, src := range listSources {
		if l, ok := lists.Sources[src]; ok && c.source(src) {
			rs, _ := l.entries()
			v4, v6 := blockable(rs, keep)
			e[src+"4"], e[src+"6"] = strs(v4), strs(v6)
		}
	}
	return e
}

func parseAll(list []string) []Range {
	var out []Range
	for _, s := range list {
		if r, ok := parseRange(s); ok {
			out = append(out, r)
		}
	}
	return out
}

func strs(rs []Range) []string {
	out := make([]string, len(rs))
	for i, r := range rs {
		out[i] = r.String()
	}
	return out
}

func ints(ps []int) []string {
	out := make([]string, len(ps))
	for i, p := range ps {
		out[i] = strconv.Itoa(p)
	}
	return out
}

func (c *Config) layout() string {
	return fmt.Sprintf("v%d %t %t %t %t %t %t %t %t %t %v", version, c.Enabled, c.Block, c.Web, c.RKN, c.Gov, c.Scan, c.Auto, len(c.Deny) > 0, c.source("custom"), c.Watch)
}

func activeSources(c *Config) []string {
	var out []string
	for _, s := range sources {
		if c.source(s) {
			out = append(out, s)
		}
	}
	return out
}

func setDecl(name, typ, extra string, elems []string) string {
	s := fmt.Sprintf("  set %s { type %s;%s", name, typ, extra)
	if len(elems) > 0 {
		s += " elements = { " + strings.Join(elems, ", ") + " }"
	}
	return s + " }"
}

// render builds one nft transaction that replaces the table atomically: traffic is never left unfiltered midway.
// Only new inbound connections are matched; established traffic leaves on the first rule.
func render(c *Config, e Elements) string {
	var b strings.Builder
	fmt.Fprintf(&b, "table inet %s {}\ndelete table inet %s\n", table, table)
	srcs := activeSources(c)
	if !c.Enabled || len(srcs) == 0 {
		return b.String()
	}
	dyn := " size 65535; flags dynamic,timeout; timeout 2m;"
	sets := []string{
		setDecl("keep4", "ipv4_addr", " flags interval;", e["keep4"]), setDecl("keep6", "ipv6_addr", " flags interval;", e["keep6"]),
		setDecl("lograte4", "ipv4_addr", dyn, nil), setDecl("lograte6", "ipv6_addr", dyn, nil),
	}
	jumps := []string{"    ip saddr @keep4 return", "    ip6 saddr @keep6 return"}
	var chains, counters []string
	for _, src := range srcs {
		if src == "auto" {
			day := " size 65535; flags dynamic,timeout; timeout 1d;"
			sets = append(sets, setDecl("open_tcp", "inet_service", "", e["open_tcp"]), setDecl("open_udp", "inet_service", "", e["open_udp"]),
				setDecl("probe4", "ipv4_addr", dyn, nil), setDecl("probe6", "ipv6_addr", dyn, nil),
				setDecl("auto4", "ipv4_addr", day, nil), setDecl("auto6", "ipv6_addr", day, nil))
		} else {
			sets = append(sets, setDecl(src+"4", "ipv4_addr", " flags interval;", e[src+"4"]),
				setDecl(src+"6", "ipv6_addr", " flags interval;", e[src+"6"]))
		}
		jumps = append(jumps, fmt.Sprintf("    ip saddr @%s4 jump %s", src, src), fmt.Sprintf("    ip6 saddr @%s6 jump %s", src, src))
		chains = append(chains, sourceChain(c, src))
		for _, k := range []string{"web", "drop", "pass"} {
			counters = append(counters, fmt.Sprintf("  counter %s_%s { }", src, k))
		}
	}
	if c.Enabled && c.Auto {
		// UDP — only below the ephemeral range: replies to our own outgoing sockets (WARP, DNS) can arrive as new after conntrack expires
		lo, _ := ephemeralRange()
		for _, p := range []struct{ fam, saddr, n string }{{"ipv4", "ip", "4"}, {"ipv6", "ip6", "6"}} {
			for _, m := range []string{"tcp dport != @open_tcp", fmt.Sprintf("udp dport < %d udp dport != @open_udp", lo)} {
				jumps = append(jumps, fmt.Sprintf("    meta nfproto %s %s update @probe%s { %s saddr %s } add @auto%s { %s saddr } jump auto",
					p.fam, m, p.n, p.saddr, probeRate, p.n, p.saddr))
			}
		}
	}
	fmt.Fprintf(&b, "table inet %s {\n%s\n%s\n", table, strings.Join(sets, "\n"), strings.Join(counters, "\n"))
	fmt.Fprintf(&b, "  chain input {\n    type filter hook input priority -5; policy accept;\n"+
		"    ct state != new return\n    iif \"lo\" return\n%s\n  }\n%s\n}\n", strings.Join(jumps, "\n"), strings.Join(chains, "\n"))
	return b.String()
}

// sourceChain logs a limited number of lines per address (and 50 a second overall), then counts and decides.
// RKN and government networks keep every port of a visit; mass scanners hit random ports all day, a few lines a minute are enough.
func sourceChain(c *Config, src string) string {
	rate := "30/minute burst 30"
	if src == "scan" || src == "auto" || src == "custom" {
		rate = "4/minute burst 4"
	}
	logRule := func(match, act string) []string {
		var out []string
		for _, p := range []struct{ fam, saddr, n string }{{"ipv4", "ip", "4"}, {"ipv6", "ip6", "6"}} {
			out = append(out, fmt.Sprintf(`    meta nfproto %s %supdate @lograte%s { %s saddr limit rate %s packets } limit rate 50/second burst 100 packets log prefix "XPS %s %s " level info`,
				p.fam, match, p.n, p.saddr, rate, src, act))
		}
		return out
	}
	var rules []string
	// A source set to "only log" never blocks, whatever the mode; own blocks always block.
	blocking := src == "manual" || c.Block && !has(c.Watch, src)
	if c.Web && blocking && src != "manual" {
		rules = append(rules, logRule("tcp dport { 80, 443 } ", "web")...)
		rules = append(rules, fmt.Sprintf("    tcp dport { 80, 443 } counter name %s_web return", src))
	}
	act, verdict := "pass", "return"
	if blocking {
		act, verdict = "drop", "drop"
	}
	rules = append(rules, logRule("", act)...)
	rules = append(rules, fmt.Sprintf("    counter name %s_%s %s", src, act, verdict))
	return fmt.Sprintf("  chain %s {\n%s\n  }", src, strings.Join(rules, "\n"))
}

// refresh replaces only the static sets: learned scanners, rate meters and counters survive a list update.
func refresh(c *Config, e Elements) string {
	var b strings.Builder
	names := []string{"keep4", "keep6"}
	for _, src := range activeSources(c) {
		if src == "auto" {
			names = append(names, "open_tcp", "open_udp")
		} else {
			names = append(names, src+"4", src+"6")
		}
	}
	for _, n := range names {
		fmt.Fprintf(&b, "flush set inet %s %s\n", table, n)
		if len(e[n]) > 0 {
			fmt.Fprintf(&b, "add element inet %s %s { %s }\n", table, n, strings.Join(e[n], ", "))
		}
	}
	return b.String()
}

func refreshPorts(tcp, udp []string) string {
	var b strings.Builder
	for n, e := range map[string][]string{"open_tcp": tcp, "open_udp": udp} {
		fmt.Fprintf(&b, "flush set inet %s %s\n", table, n)
		if len(e) > 0 {
			fmt.Fprintf(&b, "add element inet %s %s { %s }\n", table, n, strings.Join(e, ", "))
		}
	}
	return b.String()
}

func counters() map[string]map[string]int64 {
	res := map[string]map[string]int64{}
	out, err := exec.Command("nft", "-j", "list", "counters", "table", "inet", table).Output()
	if err != nil {
		return res
	}
	var data struct {
		Nftables []struct {
			Counter *struct {
				Name    string
				Packets int64
			}
		}
	}
	if json.Unmarshal(out, &data) != nil {
		return res
	}
	for _, item := range data.Nftables {
		if item.Counter == nil {
			continue
		}
		src, act, _ := strings.Cut(item.Counter.Name, "_")
		if res[src] == nil {
			res[src] = map[string]int64{}
		}
		res[src][act] = item.Counter.Packets
	}
	return res
}

// learned counts addresses currently marked by behaviour.
func learned() int {
	n := 0
	for _, s := range []string{"auto4", "auto6"} {
		out, err := exec.Command("nft", "-j", "list", "set", "inet", table, s).Output()
		if err != nil {
			continue
		}
		var data struct {
			Nftables []struct {
				Set *struct {
					Elem []json.RawMessage
				}
			}
		}
		if json.Unmarshal(out, &data) == nil {
			for _, it := range data.Nftables {
				if it.Set != nil {
					n += len(it.Set.Elem)
				}
			}
		}
	}
	return n
}
