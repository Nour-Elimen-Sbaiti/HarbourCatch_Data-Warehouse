# HarbourCatch — Fisheries Landings Data Warehouse

A complete data warehouse and secured dashboard for fisheries landings, built on **861,281 real landing records from Norway (2024)**.
It covers the full chain: dimensional design, ELT data preparation, ROLAP and MOLAP analysis, role-based security, and a Metabase dashboard.

> Capstone Project 16 · Data Warehouse course · Manouba School of Engineering (MSE), 2026–2027

![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-336791?logo=postgresql&logoColor=white)
![Metabase](https://img.shields.io/badge/Metabase-0.65-509EE3?logo=metabase&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Compose-2496ED?logo=docker&logoColor=white)
![Python](https://img.shields.io/badge/Python-3-3776AB?logo=python&logoColor=white)
![Data](https://img.shields.io/badge/Data-NLOD%20open%20licence-2E7D4F)

![HarbourCatch dashboard](docs/img/dashboard.jpg)

---

## Table of contents

- [Key results](#key-results)
- [Data source](#data-source)
- [Architecture](#architecture)
- [Data model](#data-model)
- [KPIs](#kpis)
- [Repository structure](#repository-structure)
- [Getting started](#getting-started)
- [ELT and data quality](#elt-and-data-quality)
- [ROLAP and MOLAP](#rolap-and-molap)
- [Security](#security)
- [Dashboard](#dashboard)
- [Authors](#authors)

---

## Key results

| Metric | Value |
|---|---|
| Raw lines loaded | 861,877 |
| Lines in the fact table | 861,281 |
| Rejected lines (logged with reason) | 596 |
| Catch landed | 2,063,911 t |
| Landed value | 34,659 million NOK |
| Price per kg | 16.79 NOK |
| MOLAP speed-up on a county × quarter query | ≈ 21× (15.8 ms vs 332.6 ms) |

Reconciliation: **861,877 raw = 861,281 loaded + 596 rejected**.

---

## Data source

| | |
|---|---|
| Publisher | Fiskeridirektoratet (Norwegian Directorate of Fisheries) |
| Dataset | *Fangstdata (seddel) koblet med fartøydata* — landing notes linked with vessel data |
| Year | 2024 (the publisher removes prices for the last 12 months, so 2025 is incomplete) |
| Licence | Norwegian Licence for Open Government Data (NLOD) |
| Download | <https://register.fiskeridir.no/uttrekk/fangstdata_2024.csv.zip> |

`scripts/extract_2024.py` turns the national file (987,522 rows, 133 columns) into the source file of the warehouse:

- keeps final sales notes, landed in Norway, by commercial vessels → **861,577 lines**, 31 columns renamed in English;
- keeps the source formats on purpose (`;` separator, decimal comma, `dd.mm.yyyy` dates), so the ELT has real work to do;
- injects **840 dirty lines** with a fixed seed (duplicates, negative weights, missing species, wrong date format, badly typed port names, ×1,000 outliers), listed in `data/dirty_lines_log.csv`.

The resulting file is in `data/landings_2024_raw.csv.zip` (219 MB unzipped).

---

## Architecture

```mermaid
flowchart LR
    A[Fiskeridirektoratet<br/>open data, 1.1 GB] --> B[extract_2024.py<br/>filter, rename,<br/>inject dirty lines]
    B --> C[landings_2024_raw.csv<br/>861,877 lines]
    C -->|COPY| D[hc_stg<br/>raw → typed → checked]
    D -->|OK lines| E[(hc star schema<br/>1 fact + 6 dims)]
    D -->|596 lines| R[reject_line<br/>with reason]
    E --> V[v_landing<br/>semantic view]
    E --> M[mv_cube_month<br/>MOLAP cube]
    E --> S[Roles + RLS]
    V --> MB[Metabase dashboard<br/>as hc_metabase]
    M --> MB
```

---

## Data model

Grain: **one line of a final sales note = one landing of one species by one vessel**.

```mermaid
erDiagram
    fact_landing }o--|| dim_date : date_key
    fact_landing }o--|| dim_port : port_key
    fact_landing }o--|| dim_vessel : vessel_key
    fact_landing }o--|| dim_gear : gear_key
    fact_landing }o--|| dim_species : species_key
    fact_landing }o--|| dim_zone : zone_key

    fact_landing {
        text doc_no PK
        int line_no PK
        text trip_id
        numeric round_weight_kg
        numeric over_quota_kg
        numeric value_nok
    }
    dim_date {
        int date_key PK
        date full_date
        smallint month
        smallint quarter
        smallint year
    }
    dim_port {
        int port_key PK
        text port_name
        text county
        text coast
    }
    dim_vessel {
        int vessel_key PK
        text vessel_id
        text vessel_name "restricted"
        text vessel_reg_mark "restricted"
        text length_group
    }
    dim_gear {
        int gear_key PK
        text gear
        text gear_main_group
    }
    dim_species {
        int species_key PK
        text species_name
        text species_group
        text species_main_group
    }
    dim_zone {
        int zone_key PK
        text zone_name
    }
```

| Dimension | Hierarchy | Rows |
|---|---|---:|
| `dim_date` | date → month → quarter → year | 635 |
| `dim_port` | port → county → coast region | 149 |
| `dim_vessel` | vessel → fleet segment (length group) | 4,728 |
| `dim_gear` | gear → gear main group | 28 |
| `dim_species` | species → group → main group | 141 |
| `dim_zone` | fishing zone | 49 |

---

## KPIs

| KPI | Formula | Additivity |
|---|---|---|
| Catch (t) | `SUM(round_weight_kg) / 1000` | additive |
| Value (NOK) | `SUM(value_nok)` | additive |
| Price per kg | `SUM(value_nok) / SUM(round_weight_kg)` | **non-additive** |
| Catch per landing | `SUM(round_weight_kg) / COUNT(DISTINCT trip_id)` | **non-additive** |
| Over-quota share | `SUM(over_quota_kg) / SUM(round_weight_kg)` | **non-additive** |

A landing (`trip_id`) is one vessel on one landing day.

---

## Repository structure

```text
HarbourCatch/
├── README.md
├── data/
│   ├── landings_2024_raw.csv.zip     # source file of the ELT (861,877 lines)
│   └── dirty_lines_log.csv           # answer key of the 840 injected errors
├── docs/
│   ├── DESIGN.md                     # design summary
│   └── img/                          # screenshots
├── scripts/
│   ├── extract_2024.py               # builds the source file from the open data
│   ├── run_harbourcatch.bat          # one-click run (Windows)
│   └── run_harbourcatch.ps1
└── sql/
    ├── hc_01_ddl.sql                 # staging + star schema
    ├── hc_02_elt.sql                 # load, clean, reject, dimensions, fact, view
    ├── hc_03_rolap.sql               # ROLLUP, drill-down, slice, CUBE, dice, pivot
    ├── hc_04_molap.sql               # materialized cube + ROLAP/MOLAP comparison
    ├── hc_05_security.sql            # roles, column privileges, row-level security
    └── hc_06_dashboard_questions.sql # the 10 dashboard questions
```

---

## Getting started

### Prerequisites

- Docker Desktop
- A Docker Compose setup with **PostgreSQL 16** (service `db`, database `trade`, user `dwh`) and **Metabase** (profile `bi`), with `./sql` mounted at `/sql` and `./data` at `/data` — as in the course `dw_lab` environment.

### 1. Put the files in place

```bash
unzip data/landings_2024_raw.csv.zip -d <dw_lab>/data/stage/
cp sql/*.sql <dw_lab>/sql/
```

### 2. Build the warehouse

```bash
docker compose up -d db
docker compose exec db psql -U dwh -d trade
```

```sql
\i /sql/hc_01_ddl.sql
\i /sql/hc_02_elt.sql        -- expected: 861877 | 861281 | 596
\i /sql/hc_03_rolap.sql
\i /sql/hc_04_molap.sql
\i /sql/hc_05_security.sql   -- expected: Finnmark sees 230633 lines
```

On Windows, copy `scripts/run_harbourcatch.bat` and `.ps1` into the `dw_lab` folder and double-click the `.bat` to run all of this, then start Metabase.

### 3. Open the dashboard

```bash
docker compose --profile bi up -d metabase
```

Open <http://localhost:3000>, add a PostgreSQL connection (host `db`, database `trade`, user `hc_metabase`) and build the questions from `sql/hc_06_dashboard_questions.sql`.

> The role passwords in `hc_05_security.sql` are local demo values for the course Docker setup. Change them for any other use.

---

## ELT and data quality

The raw file is loaded as text, then cleaned in SQL. Each line is classified by the first rule it breaks:

| Rule | Rejected |
|---|---:|
| Exact duplicate | 300 |
| Negative value | 150 |
| Missing species | 100 |
| Price outlier (> 100× the species' median price per kg) | 46 |
| **Accepted** | **861,281** |

ISO dates and badly typed port names are **repaired** rather than rejected. Real-data problems found while testing and handled by the pipeline:

- a landing municipality with no name (code 9990) → `UNKNOWN PORT`;
- 2024 catch delivered in 2025 → the date dimension runs to the last landing date;
- placeholder logbook trip numbers (`0-0` on 197,191 lines) → a landing is defined as vessel + landing day;
- 4,658 lines without a vessel → an *Unknown vessel* member keeps them in the totals.

---

## ROLAP and MOLAP

**ROLAP** queries run live on the star schema: `ROLLUP`, drill-down, slice, `CUBE`, dice and pivot (`FILTER`). Ratios are always computed from sums — averaging line prices gives 46.16 NOK/kg instead of the true 16.58 NOK/kg.

![ROLAP roll-up](docs/img/rolap_rollup.png)

**MOLAP** uses a materialized view at the grain month × port × species × fleet segment × gear group:

| | Fact table (ROLAP) | Cube (MOLAP) |
|---|---:|---:|
| Rows read | 861,281 | 39,357 |
| County × quarter query | 332.6 ms | 15.8 ms |

The cube stores additive measures only; distinct landings are always counted on the fact table.

---

## Security

| Role | Users | Vessel name / registration mark | Rows |
|---|---|---|---|
| `hc_analyst` | `hc_ana`, `hc_metabase` | hidden (column privilege) | all |
| `hc_registry` | `hc_reg` | visible | all |
| `hc_port_authority` | `hc_finnmark` | hidden | own county only (row-level security) |

- The semantic view uses `security_invoker`, so the row-level policy also applies through it.
- The MOLAP cube is not granted to port authorities, because materialized views cannot carry row-level security.

![Row-level security: Finnmark sees only its own landings](docs/img/rls_finnmark.png)

---

## Dashboard

The Metabase dashboard reads the warehouse through `hc_metabase` (analyst role), so it can never show vessel identity.

- **KPIs:** catch, value, price per kg, catch per landing, over-quota share
- **Charts:** catch and value per month · value per county · top 10 species · catch per landing by fleet segment · over-quota share by species group

---

## Authors

- **Nour Elimen Sbaiti**
- **Zayneb Ben Rajab**
- **Balkis Selmi**

Second-year Geomatics Engineering · Manouba School of Engineering (MSE)

Data © Fiskeridirektoratet, used under the Norwegian Licence for Open Government Data (NLOD).
