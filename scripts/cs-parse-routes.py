import re, json, glob, os, collections

CACHE = "/Github/cs-codebase/data/cache"
host_map = {
    "cyclesoftware": "s02.cyclesoftware.local",
    "accounts_twsc": "accounts.twsc.local",
    "api_twsc": "api.twsc.local",
    "betalen_twsc": "betalen.twsc.local",
    "betalen_velopay": "betalen.velopay.local",
    "payer_velopay": "payer.velopay.local",
    "accounts_repvelo": "accounts.repvelo.local",
    "repvelo": "repvelo.local",
    "cdn_cyclesoftware": "s02.cyclesoftware.local",
    "twsc": "twsc.local",
    "velopay": "velopay.local",
    "tweewieleraanbod": "tweewieleraanbod.local",
}

# capture each route block: kernel/class/method/uri_pattern appear together, in order
block_re = re.compile(
    r"'kernel'\s*=>\s*'([^']*)'.*?"
    r"'class'\s*=>\s*'([^']*)'.*?"
    r"'method'\s*=>\s*'([^']*)'.*?"
    r"'uri_pattern'\s*=>\s*'([^']*)'",
    re.S,
)
# nearest preceding HTTP method selector
http_re = re.compile(r"(?:case\s*'([A-Z]+)'|(default))\s*:")

routes = []
for path in sorted(glob.glob(os.path.join(CACHE, "routing_*.php"))):
    fname = os.path.basename(path)[len("routing_"):-4]  # strip prefix + .php
    # host = longest known prefix match
    host = None
    for key in sorted(host_map, key=len, reverse=True):
        if fname.startswith(key):
            host = host_map[key]; break
    txt = open(path, encoding="utf-8", errors="replace").read()
    for m in block_re.finditer(txt):
        kernel, cls, cmethod, uri = m.group(1), m.group(2), m.group(3), m.group(4)
        # find the nearest 'case X:'/'default:' before this block
        pre = txt[:m.start()]
        hm = None
        for hmatch in http_re.finditer(pre):
            hm = hmatch.group(1) or "ANY"
        routes.append({
            "file": fname, "host": host, "http": hm or "ANY",
            "uri_pattern": uri,
            "kernel": kernel.split("\\")[-1],
            "controller": cls.split("\\")[-1], "controller_fqcn": cls,
            "action": cmethod,
        })

# dedupe identical (host, uri, http, controller, action)
seen = set(); uniq = []
for r in routes:
    k = (r["host"], r["uri_pattern"], r["http"], r["controller_fqcn"], r["action"])
    if k in seen: continue
    seen.add(k); uniq.append(r)

out = "/tmp/claude-1000/s/145201111809/scratchpad/route_inventory.json"
json.dump(uniq, open(out, "w"), indent=1)

print("routing files parsed:", len(glob.glob(os.path.join(CACHE,'routing_*.php'))))
print("total route entries:", len(routes), "| unique:", len(uniq))
print("\nby HTTP method:")
for k,v in collections.Counter(r["http"] for r in uniq).most_common():
    print("  %-6s %d" % (k, v))
print("\nby kernel (auth posture):")
for k,v in collections.Counter(r["kernel"] for r in uniq).most_common():
    print("  %-34s %d" % (k, v))
print("\ntop app paths (first 2 segments):")
def seg2(u):
    p=[s for s in u.split("/") if s][:2]; return "/"+"/".join(p)
for k,v in collections.Counter(seg2(r["uri_pattern"]) for r in uniq).most_common(18):
    print("  %-26s %d" % (k, v))
print("\nwrote", out)
