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

# عدّاد طلبات المنصات (2026-11-28): بعد كل دورة بيجمع أرقام الطلبات من ملفات الصحة في data/health/calls.json، وقبل كل مهمة بيفرمل لو الساعة وصلت السقف
METER="$CODE/tools/meter.py"; LIMITS="$CODE/config/limits.json"
meter() {  # $1 مجلد الفرع، والباقي name=platform:path:field
  local d="$1"; shift
  ( cd "$ROOT" && python3 "$METER" count "$d/data/health/calls.json" "$LIMITS" "$@" ) >>"$LOG" 2>&1 || true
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
  local brk=""; python3 "$METER" brake db2/data/health/calls.json "$LIMITS" julib >/dev/null || brk=" brake"
  if [ -z "$brk" ]; then
    ( cd w2 && timeout 120 python ../code/c0002/sync.py ) >>"$LOG" 2>&1 || true
    ( cd w2 && timeout 120 python ../code/c0002/stock_pull.py ) >>"$LOG" 2>&1 || true
  fi
  mkdir -p db2/data/health db2/data/rest_store db2/data/store
  cp_if w2/out/data/rest_store/pos_store.json db2/data/rest_store/
  cp_if w2/out/data/health/sync.json db2/data/health/; cp_if w2/out/data/health/stock.json db2/data/health/
  [ -d w2/out/data/store ] && cp -r w2/out/data/store/. db2/data/store/
  hist "$ROOT/db2"
  meter "$ROOT/db2" julib_sync=julib:db2/data/health/sync.json:requests\|requests_used julib_stock=julib:db2/data/health/stock.json:requests
  # نصوص تيليجرام للرشيدي (2026-11-29): التقرير الدوري وملخص اليوم بيتبنوا كل دورة، والـWorker هو اللي بيبعت (بعد ما الرشيدي يفعّل تيليجرام)
  [ -f "$ROOT/c1code/telegram_notify.py" ] || git clone -q --depth 1 --branch main "https://x-access-token:${PUSH_TOKEN}@github.com/3pi-company/c0001-dashboard.git" "$ROOT/c1code" >>"$LOG" 2>&1 || true
  if [ -f "$ROOT/c1code/telegram_notify.py" ]; then
    export TG_CLIENT=c0002
    ( cd "$ROOT/c1code" && timeout 60 python telegram_notify.py live "$ROOT/db2/data" "$ROOT/db2/data/live" ) >>"$LOG" 2>&1 || true
    if [ "$(TZ=Asia/Riyadh date +%-H)" -lt 12 ]; then
      ( cd "$ROOT/c1code" && timeout 60 python telegram_notify.py build "$ROOT/db2/data" "$ROOT/db2/data/live" ) >>"$LOG" 2>&1 || true
    fi
    unset TG_CLIENT
  fi
  push_data "$ROOT/db2" "$R2"
  echo "c0002: $(verdict w2/out/data/health/sync.json)$brk"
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
  local brk=""; python3 "$METER" brake db1/data/health/calls.json "$LIMITS" julib >/dev/null || brk=" brake"
  if [ -z "$brk" ]; then
    ( cd "$CODE/c0001" && BACKFILL_DAYS=60 timeout 120 python pull_sales.py ) >>"$LOG" 2>&1 || true
    ( cd "$CODE/c0001" && timeout 120 python stock_pull.py ) >>"$LOG" 2>&1 || true
  fi
  O="$CODE/c0001/out/data"; mkdir -p db1/data/health db1/data/rest_store db1/data/store
  cp_if "$O/rest_store/pos_store.json" db1/data/rest_store/
  cp_if "$O/health/sync.json" db1/data/health/; cp_if "$O/health/stock.json" db1/data/health/
  [ -d "$O/store" ] && cp -r "$O/store/." db1/data/store/
  hist "$ROOT/db1"
  local jz; jz=$(jahez1 2>>"$LOG" || true)
  # نصوص تيليجرام لعلي (2026-11-27): التقرير الدوري كل دورة، وتقرير نهاية اليوم بعد نص الليل لحد الضهر. الـWorker هو اللي بيبعت
  if [ -f "$ROOT/c1code/telegram_notify.py" ]; then
    ( cd "$ROOT/c1code" && timeout 60 python telegram_notify.py live "$ROOT/db1/data" "$ROOT/db1/data/jahez" ) >>"$LOG" 2>&1 || true
    if [ "$(TZ=Asia/Riyadh date +%-H)" -lt 12 ]; then
      ( cd "$ROOT/c1code" && timeout 60 python telegram_notify.py build "$ROOT/db1/data" "$ROOT/db1/data/jahez" ) >>"$LOG" 2>&1 || true
    fi
  fi
  meter "$ROOT/db1" julib_sync=julib:db1/data/health/sync.json:requests\|requests_used julib_stock=julib:db1/data/health/stock.json:requests \
        jahez_read=jahez:db1/data/jahez/health.json:api_calls jahez_sync=jahez:db1/data/jahez/sync_health.json:api_calls
  # تاريخ انتهاء توكن الحلقة (PUSH_TOKEN) من رد GitHub نفسه، عشان غرفة العمليات تنبّه قبلها (2026-11-28). من غير أي قيمة سر
  python3 - "$ROOT/db1/data/health/tokens.json" <<'PY' >>"$LOG" 2>&1 || true
import json, os, sys, urllib.request, datetime
try:
    r = urllib.request.urlopen(urllib.request.Request("https://api.github.com/rate_limit", headers={"Authorization": "Bearer " + os.environ.get("PUSH_TOKEN", ""), "User-Agent": "3pi-machine"}), timeout=20)
    exp = r.headers.get("github-authentication-token-expiration")
except Exception:
    exp = "unknown"
p = sys.argv[1]; h = json.load(open(p)) if os.path.exists(p) else {}
if h.get("push_token_exp") != exp or h.get("day") != datetime.date.today().isoformat():
    h.update(push_token_exp=exp, day=datetime.date.today().isoformat())
    json.dump(h, open(p, "w"), indent=1)
PY
  push_data "$ROOT/db1" "$R1"
  echo "c0001: $(verdict "$O/health/sync.json")$brk jz:${jz:-?}"
}

jahez1() {  # جاهز لـC-0001 (قرار المسؤول 2026-11-27 + رد كلود الشخصي v33): قراية الطلبات والمنيو ثم تحديث التوفر في دورة واحدة.
  # الكود والإعدادات من الريبو الخاص وقت التشغيل (مش متنسخة هنا)، والنتيجة في فرع data الخاص، والسجل العام كلمة واحدة.
  # بيشتغل بس لو أسرار جاهز موجودة هنا والريبو الخاص قايل runner=machine (config/jahez_runner.json)، غير كده الـWorker بيشغّل الـworkflows القديمة.
  # علامة حالة في فرع data الخاص (من غير أي قيمة سر): هل أسرار جاهز موجودة هنا، ومين المشغّل
  python3 - "$ROOT/db1/data/health/jz_machine.json" "${CLIENT_C0001_JAHEZ_TOKEN:+1}" <<'PY' >>"$LOG" 2>&1 || true
import json, sys, os, datetime
os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True)
p = sys.argv[1]; h = json.load(open(p)) if os.path.exists(p) else {}
h.update(secrets=sys.argv[2] == "1", seen_utc=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:00Z"))
json.dump(h, open(p, "w"), indent=1)
PY
  [ -n "${CLIENT_C0001_JAHEZ_TOKEN:-}" ] || { echo "skip"; return 0; }
  case ",${PLATFORM_PAUSE:-}," in *,jahez,*|*,all,*) echo "paused"; return 0;; esac
  local C1="$ROOT/c1code" J="$ROOT/jw" S="$ROOT/js"
  rm -rf "$C1" "$J" "$S"
  git clone -q --depth 1 --branch main "https://x-access-token:${PUSH_TOKEN}@github.com/3pi-company/c0001-dashboard.git" "$C1" >>"$LOG" 2>&1 || { echo "clone-fail"; return 1; }
  python3 -c "import json,sys; sys.exit(0 if json.load(open('$C1/config/jahez_runner.json')).get('runner')=='machine' else 1)" 2>/dev/null || { echo "off"; return 0; }
  # موعد الدورة: كل 30 دقيقة من 9 الصبح لـ2 بالليل بتوقيت الرياض (6–23 UTC)، وكل ساعة غير كده. المرجع: آخر تشغيلة في فرع data
  local due
  due=$(python3 - "$ROOT/db1/data/jahez/sync_health.json" <<'PY'
import json, sys
from datetime import datetime, timezone
try:
    h = json.load(open(sys.argv[1])); t = h.get("run_at_utc") or h.get("last_success_utc")
    last = datetime.fromisoformat(t.replace("Z", "+00:00"))
except Exception:
    print(1); sys.exit()
now = datetime.now(timezone.utc)
print(1 if (now - last).total_seconds() / 60 >= (28 if 6 <= now.hour <= 23 else 58) else 0)
PY
)
  [ "$due" = "1" ] || { echo "wait"; return 0; }
  python3 "$METER" brake "$ROOT/db1/data/health/calls.json" "$LIMITS" jahez >/dev/null || { echo "brake"; return 0; }
  ( cd "$C1" && timeout 120 python -m pytest -q tests/test_jahez_ro.py tests/test_jahez_sync.py ) >>"$LOG" 2>&1 || { echo "tests-fail"; return 1; }
  mkdir -p "$J/prev" "$S/in" "$S/config" "$ROOT/db1/data/jahez"
  cp "$ROOT"/db1/data/jahez/*.json "$J/prev/" 2>/dev/null || true
  ( cd "$J" && PYTHONPATH="$C1" timeout 300 python "$C1/jahez_pull.py" ) >>"$LOG" 2>&1 || true
  cp "$J"/out/data/jahez/*.json "$ROOT/db1/data/jahez/" 2>/dev/null || true
  cp "$C1/config/jahez_sync.json" "$C1/config/jahez_excluded.json" "$S/config/"
  cp_if "$ROOT/db1/data/jahez/catalog.json" "$S/in/"; cp_if "$ROOT/db1/data/store/stock.json" "$S/in/"
  cp_if "$ROOT/db1/data/master/master_c0001.json" "$S/in/"
  cp_if "$ROOT/db1/data/jahez/sync_state.json" "$S/in/"; cp_if "$ROOT/db1/data/jahez/sync_health.json" "$S/in/"
  ( cd "$S" && PYTHONPATH="$C1" timeout 900 python "$C1/jahez_sync.py" ) >>"$LOG" 2>&1 || true
  cp "$S"/out/data/jahez/sync_*.json "$ROOT/db1/data/jahez/" 2>/dev/null || true
  cp "$S"/out/data/jahez/price_*.json "$ROOT/db1/data/jahez/" 2>/dev/null || true
  echo "$(verdict "$J/out/data/jahez/health.json")/$(verdict "$S/out/data/jahez/sync_health.json")"
}

c0002 || true
c0001 || true
