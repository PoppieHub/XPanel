package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"time"
)

// setPeers reads the addresses of every server in XPanel from stdin: servers of one owner never block each other.
func setPeers(c *Config) {
	data, _ := io.ReadAll(io.LimitReader(os.Stdin, 64<<10))
	peers, ok := parsePeers(data)
	if !ok {
		fail(64, "bad peers")
	}
	c.Peers = peers
}

// parsePeers keeps single addresses only: a network here would exempt strangers too.
func parsePeers(data []byte) ([]string, bool) {
	var list []string
	if json.Unmarshal(data, &list) != nil || len(list) > 500 {
		return nil, false
	}
	out := []string{}
	for _, s := range list {
		if r, ok := parseRange(s); ok && r.Lo == r.Hi {
			out = append(out, r.Lo.String())
		}
	}
	return out, true
}

func has(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

func without(list []string, s string) []string {
	out := []string{}
	for _, x := range list {
		if x != s {
			out = append(out, x)
		}
	}
	return out
}

// rule keeps an address in at most one of the user's lists: trusting removes a block and back.
func rule(c *Config, kind, addr string) {
	c.Allow, c.Deny = without(c.Allow, addr), without(c.Deny, addr)
	switch kind {
	case "allow":
		c.Allow = append(c.Allow, addr)
	case "deny":
		c.Deny = append(c.Deny, addr)
	}
}

// check downloads the lists and validates the rules without touching the server.
func check(c *Config) {
	lists, report := fetchAll(Lists{Sources: map[string]SourceList{}}, c.Lists)
	cmd := exec.Command("nft", "-c", "-f", "-")
	tcp, udp := openPorts()
	rules := render(c, elements(c, lists, protected(c, ownAddresses()), tcp, udp))
	cmd.Stdin = strings.NewReader(rules)
	out, err := cmd.CombinedOutput()
	emit(map[string]any{"report": report, "bytes": len(rules), "nftOK": err == nil, "nft": strings.TrimSpace(string(out))})
}

func install(c *Config) {
	if err := os.MkdirAll(etcDir, 0o755); err != nil {
		fail(1, "%v", err)
	}
	// An update of the agent keeps fresh lists: no need to wait for RIPE and GitHub again.
	if l := loadLists(); time.Since(time.Unix(l.Updated, 0)) > 12*time.Hour || len(l.Sources) == 0 {
		if report := update(c); !anyOK(report) {
			fail(2, "could not download any list: %v", report)
		}
	}
	c.Layout = ""
	mustApply(c)
	units := map[string]string{
		"xpanel-scanwatch.service": "[Unit]\nDescription=XPanel scanner watch rules\nAfter=network-pre.target nftables.service ufw.service\n" +
			"[Service]\nType=oneshot\nRemainAfterExit=yes\nExecStart=" + binPath + " apply\n[Install]\nWantedBy=multi-user.target\n",
		"xpanel-scanwatch-update.service": "[Unit]\nDescription=XPanel scanner lists update\nAfter=network-online.target\n" +
			"Wants=network-online.target\n[Service]\nType=oneshot\nNice=10\nExecStart=" + binPath + " update\n",
		"xpanel-scanwatch-heal.service": "[Unit]\nDescription=XPanel scanner rules check\n" +
			"[Service]\nType=oneshot\nNice=10\nExecStart=" + binPath + " heal\n",
		"xpanel-scanwatch-heal.timer": "[Unit]\nDescription=XPanel scanner rules check every 5 minutes\n" +
			"[Timer]\nOnBootSec=2min\nOnUnitActiveSec=5min\n[Install]\nWantedBy=timers.target\n",
		"xpanel-scanwatch-update.timer": "[Unit]\nDescription=XPanel scanner lists update every 6 hours\n" +
			"[Timer]\nOnCalendar=00/6:00\nRandomizedDelaySec=30min\n[Install]\nWantedBy=timers.target\n",
	}
	for name, text := range units {
		if err := os.WriteFile(unitDir+name, []byte(text), 0o644); err != nil {
			fail(1, "%v", err)
		}
	}
	_ = run("systemctl", "daemon-reload")
	_ = run("systemctl", "enable", "xpanel-scanwatch.service", "xpanel-scanwatch-update.timer", "xpanel-scanwatch-heal.timer")
	_ = run("systemctl", "restart", "xpanel-scanwatch-heal.timer")
	// --no-block: the service runs "apply", which waits for the lock this install still holds.
	_ = run("systemctl", "start", "--no-block", "xpanel-scanwatch.service")
	_ = run("systemctl", "restart", "xpanel-scanwatch-update.timer")
	printStatus(c)
}

func uninstall() {
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(fmt.Sprintf("table inet %s {}\ndelete table inet %s\n", table, table))
	_ = cmd.Run()
	_ = run("systemctl", "disable", "--now", "xpanel-scanwatch.service", "xpanel-scanwatch-update.timer")
	_ = run("systemctl", "disable", "--now", "xpanel-scanwatch-notify.timer", "xpanel-scanwatch-heal.timer")
	for _, n := range []string{"xpanel-scanwatch.service", "xpanel-scanwatch-update.service", "xpanel-scanwatch-update.timer",
		"xpanel-scanwatch-notify.service", "xpanel-scanwatch-notify.timer", "xpanel-scanwatch-heal.service", "xpanel-scanwatch-heal.timer"} {
		_ = os.Remove(unitDir + n)
	}
	_ = run("systemctl", "daemon-reload")
	for _, p := range []string{confPath, listsPath, binPath, etcDir, dirOf(listsPath), lockPath} {
		_ = os.Remove(p)
	}
	emit(map[string]any{"installed": false})
}
