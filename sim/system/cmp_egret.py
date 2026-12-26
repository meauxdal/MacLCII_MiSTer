#!/usr/bin/env python3
"""Find where tb_lcii's Egret trace (+ETRACE) leaves MAME's (trace egret:egret).

  cmp_egret.py <mame trace> <sim trace>
"""
import sys

mt = [l.rstrip() for l in open(sys.argv[1], errors="replace") if len(l) > 5 and l[4] == ":"]
st = [l.strip().upper() for l in open(sys.argv[2])]
for i, (a, b) in enumerate(zip(mt, st)):
    if a[:4] != b:
        print(f"diverge at {i}: MAME {a[:4]}, sim {b}")
        for l in mt[max(0, i - 10):i + 2]:
            print("  ", l)
        print("sim:", " ".join(st[i:i + 12]))
        sys.exit(1)
print(f"{min(len(mt), len(st))} instructions agree")
