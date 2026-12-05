package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"sort"
	"strings"
	"time"
)

// Ntfy is stored only on the server (config is 0600): XPanel sends it once over stdin and never logs it.
type Ntfy struct {
	URL   string  `json:"url"`
	Topic string  `json:"topic"`
	Token string  `json:"token"`
	Level string  `json:"level"`
	Lang  string  `json:"lang"`
	Name  string  `json:"name"`
	Since float64 `json:"since"`
}

func (n *Ntfy) configured() bool { return n != nil && n.URL != "" && n.Topic != "" }

// wants: "rkn" — only the radio frequency centre, "gov" — plus government networks, "all" — every source.
func (n *Ntfy) wants(src string) bool {
	switch n.Level {
	case "all":
		return true
	case "gov":
		return src == "rkn" || src == "gov" || src == "manual"
	}
	return src == "rkn"
}

var topicOK = func(s string) bool {
	if len(s) == 0 || len(s) > 64 {
		return false
	}
	for _, r := range s {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

// configureNtfy reads {url, topic, token, level, lang} from stdin; an empty topic turns notifications off.
func configureNtfy(c *Config) {
	var n Ntfy
	data, _ := io.ReadAll(io.LimitReader(os.Stdin, 4096))
	if json.Unmarshal(data, &n) != nil {
		fail(64, "bad ntfy settings")
	}
	if n.Topic == "" {
		c.Ntfy = nil
		_ = run("systemctl", "disable", "--now", "xpanel-scanwatch-notify.timer")
		return
	}
	u, err := url.Parse(n.URL)
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" || !topicOK(n.Topic) || len(n.Token) > 200 || len(n.Name) > 64 || strings.ContainsAny(n.Name, "\r\n") {
		fail(64, "bad ntfy settings")
	}
	if n.Level != "gov" && n.Level != "all" {
		n.Level = "rkn"
	}
	// An empty token keeps the saved one for the same ntfy server; "-" removes it.
	if n.Token == "" && c.Ntfy != nil && strings.TrimRight(c.Ntfy.URL, "/") == strings.TrimRight(n.URL, "/") {
		n.Token = c.Ntfy.Token
	}
	if n.Token == "-" {
		n.Token = ""
	}
	n.URL = strings.TrimRight(n.URL, "/")
	n.Since = float64(time.Now().Unix())
	c.Ntfy = &n
	writeNotifyUnits()
	_ = run("systemctl", "daemon-reload")
	_ = run("systemctl", "enable", "--now", "xpanel-scanwatch-notify.timer")
}

func writeNotifyUnits() {
	units := map[string]string{
		"xpanel-scanwatch-notify.service": "[Unit]\nDescription=XPanel scanner visits to ntfy\n" +
			"[Service]\nType=oneshot\nNice=10\nExecStart=" + binPath + " notify\n",
		"xpanel-scanwatch-notify.timer": "[Unit]\nDescription=XPanel scanner visits to ntfy every minute\n" +
			"[Timer]\nOnBootSec=1min\nOnUnitActiveSec=1min\nAccuracySec=5s\n[Install]\nWantedBy=timers.target\n",
	}
	for name, text := range units {
		if err := os.WriteFile(unitDir+name, []byte(text), 0o644); err != nil {
			fail(1, "%v", err)
		}
	}
}

func post(n *Ntfy, title, body string, priority string) error {
	req, _ := http.NewRequest("POST", n.URL+"/"+n.Topic, strings.NewReader(body))
	req.Header.Set("Title", title)
	req.Header.Set("Tags", "satellite")
	req.Header.Set("Priority", priority)
	if n.Token != "" {
		req.Header.Set("Authorization", "Bearer "+n.Token)
	}
	resp, err := (&http.Client{Timeout: 15 * time.Second}).Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		return fmt.Errorf("ntfy: HTTP %d", resp.StatusCode)
	}
	return nil
}

// serverName is the name the user gave the server in XPanel; the machine hostname means little to them.
func serverName(n *Ntfy) string {
	if n.Name != "" {
		return n.Name
	}
	return hostname()
}

func hostname() string {
	h, _ := os.Hostname()
	return h
}

func testNtfy(c *Config) {
	if !c.Ntfy.configured() {
		fail(64, "ntfy is not configured")
	}
	title, body := "XPanel: test", "Notifications from "+serverName(c.Ntfy)+" work."
	if c.Ntfy.Lang == "ru" {
		title, body = "XPanel: проверка", "Уведомления с сервера "+serverName(c.Ntfy)+" работают."
	}
	if err := post(c.Ntfy, title, body, "default"); err != nil {
		fail(1, "%v", err)
	}
	emit(map[string]any{"sent": true})
}

type digest struct {
	addrs map[string]bool
	ports map[int]bool
	acts  map[string]bool
	label string
	last  float64
}

// notify sends one message per source for the visits since the previous run; the timer runs it every minute.
func notify(c *Config) {
	n := c.Ntfy
	if !n.configured() {
		return
	}
	lk := newLookup(loadLists())
	groups := map[string]*digest{}
	last := n.Since
	readJournal(int64(n.Since), func(t float64, src, act, ip, proto string, port int) {
		if t > last {
			last = t
		}
		if t <= n.Since || !n.wants(src) {
			return
		}
		g := groups[src]
		if g == nil {
			g = &digest{addrs: map[string]bool{}, ports: map[int]bool{}, acts: map[string]bool{}}
			groups[src] = g
		}
		g.addrs[ip] = true
		if port > 0 {
			g.ports[port] = true
		}
		g.acts[act] = true
		if g.label == "" {
			if a, ok := parseRange(ip); ok {
				_, g.label = lk.find(src, a.Lo)
			}
		}
	})
	for _, src := range sources {
		if g := groups[src]; g != nil {
			title, body := message(n, src, g)
			priority := "default"
			if src == "rkn" {
				priority = "high"
			}
			if err := post(n, title, body, priority); err != nil {
				fmt.Fprintln(os.Stderr, err)
				return
			}
		}
	}
	n.Since = last
	if err := writeJSON(confPath, c); err != nil {
		fail(1, "%v", err)
	}
}

var sourceNames = map[string][2]string{
	"rkn": {"RKN (GRCHC)", "РКН (ГРЧЦ)"}, "gov": {"Government network", "Госсеть"}, "scan": {"Internet scanner", "Сканер интернета"},
	"auto": {"Port scanner", "Сканер портов"}, "manual": {"Blocked address", "Заблокированный адрес"},
}

func message(n *Ntfy, src string, g *digest) (string, string) {
	ru := n.Lang == "ru"
	idx := 0
	if ru {
		idx = 1
	}
	var addrs []string
	for a := range g.addrs {
		addrs = append(addrs, a)
	}
	sort.Strings(addrs)
	var ports []int
	for p := range g.ports {
		ports = append(ports, p)
	}
	sort.Ints(ports)
	if len(addrs) > 5 {
		addrs = append(addrs[:5], "…")
	}
	portText := make([]string, 0, len(ports))
	for i, p := range ports {
		if i == 8 {
			portText = append(portText, "…")
			break
		}
		portText = append(portText, fmt.Sprint(p))
	}
	// Same rule as in XPanel: a scanner that reached the website saw only it; otherwise it was blocked or let through.
	outcome := map[bool]string{true: "blocked", false: "not blocked"}[g.acts["drop"]]
	if ru {
		outcome = map[bool]string{true: "заблокирован", false: "не блокировался"}[g.acts["drop"]]
	}
	if g.acts["web"] {
		outcome = map[bool]string{true: "видел только сайт", false: "saw only the website"}[ru]
	}
	title := sourceNames[src][idx] + ": " + serverName(n)
	lines := []string{strings.Join(addrs, ", ")}
	// The owner is only certain for a single address: several addresses can belong to different networks.
	if g.label != "" && len(g.addrs) == 1 {
		lines = append(lines, g.label)
	}
	if len(portText) > 0 {
		prefix := "Ports: "
		if ru {
			prefix = "Порты: "
		}
		lines = append(lines, prefix+strings.Join(portText, ", "))
	}
	lines = append(lines, outcome)
	return title, strings.Join(lines, "\n")
}
