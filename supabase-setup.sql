-- ============================================================================
-- supabase-setup.sql  |  Koya Talent AI Operations Reporting System (Week 2)
-- Owner: Abdullah Oladipo
-- ----------------------------------------------------------------------------
-- SHORT SUMMARY (for presentation):
--   This script recreates the whole Supabase database side of the system:
--     1. The 4 tables (sales_records, delivery_projects, people_ops_records,
--        report_runs) with their primary keys and the unique constraint that
--        makes reruns safe.
--     2. Layer 1 security: table-level GRANTs. The public dashboard role
--        (anon) may only SELECT (read). The n8n secret-key role
--        (service_role) may read and write.
--     3. Layer 2 security: Row Level Security (RLS) with read-only SELECT
--        policies for anon, so even if a grant were widened by mistake the
--        public key still cannot insert, update or delete.
--   It is safe to run more than once (IF NOT EXISTS / DROP POLICY IF EXISTS).
--   It contains NO keys or secrets. Keys are copied from the Supabase
--   dashboard separately (see HANDOVER.md).
--
-- HOW THE COLUMN NAMES AND TYPES WERE VERIFIED:
--   Column names were read from the live tables through the read-only
--   publishable key (148 / 74 / 92 / 3 rows). Column types were confirmed
--   from PostgreSQL's own type errors on read-only filter probes
--   (date, numeric, boolean, timestamptz, uuid, jsonb).
--   Primary keys, the unique constraint and defaults cannot be read through
--   the public API. They follow the design log: source IDs are primary keys,
--   report_runs.id is a generated UUID, and report_runs is unique on
--   (period_label, start_date, end_date). Defaults such as now() only fill a
--   value when n8n does not send one; n8n sends updated_at and run_at itself.
-- ============================================================================


-- ============================================================================
-- STEP 1: TABLES
-- ============================================================================

-- 1a. sales_records: cleaned copy of the Sales Google Sheet (148 rows).
--     lead_id is the PRIMARY KEY, so n8n's upsert updates the same lead
--     instead of adding a duplicate when the workflow is rerun.
--     record_date is the sheet's "date" column, renamed because "date" is a
--     PostgreSQL type name and would be ambiguous in queries.
--     Columns that can be messy (missing status, amount, source, bad date)
--     are nullable on purpose, so a bad row is KEPT and flagged instead of
--     being rejected.
CREATE TABLE IF NOT EXISTS public.sales_records (
  lead_id           text PRIMARY KEY,                  -- source lead ID, unique per lead
  record_date       date,                              -- lead date (NULL when missing/impossible, e.g. 2026-02-30)
  status            text,                              -- lead status (NULL when blank)
  deal_amount       numeric,                           -- deal value as a plain number (no currency assumed)
  marketing_spend   numeric,                           -- monthly spend repeated on each row; KPIs count it once per month
  lead_source       text,                              -- channel, e.g. Inbound, Partner
  has_quality_issue boolean DEFAULT false,             -- true when the cleaning step found a problem in this row
  quality_notes     text,                              -- plain-English reason for the flag
  updated_at        timestamptz DEFAULT now()           -- when n8n last synced this row
);

-- 1b. delivery_projects: cleaned copy of the Airtable Project Delivery table (74 rows).
--     project_id is the PRIMARY KEY (rerun-safe upserts).
--     completed_date is NULL for projects that are still open, which is normal.
--     due_date and actual_cost are nullable so rows missing them are kept and flagged.
CREATE TABLE IF NOT EXISTS public.delivery_projects (
  project_id        text PRIMARY KEY,                  -- source project ID
  project_name      text,                              -- project name
  team              text,                              -- Data, Automation, AI Apps, Client Ops
  owner             text,                              -- project owner
  kickoff_date      date,                              -- when the project started
  due_date          date,                              -- planned due date (NULL when missing)
  completed_date    date,                              -- completion date (NULL while open)
  status            text,                              -- Completed, In Progress, Blocked
  budgeted_cost     numeric,                           -- planned cost
  actual_cost       numeric,                           -- actual cost (NULL when missing)
  has_quality_issue boolean DEFAULT false,             -- true when this row has a data problem
  quality_notes     text,                              -- reason for the flag
  updated_at        timestamptz DEFAULT now()           -- last sync time
);

-- 1c. people_ops_records: cleaned copy of the People Ops API data (92 rows).
--     employee_id is the PRIMARY KEY (rerun-safe upserts).
--     offer_accepted_date, start_date and status are nullable so incomplete
--     records (e.g. a candidate with no offer date) are kept and flagged.
--     exit_date is NULL for people who have not exited.
CREATE TABLE IF NOT EXISTS public.people_ops_records (
  employee_id         text PRIMARY KEY,                -- source employee/candidate ID
  department          text,                            -- department
  role                text,                            -- job role
  application_date    date,                            -- when the person applied
  offer_accepted_date date,                            -- when the offer was accepted (NULL when missing)
  start_date          date,                            -- first working day (NULL when missing)
  exit_date           date,                            -- exit date (NULL if still employed)
  status              text,                            -- Active, Exited, Candidate (NULL when blank)
  has_quality_issue   boolean DEFAULT false,           -- true when this row has a data problem
  quality_notes       text,                            -- reason for the flag
  updated_at          timestamptz DEFAULT now()        -- last sync time
);

-- 1d. report_runs: one row per reporting period (3 rows: Last 30 Days,
--     Last 90 Days, Year to Date). Holds the KPIs per department as JSONB,
--     plus Claude's summary, risks, actions and data-quality warnings.
--     id is a generated UUID primary key.
--     JSONB keeps the schema stable if a KPI is added and maps directly to
--     the dashboard cards.
--     UNIQUE (period_label, start_date, end_date) is the key n8n targets with
--     "?on_conflict=period_label,start_date,end_date": rerunning the same
--     period OVERWRITES its report instead of adding a second row.
CREATE TABLE IF NOT EXISTS public.report_runs (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(), -- generated row ID
  period_label            text NOT NULL,               -- e.g. "Last 30 Days"
  start_date              date NOT NULL,               -- period start
  end_date                date NOT NULL,               -- period end
  sales_metrics           jsonb,                       -- Sales KPIs
  delivery_metrics        jsonb,                       -- Project Delivery KPIs
  people_ops_metrics      jsonb,                       -- People Ops KPIs
  ai_executive_summary    text,                        -- Claude's executive summary
  ai_risks                jsonb,                       -- Claude's risks (list)
  ai_recommended_actions  jsonb,                       -- Claude's recommended actions (list)
  data_quality_warnings   jsonb,                       -- data-quality warnings (list)
  run_at                  timestamptz DEFAULT now(),   -- when the report was generated ("Report generated" on the dashboard)
  CONSTRAINT report_runs_period_unique UNIQUE (period_label, start_date, end_date)
);


-- ============================================================================
-- STEP 2: LAYER 1 SECURITY - TABLE-LEVEL GRANTS
-- ----------------------------------------------------------------------------
-- Plain-English: before any RLS policy is even checked, PostgreSQL asks
-- "does this role have permission to do this action on this table at all?"
-- That permission is a GRANT. Supabase does not always give the API roles
-- (anon, service_role) these permissions on newly created public tables.
-- Without them, every request fails with:
--     ERROR 42501: permission denied for table ...
-- even when RLS policies are correct. RLS decides WHICH ROWS a role may see;
-- GRANT decides WHETHER the role may touch the table in the first place.
-- Both layers must allow an action for it to succeed.
--
-- anon         = the role used by the public publishable key (dashboard).
-- service_role = the role used by the secret key (n8n only).
-- ============================================================================

-- Let both API roles reach the public schema (normally already true on Supabase).
GRANT USAGE ON SCHEMA public TO anon, service_role;

-- Dashboard role: READ ONLY. SELECT lets it read rows; it gets no INSERT,
-- UPDATE or DELETE, so the public key cannot change any data.
GRANT SELECT ON public.sales_records      TO anon;
GRANT SELECT ON public.delivery_projects  TO anon;
GRANT SELECT ON public.people_ops_records TO anon;
GRANT SELECT ON public.report_runs        TO anon;

-- n8n role (secret key): full read and write, so the workflow can upsert
-- cleaned records and report runs.
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sales_records      TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.delivery_projects  TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.people_ops_records TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.report_runs        TO service_role;


-- ============================================================================
-- STEP 3: LAYER 2 SECURITY - ROW LEVEL SECURITY (RLS)
-- ----------------------------------------------------------------------------
-- Plain-English: RLS is a switch on each table. When it is ON, every row is
-- hidden unless a POLICY allows the current role to see or change it.
-- A policy names: the action (SELECT/INSERT/UPDATE/DELETE), the role, and a
-- condition (USING) that each row must meet.
--
-- How the two layers work together for the dashboard:
--   read   -> Layer 1 GRANT SELECT = yes, Layer 2 SELECT policy = yes  -> allowed
--   write  -> Layer 1 has no INSERT/UPDATE/DELETE grant               -> blocked
--             AND Layer 2 has no INSERT/UPDATE/DELETE policy for anon -> blocked
-- So the public key is read-only twice over.
--
-- service_role has the BYPASSRLS attribute in Supabase, so n8n's secret key
-- skips these policies. The service_role policies below are written anyway so
-- the intended full access is explicit and documented.
-- ============================================================================

ALTER TABLE public.sales_records      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_projects  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.people_ops_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_runs        ENABLE ROW LEVEL SECURITY;

-- Dashboard (anon): may READ every row of each table. USING (true) = all rows.
-- There is deliberately NO insert/update/delete policy for anon.
DROP POLICY IF EXISTS "anon_read_sales_records" ON public.sales_records;
CREATE POLICY "anon_read_sales_records" ON public.sales_records
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "anon_read_delivery_projects" ON public.delivery_projects;
CREATE POLICY "anon_read_delivery_projects" ON public.delivery_projects
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "anon_read_people_ops_records" ON public.people_ops_records;
CREATE POLICY "anon_read_people_ops_records" ON public.people_ops_records
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "anon_read_report_runs" ON public.report_runs;
CREATE POLICY "anon_read_report_runs" ON public.report_runs
  FOR SELECT TO anon USING (true);

-- n8n (service_role): full access. USING (true) checks existing rows;
-- WITH CHECK (true) checks new/changed rows.
DROP POLICY IF EXISTS "service_role_all_sales_records" ON public.sales_records;
CREATE POLICY "service_role_all_sales_records" ON public.sales_records
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "service_role_all_delivery_projects" ON public.delivery_projects;
CREATE POLICY "service_role_all_delivery_projects" ON public.delivery_projects
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "service_role_all_people_ops_records" ON public.people_ops_records;
CREATE POLICY "service_role_all_people_ops_records" ON public.people_ops_records
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS "service_role_all_report_runs" ON public.report_runs;
CREATE POLICY "service_role_all_report_runs" ON public.report_runs
  FOR ALL TO service_role USING (true) WITH CHECK (true);


-- ============================================================================
-- STEP 4 (optional): CHECK THE RESULT in the Supabase SQL editor
-- ============================================================================
-- Row counts after n8n has run: expect 148, 74, 92, 3.
--   SELECT 'sales_records' t, count(*) FROM public.sales_records
--   UNION ALL SELECT 'delivery_projects', count(*) FROM public.delivery_projects
--   UNION ALL SELECT 'people_ops_records', count(*) FROM public.people_ops_records
--   UNION ALL SELECT 'report_runs', count(*) FROM public.report_runs;
--
-- RLS switched on? Expect rowsecurity = true for all 4 tables.
--   SELECT tablename, rowsecurity FROM pg_tables WHERE schemaname = 'public';
--
-- Policies: expect 2 per table (one anon SELECT, one service_role ALL).
--   SELECT tablename, policyname, roles, cmd FROM pg_policies WHERE schemaname = 'public';
--
-- Layer 1 grants: expect anon = SELECT only; service_role = SELECT/INSERT/UPDATE/DELETE.
--   SELECT grantee, table_name, privilege_type FROM information_schema.role_table_grants
--   WHERE table_schema = 'public' AND grantee IN ('anon', 'service_role')
--   ORDER BY table_name, grantee, privilege_type;
