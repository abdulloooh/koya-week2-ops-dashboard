# Technical Handover: Koya Talent AI Operations Reporting System (Week 2)

**Owner:** Abdullah Oladipo
**Last updated:** 18 Dec 2026
**Live dashboard:** https://abdulloooh.github.io/koya-week2-ops-dashboard/
**Source code:** https://github.com/abdulloooh/koya-week2-ops-dashboard

> **Short summary:** This guide lets a supervisor or teammate rebuild the whole system from scratch: the Supabase database (tables, grants and Row Level Security), the n8n workflow with its 4 credentials, and the GitHub Pages dashboard. It ends with a verification checklist. No secret keys are written in this repository. Every secret stays in n8n's credential manager.

## What you need

| Item | Where it comes from |
|---|---|
| The n8n workflow export `Abdullah - Week 2 Ops Reporting` (.json) | Submitted with the project (attached in the submission form) |
| A Supabase project | https://supabase.com |
| Access to the shared n8n workspace | Your n8n login |
| Airtable access to the copied base `appE55hhRbjdglyVT` (table **Week 2 Project Delivery Source**) | Airtable |
| The Sales Google Sheet `153Cvbp30zyOXsLnZVU-5-mGe4eK-8utWxtwbRYuYH4s` | Google Sheets (view access) |
| People Ops API | `https://week2-people-ops-api.vercel.app/api/people-ops` (no credential needed) |
| An Anthropic API key | Anthropic Console |
| A GitHub account (for the dashboard) | https://github.com |

## How the pieces fit together

1. **n8n** (`Abdullah - Week 2 Ops Reporting`, started with a Manual Trigger) pulls Sales from Google Sheets, Project Delivery from Airtable and People Ops from the API.
2. **Clean & Flag Data** checks the reporting period (and stops on a bad one), cleans the rows, keeps every messy record and flags it.
3. The cleaned rows are upserted into `sales_records`, `delivery_projects` and `people_ops_records`.
4. **Calculate KPIs** computes all 26 KPIs in code. **Generate AI Insights** sends only those KPIs and the warnings to Claude Sonnet 5.5.
5. **Parse AI & Build Report** builds one report row, which is upserted into `report_runs`.
6. The **dashboard** reads the 4 tables from Supabase with the public, read-only publishable key. It never calls n8n.

---

## Step 1: Supabase project setup

1. Sign in at https://supabase.com and click **New project**. Give it a name, set a database password (keep it private) and choose a region. Wait until the project is ready.
2. In the left sidebar, open **SQL Editor** and click **New query**.
3. Open [`supabase-setup.sql`](./supabase-setup.sql) from this repository, copy all of it, and paste it into the query editor.
4. Click **Run**. It creates:
   - the 4 tables, with source IDs as primary keys and `UNIQUE (period_label, start_date, end_date)` on `report_runs`;
   - **Layer 1 (grants):** `anon` (the dashboard's publishable key) gets `SELECT` only; `service_role` (the secret key used by n8n) gets read and write;
   - **Layer 2 (RLS):** RLS is switched on for all 4 tables, with read-only `SELECT` policies for `anon`.
   The script is safe to run again. Each statement has a plain-English comment.
5. Optional check: run the queries under **STEP 4** at the bottom of the SQL file. Before n8n runs, all tables are empty.

### Which key goes where

In Supabase, open **Project Settings → API Keys** (or click **Connect** at the top of the project).

| Key | Looks like | Used by | Secret? |
|---|---|---|---|
| **Publishable key** | `sb_publishable_...` | The dashboard (`index.html`) | No. It is public by design and can only read, because of the grants and RLS above. |
| **Secret key** | `sb_secret_...` | n8n only, inside the `Abdullah - Supabase Secret` credential | **Yes.** Never put it in the dashboard, the repository, screenshots or videos. |
| Legacy `anon` / `service_role` keys | long `eyJ...` tokens | Not used. This project uses the newer publishable and secret keys. | The `service_role` key is secret. |

Also copy the **Project URL** (for example `https://<project-ref>.supabase.co`) from the same page.

---

## Step 2: n8n setup

### 2a. Create the 4 credentials

In n8n, open **Credentials** (or **Overview → Credentials**) and click **Create credential** for each:

| Credential name | n8n credential type | Used by node(s) | What to enter |
|---|---|---|---|
| `Abdullah - Supabase Secret` | **Header Auth** | Upsert Sales, Upsert Delivery, Upsert People Ops, Upsert Report Run | Name: `apikey`. Value: your Supabase **secret** key (`sb_secret_...`). |
| `Abdullah - Anthropic` | **Anthropic** | Generate AI Insights | Your Anthropic API key. |
| `Abdullah - Airtable` | **Airtable OAuth2** (or a Personal Access Token with read access to the copied base) | Fetch Delivery | Connect your Airtable account. |
| `Abdullah - Google Sheets` | **Google Sheets OAuth2** | Fetch Sales | Connect the Google account that can open the Sales sheet. |

Credential IDs in the exported JSON belong to the original workspace. After import, open each node and pick your own credential with the same name if n8n shows it as missing.

### 2b. Import the workflow

1. In n8n, open your **Personal** project and create a new workflow (or use **Import from File** from the workflow menu **⋯** at the top right).
2. Import `Abdullah - Week 2 Ops Reporting.json`.
3. Check the node credentials listed above are selected.
4. If your Supabase project URL is different, update the URL in the 4 upsert nodes (`https://<project-ref>.supabase.co/rest/v1/...`). Keep `?on_conflict=period_label,start_date,end_date` on **Upsert Report Run**.

### 2c. Run the 3 presets

The sticky note above **Set Reporting Period** lists the presets. They are anchored to 30 June 2026, when the source data ends.

| Preset | Paste into **Set Reporting Period** |
|---|---|
| Last 30 Days | `{"period_preset":"last_30_days","period_label":"Last 30 Days","start_date":"2026-05-31","end_date":"2026-06-30"}` |
| Last 90 Days | `{"period_preset":"last_90_days","period_label":"Last 90 Days","start_date":"2026-04-01","end_date":"2026-06-30"}` |
| Year to Date | `{"period_preset":"ytd","period_label":"Year to Date","start_date":"2026-01-01","end_date":"2026-06-30"}` |

For each preset: open **Set Reporting Period**, replace its JSON value, click **Execute workflow**, and wait for every node to turn green. For a custom period, use `"period_preset":"custom"`, your own label and `YYYY-MM-DD` dates.

Rerunning any period is safe: record tables upsert on their IDs, and `report_runs` upserts on `(period_label, start_date, end_date)`, so no duplicates are created.

---

## Step 3: Dashboard deployment (GitHub Pages)

1. Fork or copy this repository into your GitHub account, or upload `index.html` to a new public repository.
2. If you use your own Supabase project, edit `index.html`: find the **CONFIG** block and set
   - `SUPABASE_URL` to your Project URL;
   - `SUPABASE_PUBLISHABLE_KEY` to your **publishable** key (`sb_publishable_...`). Never use the secret key; the page rejects `sb_secret_` keys.
3. In the repository, open **Settings → Pages**. Under **Build and deployment**, set **Source** to **Deploy from a branch**, **Branch** to `main` and folder `/ (root)`, then click **Save**.
4. After a minute or two, the page shows the live URL (`https://<username>.github.io/<repository>/`).
5. To run locally, just open `index.html` in a browser. No build step is needed.

---

## Step 4: Verification checklist

| Check | Expected result |
|---|---|
| Row counts in Supabase after running all 3 presets | `sales_records` **148**, `delivery_projects` **74**, `people_ops_records` **92**, `report_runs` **3** |
| Rerun safety | Run the same preset again. Counts stay 148 / 74 / 92 / 3, with no duplicates. |
| Flagged records | 8 records have `has_quality_issue = true` (4 Sales, 2 Delivery, 2 People Ops) and appear under **Data Quality** on the dashboard. |
| Bad reporting period | A blank date, an impossible date (`2026-02-30`) or a start date after the end date stops at **Clean & Flag Data** before any write or Claude call. |
| Dashboard presets | Switching Last 30 Days / Last 90 Days / Year to Date changes the KPIs. Revenue won is 34,200, then 99,450, then 189,450. |
| Dashboard custom range | Custom ranges inside the data (3 Jan 2025 – 30 Jun 2026) calculate all 26 KPIs live. Ranges before or after the data show a notice, and empty metrics show —. |
| Read-only public access | With only the publishable key, reading works, but an insert, update or delete through the API is refused (permission denied). The SQL checks at the bottom of `supabase-setup.sql` show `anon` has `SELECT` only. |
| Secrets | No `sb_secret_`, Anthropic, Airtable or Google secret appears in the repository or the dashboard. |

## Design notes for handover

- **Manual Trigger instead of a dashboard button.** The dashboard is a public, static page. A webhook URL or password placed in that page could be read by anyone who views the source, and could be used to spend Claude credits. Reports are generated in n8n, and the dashboard only reads them. Custom ranges still get all 26 KPIs live in the browser.
- **Outages.** If a source fails, n8n stops at that fetch node and does not overwrite Supabase, so the dashboard keeps showing the last good report. The dashboard shows **Report generated** (when n8n wrote the report) and **Dashboard refreshed** (when the browser loaded it), both in WAT. If Supabase cannot be reached, the dashboard shows an error message instead of zeros.
- **Failure alerts.** Runs are manual in v1, so the operator sees failures in n8n. For scheduled or unattended runs, add an n8n **Error Workflow** (Error Trigger → email or Slack to the owner with the workflow, failed node, error message and execution link) and select it under the workflow's **Settings → Error workflow**.
