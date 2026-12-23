"""One-shot Metabase bootstrap over its REST API (run by `just metabase-setup`).

Not a reconciler, on purpose: Metabase's open-source edition has no
declarative config (config.yml / serialization / git sync are paid), so this
only CREATES what's missing and never overwrites what someone has since
edited in the UI. Safe to re-run; each step is skipped once its thing exists.

  1. First-run setup: the admin user (only while Metabase is unclaimed).
  2. Data source "CARE (avocado)": the care Postgres as metabase_ro.
  3. care_analytics_sql (github.com/ohcnetwork/care_analytics_sql, pinned):
     every query file becomes a native question in a collection tree that
     mirrors the repo's folders, then each one is run once and the result
     logged — the first look at which upstream queries work on this schema.
  4. "CARE overview" dashboard built from the curated questions in
     OVERVIEW below.

Stdlib only (runs on python:alpine). Secrets come from the environment and
are never printed.
"""

import io
import json
import os
import re
import sys
import tarfile
import time
import urllib.error
import urllib.request
import uuid

MB = os.environ.get("MB_URL", "http://metabase:3000").rstrip("/")
ADMIN_EMAIL = os.environ["ADMIN_EMAIL"]
ADMIN_PASSWORD = os.environ["ADMIN_PASSWORD"]
CARE_DB = {
    "name": os.environ.get("CARE_DB_LABEL", "CARE (avocado)"),
    "host": os.environ.get("CARE_DB_HOST", "postgres.care.svc.cluster.local"),
    "port": int(os.environ.get("CARE_DB_PORT", "5432")),
    "dbname": os.environ.get("CARE_DB_NAME", "care"),
    "user": os.environ.get("CARE_DB_USER", "metabase_ro"),
    "password": os.environ["CARE_RO_PASSWORD"],
}
CAS_REPO = os.environ.get("CAS_REPO", "ohcnetwork/care_analytics_sql")
CAS_REF = os.environ["CAS_REF"]

session = None


def log(*a):
    print(*a, flush=True)


def api(method, path, body=None, ok=(200, 202, 204), timeout=120):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(MB + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if session:
        req.add_header("X-Metabase-Session", session)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw = r.read()
            status = r.status
    except urllib.error.HTTPError as e:
        raw, status = e.read(), e.code
    if status not in ok:
        raise RuntimeError(f"{method} {path} -> {status}: {raw[:400].decode(errors='replace')}")
    return json.loads(raw) if raw.strip() else None


def wait_healthy():
    for _ in range(120):
        try:
            if api("GET", "/api/health").get("status") == "ok":
                return
        except Exception:
            pass
        time.sleep(5)
    sys.exit("metabase never became healthy")


def setup_or_login():
    global session
    props = api("GET", "/api/session/properties")
    if not props.get("has-user-setup"):
        token = props.get("setup-token")
        res = api(
            "POST",
            "/api/setup",
            {
                "token": token,
                "user": {
                    "email": ADMIN_EMAIL,
                    "password": ADMIN_PASSWORD,
                    "first_name": "Admin",
                    "last_name": None,
                    "site_name": "Metabase",
                },
                "prefs": {"site_name": "Metabase", "site_locale": "en", "allow_tracking": False},
            },
        )
        session = res["id"]
        log("setup: created the admin user")
    else:
        res = api("POST", "/api/session", {"username": ADMIN_EMAIL, "password": ADMIN_PASSWORD})
        session = res["id"]
        log("setup: already done; logged in as the admin")


def ensure_database():
    dbs = api("GET", "/api/database")
    dbs = dbs["data"] if isinstance(dbs, dict) else dbs
    for db in dbs:
        if db["name"] == CARE_DB["name"]:
            log(f"database: '{CARE_DB['name']}' exists (id {db['id']}), left as is")
            return db["id"]
    db = api(
        "POST",
        "/api/database",
        {
            "engine": "postgres",
            "name": CARE_DB["name"],
            "details": {
                "host": CARE_DB["host"],
                "port": CARE_DB["port"],
                "dbname": CARE_DB["dbname"],
                "user": CARE_DB["user"],
                "password": CARE_DB["password"],
                "ssl": False,
                "tunnel-enabled": False,
                "advanced-options": False,
                # Only CARE's tables; `reporting` is Evidence's and holds
                # functions, not tables.
                "schema-filters-type": "inclusion",
                "schema-filters-patterns": "public",
            },
            "is_full_sync": True,
            "is_on_demand": False,
            "auto_run_queries": True,
        },
    )
    log(f"database: created '{CARE_DB['name']}' (id {db['id']}); waiting for the first sync")
    for _ in range(60):
        d = api("GET", f"/api/database/{db['id']}")
        if d.get("initial_sync_status") == "complete":
            break
        time.sleep(5)
    log(f"database: sync status {d.get('initial_sync_status')}")
    return db["id"]


def collections():
    return api("GET", "/api/collection")


def ensure_collection(name, parent_id=None, description=None):
    for c in collections():
        if c.get("archived") or c.get("personal_owner_id"):
            continue
        loc = c.get("location", "/")
        parent = int(loc.strip("/").split("/")[-1]) if loc.strip("/") else None
        if c["name"] == name and parent == parent_id:
            return c["id"]
    body = {"name": name, "parent_id": parent_id}
    if description:
        body["description"] = description
    return api("POST", "/api/collection", body)["id"]


def cards_in(collection_id):
    items = api("GET", f"/api/collection/{collection_id}/items?models=card")
    items = items["data"] if isinstance(items, dict) else items
    return {i["name"]: i["id"] for i in items}


# --- care_analytics_sql -------------------------------------------------------

SQL_BLOCK = re.compile(r"```sql[^\n]*\n(.*?)```", re.S)


def clean_sql(sql):
    """Drop Metabase's optional filters, keep the query runnable as-is.

    The upstream files park their `[[AND {{var}}]]` filters inside /* */
    comments (so the SQL also runs in a plain client); remove those comments
    and any stray optional clause. Required {{tags}} that survive become
    text parameters on the question."""
    sql = re.sub(r"/\*.*?\*/", lambda m: "" if ("{{" in m.group(0) or "[[" in m.group(0)) else m.group(0), sql, flags=re.S)
    sql = re.sub(r"\[\[.*?\]\]", "", sql, flags=re.S)
    # `-- ... {{report_date}}` notes: Metabase parses tags even in comments.
    sql = re.sub(r"--[^\n]*\{\{[^\n]*", "", sql)
    sql = "\n".join(l.rstrip() for l in sql.strip().splitlines())
    sql = re.sub(r"\n{3,}", "\n\n", sql)
    return sql.rstrip().rstrip(";").rstrip()


def template_tags(sql):
    tags = {}
    for name in dict.fromkeys(re.findall(r"\{\{\s*([A-Za-z0-9_]+)\s*\}\}", sql)):
        tags[name] = {"id": str(uuid.uuid4()), "name": name, "display-name": name.replace("_", " ").title(), "type": "text"}
    return tags


def parse_query_file(text):
    title = next((l[2:].strip() for l in text.splitlines() if l.startswith("# ")), None)
    desc = next((l[1:].strip() for l in text.splitlines() if l.startswith("> ")), "")
    out = []
    # The first ```sql block is the query; any later ones are its drill-downs.
    for i, m in enumerate(SQL_BLOCK.finditer(text)):
        out.append({"drill": i > 0, "sql": clean_sql(m.group(1))})
    return title, desc, out


def fetch_repo():
    url = f"https://codeload.github.com/{CAS_REPO}/tar.gz/{CAS_REF}"
    with urllib.request.urlopen(url, timeout=60) as r:
        blob = r.read()
    files = {}
    with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tar:
        for m in tar.getmembers():
            if not m.isfile() or not m.name.endswith(".md"):
                continue
            rel = m.name.split("/", 1)[1]
            top = rel.split("/", 1)[0]
            if top not in ("Care", "Care Apps", "Internal"):
                continue
            files[rel] = tar.extractfile(m).read().decode("utf-8", errors="replace")
    return files


def run_card(card_id):
    try:
        res = api("POST", f"/api/card/{card_id}/query", {}, timeout=90)
    except Exception as e:
        return "error", str(e)[:200]
    if res.get("status") == "completed" and not res.get("error"):
        return "ok", res.get("row_count", len(res.get("data", {}).get("rows", [])))
    return "error", (res.get("error") or res.get("status") or "?").splitlines()[0][:200]


def import_care_analytics_sql(db_id, care_coll):
    root = ensure_collection(
        "care_analytics_sql",
        care_coll,
        f"Imported from github.com/{CAS_REPO} @ {CAS_REF[:7]} by `just metabase-setup`. "
        "Optional Metabase filters ([[...]]) were stripped; these run unfiltered.",
    )
    files = fetch_repo()
    log(f"care_analytics_sql: {len(files)} query files @ {CAS_REF[:7]}")
    stats = {"created": 0, "kept": 0, "ok": 0, "error": 0}
    for rel in sorted(files):
        title, desc, blocks = parse_query_file(files[rel])
        if not blocks or not title:
            continue
        folder = rel.rsplit("/", 1)[0]
        coll = root
        for part in folder.split("/"):
            coll = ensure_collection(part, coll)
        existing = cards_in(coll)
        suffix = os.path.splitext(os.path.basename(rel))[0]
        drills = 0
        for b in blocks:
            if b["drill"]:
                drills += 1
                name = f"{title} — drill-down" + (f" {drills}" if drills > 1 else "")
            else:
                name = title
            name = f"{name} ({suffix})"
            if name in existing:
                stats["kept"] += 1
                continue
            card = api(
                "POST",
                "/api/card",
                {
                    "name": name,
                    "description": (desc + f"\n\nSource: {rel}").strip(),
                    "type": "question",
                    "display": "table",
                    "visualization_settings": {},
                    "collection_id": coll,
                    "dataset_query": {
                        "database": db_id,
                        "type": "native",
                        "native": {"query": b["sql"], "template-tags": template_tags(b["sql"])},
                    },
                },
            )
            stats["created"] += 1
            if template_tags(b["sql"]):
                log(f"  [needs params] {rel} :: {name}")
                continue
            status, detail = run_card(card["id"])
            stats[status] += 1
            log(f"  [{status}] {rel} :: {name} :: {detail}")
    log(f"care_analytics_sql: {stats}")


# --- CARE overview dashboard ---------------------------------------------------
# Curated aggregate questions (no per-person rows), laid out on Metabase's
# 24-column grid. Edit freely in the UI afterwards; re-running setup won't
# touch an existing dashboard.

OVERVIEW = [
    {
        "name": "Patients",
        "display": "scalar",
        "sql": "SELECT count(*) AS patients FROM emr_patient WHERE NOT deleted",
        "pos": (0, 0, 6, 3),
    },
    {
        "name": "Encounters in progress",
        "display": "scalar",
        "sql": "SELECT count(*) AS in_progress FROM emr_encounter WHERE NOT deleted AND status = 'in_progress'",
        "pos": (0, 6, 6, 3),
    },
    {
        "name": "Bed occupancy",
        "display": "scalar",
        "sql": """SELECT round(100.0 * count(current_encounter_id) / nullif(count(*), 0), 1) AS occupancy_pct
FROM emr_facilitylocation WHERE NOT deleted AND form = 'bd'""",
        "viz": {"column_settings": {'["name","occupancy_pct"]': {"suffix": "%"}}},
        "pos": (0, 12, 6, 3),
    },
    {
        "name": "Appointments booked",
        "display": "scalar",
        "sql": "SELECT count(*) AS appointments FROM emr_tokenbooking WHERE NOT deleted",
        "pos": (0, 18, 6, 3),
    },
    {
        "name": "Living patients by gender",
        "display": "pie",
        "sql": """SELECT coalesce(nullif(gender, ''), 'unknown') AS gender, count(*) AS patients
FROM emr_patient WHERE NOT deleted AND deceased_datetime IS NULL
GROUP BY 1 ORDER BY 2 DESC""",
        "viz": {"pie.dimension": "gender", "pie.metric": "patients"},
        "pos": (3, 0, 8, 6),
    },
    {
        "name": "Living patients by age band",
        "display": "bar",
        "sql": """SELECT CASE WHEN age IS NULL THEN 'unknown' WHEN age < 15 THEN '00-14' WHEN age < 30 THEN '15-29'
  WHEN age < 45 THEN '30-44' WHEN age < 60 THEN '45-59' WHEN age < 75 THEN '60-74' ELSE '75+' END AS age_band,
  count(*) AS patients
FROM (SELECT coalesce(date_part('year', age(current_date, date_of_birth))::int,
                      date_part('year', current_date)::int - year_of_birth) AS age
      FROM emr_patient WHERE NOT deleted AND deceased_datetime IS NULL) a
GROUP BY 1 ORDER BY 1""",
        "viz": {"graph.dimensions": ["age_band"], "graph.metrics": ["patients"]},
        "pos": (3, 8, 8, 6),
    },
    {
        "name": "Bed occupancy by facility",
        "display": "bar",
        "sql": """SELECT f.name AS facility, count(*) - count(l.current_encounter_id) AS free,
  count(l.current_encounter_id) AS occupied
FROM emr_facilitylocation l JOIN facility_facility f ON f.id = l.facility_id
WHERE NOT l.deleted AND l.form = 'bd'
GROUP BY 1 ORDER BY 1""",
        "viz": {"graph.dimensions": ["facility"], "graph.metrics": ["occupied", "free"], "stackable.stack_type": "stacked"},
        "pos": (3, 16, 8, 6),
    },
    {
        "name": "Encounters by class and status",
        "display": "bar",
        "sql": """SELECT encounter_class, status, count(*) AS encounters
FROM emr_encounter WHERE NOT deleted AND status <> 'entered_in_error'
GROUP BY 1, 2 ORDER BY 1, 2""",
        "viz": {"graph.dimensions": ["encounter_class", "status"], "graph.metrics": ["encounters"], "stackable.stack_type": "stacked"},
        "pos": (9, 0, 12, 6),
    },
    {
        "name": "Registrations per day (IST)",
        "display": "line",
        "sql": """SELECT (created_date AT TIME ZONE 'Asia/Kolkata')::date AS day, count(*) AS registrations
FROM emr_patient WHERE NOT deleted
GROUP BY 1 ORDER BY 1""",
        "viz": {"graph.dimensions": ["day"], "graph.metrics": ["registrations"]},
        "pos": (9, 12, 12, 6),
    },
    {
        "name": "Encounters per facility",
        "display": "table",
        "sql": """SELECT f.name AS facility, e.encounter_class, e.status, count(*) AS encounters
FROM emr_encounter e JOIN facility_facility f ON f.id = e.facility_id
WHERE NOT e.deleted AND e.status <> 'entered_in_error'
GROUP BY 1, 2, 3 ORDER BY 1, 4 DESC""",
        "pos": (15, 0, 24, 6),
    },
]


def ensure_overview(db_id, care_coll):
    coll = ensure_collection("Overview", care_coll)
    dashboards = api("GET", f"/api/collection/{coll}/items?models=dashboard")
    dashboards = dashboards["data"] if isinstance(dashboards, dict) else dashboards
    for d in dashboards:
        if d["name"] == "CARE overview":
            log(f"dashboard: 'CARE overview' exists (id {d['id']}), left as is")
            return
    existing = cards_in(coll)
    dashcards = []
    for i, q in enumerate(OVERVIEW):
        card_id = existing.get(q["name"])
        if card_id is None:
            card_id = api(
                "POST",
                "/api/card",
                {
                    "name": q["name"],
                    "type": "question",
                    "display": q["display"],
                    "visualization_settings": q.get("viz", {}),
                    "collection_id": coll,
                    "dataset_query": {"database": db_id, "type": "native", "native": {"query": q["sql"], "template-tags": {}}},
                },
            )["id"]
        status, detail = run_card(card_id)
        log(f"  overview [{status}] {q['name']} :: {detail}")
        row, col, w, h = q["pos"]
        dashcards.append(
            {"id": -(i + 1), "card_id": card_id, "row": row, "col": col, "size_x": w, "size_y": h,
             "parameter_mappings": [], "visualization_settings": {}}
        )
    dash = api(
        "POST",
        "/api/dashboard",
        {"name": "CARE overview", "collection_id": coll,
         "description": "Headline numbers for the CARE instance at care.rithviknishad.dev (aggregates only)."},
    )
    api("PUT", f"/api/dashboard/{dash['id']}", {"dashcards": dashcards})
    log(f"dashboard: created 'CARE overview' (id {dash['id']}) with {len(dashcards)} cards")


def main():
    wait_healthy()
    setup_or_login()
    db_id = ensure_database()
    care_coll = ensure_collection("CARE", None, "Questions and dashboards over the CARE database on avocado.")
    ensure_overview(db_id, care_coll)
    import_care_analytics_sql(db_id, care_coll)
    log("done")


if __name__ == "__main__":
    main()
