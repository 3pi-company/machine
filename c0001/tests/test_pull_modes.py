"""الدورة الخفيفة = فواتير جديدة بس، والأوسع كل ساعة، والكامل مرة في اليوم. ومفيش فاتورة قديمة تضيع في الدمج."""
import json, os, sys
from datetime import datetime, timedelta, timezone
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import juleb_web as jw
import pull_sales

NOW = datetime.now(timezone.utc)
ts = lambda h: (NOW - timedelta(hours=h)).strftime("%Y-%m-%d %H:%M:%S")
ORDERS = [{"id": i, "name": f"o{i}", "date_order": ts(h), "state": "paid", "amount_total": 10, "amount_tax": 0, "amount_paid": 10,
           "amount_return": 0, "session_id": [1, "s"], "user_id": [5, "u"], "company_id": [1, "c"], "partner_id": False}
          for i, h in ((1, 24 * 30), (2, 20), (3, 1))]


def run(tmp, monkeypatch, **age):
    calls = []

    class T:
        def __init__(self, *a, **k): self.used = 0

    class S:
        def __init__(self, t): self.t = t
        def login(self, *a): return {"companies": 1}
        def read_all(self, model, dom, fields, page=1000):
            self.t.used += 1; calls.append(model)
            if model == "pos.order": return [dict(o) for o in ORDERS if o["date_order"] >= dom[0][2]]
            if model == "pos.order.line": return [{"id": i * 10, "order_id": [i, ""], "product_id": [7, "صنف"], "qty": 1, "price_unit": 10,
                                                   "price_subtotal": 10, "price_subtotal_incl": 10, "discount": 0} for i in dom[0][2]]
            if model == "pos.payment": return [{"id": i * 100, "pos_order_id": [i, ""], "amount": 10, "payment_method_id": [3, "Cash"],
                                                "payment_date": ts(1), "session_id": [1, ""]} for i in dom[0][2]]
            if model == "pos.payment.method": return [{"id": 3, "name": "Cash"}]
            if model == "product.product": return [{"id": 7, "default_code": "A", "barcode": "1", "categ_id": [1, "دواء"], "standard_price": 5, "lst_price": 10}]
            return [{"id": 1, "config_id": [1, ""], "start_at": ts(3), "stop_at": False, "state": "opened"}]
    monkeypatch.chdir(tmp); monkeypatch.setattr(jw, "Transport", T); monkeypatch.setattr(jw, "Session", S)
    for k in ("URL", "DB", "USER", "PASS"): monkeypatch.setenv(f"CLIENT_C0001_JULEB_{k}", "x")
    os.makedirs("data/rest_store", exist_ok=True)
    if os.path.exists("out/data/rest_store/pos_store.json"):
        st = json.load(open("out/data/rest_store/pos_store.json"))
        for k, mins in age.items(): st[k] = (NOW - timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%SZ")
        json.dump(st, open("data/rest_store/pos_store.json", "w"))
    assert pull_sales.main() == 0
    return json.load(open("out/data/rest_store/pos_store.json")), json.load(open("out/data/health/sync.json")), calls


def test_modes(tmp_path, monkeypatch):
    st, rep, _ = run(tmp_path, monkeypatch)
    assert rep["mode"] == "full" and len(st["orders"]) == 3
    st, rep, calls = run(tmp_path, monkeypatch, wide_at=10, synced_at_utc=10)
    assert rep["mode"] == "fast" and rep["recon"]["orders"] == 1
    assert calls == ["pos.order", "pos.order.line", "pos.payment"]
    assert len(st["orders"]) == 3 and len(st["lines"]) == 3 and len(st["payments"]) == 3
    assert st["payment_methods"]["3"]["name"] == "Cash" and st["products_info"]["7"]["cat"] == "دواء" and st["sessions"]
    st, rep, calls = run(tmp_path, monkeypatch, wide_at=60, synced_at_utc=10)
    assert rep["mode"] == "incremental" and "pos.session" in calls and rep["recon"]["orders"] == 2 and len(st["orders"]) == 3
    _, rep, _ = run(tmp_path, monkeypatch, wide_at=10, synced_at_utc=10, full_at=25 * 60)
    assert rep["mode"] == "full"
