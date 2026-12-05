// Command xpanel-scanwatch keeps nftables sets of known scanner networks on a server managed by XPanel.
// The kernel does the work: it matches new inbound connections, writes rate-limited log lines and drops them
// when blocking is on. This program only runs on demand: XPanel over SSH, boot, and timers (lists every 6 hours,
// a rules check every 5 minutes, ntfy every minute when configured).
package main

import (
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const (
	version   = 8
	binPath   = "/usr/local/sbin/xpanel-scanwatch"
	etcDir    = "/etc/xpanel-scanwatch"
	confPath  = etcDir + "/config.json"
	listsPath = "/var/lib/xpanel-scanwatch/lists.json"
	table     = "xpanel_scan"
	lockPath  = "/run/xpanel-scanwatch.lock"
	unitDir   = "/etc/systemd/system/"
)

var sources = []string{"manual", "rkn", "gov", "scan", "custom", "auto"}

// listSources come from downloaded lists; "auto" is learned by the kernel from behaviour.
var listSources = []string{"rkn", "gov", "scan", "custom"}

var legacy = []string{"/usr/local/sbin/scanner-blocklist-update", "/usr/local/bin/traffic-guard", "/usr/local/bin/update-antiscanner.sh"}

type Config struct {
	Enabled bool     `json:"enabled"`
	Block   bool     `json:"block"`
	Web     bool     `json:"web"`
	RKN     bool     `json:"rkn"`
	Gov     bool     `json:"gov"`
	Scan    bool     `json:"scan"`
	Auto    bool     `json:"auto"`
	Layout  string   `json:"layout"`
	Allow   []string `json:"allow"`
	Deny    []string `json:"deny"`
	Lists   []string `json:"lists"`
	Custom  bool     `json:"custom"`
	Ntfy    *Ntfy    `json:"ntfy,omitempty"`
	Ports   string   `json:"ports"`
	Keep    []string `json:"keep"`
	Peers   []string `json:"peers"`
	Watch   []string `json:"watch"`
	Applied int64    `json:"applied"`
}

func defaultConfig() Config {
	return Config{Enabled: true, Block: true, Web: true, RKN: true, Gov: true, Scan: true, Auto: true, Custom: true, Keep: []string{}}
}

func (c *Config) source(name string) bool {
	switch name {
	case "rkn":
		return c.RKN
	case "gov":
		return c.Gov
	case "scan":
		return c.Scan
	case "auto":
		return c.Auto
	case "manual":
		return len(c.Deny) > 0
	case "custom":
		return c.Custom && len(c.Lists) > 0
	}
	return false
}

func (c *Config) set(key string, on bool) bool {
	switch key {
	case "enabled":
		c.Enabled = on
	case "block":
		c.Block = on
	case "web":
		c.Web = on
	case "rkn":
		c.RKN = on
	case "gov":
		c.Gov = on
	case "scan":
		c.Scan = on
	case "auto":
		c.Auto = on
	case "custom":
		c.Custom = on
	default:
		return false
	}
	return true
}

func readJSON(path string, v any) bool {
	data, err := os.ReadFile(path)
	return err == nil && json.Unmarshal(data, v) == nil
}

func writeJSON(path string, v any) error {
	if err := os.MkdirAll(dirOf(path), 0o755); err != nil {
		return err
	}
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func dirOf(path string) string { return path[:strings.LastIndex(path, "/")] }

func emit(v any) {
	data, _ := json.Marshal(v)
	fmt.Println(string(data))
}

func fail(code int, format string, args ...any) {
	fmt.Println("XPS_ERROR " + fmt.Sprintf(format, args...))
	os.Exit(code)
}

func loadConfig() Config {
	c := defaultConfig()
	readJSON(confPath, &c)
	if c.Keep == nil {
		c.Keep = []string{}
	}
	if c.Allow == nil {
		c.Allow = []string{}
	}
	if c.Deny == nil {
		c.Deny = []string{}
	}
	if c.Lists == nil {
		c.Lists = []string{}
	}
	return c
}

// rememberClient keeps the admin's address out of every blocking set, even if a list ever contains it.
func rememberClient(c *Config) {
	ip := strings.Fields(os.Getenv("SSH_CLIENT") + " ")
	if len(ip) == 0 || ip[0] == "" {
		return
	}
	for _, k := range c.Keep {
		if k == ip[0] {
			return
		}
	}
	c.Keep = append(c.Keep, ip[0])
	if len(c.Keep) > 10 {
		c.Keep = c.Keep[len(c.Keep)-10:]
	}
}

// lock serialises runs: the timers (ntfy, rules check, lists) and XPanel commands all rewrite the config.
func lock() func() {
	f, err := os.OpenFile(lockPath, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return func() {}
	}
	if err := syscall.Flock(int(f.Fd()), syscall.LOCK_EX); err != nil {
		f.Close()
		return func() {}
	}
	return func() { _ = syscall.Flock(int(f.Fd()), syscall.LOCK_UN); f.Close() }
}

func run(name string, args ...string) error { return exec.Command(name, args...).Run() }

func main() {
	if os.Geteuid() != 0 {
		fail(77, "root required")
	}
	args := os.Args[1:]
	if len(args) == 0 {
		args = []string{""}
	}
	unlock := lock()
	defer unlock()
	c := loadConfig()
	rememberClient(&c)
	// The table was flushed by someone else (nft flush ruleset, nftables restart): restore at once.
	if c.Enabled && len(activeSources(&c)) > 0 && c.Layout != "" && !isActive() && args[0] != "uninstall" && args[0] != "install" {
		c.Layout = ""
		mustApply(&c)
	}
	switch {
	case args[0] == "install":
		install(&c)
	case args[0] == "uninstall":
		uninstall()
	case args[0] == "apply":
		mustApply(&c)
	case args[0] == "update":
		report := update(&c)
		mustApply(&c)
		if !anyOK(report) {
			fail(2, "could not download any list: %v", report)
		}
		printStatus(&c)
	case args[0] == "status":
		syncPorts(&c)
		_ = writeJSON(confPath, c)
		printStatus(&c)
	case args[0] == "events" && len(args) == 2:
		since, err := strconv.ParseInt(args[1], 10, 64)
		if err != nil || since < 0 {
			fail(64, "bad SINCE")
		}
		syncPorts(&c)
		_ = writeJSON(confPath, c)
		printEvents(since)
	case args[0] == "set" && len(args) == 3 && (args[2] == "on" || args[2] == "off"):
		if !c.set(args[1], args[2] == "on") {
			fail(64, "unknown switch")
		}
		mustApply(&c)
		printStatus(&c)
	case (args[0] == "allow" || args[0] == "deny" || args[0] == "forget") && len(args) == 2:
		r, ok := parseRange(args[1])
		if !ok || tooWide(r) {
			fail(64, "bad address")
		}
		rule(&c, args[0], args[1])
		mustApply(&c)
		printStatus(&c)
	case (args[0] == "list-add" || args[0] == "list-remove") && len(args) == 2:
		u, err := url.Parse(args[1])
		if err != nil || u.Scheme != "https" || u.Host == "" || len(args[1]) > 300 {
			fail(64, "bad list URL")
		}
		// A list that does not download is refused before it reaches the config.
		if args[0] == "list-add" {
			if _, err := customNetworks([]string{args[1]}); err != nil {
				fail(2, "list: %v", err)
			}
		}
		c.Lists = without(c.Lists, args[1])
		if args[0] == "list-add" {
			c.Lists = append(c.Lists, args[1])
		}
		report := updateCustom(&c)
		mustApply(&c)
		if e, bad := report["custom"]; bad && strings.HasPrefix(e, "error") && args[0] == "list-add" {
			fail(2, "list: %s", e)
		}
		printStatus(&c)
	case args[0] == "watch" && len(args) == 3 && (args[2] == "on" || args[2] == "off"):
		if !has(listSources, args[1]) && args[1] != "auto" {
			fail(64, "unknown source")
		}
		c.Watch = without(c.Watch, args[1])
		if args[2] == "on" {
			c.Watch = append(c.Watch, args[1])
		}
		mustApply(&c)
		printStatus(&c)
	case args[0] == "peers":
		setPeers(&c)
		mustApply(&c)
		printStatus(&c)
	case args[0] == "ntfy":
		configureNtfy(&c)
		_ = writeJSON(confPath, c)
		printStatus(&c)
	case args[0] == "ntfy-test":
		testNtfy(&c)
	case args[0] == "notify":
		notify(&c)
	case args[0] == "heal":
		// Nothing more: restoring a flushed table already happened above, the timer only needs this cheap run.
	case args[0] == "check":
		check(&c)
	default:
		fail(64, "usage: install|uninstall|apply|update|status|events SINCE|set KEY on|off|allow|deny|forget ADDR|check")
	}
}

// ntfyStatus: what XPanel shows about notifications.
func ntfyStatus(n *Ntfy) any {
	if !n.configured() {
		return nil
	}
	return map[string]any{"url": n.URL, "topic": n.Topic, "level": n.Level}
}

func anyOK(report map[string]string) bool {
	for _, v := range report {
		if _, err := strconv.Atoi(v); err == nil {
			return true
		}
	}
	return false
}

func currentElements(c *Config) Elements {
	tcp, udp := openPorts()
	c.Ports = fmt.Sprint(tcp, udp)
	return elements(c, loadLists(), protected(c, ownAddresses()), tcp, udp)
}

func isActive() bool { return run("nft", "list", "table", "inet", table) == nil }

// mustApply rebuilds the table only when the layout changed; otherwise it refills the static sets in place.
func mustApply(c *Config) {
	e := currentElements(c)
	script := render(c, e)
	if c.Layout == c.layout() && isActive() {
		script = refresh(c, e)
	}
	nft(script)
	c.Layout = c.layout()
	c.Applied = time.Now().Unix()
	if err := writeJSON(confPath, c); err != nil {
		fail(1, "%v", err)
	}
}

func nft(script string) {
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(script)
	if out, err := cmd.CombinedOutput(); err != nil {
		msg := strings.TrimSpace(string(out))
		if len(msg) > 400 {
			msg = msg[len(msg)-400:]
		}
		fail(1, "nft: %s", msg)
	}
}

// syncPorts keeps the open-port sets current: a newly opened port must not count as a probe target.
func syncPorts(c *Config) {
	if !c.Enabled || !c.Auto || !isActive() {
		return
	}
	tcp, udp := openPorts()
	if key := fmt.Sprint(tcp, udp); key != c.Ports {
		c.Ports = key
		nft(refreshPorts(ints(tcp), ints(udp)))
	}
}

func printStatus(c *Config) {
	lists := loadLists()
	srcs := map[string]any{}
	for _, s := range sources {
		l := lists.Sources[s]
		count := len(l.Nets)
		switch s {
		case "auto":
			count = learned()
		case "manual":
			count = len(c.Deny)
		}
		srcs[s] = map[string]any{"on": c.source(s), "count": count, "updated": l.Updated, "watch": has(c.Watch, s)}
	}
	found := []string{}
	for _, p := range legacy {
		if _, err := os.Stat(p); err == nil {
			found = append(found, p)
		}
	}
	// Home-made blockers: ipset sets with "scan" in the name (ours lives in nft and has none).
	if out, err := exec.Command("ipset", "list", "-n").Output(); err == nil {
		for _, name := range strings.Fields(string(out)) {
			if strings.Contains(strings.ToLower(name), "scan") {
				found = append(found, "ipset "+name)
			}
		}
	}
	emit(map[string]any{
		"installed": true, "version": version, "enabled": c.Enabled, "block": c.Block, "web": c.Web,
		"active": isActive(), "learned": learned(), "applied": c.Applied, "updated": lists.Updated,
		"sources": srcs, "counters": counters(), "allow": c.Allow, "deny": c.Deny, "keep": c.Keep, "peers": c.Peers, "lists": c.Lists, "ntfy": ntfyStatus(c.Ntfy), "auto": c.Auto, "legacy": found, "now": time.Now().Unix(),
	})
}
