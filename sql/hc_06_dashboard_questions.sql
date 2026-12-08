-- =====================================================================
-- HarbourCatch - hc_06_dashboard_questions.sql : the questions of the Metabase dashboard
-- Metabase connects as hc_metabase (role hc_analyst: no vessel names, all rows).
-- Every question reads the semantic view hc.v_landing; ratios are computed from sums.
-- =====================================================================

-- KPI 1. Catch (t)
SELECT round(sum(round_weight_kg) / 1000) AS catch_t FROM hc.v_landing;

-- KPI 2. Value (million NOK)
SELECT round(sum(value_nok) / 1e6) AS value_mnok FROM hc.v_landing;

-- KPI 3. Price per kg (NOK) - non-additive
SELECT round(sum(value_nok) / nullif(sum(round_weight_kg), 0), 2) AS price_per_kg FROM hc.v_landing;

-- KPI 4. Catch per landing (kg) - non-additive (distinct landings)
SELECT round(sum(round_weight_kg) / count(DISTINCT trip_id)) AS catch_per_landing_kg FROM hc.v_landing;

-- KPI 5. Over-quota share (%) - non-additive
SELECT round(100 * sum(over_quota_kg) / nullif(sum(round_weight_kg), 0), 3) AS over_quota_pct FROM hc.v_landing;

-- Chart 1. Catch and value per month (line)
SELECT month, month_name, round(sum(round_weight_kg) / 1000) AS catch_t, round(sum(value_nok) / 1e6) AS value_mnok
FROM hc.v_landing WHERE year = 2024
GROUP BY month, month_name ORDER BY month;

-- Chart 2. Value per county (bar)
SELECT county, round(sum(value_nok) / 1e6) AS value_mnok
FROM hc.v_landing GROUP BY county ORDER BY value_mnok DESC;

-- Chart 3. Top 10 species by value (bar)
SELECT species_name, round(sum(value_nok) / 1e6) AS value_mnok,
       round(sum(value_nok) / nullif(sum(round_weight_kg), 0), 2) AS price_per_kg
FROM hc.v_landing GROUP BY species_name ORDER BY value_mnok DESC LIMIT 10;

-- Chart 4. Catch per landing by fleet segment (bar)
SELECT fleet_segment, round(sum(round_weight_kg) / count(DISTINCT trip_id)) AS catch_per_landing_kg,
       count(DISTINCT trip_id) AS landings
FROM hc.v_landing WHERE fleet_segment <> 'Unknown'
GROUP BY fleet_segment ORDER BY catch_per_landing_kg;

-- Chart 5. Over-quota share by species group (bar) - the stock-pressure signal
SELECT species_group, round(100 * sum(over_quota_kg) / nullif(sum(round_weight_kg), 0), 2) AS over_quota_pct,
       round(sum(over_quota_kg) / 1000) AS over_quota_t
FROM hc.v_landing GROUP BY species_group HAVING sum(over_quota_kg) > 0
ORDER BY over_quota_pct DESC LIMIT 10;
