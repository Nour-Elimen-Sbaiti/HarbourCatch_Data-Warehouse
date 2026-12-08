-- =====================================================================
-- HarbourCatch - hc_02_elt.sql : load the raw file, clean in SQL, load the star
--   \i /sql/hc_02_elt.sql        (run once, after hc_01_ddl.sql)
-- Expected: 861 877 raw lines, 861 281 OK, 596 rejects, 861 281 fact lines
-- =====================================================================
\timing on

-- 1. Extract + Load: the file as it is
TRUNCATE hc_stg.landings_raw;
COPY hc_stg.landings_raw FROM '/data/stage/landings_2024_raw.csv'
  WITH (FORMAT csv, HEADER true, DELIMITER ';', ENCODING 'UTF8');

-- 2. Typed copy: trim, two date formats, decimal comma -> point
DROP TABLE IF EXISTS hc_stg.landings_typed;
CREATE TABLE hc_stg.landings_typed AS
SELECT
  trim(doc_no) AS doc_no, trim(line_no) AS line_no,
  CASE WHEN trim(landing_date) ~ '^\d{2}\.\d{2}\.\d{4}$' THEN to_date(trim(landing_date), 'DD.MM.YYYY')
       WHEN trim(landing_date) ~ '^\d{4}-\d{2}-\d{2}$'   THEN trim(landing_date)::date
  END AS landing_date,
  trim(port_code) AS port_code, coalesce(nullif(upper(trim(port_name)), ''), 'UNKNOWN PORT') AS port_name,
  nullif(trim(county), '') AS county,
  nullif(trim(vessel_id), '') AS vessel_id,
  nullif(trim(vessel_reg_mark), '') AS vessel_reg_mark, nullif(trim(vessel_name), '') AS vessel_name,
  CASE WHEN vessel_length_m ~ '^[0-9]+(,[0-9]+)?$' THEN replace(vessel_length_m, ',', '.')::numeric END AS vessel_length_m,
  nullif(trim(length_group), '') AS length_group,
  CASE WHEN build_year ~ '^[0-9]{4}$' THEN build_year::smallint END AS build_year,
  CASE WHEN engine_hp ~ '^[0-9]+$' THEN engine_hp::integer END AS engine_hp,
  trim(gear_code) AS gear_code, coalesce(gear, 'Unknown') AS gear, coalesce(gear_main_group, 'Unknown') AS gear_main_group,
  coalesce(nullif(trim(zone_code), ''), '??') AS zone_code, coalesce(zone_name, 'Unknown zone') AS zone_name,
  nullif(trim(logbook_no), '') AS logbook_no, nullif(trim(logbook_trip_no), '') AS logbook_trip_no,
  nullif(trim(species_code), '') AS species_code, coalesce(species_name, 'Unknown') AS species_name,
  coalesce(species_group, 'Unknown') AS species_group, coalesce(species_main_group, 'Unknown') AS species_main_group, fao_code,
  CASE WHEN round_weight_kg ~ '^-?[0-9]+(,[0-9]+)?$' THEN replace(round_weight_kg, ',', '.')::numeric END AS round_weight_kg,
  CASE WHEN over_quota_kg   ~ '^-?[0-9]+(,[0-9]+)?$' THEN replace(over_quota_kg,   ',', '.')::numeric ELSE 0 END AS over_quota_kg,
  CASE WHEN value_nok       ~ '^-?[0-9]+(,[0-9]+)?$' THEN replace(value_nok,       ',', '.')::numeric END AS value_nok,
  row_number() OVER (PARTITION BY doc_no, line_no) AS dup_rank
FROM hc_stg.landings_raw;

-- 3. Quality rules (median price per species: percentile_cont is an aggregate in PostgreSQL)
DROP TABLE IF EXISTS hc_stg.landings_checked;
CREATE TABLE hc_stg.landings_checked AS
WITH med AS (
  SELECT species_code, percentile_cont(0.5) WITHIN GROUP (ORDER BY value_nok / round_weight_kg) AS median_price
  FROM hc_stg.landings_typed
  WHERE round_weight_kg > 0 AND value_nok > 0
  GROUP BY species_code
)
SELECT t.*,
  CASE WHEN t.dup_rank > 1                                   THEN 'exact duplicate'
       WHEN t.landing_date IS NULL                           THEN 'invalid date'
       WHEN t.species_code IS NULL                           THEN 'missing species'
       WHEN t.round_weight_kg IS NULL OR t.value_nok IS NULL THEN 'invalid number'
       WHEN t.round_weight_kg < 0 OR t.value_nok < 0         THEN 'negative value'
       WHEN t.round_weight_kg > 0 AND t.value_nok > 0
        AND t.value_nok / t.round_weight_kg > 100 * m.median_price THEN 'price outlier (>100x species median)'
  END AS reject_reason
FROM hc_stg.landings_typed t
LEFT JOIN med m ON m.species_code = t.species_code;

SELECT coalesce(reject_reason, 'OK') AS status, count(*) FROM hc_stg.landings_checked
GROUP BY 1 ORDER BY 2 DESC;

INSERT INTO hc.reject_line (doc_no, line_no, reason)
SELECT doc_no, line_no, reject_reason FROM hc_stg.landings_checked WHERE reject_reason IS NOT NULL;

-- 4. Dimensions ('Unknown' members for missing references)
INSERT INTO hc.dim_date (date_key, full_date, year, quarter, month, month_name)
SELECT to_char(d, 'YYYYMMDD')::int, d, extract(year FROM d), extract(quarter FROM d),
       extract(month FROM d), trim(to_char(d, 'Month'))
FROM generate_series(DATE '2024-01-01',          -- 2024 catches, some delivered in 2025
                     (SELECT max(landing_date) FROM hc_stg.landings_checked WHERE reject_reason IS NULL),
                     INTERVAL '1 day') AS g(d);

INSERT INTO hc.dim_port (port_code, port_name, county, coast)    -- most frequent name per code
SELECT DISTINCT ON (x.port_code) x.port_code, x.port_name, coalesce(x.county, 'Unknown'), coalesce(cc.coast, 'Unknown')
FROM (SELECT port_code, port_name, county, count(*) AS n
      FROM hc_stg.landings_checked WHERE reject_reason IS NULL
      GROUP BY port_code, port_name, county) x
LEFT JOIN hc_stg.county_coast cc ON cc.county = x.county
ORDER BY x.port_code, x.n DESC;

INSERT INTO hc.dim_vessel (vessel_id, vessel_reg_mark, vessel_name, vessel_length_m, length_group, build_year, engine_hp)
SELECT DISTINCT ON (vessel_id) vessel_id, vessel_reg_mark, vessel_name, vessel_length_m,
       coalesce(length_group, 'Unknown'), build_year, engine_hp
FROM hc_stg.landings_checked
WHERE reject_reason IS NULL AND vessel_id IS NOT NULL
ORDER BY vessel_id, landing_date DESC;
INSERT INTO hc.dim_vessel (vessel_id, vessel_name, length_group) VALUES ('UNKNOWN', 'Unknown vessel', 'Unknown');

INSERT INTO hc.dim_gear (gear_code, gear, gear_main_group)
SELECT gear_code, max(gear), max(gear_main_group)
FROM hc_stg.landings_checked WHERE reject_reason IS NULL GROUP BY gear_code;

INSERT INTO hc.dim_species (species_code, species_name, species_group, species_main_group, fao_code)
SELECT species_code, max(species_name), max(species_group), max(species_main_group), max(fao_code)
FROM hc_stg.landings_checked WHERE reject_reason IS NULL GROUP BY species_code;

INSERT INTO hc.dim_zone (zone_code, zone_name)
SELECT zone_code, max(zone_name)
FROM hc_stg.landings_checked WHERE reject_reason IS NULL GROUP BY zone_code;

-- 5. Fact table
INSERT INTO hc.fact_landing (doc_no, line_no, trip_id, date_key, port_key, vessel_key, gear_key,
                             species_key, zone_key, round_weight_kg, over_quota_kg, value_nok)
SELECT c.doc_no, c.line_no::int,
       -- one landing = one vessel on one landing day (the logbook numbers of the open data are
       -- mostly placeholders such as 0-0, so they cannot identify trips); no vessel -> its sales note
       coalesce(c.vessel_id || '-' || to_char(c.landing_date, 'YYYYMMDD'), 'DOC-' || c.doc_no),
       to_char(c.landing_date, 'YYYYMMDD')::int,
       p.port_key, v.vessel_key, g.gear_key, s.species_key, z.zone_key,
       c.round_weight_kg, c.over_quota_kg, c.value_nok
FROM hc_stg.landings_checked c
JOIN hc.dim_port    p ON p.port_code    = c.port_code
JOIN hc.dim_vessel  v ON v.vessel_id    = coalesce(c.vessel_id, 'UNKNOWN')
JOIN hc.dim_gear    g ON g.gear_code    = c.gear_code
JOIN hc.dim_species s ON s.species_code = c.species_code
JOIN hc.dim_zone    z ON z.zone_code    = c.zone_code
WHERE c.reject_reason IS NULL;

CREATE INDEX ON hc.fact_landing (date_key);
CREATE INDEX ON hc.fact_landing (port_key);
CREATE INDEX ON hc.fact_landing (species_key);
ANALYZE hc.fact_landing;

-- 6. Reconciliation: raw = OK + rejects, OK = fact
SELECT (SELECT count(*) FROM hc_stg.landings_raw)  AS raw_lines,
       (SELECT count(*) FROM hc.fact_landing)      AS fact_lines,
       (SELECT count(*) FROM hc.reject_line)       AS rejects,
       round((SELECT sum(round_weight_kg) FROM hc.fact_landing) / 1000) AS catch_t,
       round((SELECT sum(value_nok) FROM hc.fact_landing) / 1e6)        AS value_mnok;
-- expected: 861877 | 861281 | 596 | about 2 063 911 t | about 34 659 MNOK

-- 7. Semantic view: business names, no personal columns (vessel name / reg mark left out)
CREATE OR REPLACE VIEW hc.v_landing AS
SELECT d.full_date, d.month, d.month_name, d.quarter, d.year,
       p.port_name, p.county, p.coast,
       v.length_group AS fleet_segment, v.vessel_key,
       g.gear, g.gear_main_group,
       s.species_name, s.species_group, s.species_main_group, s.fao_code,
       z.zone_name,
       f.trip_id, f.round_weight_kg, f.over_quota_kg, f.value_nok
FROM hc.fact_landing f
JOIN hc.dim_date d    ON d.date_key    = f.date_key
JOIN hc.dim_port p    ON p.port_key    = f.port_key
JOIN hc.dim_vessel v  ON v.vessel_key  = f.vessel_key
JOIN hc.dim_gear g    ON g.gear_key    = f.gear_key
JOIN hc.dim_species s ON s.species_key = f.species_key
JOIN hc.dim_zone z    ON z.zone_key    = f.zone_key;
