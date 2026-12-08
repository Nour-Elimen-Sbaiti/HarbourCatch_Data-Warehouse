-- =====================================================================
-- HarbourCatch (Norway 2024) - hc_01_ddl.sql : staging + star schema
-- Separate schemas (hc_stg, hc) so the lab schemas (oltp, dwh) stay untouched.
--   \i /sql/hc_01_ddl.sql
-- =====================================================================
DROP SCHEMA IF EXISTS hc CASCADE;
DROP SCHEMA IF EXISTS hc_stg CASCADE;
CREATE SCHEMA hc_stg;
CREATE SCHEMA hc;

-- staging: everything as text, so the dirty lines load
CREATE TABLE hc_stg.landings_raw (
  doc_no text, line_no text, landing_date text,
  port_code text, port_name text, county_code text, county text,
  vessel_id text, vessel_reg_mark text, vessel_name text, vessel_type text,
  vessel_length_m text, length_group text, build_year text, engine_hp text,
  gear_code text, gear text, gear_main_group text,
  zone_code text, zone_name text, coast_offshore_code text,
  logbook_no text, logbook_trip_no text,
  species_code text, species_name text, species_group text, species_main_group text, fao_code text,
  round_weight_kg text, over_quota_kg text, value_nok text
);

-- county -> coast region (hierarchy port -> county -> coast)
CREATE TABLE hc_stg.county_coast (county text PRIMARY KEY, coast text NOT NULL);
INSERT INTO hc_stg.county_coast VALUES
 ('Finnmark','North'), ('Troms','North'), ('Nordland','North'),
 ('Trøndelag','Central'), ('Møre og Romsdal','Central'),
 ('Vestland','West'), ('Rogaland','West'),
 ('Agder','South-East'), ('Telemark','South-East'), ('Vestfold','South-East'),
 ('Østfold','South-East'), ('Oslo','South-East');

-- ---------------- star schema
CREATE TABLE hc.dim_date (
  date_key   integer  PRIMARY KEY,           -- yyyymmdd
  full_date  date     NOT NULL UNIQUE,
  year       smallint NOT NULL,
  quarter    smallint NOT NULL,
  month      smallint NOT NULL,
  month_name text     NOT NULL
);                                              -- date -> month -> year

CREATE TABLE hc.dim_port (
  port_key  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  port_code text NOT NULL UNIQUE,              -- landing municipality
  port_name text NOT NULL,
  county    text NOT NULL,
  coast     text NOT NULL
);                                              -- port -> county -> coast

CREATE TABLE hc.dim_vessel (
  vessel_key      integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vessel_id       text NOT NULL UNIQUE,
  vessel_reg_mark text,                         -- identifies the owner: restricted
  vessel_name     text,                         -- identifies the owner: restricted
  vessel_length_m numeric(6,2),
  length_group    text NOT NULL,                -- fleet segment
  build_year      smallint,
  engine_hp       integer
);                                              -- vessel -> fleet segment

CREATE TABLE hc.dim_gear (
  gear_key        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  gear_code       text NOT NULL UNIQUE,
  gear            text NOT NULL,
  gear_main_group text NOT NULL
);                                              -- gear -> main group

CREATE TABLE hc.dim_species (
  species_key        integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  species_code       text NOT NULL UNIQUE,
  species_name       text NOT NULL,
  species_group      text NOT NULL,
  species_main_group text NOT NULL,
  fao_code           text
);                                              -- species -> group -> main group

CREATE TABLE hc.dim_zone (
  zone_key  integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  zone_code text NOT NULL UNIQUE,
  zone_name text NOT NULL
);

-- grain: one sales-note line = one landing of one species by one vessel
CREATE TABLE hc.fact_landing (
  doc_no          text    NOT NULL,             -- degenerate keys
  line_no         integer NOT NULL,
  trip_id         text    NOT NULL,             -- landing event: vessel + landing day
  date_key        integer NOT NULL REFERENCES hc.dim_date,
  port_key        integer NOT NULL REFERENCES hc.dim_port,
  vessel_key      integer NOT NULL REFERENCES hc.dim_vessel,
  gear_key        integer NOT NULL REFERENCES hc.dim_gear,
  species_key     integer NOT NULL REFERENCES hc.dim_species,
  zone_key        integer NOT NULL REFERENCES hc.dim_zone,
  round_weight_kg numeric(14,2) NOT NULL,       -- additive
  over_quota_kg   numeric(14,2) NOT NULL,       -- additive
  value_nok       numeric(16,2) NOT NULL,       -- additive
  PRIMARY KEY (doc_no, line_no)
);

CREATE TABLE hc.reject_line (
  doc_no text, line_no text, reason text NOT NULL,
  rejected_at timestamptz NOT NULL DEFAULT now()
);
