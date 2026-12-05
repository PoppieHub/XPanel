package main

import (
	"bufio"
	"net/netip"
	"os/exec"
	"sort"
	"strconv"
	"strings"
	"time"
)

const maxEvents = 20000

// Event is [time, ip, port, proto, source, action, network, label] to keep the reply small.
type Event [8]any

type lookupRow struct {
	r     Range
	label string
}

type lookup map[string][]lookupRow

func newLookup(lists Lists) lookup {
	lk := lookup{}
	for src, l := range lists.Sources {
		rs, labels := l.entries()
		rows := make([]lookupRow, len(rs))
		for i := range rs {
			rows[i] = lookupRow{rs[i], labels[i]}
		}
		sort.Slice(rows, func(i, j int) bool { return rows[i].r.Lo.Less(rows[j].r.Lo) })
		lk[src] = rows
	}
	return lk
}

// find looks back from the last range starting at or before the address: nested ranges sit close together.
func (lk lookup) find(src string, a netip.Addr) (string, string) {
	rows := lk[src]
	i := sort.Search(len(rows), func(i int) bool { return a.Less(rows[i].r.Lo) })
	for j := i - 1; j >= 0 && j >= i-64; j-- {
		if contains(rows[j].r, a) {
			return rows[j].r.String(), rows[j].label
		}
	}
	return "", ""
}

// parseLine reads "<unix.micro> kernel: XPS <src> <act> IN=.. SRC=.. PROTO=TCP .. DPT=..".
func parseLine(line string) (t float64, src, act string, fields map[string]string, ok bool) {
	ts, rest, found := strings.Cut(line, " ")
	if !found {
		return
	}
	i := strings.Index(rest, "XPS ")
	if i < 0 {
		return
	}
	parts := strings.Fields(rest[i+4:])
	if len(parts) < 3 {
		return
	}
	t, err := strconv.ParseFloat(ts, 64)
	if err != nil {
		return
	}
	fields = map[string]string{}
	for _, p := range parts[2:] {
		if k, v, ok := strings.Cut(p, "="); ok {
			switch k {
			case "SRC", "PROTO", "DPT":
				fields[k] = v
			}
		}
	}
	return t, parts[0], parts[1], fields, fields["SRC"] != ""
}

func journal(since int64, grep bool) *exec.Cmd {
	args := []string{"-k", "-q", "--no-pager", "-o", "short-unix", "--no-hostname", "--since=@" + strconv.FormatInt(since, 10)}
	if grep {
		args = append(args, "--grep=XPS ")
	}
	return exec.Command("journalctl", args...)
}

// readJournal streams the kernel log since a moment and calls back for every XPanel line; grep happens in journalctl.
func readJournal(since int64, each func(t float64, src, act, ip, proto string, port int)) {
	cmd := journal(since, true)
	if exec.Command("journalctl", "-k", "-q", "-n", "0", "--grep=XPS").Run() != nil {
		cmd = journal(since, false)
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		fail(1, "%v", err)
	}
	if err := cmd.Start(); err != nil {
		fail(1, "journalctl: %v", err)
	}
	sc := bufio.NewScanner(out)
	sc.Buffer(make([]byte, 64<<10), 1<<20)
	for sc.Scan() {
		t, src, act, f, ok := parseLine(sc.Text())
		if !ok {
			continue
		}
		port, _ := strconv.Atoi(f["DPT"])
		each(t, src, act, f["SRC"], strings.ToLower(f["PROTO"]), port)
	}
	_ = cmd.Wait()
}

func printEvents(since int64) {
	if floor := time.Now().Add(-31 * 24 * time.Hour).Unix(); since < floor {
		since = floor
	}
	lk := newLookup(loadLists())
	events := make([]Event, 0, 256)
	readJournal(since, func(t float64, src, act, ip, proto string, port int) {
		a, err := netip.ParseAddr(ip)
		if err != nil {
			return
		}
		cidr, label := lk.find(src, a.Unmap())
		events = append(events, Event{t, ip, port, proto, src, act, cidr, label})
		if len(events) > 2*maxEvents {
			events = append(events[:0], events[len(events)-maxEvents:]...)
		}
	})
	if len(events) > maxEvents {
		events = events[len(events)-maxEvents:]
	}
	emit(map[string]any{"now": time.Now().Unix(), "events": events})
}
