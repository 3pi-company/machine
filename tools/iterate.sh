#!/usr/bin/env bash
# دورة مزامنة واحدة لـC-0002 وC-0001 (قراءة فقط من جوليب). التفاصيل في ملف داخلي بس، والسجل العام بيطبع سطر واحد لكل عميل
# (مشغّل صامت: ممنوع أرقام أو أسماء أو باركودات في سجل ريبو عام). فشل عميل ما بيوقفش التاني.
set -u
ROOT="$(pwd)"; CODE="$ROOT/code"; LOG="$ROOT/iter.log"; : > "$LOG"
GN="3pi"; GE="353338283+3pi-company@users.noreply.github.com"
R2="https://x-access-token:${PUSH_TOKEN}@github.com/3pi-company/c0002-dashboard.git"
R1="https://x-access-token:${PUSH_TOKEN}@github.com/3pi-company/c0001-dashboard.git"
cp_if() { [ -f "$1" ] && cp "$1" "$2"; }
verdict() { grep -o '"result": *"[a-z_]*"' "$1" 2>/dev/null | head -1 | sed 's/.*: *//' || true; }

hist() {  # $1 مجلد الفرع: لقطة قيمة المخزون اليومية + أيام النفاد لكل صنف + بيانات الأصناف اللي عليها رصيد (للمشتريات)
  python3 - "$1" <<'PY' >>"$LOG" 2>&1 || true
import json, os, sys, glob, datetime
d = sys.argv[1]; S = os.path.join(d, "data/store")
sp = os.path.join(S, "stock.json"); hp = os.path.join(S, "stock_history.json")
try:
    st = json.load(open(sp))
except Exception:
    sys.exit(0)
now = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=3)
day = now.strftime("%Y-%m-%d")
v = st.get("valuation") or {}
h = json.load(open(hp)) if os.path.exists(hp) else {}
h[day] = {"total": v.get("total"), "by_category": v.get("by_category"), "unpriced": v.get("items_unpriced"), "at_utc": st.get("as_of_utc")}
json.dump(h, open(hp, "w"), ensure_ascii=False, separators=(",", ":"))
# أيام النفاد (رد كلود الشخصي 2026-11-27): لكل لقطة رصيد جديدة بنعد الأصناف اللي رصيدها صفر أو مش موجودة في اللقطة
qty = st.get("qty") or {}
prods = json.load(open(os.path.join(S, "products.json"))) if os.path.exists(os.path.join(S, "products.json")) else {}
os.makedirs(os.path.join(S, "stock_days"), exist_ok=True)
fp = os.path.join(S, "stock_days", day[:7] + ".json")
sd = json.load(open(fp)) if os.path.exists(fp) else {}
e = sd.setdefault(day, {"n": 0, "out": {}, "last": None})
if st.get("as_of_utc") and st.get("as_of_utc") != e.get("last"):
    e["n"] += 1; e["last"] = st.get("as_of_utc")
    for pid in set(qty) | set(prods):
        if float(qty.get(pid) or 0) <= 0:
            e["out"][pid] = e["out"].get(pid, 0) + 1
    json.dump(sd, open(fp, "w"), separators=(",", ":"))
# أول يوم الصنف ظهر في رصيد الفرع (عشان الصنف الجديد يتحسب على أيام وجوده). الموجودين أول يوم بياخدوا _start
fsp = os.path.join(S, "first_seen.json")
fs = json.load(open(fsp)) if os.path.exists(fsp) else {"_start": day}
ch = False
for pid, qv in qty.items():
    if pid not in fs and float(qv or 0) > 0:
        fs[pid] = fs["_start"] if day == fs["_start"] else day; ch = True
if ch or not os.path.exists(fsp):
    json.dump(fs, open(fsp, "w"), separators=(",", ":"))
# بيانات الأصناف اللي عليها رصيد ومش في products.json (من الماستر)
ms = sorted(glob.glob(os.path.join(d, "data/master/master_*.json")))
if ms:
    try:
        mi = {str(x.get("product_id")): x for x in json.load(open(ms[0])).get("items", [])}
        sp2 = {}
        for pid in qty:
            if pid in prods or pid not in mi:
                continue
            x = mi[pid]
            sp2[pid] = {"code": x.get("code"), "n": x.get("name_ar") or x.get("name_en"), "cat": x.get("category"),
                        "cost": x.get("cost"), "bc": x.get("barcode") or None}
        json.dump(sp2, open(os.path.join(S, "stock_products.json"), "w"), ensure_ascii=False, separators=(",", ":"))
    except Exception:
        pass
PY
}

push_data() {  # $1 مجلد الفرع، $2 الـremote
  ( cd "$1" && git config user.name "$GN" && git config user.email "$GE" && git add data
    if ! git diff --cached --quiet; then
      git commit -q -m "machine sync $(date -u +%H%M)"
      git push -q "$2" HEAD:data || { git pull -q --rebase "$2" data && git push -q "$2" HEAD:data; }
    fi ) >>"$LOG" 2>&1
}

c0002() {
  rm -rf "$ROOT/db2" "$ROOT/w2"; mkdir -p "$ROOT/w2/data/rest_store" "$ROOT/w2/data/master"
  git clone -q --depth 1 --branch data "$R2" "$ROOT/db2" >>"$LOG" 2>&1 || { echo "c0002: clone-fail"; return 1; }
  cp_if db2/data/rest_store/pos_store.json w2/data/rest_store/; cp_if db2/data/master/master_c0002.json w2/data/master/
  cp_if db2/data/health/sync.json w2/prev_health.json
  cp_if db2/data/health/stock.json w2/prev_stock_health.json   # الرصيد مرة في الساعة بس (2026-11-26)
  ( cd w2 && timeout 120 python ../code/c0002/sync.py ) >>"$LOG" 2>&1 || true
  ( cd w2 && timeout 120 python ../code/c0002/stock_pull.py ) >>"$LOG" 2>&1 || true
  mkdir -p db2/data/health db2/data/rest_store db2/data/store
  cp_if w2/out/data/rest_store/pos_store.json db2/data/rest_store/
  cp_if w2/out/data/health/sync.json db2/data/health/; cp_if w2/out/data/health/stock.json db2/data/health/
  [ -d w2/out/data/store ] && cp -r w2/out/data/store/. db2/data/store/
  hist "$ROOT/db2"
  push_data "$ROOT/db2" "$R2"
  echo "c0002: $(verdict w2/out/data/health/sync.json)"
}

c0001() {
  rm -rf "$ROOT/db1" "$CODE/c0001/out"; mkdir -p "$CODE/c0001/data/master"
  git clone -q --depth 1 --branch data "$R1" "$ROOT/db1" >>"$LOG" 2>&1 || { echo "c0001: clone-fail"; return 1; }
  cp_if db1/data/master/master_c0001.json "$CODE/c0001/data/master/"
  mkdir -p "$CODE/c0001/data/store"; cp_if db1/data/store/stock.json "$CODE/c0001/data/store/"
  # سحب تراكمي (2026-11-26): المخزن السابق للمبيعات + صحة الرصيد السابقة (عشان الرصيد يتسحب مرة في الساعة بس، مش كل دورة)
  mkdir -p "$CODE/c0001/data/rest_store"; cp_if db1/data/rest_store/pos_store.json "$CODE/c0001/data/rest_store/"
  [ -f "$ROOT/db1/data/health/stock.json" ] && cp "$ROOT/db1/data/health/stock.json" "$CODE/c0001/prev_stock_health.json"
  [ -f "$ROOT/db1/data/health/sync.json" ] && cp "$ROOT/db1/data/health/sync.json" "$CODE/c0001/prev_health.json"   # عشان تنبيه الهامش يتقصر على الأصناف المباعة أو اللي في رصيد الفرع (relevant_pids)
  ( cd "$CODE/c0001" && BACKFILL_DAYS=60 timeout 120 python pull_sales.py ) >>"$LOG" 2>&1 || true
  ( cd "$CODE/c0001" && timeout 120 python stock_pull.py ) >>"$LOG" 2>&1 || true
  O="$CODE/c0001/out/data"; mkdir -p db1/data/health db1/data/rest_store db1/data/store
  cp_if "$O/rest_store/pos_store.json" db1/data/rest_store/
  cp_if "$O/health/sync.json" db1/data/health/; cp_if "$O/health/stock.json" db1/data/health/
  [ -d "$O/store" ] && cp -r "$O/store/." db1/data/store/
  hist "$ROOT/db1"
  push_data "$ROOT/db1" "$R1"
  echo "c0001: $(verdict "$O/health/sync.json")"
}

c0002 || true
c0001 || true
