# Abdullah — Koya Talent AI Operations Dashboard (Week 2)

Live dashboard: https://abdulloooh.github.io/koya-week2-ops-dashboard/

A single-file, read-only dashboard for the Week 2 AI Operations Reporting System. It reads cleaned records and pre-computed report runs from Supabase and shows all 26 KPIs across Sales, Project Delivery and People Ops, plus Claude's executive summary, risks, recommended actions and data-quality warnings.

## How it works
- **Last 30 Days / Last 90 Days / Year to Date**: shows the report saved by the n8n workflow in `report_runs`, including Claude's insights.
- **Custom Range**: recalculates all 26 KPIs live in the browser from `sales_records`, `delivery_projects` and `people_ops_records`, using the same formulas as n8n. If n8n already ran those exact dates, the stored report and Claude insights are shown instead.
- **Dataset coverage**: the Custom Range picker shows the available data window (3 Jan 2025 – 30 Jun 2026). A custom range before or after that window is not blocked, but a notice explains it, and empty metrics show — instead of a misleading 0.
- Sections are collapsible (open by default); use **Collapse all / Expand all** in the header.

## Security
- Uses only the Supabase **publishable** (read-only) key. Row Level Security allows SELECT only, so the dashboard cannot insert, update or delete.
- No secret keys are stored in this repository. Claude runs only inside n8n.

## Run locally
Open `index.html` in any browser. No build step is needed (Tailwind CSS and Chart.js load from CDN).

## Handover and setup
- [HANDOVER.md](./HANDOVER.md): step-by-step guide to rebuild the system (Supabase, n8n credentials and workflow, dashboard deployment, verification checklist).
- [supabase-setup.sql](./supabase-setup.sql): creates the 4 tables, the read-only grants and the Row Level Security policies, with plain-English comments.
