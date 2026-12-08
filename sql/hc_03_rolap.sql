-- =====================================================================
-- HarbourCatch - hc_03_rolap.sql : ROLAP = OLAP queries computed live on the star
--   \i /sql/hc_03_rolap.sql
-- Rule for every query: ratios are computed from sums (never an average of ratios),
-- effort is counted on DISTINCT landings = trip_id (never a sum of rows).
-- =====================================================================
\timing on

-- Q1. ROLL-UP on the geography hierarchy: port -> county -> coast -> total
SELECT CASE WHEN grouping(p.coast) = 1 THEN 'TOTAL' ELSE p.coast END                 AS coast,
       CASE WHEN grouping(p.county) = 1 AND grouping(p.coast) = 0 THEN '(all counties)' ELSE p.county END AS county,
       round(sum(f.round_weight_kg) / 1000)                                         AS catch_t,
       round(sum(f.value_nok) / 1e6, 1)                                             AS value_mnok,
       round(sum(f.value_nok) / nullif(sum(f.round_weight_kg), 0), 2)               AS price_per_kg
FROM hc.fact_landing f
JOIN hc.dim_port p ON p.port_key = f.port_key
GROUP BY ROLLUP (p.coast, p.county)
ORDER BY grouping(p.coast), p.coast, grouping(p.county), catch_t DESC;

-- Q2. DRILL-DOWN in time: month, then high season detail for the North (slice coast = North)
SELECT d.month, d.month_name,
       round(sum(f.round_weight_kg) / 1000) AS catch_t,
       count(DISTINCT f.trip_id)            AS landings,
       round(sum(f.round_weight_kg) / count(DISTINCT f.trip_id)) AS catch_per_landing_kg
FROM hc.fact_landing f
JOIN hc.dim_date d ON d.date_key = f.date_key
JOIN hc.dim_port p ON p.port_key = f.port_key
WHERE p.coast = 'North'                                       -- SLICE
GROUP BY d.month, d.month_name
ORDER BY d.month;

-- Q3. CUBE: species main group x fleet segment, with all subtotals
SELECT coalesce(s.species_main_group, 'ALL GROUPS')  AS species_main_group,
       coalesce(v.length_group, 'ALL SEGMENTS')      AS fleet_segment,
       round(sum(f.round_weight_kg) / 1000)          AS catch_t,
       round(sum(f.value_nok) / 1e6, 1)              AS value_mnok,
       round(sum(f.round_weight_kg) / count(DISTINCT f.trip_id)) AS catch_per_landing_kg
FROM hc.fact_landing f
JOIN hc.dim_species s ON s.species_key = f.species_key
JOIN hc.dim_vessel v  ON v.vessel_key  = f.vessel_key
GROUP BY CUBE (s.species_main_group, v.length_group)
ORDER BY grouping(s.species_main_group), s.species_main_group, grouping(v.length_group), catch_t DESC;

-- Q4. DICE + PIVOT: top species, value per quarter (rows = species, columns = quarters)
SELECT s.species_name,
       round(sum(f.value_nok) FILTER (WHERE d.quarter = 1) / 1e6, 1) AS q1_mnok,
       round(sum(f.value_nok) FILTER (WHERE d.quarter = 2) / 1e6, 1) AS q2_mnok,
       round(sum(f.value_nok) FILTER (WHERE d.quarter = 3) / 1e6, 1) AS q3_mnok,
       round(sum(f.value_nok) FILTER (WHERE d.quarter = 4) / 1e6, 1) AS q4_mnok,
       round(sum(f.value_nok) / 1e6, 1)                               AS year_mnok
FROM hc.fact_landing f
JOIN hc.dim_species s ON s.species_key = f.species_key
JOIN hc.dim_date d    ON d.date_key    = f.date_key
JOIN hc.dim_gear g    ON g.gear_key    = f.gear_key
WHERE g.gear_main_group IN ('Konvensjonelle', 'Trål')        -- DICE: two gear groups
GROUP BY s.species_name
ORDER BY year_mnok DESC
LIMIT 10;

-- Q5. Non-additive trap, to show in the report:
-- WRONG: average of the line prices      RIGHT: total value / total weight
SELECT round(avg(f.value_nok / f.round_weight_kg), 2)                 AS wrong_avg_of_prices,
       round(sum(f.value_nok) / sum(f.round_weight_kg), 2)            AS right_price_per_kg,
       round(100 * sum(f.over_quota_kg) / sum(f.round_weight_kg), 3)  AS over_quota_share_pct
FROM hc.fact_landing f
WHERE f.round_weight_kg > 0;
