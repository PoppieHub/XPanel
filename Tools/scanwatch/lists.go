package main

import (
	"archive/tar"
	"bufio"
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"path"
	"sort"
	"strconv"
	"strings"
	"time"
)

const (
	ripeOrg     = "ORG-CSFG1-RIPE"
	ghLists     = "https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/"
	openFilters = "https://codeload.github.com/OpenFilters/internet-scanners/tar.gz/refs/heads/main"
)

type SourceList struct {
	Updated int64    `json:"updated"`
	Labels  []string `json:"labels"`
	Nets    [][2]any `json:"nets"`
}

type Lists struct {
	Updated int64                 `json:"updated"`
	Sources map[string]SourceList `json:"sources"`
}

func loadLists() Lists {
	l := Lists{Sources: map[string]SourceList{}}
	readJSON(listsPath, &l)
	if l.Sources == nil {
		l.Sources = map[string]SourceList{}
	}
	return l
}

// entries returns the list as ranges with labels; JSON numbers come back as float64.
func (s SourceList) entries() ([]Range, []string) {
	var rs []Range
	var labels []string
	for _, n := range s.Nets {
		str, _ := n[0].(string)
		idx, _ := n[1].(float64)
		r, ok := parseRange(str)
		if !ok {
			continue
		}
		label := ""
		if i := int(idx); i >= 0 && i < len(s.Labels) {
			label = s.Labels[i]
		}
		rs = append(rs, r)
		labels = append(labels, label)
	}
	return rs, labels
}

var client = &http.Client{Timeout: 120 * time.Second}

func fetch(url string) ([]byte, error) {
	req, _ := http.NewRequest("GET", url, nil)
	req.Header.Set("User-Agent", "xpanel-scanwatch/"+strconv.Itoa(version))
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("%s: HTTP %d", url, resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, 64<<20))
}

type found map[string]string

func (f found) add(cidr, label string) {
	if _, ok := parseRange(cidr); ok {
		if _, dup := f[cidr]; !dup {
			f[cidr] = label
		}
	}
}

func rknNetworks() (found, error) {
	q := "https://rest.db.ripe.net/search.json?query-string=" + ripeOrg + "&inverse-attribute=org&type-filter=aut-num" +
		"&type-filter=inetnum&type-filter=inet6num&flags=no-referenced&flags=no-irt"
	data, err := fetch(q)
	if err != nil {
		return nil, err
	}
	var resp struct {
		Objects struct {
			Object []struct {
				Type       string `json:"type"`
				Attributes struct {
					Attribute []struct{ Name, Value string } `json:"attribute"`
				} `json:"attributes"`
			} `json:"object"`
		} `json:"objects"`
	}
	if err := json.Unmarshal(data, &resp); err != nil {
		return nil, err
	}
	f, asns := found{}, []string{}
	for _, o := range resp.Objects.Object {
		attrs := map[string]string{}
		for _, a := range o.Attributes.Attribute {
			attrs[a.Name] = a.Value
		}
		label := attrs["netname"]
		switch o.Type {
		case "aut-num":
			asns = append(asns, attrs["aut-num"])
		case "inetnum":
			lo, hi, _ := strings.Cut(attrs["inetnum"], " - ")
			a, e1 := netip.ParseAddr(strings.TrimSpace(lo))
			b, e2 := netip.ParseAddr(strings.TrimSpace(hi))
			if e1 == nil && e2 == nil {
				f[a.String()+"-"+b.String()] = label
			}
		case "inet6num":
			f.add(attrs["inet6num"], label)
		}
	}
	if len(asns) == 0 {
		return nil, fmt.Errorf("RIPE returned no AS for %s", ripeOrg)
	}
	for _, asn := range asns {
		data, err := fetch("https://stat.ripe.net/data/announced-prefixes/data.json?resource=" + asn)
		if err != nil {
			return nil, err
		}
		var ann struct {
			Data struct {
				Prefixes []struct{ Prefix string } `json:"prefixes"`
			} `json:"data"`
		}
		if err := json.Unmarshal(data, &ann); err != nil {
			return nil, err
		}
		for _, p := range ann.Data.Prefixes {
			f.add(p.Prefix, asn)
		}
	}
	return f, nil
}

// govNetworks reads lists grouped by "# Networks announced by ASxxx" with the owner on the third comment line.
func govNetworks() (found, error) {
	f := found{}
	for _, name := range []string{"government_networks.list", "antiscanner.list"} {
		data, err := fetch(ghLists + name)
		if err != nil {
			return nil, err
		}
		f.addCommented(string(data), strings.TrimSuffix(name, ".list"))
	}
	return f, nil
}

func (f found) addCommented(text, fallback string) {
	label, comments := fallback, 0
	sc := bufio.NewScanner(strings.NewReader(text))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		switch {
		case strings.HasPrefix(line, "# Networks announced by"):
			fields := strings.Fields(line)
			label, comments = fields[len(fields)-1], 1
		case strings.HasPrefix(line, "#"):
			comments++
			if comments == 3 {
				if owner := strings.TrimSpace(strings.TrimLeft(line, "# ")); owner != "" {
					label = truncate(owner, 60)
				}
			}
		case line != "":
			f.add(strings.Fields(line)[0], label)
		}
	}
}

func truncate(s string, n int) string {
	if r := []rune(s); len(r) > n {
		return string(r[:n])
	}
	return s
}

func scanNetworks() (found, error) {
	data, err := fetch(openFilters)
	if err != nil {
		return nil, err
	}
	gz, err := gzip.NewReader(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	f, tr := found{}, tar.NewReader(gz)
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
		if h.Typeflag != tar.TypeReg || !strings.Contains(h.Name, "/cidr/") || !strings.HasSuffix(h.Name, ".txt") {
			continue
		}
		label := strings.TrimSuffix(strings.TrimSuffix(strings.TrimSuffix(path.Base(h.Name), ".txt"), "_v4"), "_v6")
		sc := bufio.NewScanner(tr)
		for sc.Scan() {
			if line, _, _ := strings.Cut(sc.Text(), "#"); strings.TrimSpace(line) != "" {
				f.add(strings.TrimSpace(line), label)
			}
		}
	}
	return f, nil
}

// update downloads every source; a failed source keeps its previous list.
func update(c *Config) map[string]string {
	lists, report := fetchAll(loadLists(), c.Lists)
	_ = writeJSON(listsPath, lists)
	return report
}

func fetchAll(lists Lists, custom []string) (Lists, map[string]string) {
	report := map[string]string{}
	fetchers := map[string]func() (found, error){
		"rkn": rknNetworks, "gov": govNetworks, "scan": scanNetworks,
		"custom": func() (found, error) { return customNetworks(custom) },
	}
	for _, src := range listSources {
		f, err := fetchers[src]()
		if src == "custom" && len(custom) == 0 {
			delete(lists.Sources, src)
			continue
		}
		if err == nil && len(f) < 1 {
			err = fmt.Errorf("too few networks: %d", len(f))
		}
		if err != nil {
			report[src] = "error: " + err.Error()
			continue
		}
		lists.Sources[src] = pack(f)
		report[src] = strconv.Itoa(len(f))
	}
	lists.Updated = time.Now().Unix()
	return lists, report
}

func pack(f found) SourceList {
	idx := map[string]int{}
	var labels, keys []string
	for k, l := range f {
		keys = append(keys, k)
		if _, ok := idx[l]; !ok {
			idx[l] = 0
			labels = append(labels, l)
		}
	}
	sort.Strings(labels)
	for i, l := range labels {
		idx[l] = i
	}
	sort.Strings(keys)
	s := SourceList{Updated: time.Now().Unix(), Labels: labels}
	for _, k := range keys {
		s.Nets = append(s.Nets, [2]any{k, idx[f[k]]})
	}
	return s
}

// customNetworks reads the user's own lists: one address or network per line, "#" starts a comment.
func customNetworks(urls []string) (found, error) {
	f := found{}
	for _, u := range urls {
		data, err := fetch(u)
		if err != nil {
			return nil, err
		}
		label := u
		if i := strings.Index(u, "://"); i >= 0 {
			label = strings.SplitN(u[i+3:], "/", 2)[0]
		}
		f.addCommented(string(data), label)
	}
	return f, nil
}

func updateCustom(c *Config) map[string]string {
	lists := loadLists()
	report := map[string]string{}
	if len(c.Lists) == 0 {
		delete(lists.Sources, "custom")
	} else if f, err := customNetworks(c.Lists); err != nil {
		// Old data may still hold a removed list: better unblock until the next update than keep blocking it.
		report["custom"] = "error: " + err.Error()
		delete(lists.Sources, "custom")
	} else {
		lists.Sources["custom"] = pack(f)
	}
	_ = writeJSON(listsPath, lists)
	return report
}
