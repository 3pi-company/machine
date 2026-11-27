"""عدّاد طلبات المنصات (طلب المسؤول 2026-11-28): كام طلب بنبعت لجوليب وجاهز وهنجر في الساعة وفي اليوم، مقابل سقف محسوب، وفرملة لو عدّينا.
كود بس من غير أي بيانات عميل ولا أسرار. الأرقام نفسها بتتكتب في فرع data الخاص بكل عميل (data/health/calls.json).

  meter.py count <calls.json> <limits.json> name=platform:path:field ...
      بيجمع رقم الطلبات من ملف الصحة بتاع كل مهمة، مرة واحدة لكل تشغيلة (بيقارن run_at بآخر قيمة اتعدّت)،
      على ساعة التشغيلة بتوقيت الرياض. وبيسجل تنبيه لو الساعة أو اليوم عدّى نسبة التحذير أو السقف.
  meter.py brake <calls.json> <limits.json> <platform>
      بيطبع brake ويرجّع 3 لو الساعة الحالية وصلت سقفنا (الدورة دي تتخطى المنصة دي)، وإلا يرجّع 0.
القياس هنا «مباشر»: الرقم اللي السكربت نفسه عدّه في تشغيلته. طلبات الـWorker لجاهز بتتحسب في اللوحة (مستنتجة من عدد الدورات)
ومحجوزة هنا كهامش ثابت في السقف (worker_per_hour)."""
import json
import os
import sys
from datetime import datetime, timedelta, timezone

RIY = timezone(timedelta(hours=3))
KEEP_DAYS = 35


def _load(p, d):
    try:
        with open(p, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return d


def _ts(s):
    try:
        return datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    except Exception:
        return None


def _caps(L, plat):
    c = (L.get("platforms") or {}).get(plat) or {}
    return c.get("our_hour"), c.get("our_day"), float(c.get("warn_pct") or 75), int(c.get("worker_per_hour") or 0)


def count(calls_p, limits_p, specs):
    C = _load(calls_p, {})
    L = _load(limits_p, {})
    C.setdefault("days", {}); C.setdefault("last", {}); C.setdefault("alerts", [])
    touched = set()
    for spec in specs:
        name, rest = spec.split("=", 1)
        plat, path, field = rest.split(":", 2)
        h = _load(path, None)
        if not isinstance(h, dict):
            continue
        run = h.get("run_at_utc")
        if not run or C["last"].get(name) == run:
            continue                                   # نفس التشغيلة اتعدّت قبل كده، أو المهمة اتخطت الدورة دي
        n = 0
        for f in field.split("|"):
            v = h.get(f)
            if isinstance(v, (int, float)):
                n = int(v); break
        C["last"][name] = run
        t = _ts(run)
        if t is None:
            continue
        r = t.astimezone(RIY)
        day, hr = r.strftime("%Y-%m-%d"), r.strftime("%H")
        D = C["days"].setdefault(day, {})
        P = D.setdefault(plat, {"total": 0, "runs": 0, "by": {}, "hours": {}})
        P["total"] += n; P["runs"] += 1
        P["by"][name] = P["by"].get(name, 0) + n
        P["hours"][hr] = P["hours"].get(hr, 0) + n
        if h.get("result") not in (None, "ok"):
            P["errors"] = P.get("errors", 0) + 1
        touched.add((day, hr, plat))
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    for day, hr, plat in touched:
        oh, od, wp, wk = _caps(L, plat)
        P = C["days"][day][plat]
        hn = P["hours"].get(hr, 0) + wk
        for scope, val, cap in (("hour", hn, oh), ("day", P["total"] + wk * 24, od)):
            if not cap:
                continue
            lvl = "over" if val >= cap else "warn" if val >= cap * wp / 100 else None
            if lvl and not any(a.get("day") == day and a.get("hr") == (hr if scope == "hour" else None) and a.get("platform") == plat
                               and a.get("scope") == scope and a.get("level") == lvl for a in C["alerts"]):
                C["alerts"].append({"at": now, "day": day, "hr": hr if scope == "hour" else None, "platform": plat, "scope": scope,
                                    "level": lvl, "n": val, "cap": cap})
    cut = (datetime.now(RIY) - timedelta(days=KEEP_DAYS)).strftime("%Y-%m-%d")
    C["days"] = {k: v for k, v in sorted(C["days"].items()) if k >= cut}
    C["alerts"] = [a for a in C["alerts"] if a.get("day", "") >= cut][-200:]
    C["limits"] = L.get("platforms") or {}
    C["updated_utc"] = now
    os.makedirs(os.path.dirname(calls_p) or ".", exist_ok=True)
    with open(calls_p, "w", encoding="utf-8") as f:
        json.dump(C, f, ensure_ascii=False, indent=1)


def brake(calls_p, limits_p, plat):
    C = _load(calls_p, {})
    oh, _, _, wk = _caps(_load(limits_p, {}), plat)
    if not oh:
        return 0
    r = datetime.now(RIY)
    n = (((C.get("days") or {}).get(r.strftime("%Y-%m-%d")) or {}).get(plat) or {}).get("hours", {}).get(r.strftime("%H"), 0) + wk
    if n >= oh:
        print("brake")
        return 3
    return 0


if __name__ == "__main__":
    a = sys.argv[1:]
    if a and a[0] == "count" and len(a) >= 3:
        count(a[1], a[2], a[3:])
    elif a and a[0] == "brake" and len(a) == 4:
        sys.exit(brake(a[1], a[2], a[3]))
    else:
        sys.exit("usage: meter.py count|brake ...")
