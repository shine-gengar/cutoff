# Node example

The same engine, outside the page and outside the MoonBit toolchain: the
compiler's JS bundle (`web/vendor/cutoff.mjs`) exports `cutoff_api`, the
string-in / JSON-out protocol the console uses.

```bash
node examples/node/main.mjs
```

Expected output:

```
cutoff 0.3.12 from Node (no DOM, no MoonBit toolchain)
after A1 = 42: visited=4 recomputed=2 skipped=2 changed=1
A1..D1 = A1:42  B1:5  C1:6  D1:12
trace: A1=root  B1=input_changed(same)  C1=cutoff(same)  D1=cutoff(same)
why C1 -> B1 (=A1-A1+5, 5, 1 hop)
cell,why,value,text,changed,stopped_by
A1,root,42,42,yes,
B1,input_changed,5,=A1-A1+5,no,B1
trace covers 4 of 4 visited cells (truncated: false)
```

`B1` is `=A1-A1+5`; it recomputes, lands on the same 5, and the wave stops
there. That is the whole point of the engine in four cells, without a browser.
The last line comes from the protocol, not from the example: the trace is capped
at 512 rows, so `trace` says how many of the visited cells it covers.
