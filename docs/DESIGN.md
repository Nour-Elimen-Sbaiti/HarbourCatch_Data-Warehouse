# HarbourCatch: Fisheries Landings (Step 1: Design)

Real data: landings in Norway, 2024.
Source: Fiskeridirektoratet (Norwegian Directorate of Fisheries), "Fangstdata (seddel) koblet med fartøydata", 2024 file, Norwegian open government licence (NLOD).

## Business questions
1. How much catch (in tonnes) and how much value is landed per port, county and coast region, month by month?
2. Which species and species groups bring the most value, and how does the price per kg move during the year?
3. How productive is each fleet segment (vessel length group) and each gear, measured as catch per landing?
4. Where and for which species is catch landed over quota? This is the stock-pressure signal.
5. When is the high season? (the cod season in Lofoten and Finnmark peaks in Feb–April)

## KPIs
| KPI | Formula | Additivity |
|---|---|---|
| Catch (t) | SUM(round_weight_kg) / 1000 | additive |
| Value (NOK) | SUM(value_nok) | additive |
| Price per kg | SUM(value_nok) / SUM(round_weight_kg) | **non-additive** |
| **Catch per landing (effort)** | SUM(round_weight_kg) / COUNT(DISTINCT trip_id) | **non-additive** |
| Over-quota share | SUM(over_quota_kg) / SUM(round_weight_kg) | **non-additive** |
| Lines, landings | COUNT(*), COUNT(DISTINCT trip_id) | count |

Two changes from the subject sheet, because of what the real data contains:
- The data has no juvenile measure, so "share of juveniles" is replaced by the **over-quota share**, which is also a stock-pressure indicator.
- Effort is counted in **landings**: one landing is one vessel on one landing day. The logbook trip numbers in the open data are mostly placeholders (for example 0-0), so they can't identify trips.

## Star schema
```
                 dim_date (date → month → year)
                          |
dim_port ────────── fact_landing ────────── dim_vessel
(port → county      grain: 1 sales-note line   (vessel → length group)
 → coast)           = 1 species landed by
                    1 vessel
                    round_weight_kg, over_quota_kg,
                    value_nok, doc_no, line_no, trip_id (= landing)
              /            |             \
     dim_species        dim_gear          dim_zone
(species → group     (gear → main group)  (fishing zone)
 → main group)
```

## Security rule
| Role (example user) | Tables | Vessel name and registration mark | Rows |
|---|---|---|---|
| `hc_analyst` (`hc_ana`, `hc_metabase`) | star, view, cube | hidden (column privilege) | all |
| `hc_registry` (`hc_reg`) | star, view, cube | visible | all |
| `hc_port_authority` (`hc_finnmark`) | star, view (no cube) | hidden | own county only (row-level security) |

- **Row level:** a policy on `fact_landing` links each row to its port's county and to `hc.user_county`. The view `v_landing` uses `security_invoker`, so the policy applies through it too. Without it, the view would run with the owner's rights and show every county.
- **The cube:** a materialized view can't carry row-level security, so port authorities aren't given access to it.
- **Personal data:** fishers' personal ID numbers were already removed by the source.

## Data
- `landings_2024_raw.csv`: 861,577 real rows (final sales notes, landed in Norway, commercial vessels), plus 300 duplicate lines added on purpose, for 861,877 rows in total. The file covers 149 ports, about 4,700 vessels, 142 species and 49 zones.
- The source formats are kept on purpose: `;` separator, decimal comma, dates as dd.mm.yyyy. They get converted in SQL during the ELT step.
- Real dirt already in the data: 4,663 lines without a vessel and 2,779 without a county.
- Dirty lines added on purpose (840, all listed in `dirty_lines_log.csv`): negative weight, missing species, port name with wrong case or extra spaces, ISO date format, value ×1000, and 300 exact duplicates.
- `extract_2024.py` rebuilds the file from the original download, with a fixed seed so the result is always the same.

## Files (PostgreSQL 16, the course's dw_lab Docker setup)
Run them in psql (`docker compose exec db psql -U dwh -d trade`), in this order:
1. `\i /sql/hc_01_ddl.sql`: creates the staging schema (`hc_stg`) and the star schema (`hc`).
2. `\i /sql/hc_02_elt.sql`: COPY → clean → reject → dimensions → fact → semantic view `hc.v_landing`. Expected result: 861,877 raw lines = 861,281 loaded + 596 rejects.
3. `\i /sql/hc_03_rolap.sql`: ROLAP queries (ROLLUP, drill-down, slice, CUBE, dice and pivot, plus the non-additive trap).
4. `\i /sql/hc_04_molap.sql`: MOLAP cube as a materialized view. It has 39,357 cells instead of 861,281 lines, and the test query runs about 20× faster (about 11 ms instead of 225 ms) with the same totals.

5. `\i /sql/hc_05_security.sql`: roles, column privileges and row-level security, plus the tests. Expected result: Finnmark sees 230,633 lines.

See the README for setup and run instructions.
