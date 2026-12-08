-- =====================================================================
-- HarbourCatch - hc_05_security.sql : roles, column privileges, row-level security
-- Same pattern as Lab 13 (Part C of the 27 Nov lab). Run as the owner dwh:
--   \i /sql/hc_05_security.sql
-- Three kinds of users:
--   hc_analyst        national analyst: all rows, but NOT the vessel name / registration mark
--   hc_registry       registry officer: everything, personal columns included
--   hc_port_authority a county's port authority: only the landings of its county, no personal columns
-- CHECKPOINT - you should see:
--   hc_ana: 861 281 lines, 34 659 MNOK; permission denied on vessel_name
--   hc_reg: vessel names visible
--   hc_finnmark: 230 633 lines, 4 899 MNOK; only Finnmark in v_landing; permission denied on the cube
-- =====================================================================

-- 1. Group roles and users (an "already exists" error on a re-run can be ignored)
--    The passwords below are local demo values for the course Docker setup: change them anywhere else.
CREATE ROLE hc_analyst        NOLOGIN;
CREATE ROLE hc_registry       NOLOGIN;
CREATE ROLE hc_port_authority NOLOGIN;
CREATE ROLE hc_ana      LOGIN PASSWORD 'ana_pw'      IN ROLE hc_analyst;
CREATE ROLE hc_reg      LOGIN PASSWORD 'reg_pw'      IN ROLE hc_registry;
CREATE ROLE hc_finnmark LOGIN PASSWORD 'finnmark_pw' IN ROLE hc_port_authority;
CREATE ROLE hc_metabase LOGIN PASSWORD 'metabase_pw' IN ROLE hc_analyst;   -- account used by the dashboard

-- 2. Table and column privileges
GRANT USAGE ON SCHEMA hc TO hc_analyst, hc_registry, hc_port_authority;

GRANT SELECT ON hc.dim_date, hc.dim_port, hc.dim_gear, hc.dim_species, hc.dim_zone, hc.fact_landing
      TO hc_analyst, hc_registry, hc_port_authority;

-- column privilege: the vessel name and registration mark identify the owner (personal data)
GRANT SELECT (vessel_key, vessel_id, vessel_length_m, length_group, build_year, engine_hp)
      ON hc.dim_vessel TO hc_analyst, hc_port_authority;
GRANT SELECT ON hc.dim_vessel TO hc_registry;

-- semantic view and MOLAP cube
GRANT SELECT ON hc.v_landing TO hc_analyst, hc_registry, hc_port_authority;
GRANT SELECT ON hc.mv_cube_month TO hc_analyst, hc_registry;
-- NOT to hc_port_authority: a materialized view cannot carry row-level security,
-- so a county user reading the cube would see every county.

-- 3. Row-level security on the fact table: a port authority sees only its county
CREATE TABLE hc.user_county (username name PRIMARY KEY, county text NOT NULL);
INSERT INTO hc.user_county VALUES ('hc_finnmark', 'Finnmark');
GRANT SELECT ON hc.user_county TO hc_port_authority;

ALTER TABLE hc.fact_landing ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_full ON hc.fact_landing FOR SELECT TO hc_analyst, hc_registry
  USING (true);
CREATE POLICY p_county ON hc.fact_landing FOR SELECT TO hc_port_authority
  USING (EXISTS (SELECT 1 FROM hc.dim_port p
                 JOIN hc.user_county u ON u.county = p.county
                 WHERE p.port_key = fact_landing.port_key AND u.username = current_user));

-- A view normally runs with the rights of its owner (dwh), who is not subject to the policy.
-- security_invoker (PostgreSQL 15+) makes the view check the rights of the user who queries it,
-- so the policy also applies through hc.v_landing.
ALTER VIEW hc.v_landing SET (security_invoker = true);

-- 4. Tests
SET ROLE hc_ana;      SELECT count(*) AS lines, round(sum(value_nok) / 1e6) AS value_mnok FROM hc.fact_landing; RESET ROLE;
SET ROLE hc_ana;      SELECT vessel_name FROM hc.dim_vessel LIMIT 1; RESET ROLE;            -- permission denied
SET ROLE hc_reg;      SELECT vessel_name, length_group FROM hc.dim_vessel LIMIT 3; RESET ROLE;
SET ROLE hc_finnmark; SELECT count(*) AS lines, round(sum(value_nok) / 1e6) AS value_mnok FROM hc.fact_landing; RESET ROLE;
SET ROLE hc_finnmark; SELECT county, count(*) FROM hc.v_landing GROUP BY county; RESET ROLE; -- only Finnmark
SET ROLE hc_finnmark; SELECT count(*) FROM hc.mv_cube_month; RESET ROLE;                     -- permission denied
\du hc_*
\dp hc.fact_landing
