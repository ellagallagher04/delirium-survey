# Delirium recognition survey

An online choice-based conjoint survey: clinicians see 14 pairs of patients and choose the one more likely to have delirium. The survey is a static website on GitHub Pages; answers go to a Supabase (PostgreSQL) database.

```
Respondent's phone ──► GitHub Pages (index.html, app.js, design.json)
                              │  5 database functions only
                              ▼
                       Supabase, London region (respondents, choices)
                              │  dashboard export (study team only)
                              ▼
                       CSV ──► analysis/read_responses.R ──► delirium_cbca.R
```

## What's in the repo

| File | What it does |
|---|---|
| `index.html`, `app.js` | The survey. Saves after every step, resumes after a refresh, retries if the connection drops. |
| `config.js` | Database address and public key. Empty = demo mode (nothing saved). |
| `design.json` | The patient pairs: 4 blocks × 12, plus the practice and attention-check pairs. |
| `status.html` | Progress counts (started, completed, by block and specialty). No answers shown. |
| `supabase/schema.sql` | Tables, security rules, the 5 functions the website can call, and export views. |
| `analysis/` | Design export, data import with quality checks, and the analysis script. |
| `.github/workflows/keep-alive.yml` | Stops the free Supabase project pausing during a quiet week. |

## Setup (about 30 minutes)

1. **Database.** Create a free project at supabase.com. Choose the **London (eu-west-2)** region. Open *SQL Editor*, paste all of `supabase/schema.sql`, and press *Run*.
2. **Connect the survey.** In Supabase, open *Project Settings → API Keys* and copy the **publishable** key (`sb_publishable_…`) and the project URL into `config.js`. Never use the *secret* or *service_role* key anywhere in this repo.
3. **Publish.** Push this folder to a GitHub repository. Open *Settings → Pages* and set *Source* to *Deploy from a branch*, branch `main`, folder `/ (root)`. The survey appears at `https://<username>.github.io/<repo>/`.
4. **Keep-alive.** Open *Settings → Secrets and variables → Actions → Variables* and add `SUPABASE_URL` and `SUPABASE_KEY` (the publishable key).
5. **Test.** Open `https://<username>.github.io/<repo>/?preview`. The grey bar lets you skip to the pairs or auto-fill a response. Preview answers are saved with `is_test = true` and are left out of exports and counts. Clear them before launch with `delete from respondents where is_test;`.

## Before launch

- [ ] Replace the draft consent text in `app.js` (the `consent()` view) with the ethics-approved information sheet, and set `contactEmail` in `config.js`
- [ ] Replace `design.json` with the cbcTools design (`analysis/export_design_json.R`)
- [ ] Final wording of the attitude statements (`STMTS` in `app.js`)
- [ ] Pilot with 5 to 10 clinicians; check timing and update the priors in the R script
- [ ] Clear test data

## During recruitment

- **Progress:** `status.html` on the same site.
- **Close the survey:** in the SQL Editor, `update settings set survey_open = false;`
- **Back up weekly.** The free Supabase plan has no automatic backups. Export both views (below) to Imperial storage each week, or upgrade to Pro for daily backups.

## Export and analysis

In the SQL Editor, run each query and use *Export → CSV*:

```sql
select * from choices_long;        -- save as analysis/choices_long.csv
select * from respondents_export;  -- save as analysis/respondents.csv
```

Both views include only completed, non-test responses, with the column names the R script expects. CSV files are git-ignored, so response data never ends up on GitHub. Then run `analysis/read_responses.R` (attention check, repeated pair, speed) followed by the analysis sections of `analysis/delirium_cbca.R`.

## Data protection notes (for the ethics application)

- **Collected:** role, UK yes/no, specialty, years since qualifying, delirium training, how often they see older inpatients, the 14 choices with follow-ups and response times, 4 attitude ratings, device type (phone, tablet or desktop), and start and finish times. **Not collected:** name, email, IP address or location. Supabase's own server logs may hold IP addresses for a short period, so check this against Imperial's requirements.
- **Where:** a Supabase database in AWS London (eu-west-2). The website is hosted by GitHub Pages and holds no responses.
- **Who can see responses:** only people with a login to the Supabase project. The public key in `config.js` can call five functions that save answers and return progress counts. It cannot read any responses.
- **Processor:** Supabase acts as a data processor. Imperial's data protection team will need to approve it, and may want its data processing agreement.
- **Each browser keeps its own progress** for up to 24 hours (localStorage) so a refresh doesn't lose answers. Nothing from it is shared.

## Limits on the free tiers

- **Supabase free:** the project pauses after a week of low activity; the keep-alive workflow handles this. No automatic backups, and at most 2 active projects. Survey data is tiny (well under 1 MB per 100 respondents).
- **GitHub Pages:** free for public repositories. The repo contains no secrets or data, so it can be public. A private repo needs a paid or education plan, and the survey site is public either way.

## Bots and bad data

The survey includes a hidden form field (`honeypot`), an attention-check pair, a repeated pair and response times. `read_responses.R` flags failures; agree the exclusion rules with your supervisor before looking at the results. If the link is shared publicly and spam appears, add Cloudflare Turnstile.
