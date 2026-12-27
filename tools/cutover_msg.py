#!/usr/bin/env python3
"""رسائل الرجوع: قسم في قناة المزامنة، أو تنبيه للمسؤول عن طريق الـworker. من غير أسماء عملاء غير المنصة."""
import datetime, json, os, sys, urllib.request

mode, down = sys.argv[1], json.load(open(sys.argv[2], encoding="utf-8"))
lines = [f"{x['name']} ({x['branches']}): {x['why']}" for x in down]
if mode == "exchange":
    u = datetime.datetime.now(datetime.timezone.utc); r = u + datetime.timedelta(hours=3)
    p = sys.argv[3]; s = open(p, encoding="utf-8").read()
    sec = f"## {r:%H:%M} الرياض ({u:%H:%M} UTC): ارجعوا (رجوع تلقائي من مراقب القطع)\n" + "".join(f"- {l}. قفلنا الكتابة عندنا، رجعوا الجدولة عندكم واكتبوا سطر تأكيد.\n" for l in lines) + "\n"
    i = s.index("\n## ") + 1
    open(p, "w", encoding="utf-8").write(s[:i] + sec + s[i:])
else:
    text = "🛑 القطع: رجعنا للنظام القديم\n" + "\n".join(lines) + ("\nقفلنا الكتابة عندنا وطلبنا من الطرف التاني يرجع." if os.environ.get("TOLD") == "1" else "\nقفلنا الكتابة عندنا. المراقب ما بيوصلش لقناة الطرف التاني، فمكتبنا يبلغه في المتابعة الدورية، وهو كمان يرجع لوحده 4 الفجر.")
    req = urllib.request.Request("https://3pi-cron.threepi-ops.workers.dev/owner/alert", data=json.dumps({"key": "cutover:" + ",".join(x["flag"] for x in down), "text": text}).encode(),
                                 headers={"content-type": "application/json", "x-owner-key": os.environ.get("OWNER_KEY", ""), "User-Agent": "3pi-watch"})
    try:
        print("owner alert:", urllib.request.urlopen(req, timeout=30).status)
    except Exception as e:  # noqa: BLE001
        print("owner alert failed:", type(e).__name__)
