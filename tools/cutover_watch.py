#!/usr/bin/env python3
"""مراقب القطع: لكل علم كتابة موجود، لو المنصة رفضت أو آخر تشغيلتين فشلوا أو الكتابة وقفت، بيمسح العلم (الرجوع) ويبلغ.
السجل العام: أعداد وحالة بس. الاستخدام: cutover_watch.py <مجلد doom-ops فرع office> <ملف النتيجة>"""
import json, os, subprocess, sys, time, urllib.request

REPO, OUT = sys.argv[1], sys.argv[2]
GH = os.environ["GH_TOKEN"]
FLAGS = {  # علم: (ملف الحالة، الورك فلو، اسم الوظيفة أو "" للكل، وصف)
    "HS_WRITE": ("hs_write_state.json", "hs_write_branch.yml", "", "هنجر دوم"),
    "JAHEZ_WRITE": ("jz_write_state.json", "jahez_write.yml", "", "جاهز دوم"),
    "VERA_HS_WRITE": ("vera_hs_write_state.json", "vera_write.yml", "(hs)", "هنجر فيرا"),
    "VERA_JAHEZ_WRITE": ("vera_jz_write_state.json", "vera_write.yml", "(jz)", "جاهز فيرا"),
}


def gh(path):
    req = urllib.request.Request("https://api.github.com/repos/3pi-company/machine/" + path,
                                 headers={"Authorization": "Bearer " + GH, "Accept": "application/vnd.github+json", "User-Agent": "3pi-watch"})
    return json.loads(urllib.request.urlopen(req, timeout=30).read())


def conclusions(wf, job, since):
    """نتايج آخر التشغيلات بعد وضع العلم (الأحدث أولا)."""
    out = []
    for r in gh(f"actions/workflows/{wf}/runs?per_page=8&status=completed").get("workflow_runs", []):
        if r["created_at"] < since or r["conclusion"] in ("cancelled", "skipped"):
            continue
        c = r["conclusion"]
        if job:
            js = [j for j in gh(f"actions/runs/{r['id']}/jobs").get("jobs", []) if job in j["name"]]
            if not js:
                continue
            c = js[0]["conclusion"]
        out.append(c)
        if len(out) == 2:
            break
    return out


down = []
for flag, (state, wf, job, name) in FLAGS.items():
    path = os.path.join(REPO, "_office", flag)
    if not os.path.isfile(path):
        continue
    since = subprocess.run(["git", "-C", REPO, "log", "-1", "--format=%ct", "--", "_office/" + flag], capture_output=True, text=True).stdout.strip()
    since = int(since or time.time())
    try:
        st = json.load(open(os.path.join(REPO, "_office", state), encoding="utf-8"))
    except (OSError, ValueError):
        st = {}
    why = ""
    if st.get("blocked_until", 0) > time.time():
        why = "المنصة رفضت الطلبات (403 أو 429)"
    else:
        c = conclusions(wf, job, time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(since)))
        if len(c) == 2 and all(x != "success" for x in c):
            why = "آخر دورتين فشلوا"
        elif time.time() - max(st.get("last", 0), since) > 100 * 60:
            why = "مفيش دورة كتابة من أكتر من 100 دقيقة"
    print(f"{flag}: {'FALLBACK' if why else 'ok'}")
    if why:
        down.append({"flag": flag, "name": name, "why": why, "branches": open(path, encoding="utf-8").read().strip()})
json.dump(down, open(OUT, "w", encoding="utf-8"), ensure_ascii=False)
