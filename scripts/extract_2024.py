"""
HarbourCatch - build the source file for the ELT load from the real Norwegian data.
Source: Fiskeridirektoratet, "Fangstdata (seddel) koblet med fartøydata", 2024
        https://register.fiskeridir.no/uttrekk/fangstdata_2024.csv.zip  (NLOD open licence)
Keeps: final sales notes (Sluttseddel), landed in Norway, commercial vessels.
Keeps the source formats on purpose (';' separator, decimal comma, dd.mm.yyyy) -> cleaned in SQL.
Adds a few dirty lines on purpose (logged in dirty_lines_log.csv), as the subject requires.
Usage: python extract_2024.py ../fangstdata_2024.csv
"""
import csv, random, sys, os

COLS = {  # source column -> English name
    "Dokumentnummer": "doc_no", "Linjenummer": "line_no", "Landingsdato": "landing_date",
    "Landingskommune (kode)": "port_code", "Landingskommune": "port_name",
    "Landingsfylke (kode)": "county_code", "Landingsfylke": "county",
    "Fartøy ID": "vessel_id", "Registreringsmerke (seddel)": "vessel_reg_mark", "Fartøynavn": "vessel_name",
    "Fartøytype": "vessel_type", "Største lengde": "vessel_length_m", "Lengdegruppe": "length_group",
    "Byggeår": "build_year", "Motorkraft": "engine_hp",
    "Redskap (kode)": "gear_code", "Redskap": "gear", "Redskap - hovedgruppe": "gear_main_group",
    "Hovedområde (kode)": "zone_code", "Hovedområde": "zone_name", "Kyst/hav (kode)": "coast_offshore_code",
    "Fangstdagbok (nummer)": "logbook_no", "Fangstdagbok (turnummer)": "logbook_trip_no",
    "Art - FDIR (kode)": "species_code", "Art - FDIR": "species_name", "Art - gruppe": "species_group",
    "Art - hovedgruppe": "species_main_group", "Art FAO (kode)": "fao_code",
    "Rundvekt": "round_weight_kg", "Rundvekt over kvote": "over_quota_kg", "Fangstverdi": "value_nok",
}
KEEP_TYPES = {"Fiskefartøy", "Samfiskefartøy", "Leiefartøy (Erstatningsfartøy)"}

src = sys.argv[1]
out_dir = os.path.dirname(os.path.abspath(__file__))
rng = random.Random(2026)

with open(src, encoding="utf-8", newline="") as f:
    r = csv.reader(f, delimiter=";")
    h = next(r); ix = {c: h.index(c) for c in COLS}
    dt, nat, vt = h.index("Dokumenttype"), h.index("Landingsnasjon (kode)"), h.index("Fartøytype")
    rows = [[row[ix[c]] for c in COLS] for row in r
            if row[dt] == "Sluttseddeldokument" and row[nat] == "NOR" and row[vt] in KEEP_TYPES]

names = list(COLS.values()); p = {n: i for i, n in enumerate(names)}
n = len(rows); log = []
def pick(k): return rng.sample(range(n), k)
num = lambda s: float(s.replace(",", ".")) if s else 0.0
pos = [i for i in range(n) if num(rows[i][p["round_weight_kg"]]) > 0 and num(rows[i][p["value_nok"]]) > 0]
for i in rng.sample(pos, 150): rows[i][p["round_weight_kg"]] = "-" + rows[i][p["round_weight_kg"]]; log.append((i, "negative_weight"))
for i in pick(100): rows[i][p["species_code"]] = ""; log.append((i, "missing_species_code"))
for i in pick(150): rows[i][p["port_name"]] = "  " + rows[i][p["port_name"]].lower() + " "; log.append((i, "port_name_case_spaces"))
for i in pick(100): d = rows[i][p["landing_date"]].split("."); rows[i][p["landing_date"]] = f"{d[2]}-{d[1]}-{d[0]}" if len(d) == 3 else ""; log.append((i, "date_iso_format"))
for i in rng.sample(pos, 40): rows[i][p["value_nok"]] = f"{num(rows[i][p['value_nok']]) * 1000:.2f}".replace(".", ","); log.append((i, "value_outlier_x1000"))
dups = pick(300); log += [(i, "exact_duplicate") for i in dups]
key = lambda i: rows[i][p["doc_no"]] + "-" + rows[i][p["line_no"]]
log = [(key(i), issue) for i, issue in log]
rows += [list(rows[i]) for i in dups]
rng.shuffle(rows)

with open(os.path.join(out_dir, "landings_2024_raw.csv"), "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f, delimiter=";"); w.writerow(names); w.writerows(rows)
with open(os.path.join(out_dir, "dirty_lines_log.csv"), "w", encoding="utf-8", newline="") as f:
    w = csv.writer(f, delimiter=";"); w.writerow(["doc_no-line_no", "issue"]); w.writerows(log)
print(f"real rows kept: {n} | file rows (with dirty): {len(rows)} | injected issues: {len(log)}")
