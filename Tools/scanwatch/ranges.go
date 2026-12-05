package main

import (
	"net/netip"
	"sort"
	"strings"
)

// Range is an inclusive address range; nft takes ranges directly, so lists never need re-splitting into prefixes.
type Range struct{ Lo, Hi netip.Addr }

func (r Range) String() string {
	if r.Lo == r.Hi {
		return r.Lo.String()
	}
	return r.Lo.String() + "-" + r.Hi.String()
}

func parseRange(s string) (Range, bool) {
	s = strings.TrimSpace(s)
	if p, err := netip.ParsePrefix(s); err == nil {
		return prefixRange(p), true
	}
	if a, err := netip.ParseAddr(s); err == nil {
		a = a.Unmap()
		return Range{a, a}, true
	}
	if lo, hi, ok := strings.Cut(s, "-"); ok {
		a, e1 := netip.ParseAddr(strings.TrimSpace(lo))
		b, e2 := netip.ParseAddr(strings.TrimSpace(hi))
		if e1 == nil && e2 == nil && a.Is4() == b.Is4() && !b.Less(a) {
			return Range{a.Unmap(), b.Unmap()}, true
		}
	}
	return Range{}, false
}

func prefixRange(p netip.Prefix) Range {
	p = netip.PrefixFrom(p.Addr().Unmap(), p.Bits()).Masked()
	lo := p.Addr()
	b := lo.AsSlice()
	for i := p.Bits(); i < len(b)*8; i++ {
		b[i/8] |= 0x80 >> (i % 8)
	}
	hi, _ := netip.AddrFromSlice(b)
	return Range{lo, hi}
}

// merge sorts ranges of one family and joins overlapping or adjacent ones.
func merge(rs []Range) []Range {
	sort.Slice(rs, func(i, j int) bool { return rs[i].Lo.Less(rs[j].Lo) })
	var out []Range
	for _, r := range rs {
		if n := len(out); n > 0 && (!out[n-1].Hi.Less(r.Lo) || out[n-1].Hi.Next() == r.Lo) {
			if out[n-1].Hi.Less(r.Hi) {
				out[n-1].Hi = r.Hi
			}
			continue
		}
		out = append(out, r)
	}
	return out
}

// subtract removes protected ranges (own addresses, private networks, the admin) from a blocking range.
func subtract(r Range, keep []Range) []Range {
	parts := []Range{r}
	for _, k := range keep {
		if k.Lo.Is4() != r.Lo.Is4() {
			continue
		}
		var next []Range
		for _, p := range parts {
			if p.Hi.Less(k.Lo) || k.Hi.Less(p.Lo) {
				next = append(next, p)
				continue
			}
			if p.Lo.Less(k.Lo) {
				next = append(next, Range{p.Lo, k.Lo.Prev()})
			}
			if k.Hi.Less(p.Hi) {
				next = append(next, Range{k.Hi.Next(), p.Hi})
			}
		}
		parts = next
	}
	return parts
}

// tooWide skips list entries that would cover a large part of the internet by mistake.
func tooWide(r Range) bool {
	if r.Lo.Is4() {
		return r.Lo.As4()[0] != r.Hi.As4()[0]
	}
	lo, hi := r.Lo.As16(), r.Hi.As16()
	return lo[0] != hi[0] || lo[1] != hi[1] || lo[2] != hi[2]
}

func contains(r Range, a netip.Addr) bool { return !a.Less(r.Lo) && !r.Hi.Less(a) }
