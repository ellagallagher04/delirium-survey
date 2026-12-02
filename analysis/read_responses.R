# =============================================================================
# Read the survey exports, apply quality checks, and hand clean data to the
# analysis in delirium_cbca.R.
#
# 1. In Supabase: SQL Editor ->  select * from choices_long;      -> Export CSV
#                               select * from respondents_export; -> Export CSV
# 2. Save them in this folder as choices_long.csv and respondents.csv
#    (these files are git-ignored: never commit response data).
# Untested: written without R available.
# =============================================================================

choices <- read.csv("choices_long.csv", stringsAsFactors = FALSE)
resp    <- read.csv("respondents.csv", stringsAsFactors = FALSE)

key <- function(df) with(df, paste(age, cognition, collateral, attention, alertness, sbp, crp))
chosen <- choices[choices$choice == 1, ]
chosen$profile <- key(chosen)

# --- Attention check: the obvious patient is the one who cannot start the test
chk <- chosen[chosen$task_type == "check", c("respID", "attention")]
resp$passed_check <- resp$respID %in% chk$respID[chk$attention == "untestable"]

# --- Repeated pair: same patient chosen both times? (sides were swapped)
orig <- chosen[chosen$task_type == "main" & chosen$design_q == 3, c("respID", "profile")]
rep  <- chosen[chosen$task_type == "repeat", c("respID", "profile")]
both <- merge(orig, rep, by = "respID", suffixes = c("_orig", "_rep"))
resp$consistent <- resp$respID %in% both$respID[both$profile_orig == both$profile_rep]

# --- Speed: median seconds per main pair
med_rt <- tapply(choices$rt_ms[choices$task_type == "main" & choices$choice == 1],
                 choices$respID[choices$task_type == "main" & choices$choice == 1], median) / 1000
resp$median_rt_s <- as.numeric(med_rt[resp$respID])
resp$too_fast <- !is.na(resp$median_rt_s) & resp$median_rt_s < 4   # threshold to agree with Greg

# --- Summary of exclusions
resp$exclude <- !resp$passed_check | resp$too_fast | resp$honeypot %in% c(TRUE, "true", "t")
cat("Completed:", nrow(resp), "\n")
cat("Failed attention check:", sum(!resp$passed_check), "\n")
cat("Repeated pair consistent:", round(100 * mean(resp$consistent)), "%\n")
cat("Too fast (median < 4 s):", sum(resp$too_fast), "\n")
cat("Excluded in total:", sum(resp$exclude), "\n")

# Pre-register these rules before looking at results. Report the main model
# with and without exclusions.

# --- Analysis-ready data: main pairs only, from included respondents
main <- choices[choices$task_type == "main" & choices$respID %in% resp$respID[!resp$exclude], ]
main <- merge(main, resp[, c("respID", "years", "training", "frequency")], by = "respID")
main$resp_uuid <- main$respID
main$respID <- as.integer(factor(main$respID))   # numeric IDs for logitr's panelID

# Then, in delirium_cbca.R, skip the simulation (sections 3-5) and run:
#   dat <- prepare_data(main)
# followed by sections 6a onwards.
