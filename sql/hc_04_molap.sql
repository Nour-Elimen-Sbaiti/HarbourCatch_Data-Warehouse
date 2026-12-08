-- =====================================================================
-- HarbourCatch - hc_04_molap.sql : MOLAP = aggregates computed in advance (the "cube")
--   \i /sql/hc_04_molap.sql
-- Grain of the cube: month x port x species x fleet segment x gear group.
-- Stores only ADDITIVE measures (+ line count); ratios are recomputed from them.
-- Landings (distinct trip_id) are NOT stored: a distinct count cannot be re-summed across cells.
-- =====================================================================
\timing on

DROP MATERIALIZED VIEW IF EXISTS hc.mv_cube_month;
CREATE MATERIALIZED VIEW hc.mv_cube_month AS
SELECT d.year, d.quarter, d.month,
       p.coast, p.county, p.port_name,
       s.species_main_group, s.species_group, s.species_name,
       v.length_group AS fleet_segment,
       g.gear_main_group,
       count(*)               AS lines,
       sum(f.round_weight_kg) AS round_weight_kg,
       sum(f.over_quota_kg)   AS over_quota_kg,
       sum(f.value_nok)       AS value_nok
FROM hc.fact_landing f
JOIN hc.dim_date d    ON d.date_key    = f.date_key
JOIN hc.dim_port p    ON p.port_key    = f.port_key
JOIN hc.dim_species s ON s.species_key = f.species_key
JOIN hc.dim_vessel v  ON v.vessel_key  = f.vessel_key
JOIN hc.dim_gear g    ON g.gear_key    = f.gear_key
GROUP BY d.year, d.quarter, d.month, p.coast, p.county, p.port_name,
         s.species_main_group, s.species_group, s.species_name, v.length_group, g.gear_main_group;

CREATE INDEX ON hc.mv_cube_month (month);
CREATE INDEX ON hc.mv_cube_month (county);
ANALYZE hc.mv_cube_month;

-- size of the cube vs the fact table
SELECT (SELECT count(*) FROM hc.fact_landing)  AS fact_lines,
       (SELECT count(*) FROM hc.mv_cube_month) AS cube_cells;

-- Same question, ROLAP vs MOLAP: catch, value and price per kg per county and quarter
EXPLAIN ANALYZE
SELECT p.county, d.quarter, sum(f.round_weight_kg), sum(f.value_nok) / sum(f.round_weight_kg)
FROM hc.fact_landing f
JOIN hc.dim_port p ON p.port_key = f.port_key
JOIN hc.dim_date d ON d.date_key = f.date_key
GROUP BY p.county, d.quarter;

EXPLAIN ANALYZE
SELECT county, quarter, sum(round_weight_kg), sum(value_nok) / sum(round_weight_kg)
FROM hc.mv_cube_month
GROUP BY county, quarter;

-- Both must give the same numbers (check)
SELECT round(sum(round_weight_kg)) AS cube_weight,
       (SELECT round(sum(round_weight_kg)) FROM hc.fact_landing) AS fact_weight
FROM hc.mv_cube_month;

-- When new data is loaded, the cube must be refreshed (the cost of MOLAP: data latency)
-- REFRESH MATERIALIZED VIEW hc.mv_cube_month;
