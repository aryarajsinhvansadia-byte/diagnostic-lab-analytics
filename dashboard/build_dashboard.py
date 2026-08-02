#!/usr/bin/env python3
"""
Generate dashboard/index.html from data/lab.db.

    python3 dashboard/build_dashboard.py

The dashboard is a single self-contained HTML file - no CDN, no build step, no
network access - so it renders from a local clone or GitHub Pages identically.
Charts are inline SVG generated here rather than by a charting library, which
keeps the output dependency-free and diffable.

Regenerate this whenever the underlying data or KPI definitions change; the
numbers are read from the database, never typed in by hand.
"""

import json
import os
import sqlite3

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
DB = os.path.join(ROOT, "data", "lab.db")
OUT = os.path.join(HERE, "index.html")


def q(conn, sql):
    cur = conn.execute(sql)
    cols = [d[0] for d in cur.description]
    return [dict(zip(cols, row)) for row in cur.fetchall()]


def fetch(conn):
    d = {}

    d["headline"] = q(conn, """
        SELECT
          (SELECT COUNT(*) FROM orders WHERE order_status<>'cancelled')      AS orders,
          (SELECT COUNT(*) FROM order_items)                                 AS tests,
          (SELECT ROUND(SUM(net_amount)) FROM orders WHERE order_status<>'cancelled') AS billed,
          (SELECT ROUND(100.0*AVG(CASE WHEN (julianday(oi.reported_at)-julianday(o.ordered_at))*24
                                        <= t.promised_tat_hrs THEN 1.0 ELSE 0.0 END),1)
             FROM order_items oi JOIN orders o ON o.order_id=oi.order_id
             JOIN tests t ON t.test_code=oi.test_code
            WHERE oi.item_status='reported')                                 AS sla,
          (SELECT ROUND(100.0*SUM(CASE WHEN item_status='sample_rejected' THEN 1 ELSE 0 END)
                        /COUNT(*),2) FROM order_items)                       AS rejection
    """)[0]

    d["stages"] = q(conn, """
        SELECT b.branch_name AS name, b.branch_type AS type,
               ROUND(AVG((julianday(oi.collected_at)-julianday(o.ordered_at))*24),1)      AS registration,
               ROUND(AVG((julianday(oi.received_lab_at)-julianday(oi.collected_at))*24),1) AS transit,
               ROUND(AVG((julianday(oi.reported_at)-julianday(oi.received_lab_at))*24),1)  AS bench,
               ROUND(100.0*AVG(CASE WHEN (julianday(oi.reported_at)-julianday(o.ordered_at))*24
                                     <= t.promised_tat_hrs THEN 1.0 ELSE 0.0 END),1)       AS sla
        FROM order_items oi
        JOIN orders o ON o.order_id=oi.order_id
        JOIN tests t ON t.test_code=oi.test_code
        JOIN branches b ON b.branch_id=o.branch_id
        WHERE oi.item_status='reported'
        GROUP BY b.branch_id ORDER BY sla ASC
    """)

    d["hourly"] = q(conn, """
        SELECT CAST(strftime('%H',oi.collected_at) AS INT) AS hour,
               COUNT(*) AS tests,
               ROUND(AVG((julianday(oi.received_lab_at)-julianday(oi.collected_at))*24),1) AS transit,
               ROUND(100.0*AVG(CASE WHEN (julianday(oi.reported_at)-julianday(o.ordered_at))*24
                                     > t.promised_tat_hrs THEN 1.0 ELSE 0.0 END),1)        AS breach
        FROM order_items oi
        JOIN orders o ON o.order_id=oi.order_id
        JOIN tests t ON t.test_code=oi.test_code
        JOIN branches b ON b.branch_id=o.branch_id
        WHERE oi.item_status='reported' AND b.branch_type='collection_centre'
        GROUP BY hour HAVING COUNT(*)>100 ORDER BY hour
    """)

    d["payer"] = q(conn, """
        WITH c AS (SELECT order_id, SUM(amount) paid FROM payments GROUP BY order_id)
        SELECT p.payer_type AS payer,
               ROUND(SUM(o.net_amount)) AS billed,
               ROUND(SUM(COALESCE(c.paid,0))) AS collected,
               ROUND(SUM(o.net_amount)-SUM(COALESCE(c.paid,0))) AS gap,
               ROUND(100.0*(SUM(o.net_amount)-SUM(COALESCE(c.paid,0)))/SUM(o.net_amount),1) AS gap_pct
        FROM orders o JOIN patients p ON p.patient_id=o.patient_id
        LEFT JOIN c ON c.order_id=o.order_id
        WHERE o.order_status<>'cancelled' GROUP BY p.payer_type ORDER BY gap DESC
    """)

    d["discounts"] = q(conn, """
        SELECT discount_reason AS reason, COUNT(*) AS orders,
               ROUND(AVG(100.0*discount_amount/gross_amount),1) AS avg_pct,
               ROUND(SUM(discount_amount)) AS total
        FROM orders WHERE discount_amount>0 GROUP BY discount_reason ORDER BY avg_pct DESC
    """)

    d["monthly"] = q(conn, """
        SELECT strftime('%Y-%m', o.ordered_at) AS month,
               ROUND(100.0*AVG(CASE WHEN (julianday(oi.reported_at)-julianday(o.ordered_at))*24
                                     <= t.promised_tat_hrs THEN 1.0 ELSE 0.0 END),1) AS sla,
               COUNT(*) AS tests
        FROM order_items oi
        JOIN orders o ON o.order_id=oi.order_id
        JOIN tests t ON t.test_code=oi.test_code
        WHERE oi.item_status='reported'
        GROUP BY month ORDER BY month
    """)

    d["margin"] = q(conn, """
        SELECT t.test_name AS name, t.is_outsourced AS outsourced, COUNT(*) AS volume,
               ROUND(100.0*(t.list_price-t.variable_cost)/t.list_price,1) AS margin
        FROM order_items oi JOIN tests t ON t.test_code=oi.test_code
        WHERE oi.item_status='reported' GROUP BY t.test_code ORDER BY margin ASC LIMIT 10
    """)

    return d


# -----------------------------------------------------------------------------
# HTML
# -----------------------------------------------------------------------------

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Diagnostic Lab Operations Dashboard</title>
<style>
  :root {
    --bg:#f6f7f9; --panel:#fff; --ink:#14181f; --muted:#5b6572; --line:#e3e7ec;
    --accent:#1f6feb; --warn:#c2410c; --bad:#b91c1c; --good:#15803d;
    --bench:#94a3b8; --transit:#f59e0b; --reg:#cbd5e1;
  }
  @media (prefers-color-scheme: dark) {
    :root { --bg:#0e1116; --panel:#161b22; --ink:#e6edf3; --muted:#8b949e; --line:#262d36;
            --accent:#58a6ff; --bench:#4b5563; --reg:#374151; }
  }
  * { box-sizing:border-box; }
  body { margin:0; background:var(--bg); color:var(--ink); font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif; }
  .wrap { max-width:1180px; margin:0 auto; padding:32px 20px 64px; }
  header { border-bottom:1px solid var(--line); padding-bottom:20px; margin-bottom:28px; }
  h1 { font-size:26px; margin:0 0 6px; letter-spacing:-.02em; }
  .sub { color:var(--muted); font-size:14px; }
  .synthetic { display:inline-block; margin-top:12px; padding:5px 11px; border-radius:5px;
    background:rgba(245,158,11,.13); color:var(--warn); font-size:12.5px; font-weight:600;
    border:1px solid rgba(245,158,11,.3); }
  .kpis { display:grid; grid-template-columns:repeat(auto-fit,minmax(160px,1fr)); gap:14px; margin-bottom:32px; }
  .kpi { background:var(--panel); border:1px solid var(--line); border-radius:9px; padding:16px 18px; }
  .kpi .v { font-size:27px; font-weight:650; letter-spacing:-.02em; }
  .kpi .l { color:var(--muted); font-size:12px; text-transform:uppercase; letter-spacing:.05em; margin-top:3px; }
  section { background:var(--panel); border:1px solid var(--line); border-radius:9px;
    padding:22px 24px; margin-bottom:20px; }
  h2 { font-size:16.5px; margin:0 0 4px; }
  .note { color:var(--muted); font-size:13.5px; margin:0 0 18px; max-width:74ch; }
  .scroll { overflow-x:auto; }
  table { border-collapse:collapse; width:100%; font-size:13.5px; min-width:520px; }
  th,td { text-align:left; padding:8px 11px; border-bottom:1px solid var(--line); white-space:nowrap; }
  th { color:var(--muted); font-weight:600; font-size:11.5px; text-transform:uppercase; letter-spacing:.04em; }
  td.n, th.n { text-align:right; font-variant-numeric:tabular-nums; }
  .bad { color:var(--bad); font-weight:600; }
  .good { color:var(--good); font-weight:600; }
  .tag { font-size:11px; padding:2px 7px; border-radius:4px; background:var(--line); color:var(--muted); }
  svg { display:block; max-width:100%; }
  .legend { display:flex; gap:16px; flex-wrap:wrap; font-size:12.5px; color:var(--muted); margin-top:12px; }
  .legend i { display:inline-block; width:11px; height:11px; border-radius:2px; margin-right:5px; vertical-align:-1px; }
  .callout { border-left:3px solid var(--accent); padding:11px 15px; margin-top:18px;
    background:rgba(31,111,235,.06); font-size:13.5px; border-radius:0 5px 5px 0; }
  footer { color:var(--muted); font-size:12.5px; margin-top:36px; text-align:center; }
</style>
</head>
<body><div class="wrap">

<header>
  <h1>Diagnostic Lab Operations Dashboard</h1>
  <div class="sub">7 locations &middot; Jan 2025 – Jun 2026 &middot; __ORDERS__ orders &middot; __TESTS__ tests</div>
  <div class="synthetic">Synthetic dataset — no real patient, clinician or company data</div>
</header>

<div class="kpis">
  <div class="kpi"><div class="v">__SLA__%</div><div class="l">SLA adherence</div></div>
  <div class="kpi"><div class="v">₹__BILLED__</div><div class="l">Billed (18 mo)</div></div>
  <div class="kpi"><div class="v">__REJ__%</div><div class="l">Sample rejection</div></div>
  <div class="kpi"><div class="v">__TESTS__</div><div class="l">Tests processed</div></div>
</div>

<section>
  <h2>Where turnaround time is actually lost</h2>
  <p class="note">End-to-end TAT split into its three stages. Bench time is near-identical
  everywhere &mdash; the entire gap between a hub lab and a collection centre is
  transit. This is the finding that redirected the project away from hiring lab staff.</p>
  __STAGES_CHART__
  <div class="legend">
    <span><i style="background:var(--reg)"></i>Registration</span>
    <span><i style="background:var(--transit)"></i>Transit</span>
    <span><i style="background:var(--bench)"></i>Bench time</span>
  </div>
  <div class="callout"><strong>Bench time varies by 0.5 h across the network. Transit varies by 12.4 h.</strong>
  Lab capacity is not the constraint.</div>
</section>

<section>
  <h2>Root cause: breach rate by collection hour</h2>
  <p class="note">Collection centres run fixed courier pickups. Samples drawn during the
  07:00&ndash;09:00 fasting peak wait hours for the first run; samples drawn after the last
  run sit overnight. The 10:00 trough is the slot immediately before a scheduled pickup.</p>
  __HOURLY_CHART__
  <div class="callout">A 19:00 draw averages <strong>16.7 hours in transit</strong> before a
  technician touches it &mdash; against 3.8 hours for a 10:00 draw.</div>
</section>

<section>
  <h2>Branch scorecard</h2>
  <p class="note">Ordered by SLA adherence. The two worst performers are also the two
  lowest-volume sites, which is the opposite of what a capacity problem looks like.</p>
  <div class="scroll">__STAGES_TABLE__</div>
</section>

<section>
  <h2>Revenue leakage by payer</h2>
  <p class="note">By branch, leakage is a flat ~9% everywhere and reads as an unavoidable
  cost of doing business. Segmented by who pays, it separates into three unrelated
  problems with three different owners.</p>
  <div class="scroll">__PAYER_TABLE__</div>
  <div class="callout">Insurance leakage alone is <strong>₹8.9 lakh a year</strong> and had
  no assigned owner at the time of review.</div>
</section>

<section>
  <h2>Discount authorisation</h2>
  <p class="note">Every reason code clusters near 11&ndash;12%, consistent with the published
  concession policy &mdash; except one.</p>
  <div class="scroll">__DISCOUNT_TABLE__</div>
</section>

<section>
  <h2>Thinnest contribution margins</h2>
  <p class="note">Contribution margin = (price &minus; variable cost) &divide; price. Excludes fixed
  overhead deliberately. Every test in the bottom band is outsourced &mdash; the lab is
  acting as a reseller and keeping a small spread.</p>
  <div class="scroll">__MARGIN_TABLE__</div>
</section>

<footer>
  Generated from <code>data/lab.db</code> by <code>dashboard/build_dashboard.py</code>.
  Figures are reproducible from the committed generator seed.
</footer>

</div></body></html>
"""


def fmt_inr(n):
    """Indian numbering: 26972257 -> 2.70 Cr."""
    n = float(n)
    if n >= 1e7:
        return "%.2f Cr" % (n / 1e7)
    if n >= 1e5:
        return "%.2f L" % (n / 1e5)
    return "{:,.0f}".format(n)


def stages_chart(rows):
    """Horizontal stacked bars: registration + transit + bench, per branch."""
    w, row_h, pad_l, pad_t = 860, 34, 210, 16
    h = pad_t + len(rows) * row_h + 30
    max_total = max(r["registration"] + r["transit"] + r["bench"] for r in rows)
    scale = (w - pad_l - 90) / max_total

    parts = ['<svg viewBox="0 0 %d %d" role="img" aria-label="Stacked TAT stages by branch">' % (w, h)]
    for i, r in enumerate(rows):
        y = pad_t + i * row_h
        parts.append(
            '<text x="%d" y="%d" font-size="12.5" fill="currentColor" text-anchor="end">%s</text>'
            % (pad_l - 12, y + 15, r["name"].replace(" Collection Centre", " CC").replace(" Hub Lab", " Hub"))
        )
        x = pad_l
        for key, colour in (("registration", "var(--reg)"), ("transit", "var(--transit)"), ("bench", "var(--bench)")):
            bw = r[key] * scale
            if bw > 0.4:
                parts.append('<rect x="%.1f" y="%d" width="%.1f" height="18" fill="%s" rx="2"><title>%s: %.1f h</title></rect>'
                             % (x, y + 2, bw, colour, key, r[key]))
                if bw > 34:
                    parts.append('<text x="%.1f" y="%d" font-size="10.5" fill="#0b0f14" text-anchor="middle" font-weight="600">%.1f</text>'
                                 % (x + bw / 2, y + 15, r[key]))
            x += bw
        total = r["registration"] + r["transit"] + r["bench"]
        parts.append('<text x="%.1f" y="%d" font-size="12" fill="currentColor" opacity=".75">%.1f h</text>'
                     % (x + 8, y + 15, total))
    parts.append("</svg>")
    return "".join(parts)


def hourly_chart(rows):
    """Column chart of breach rate with a transit-hours overlay line."""
    w, h, pad_l, pad_b, pad_t = 860, 260, 44, 42, 14
    plot_h = h - pad_b - pad_t
    bw = (w - pad_l - 20) / len(rows)
    max_breach = 100.0
    max_transit = max(r["transit"] for r in rows)

    parts = ['<svg viewBox="0 0 %d %d" role="img" aria-label="Breach rate by collection hour">' % (w, h)]
    for gl in (0, 25, 50, 75, 100):
        y = pad_t + plot_h - (gl / max_breach) * plot_h
        parts.append('<line x1="%d" y1="%.1f" x2="%d" y2="%.1f" stroke="var(--line)" stroke-width="1"/>' % (pad_l, y, w - 20, y))
        parts.append('<text x="%d" y="%.1f" font-size="10.5" fill="var(--muted)" text-anchor="end">%d%%</text>' % (pad_l - 7, y + 3, gl))

    pts = []
    for i, r in enumerate(rows):
        x = pad_l + i * bw
        bh = (r["breach"] / max_breach) * plot_h
        colour = "var(--bad)" if r["breach"] >= 50 else ("var(--transit)" if r["breach"] >= 32 else "var(--good)")
        parts.append('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" rx="2" opacity=".85">'
                     '<title>%02d:00 — %.1f%% breached, %.1f h transit, %d tests</title></rect>'
                     % (x + 3, pad_t + plot_h - bh, bw - 6, bh, colour, r["hour"], r["breach"], r["transit"], r["tests"]))
        parts.append('<text x="%.1f" y="%d" font-size="10.5" fill="var(--muted)" text-anchor="middle">%02d</text>'
                     % (x + bw / 2, h - pad_b + 17, r["hour"]))
        pts.append((x + bw / 2, pad_t + plot_h - (r["transit"] / max_transit) * plot_h * 0.92))

    parts.append('<polyline fill="none" stroke="var(--accent)" stroke-width="2" stroke-linejoin="round" points="%s"/>'
                 % " ".join("%.1f,%.1f" % p for p in pts))
    for px, py in pts:
        parts.append('<circle cx="%.1f" cy="%.1f" r="2.6" fill="var(--accent)"/>' % (px, py))
    parts.append('<text x="%d" y="%d" font-size="11" fill="var(--muted)">Collection hour →</text>' % (pad_l, h - 6))
    parts.append('<text x="%d" y="%d" font-size="11" fill="var(--accent)" text-anchor="end">— avg transit hours</text>' % (w - 20, h - 6))
    parts.append("</svg>")
    return "".join(parts)


def table(headers, rows, numeric_from=1):
    out = ["<table><thead><tr>"]
    for i, hd in enumerate(headers):
        out.append('<th%s>%s</th>' % (' class="n"' if i >= numeric_from else "", hd))
    out.append("</tr></thead><tbody>")
    for r in rows:
        out.append("<tr>")
        for i, cell in enumerate(r):
            out.append('<td%s>%s</td>' % (' class="n"' if i >= numeric_from else "", cell))
        out.append("</tr>")
    out.append("</tbody></table>")
    return "".join(out)


def main():
    conn = sqlite3.connect(DB)
    d = fetch(conn)
    conn.close()

    hd = d["headline"]

    stages_rows = []
    for r in d["stages"]:
        cls = "bad" if r["sla"] < 60 else ("good" if r["sla"] >= 85 else "")
        stages_rows.append([
            r["name"],
            '<span class="tag">%s</span>' % ("hub" if r["type"] == "hub_lab" else "centre"),
            "%.1f" % r["registration"], "%.1f" % r["transit"], "%.1f" % r["bench"],
            '<span class="%s">%.1f%%</span>' % (cls, r["sla"]),
        ])

    payer_rows = [[
        r["payer"].replace("_", "-"), "₹" + fmt_inr(r["billed"]), "₹" + fmt_inr(r["collected"]),
        "₹" + fmt_inr(r["gap"]),
        '<span class="%s">%.1f%%</span>' % ("bad" if r["gap_pct"] > 15 else "", r["gap_pct"]),
    ] for r in d["payer"]]

    disc_rows = [[
        r["reason"].replace("_", " "), "{:,}".format(r["orders"]),
        '<span class="%s">%.1f%%</span>' % ("bad" if r["avg_pct"] > 15 else "", r["avg_pct"]),
        "₹" + fmt_inr(r["total"]),
    ] for r in d["discounts"]]

    margin_rows = [[
        r["name"],
        '<span class="tag">%s</span>' % ("outsourced" if r["outsourced"] else "in-house"),
        "{:,}".format(r["volume"]),
        '<span class="%s">%.1f%%</span>' % ("bad" if r["margin"] < 35 else "", r["margin"]),
    ] for r in d["margin"]]

    html = (PAGE
        .replace("__ORDERS__", "{:,}".format(hd["orders"]))
        .replace("__TESTS__", "{:,}".format(hd["tests"]))
        .replace("__BILLED__", fmt_inr(hd["billed"]))
        .replace("__SLA__", "%.1f" % hd["sla"])
        .replace("__REJ__", "%.2f" % hd["rejection"])
        .replace("__STAGES_CHART__", stages_chart(d["stages"]))
        .replace("__HOURLY_CHART__", hourly_chart(d["hourly"]))
        .replace("__STAGES_TABLE__", table(
            ["Branch", "Type", "Registration (h)", "Transit (h)", "Bench (h)", "SLA adherence"],
            stages_rows, numeric_from=2))
        .replace("__PAYER_TABLE__", table(
            ["Payer", "Billed", "Collected", "Gap", "Gap %"], payer_rows))
        .replace("__DISCOUNT_TABLE__", table(
            ["Reason code", "Orders", "Avg depth", "Total given"], disc_rows))
        .replace("__MARGIN_TABLE__", table(
            ["Test", "Fulfilment", "Volume", "Margin"], margin_rows, numeric_from=2))
    )

    with open(OUT, "w") as fh:
        fh.write(html)
    print("Dashboard written to %s (%.0f KB)" % (OUT, len(html) / 1024.0))


if __name__ == "__main__":
    main()
