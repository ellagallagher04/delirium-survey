# =============================================================================
# Delirium recognition: choice-based conjoint analysis (CBCA)
# Design -> simulation -> power -> analysis
#
# Draft outline, December 2026. Matches the attributes, levels and priors in the
# doc "Delirium recognition CBCA: draft attributes and levels".
#
# Packages: cbcTools (>= 0.7), logitr, ggplot2, MASS
#   install.packages(c("cbcTools", "logitr", "ggplot2"))
#
# Untested: written without R available. Run it section by section the first
# time, and check the cbcTools reference pages if a function argument errors:
#   https://jhelvy.github.io/cbcTools/reference/index.html
# =============================================================================

library(cbcTools)
library(logitr)
library(ggplot2)

set.seed(2026)
dir.create("output", showWarnings = FALSE)


# -----------------------------------------------------------------------------
# 1. Attributes and levels
# -----------------------------------------------------------------------------
# Short codes are used in R; `level_labels` below holds the wording shown to
# respondents. For categorical attributes, the FIRST level is the reference.
# age, sbp and crp are numeric (one coefficient per unit).

profiles <- cbc_profiles(
  age        = c(70, 80, 90),                                    # years
  cognition  = c("none", "dementia"),
  collateral = c("no_change", "gradual", "acute", "unavailable"),
  attention  = c("normal", "impaired", "untestable"),
  alertness  = c("alert", "drowsy", "agitated"),
  sbp        = c(90, 110, 130),                                  # mmHg
  crp        = c(5, 75, 150)                                     # mg/L
)

# If Greg spots implausible combinations, exclude them here. Each condition
# lists a combination to REMOVE. Note: the "cea" design method cannot use
# restricted profiles; "stochastic" (used below) can.
# profiles <- profiles |>
#   cbc_restrict(
#     (attention == "normal") & (alertness == "drowsy")   # example only
#   )

nrow(profiles)  # 1,944 without restrictions

level_labels <- list(
  cognition = c(
    none     = "No cognitive impairment recorded",
    dementia = "Dementia diagnosis on record"
  ),
  collateral = c(
    no_change   = "Family/carer: no change from usual",
    gradual     = "Family/carer: gradual decline over the past 6 months",
    acute       = "Family/carer: sudden change since yesterday, worse at night",
    unavailable = "No one available to ask"
  ),
  attention = c(
    normal     = "Months backwards: names 7 or more correctly",
    impaired   = "Months backwards: starts but names fewer than 7",
    untestable = "Months backwards: unable to start"
  ),
  alertness = c(
    alert    = "Alert and calm",
    drowsy   = "Drowsy, wakes to voice",
    agitated = "Agitated, pulling at cannula"
  )
)


# -----------------------------------------------------------------------------
# 2. Starting guesses (priors), in log-odds of being chosen as "more likely
#    delirium". Guesses only: revise after a pilot of 5-10 clinicians.
# -----------------------------------------------------------------------------

priors <- cbc_priors(
  profiles   = profiles,
  age        = 0.02,                                             # per year
  cognition  = c("dementia" = 0.4),
  collateral = c("gradual" = 0.3, "acute" = 1.5, "unavailable" = 0.4),
  attention  = c("impaired" = 1.0, "untestable" = 1.5),
  alertness  = c("drowsy" = 0.8, "agitated" = 1.0),
  sbp        = -0.01,                                            # per mmHg
  crp        = 0.004                                             # per mg/L
)
priors


# -----------------------------------------------------------------------------
# 3. Design: 2 patients per task, 12 tasks per person, 4 blocks.
#    Bayesian D-efficient; pairs where one patient would be picked with
#    probability > 0.9 are dropped because they carry little information.
# -----------------------------------------------------------------------------

design <- cbc_design(
  profiles            = profiles,
  method              = "stochastic",
  n_alts              = 2,
  n_q                 = 12,
  n_resp              = 300,      # upper bound used for simulation
  n_blocks            = 4,
  priors              = priors,
  remove_dominant     = TRUE,
  dominance_threshold = 0.9,
  n_start             = 5,
  randomize_questions = TRUE,
  randomize_alts      = TRUE
)

cbc_inspect(design)   # balance, overlap, D-error

# Export for the survey platform: raw codes, plus a version with the wording
# respondents will see. (Skip if Sawtooth generates its own design.)
write.csv(design, "output/design_codes.csv", row.names = FALSE)

design_labelled <- as.data.frame(design)
for (att in names(level_labels)) {
  design_labelled[[att]] <- unname(level_labels[[att]][as.character(design_labelled[[att]])])
}
design_labelled$age <- paste(design_labelled$age, "years")
design_labelled$sbp <- paste("Systolic BP", design_labelled$sbp, "mmHg")
design_labelled$crp <- paste("CRP", design_labelled$crp, "mg/L")
write.csv(design_labelled, "output/design_labelled.csv", row.names = FALSE)


# -----------------------------------------------------------------------------
# 4. Simulate responses from the priors (to test the pipeline before real data)
# -----------------------------------------------------------------------------

choices <- cbc_choices(design, priors = priors)
head(choices)


# -----------------------------------------------------------------------------
# 5. Power: how precisely is each effect estimated as the sample grows?
# -----------------------------------------------------------------------------

power <- cbc_power(
  data     = choices,
  pars     = c("age", "cognition", "collateral", "attention",
               "alertness", "sbp", "crp"),
  outcome  = "choice",
  obsID    = "obsID",
  n_q      = 12,
  n_breaks = 10
)

plot(power, type = "power", power_threshold = 0.9)
summary(power, power_threshold = 0.9)  # sample size where each effect reaches 90% power


# =============================================================================
# ANALYSIS: works on simulated data now, on real data later.
#
# Real data must be in long format: one row per patient shown, with columns
#   respID, qID, altID, choice (1 = chosen, 0 = not), the 7 attributes in the
#   short codes above, and respondent covariates (e.g. specialty).
# Drop the repeated task and the attention-check task before modelling.
# =============================================================================

prepare_data <- function(df) {
  df <- as.data.frame(df)
  df$cognition  <- factor(df$cognition,  levels = c("none", "dementia"))
  df$collateral <- factor(df$collateral, levels = c("no_change", "gradual", "acute", "unavailable"))
  df$attention  <- factor(df$attention,  levels = c("normal", "impaired", "untestable"))
  df$alertness  <- factor(df$alertness,  levels = c("alert", "drowsy", "agitated"))
  if (!"obsID" %in% names(df)) {
    df$obsID <- as.integer(factor(paste(df$respID, df$qID)))
  }
  df <- df[order(df$obsID, df$altID), ]

  # Explicit dummy coding, so coefficient names are predictable:
  # cognitiondementia, collateralacute, attentionuntestable, ...
  X <- model.matrix(~ age + cognition + collateral + attention + alertness + sbp + crp, df)[, -1]
  cbind(df[, setdiff(names(df), colnames(X)), drop = FALSE], X)
}

# Demo: simulated choices, with a made-up specialty for the subgroup example
dat <- prepare_data(choices)
resp_ids <- unique(dat$respID)
specialty_lookup <- setNames(
  sample(c("Geriatrics", "Neurology", "Acute medicine"), length(resp_ids), replace = TRUE),
  resp_ids
)
dat$specialty <- specialty_lookup[as.character(dat$respID)]

par_names <- c("age", "cognitiondementia",
               "collateralgradual", "collateralacute", "collateralunavailable",
               "attentionimpaired", "attentionuntestable",
               "alertnessdrowsy", "alertnessagitated",
               "sbp", "crp")


# --- 6a. Main model: multinomial logit ---------------------------------------

m_mnl <- logitr(
  data    = dat,
  outcome = "choice",
  obsID   = "obsID",
  pars    = par_names
)
summary(m_mnl)


# --- 6b. Check: numbers fitted as categories (is each step equal?) -----------

dat_cat <- dat
dat_cat$age_f <- factor(dat_cat$age)
dat_cat$sbp_f <- factor(dat_cat$sbp, levels = c(130, 110, 90))  # 130 = reference
dat_cat$crp_f <- factor(dat_cat$crp)
Xc <- model.matrix(~ age_f + sbp_f + crp_f, dat_cat)[, -1]
dat_cat <- cbind(dat_cat, Xc)

m_cat <- logitr(
  data    = dat_cat,
  outcome = "choice",
  obsID   = "obsID",
  pars    = c(setdiff(par_names, c("age", "sbp", "crp")), colnames(Xc))
)
summary(m_cat)
# If, e.g., crp_f150 is roughly twice crp_f75, treating CRP as linear is fine.


# --- 6c. Mixed logit: how much do individual clinicians differ? --------------

cat_pars <- setdiff(par_names, c("age", "sbp", "crp"))

m_mxl <- logitr(
  data           = dat,
  outcome        = "choice",
  obsID          = "obsID",
  panelID        = "respID",
  pars           = par_names,
  randPars       = setNames(rep("n", length(cat_pars)), cat_pars),
  numMultiStarts = 10
)
summary(m_mxl)   # sd_* terms = spread between clinicians


# --- 7. CRP equivalents with simulated 95% CIs -------------------------------
# How many mg/L of CRP would shift suspicion as much as each feature?

crp_equivalents <- function(model, n_draws = 10000) {
  b <- coef(model)
  b <- b[!grepl("^sd_", names(b))]
  V <- vcov(model)[names(b), names(b)]
  draws <- MASS::mvrnorm(n_draws, b, V)

  contrasts <- list(
    "Age +10 years"                = 10 * draws[, "age"],
    "Systolic BP 40 mmHg lower"    = -40 * draws[, "sbp"],
    "Dementia on record"           = draws[, "cognitiondementia"],
    "Gradual decline (collateral)" = draws[, "collateralgradual"],
    "Sudden change (collateral)"   = draws[, "collateralacute"],
    "No one to ask (collateral)"   = draws[, "collateralunavailable"],
    "Months: fewer than 7"         = draws[, "attentionimpaired"],
    "Months: unable to start"      = draws[, "attentionuntestable"],
    "Drowsy"                       = draws[, "alertnessdrowsy"],
    "Agitated"                     = draws[, "alertnessagitated"]
  )

  out <- do.call(rbind, lapply(names(contrasts), function(nm) {
    r <- contrasts[[nm]] / draws[, "crp"]
    data.frame(
      feature        = nm,
      crp_equivalent = median(r),
      lower          = quantile(r, 0.025),
      upper          = quantile(r, 0.975),
      row.names      = NULL
    )
  }))
  out[order(out$crp_equivalent), ]
}

eq <- crp_equivalents(m_mnl)
eq
# e.g. "A 40 mmHg drop in systolic BP counts as much as a CRP rise of X mg/L"
write.csv(eq, "output/crp_equivalents.csv", row.names = FALSE)

# Caution: if the CRP effect is small or uncertain, these ratios become very
# wide or unstable. Check the CRP coefficient's CI first; if it crosses zero,
# use a different reference attribute (e.g. the attention item).


# --- 8. Attribute importance -------------------------------------------------
# Share of the total range of utility covered by each attribute.

attribute_importance <- function(model) {
  b <- coef(model)
  rng <- c(
    Age        = abs(b["age"]) * (90 - 70),
    Cognition  = diff(range(c(0, b["cognitiondementia"]))),
    Collateral = diff(range(c(0, b[c("collateralgradual", "collateralacute", "collateralunavailable")]))),
    Attention  = diff(range(c(0, b[c("attentionimpaired", "attentionuntestable")]))),
    Alertness  = diff(range(c(0, b[c("alertnessdrowsy", "alertnessagitated")]))),
    SBP        = abs(b["sbp"]) * (130 - 90),
    CRP        = abs(b["crp"]) * (150 - 5)
  )
  names(rng) <- sub("\\..*$", "", names(rng))
  data.frame(attribute = names(rng), importance_pct = round(100 * rng / sum(rng), 1),
             row.names = NULL)
}

imp <- attribute_importance(m_mnl)
imp[order(-imp$importance_pct), ]


# --- 9. Forest plot of the weights ------------------------------------------

coef_table <- function(model) {
  b  <- coef(model)
  se <- sqrt(diag(vcov(model)))
  keep <- !grepl("^sd_", names(b))
  data.frame(term = names(b)[keep], estimate = b[keep],
             lower = b[keep] - 1.96 * se[keep], upper = b[keep] + 1.96 * se[keep],
             row.names = NULL)
}

ct <- coef_table(m_mnl)
ct <- ct[!ct$term %in% c("age", "sbp", "crp"), ]   # per-unit terms are on another scale

p <- ggplot(ct, aes(x = estimate, y = reorder(term, estimate))) +
  geom_vline(xintercept = 0, linetype = "dashed", colour = "grey60") +
  geom_errorbarh(aes(xmin = lower, xmax = upper), height = 0.2) +
  geom_point(size = 2) +
  labs(x = "Effect on choosing 'more likely delirium' (log-odds, 95% CI)",
       y = NULL, title = "What raises clinicians' suspicion of delirium") +
  theme_minimal(base_size = 12)
ggsave("output/forest_plot.png", p, width = 8, height = 5, dpi = 300)


# --- 10. Subgroups: e.g. specialty ------------------------------------------
# Separate model per group, then compare CRP equivalents. Needs roughly
# 100 respondents per group to be stable.

by_specialty <- lapply(split(dat, dat$specialty), function(d) {
  m <- logitr(data = d, outcome = "choice", obsID = "obsID", pars = par_names)
  cbind(specialty = d$specialty[1], crp_equivalents(m, n_draws = 5000))
})
by_specialty <- do.call(rbind, by_specialty)
by_specialty
write.csv(by_specialty, "output/crp_equivalents_by_specialty.csv", row.names = FALSE)
