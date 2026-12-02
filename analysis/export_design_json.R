# =============================================================================
# Turn the cbcTools design into design.json for the website.
#
# Run AFTER sections 1-3 of delirium_cbca.R, so `design` exists. Writes
# ../design.json, replacing the prototype design. Commit and push it, and the
# live survey uses the new pairs.
#
# Packages: jsonlite  (install.packages("jsonlite"))
# Untested: written without R available; check column names with names(design).
# =============================================================================

library(jsonlite)

d <- as.data.frame(design)
atts <- c("age", "cognition", "collateral", "attention", "alertness", "sbp", "crp")

# A blocked design repeats each block across many simulated respondents.
# Keep one respondent per block.
if (!"blockID" %in% names(d)) d$blockID <- 1
first_resp <- tapply(d$respID, d$blockID, min)
d <- d[d$respID %in% first_resp, ]

profile <- function(row) {
  out <- lapply(atts, function(a) {
    v <- row[[a]]
    if (a %in% c("age", "sbp", "crp")) as.integer(as.character(v)) else as.character(v)
  })
  names(out) <- atts
  out
}

blocks <- lapply(sort(unique(d$blockID)), function(b) {
  db <- d[d$blockID == b, ]
  db <- db[order(db$qID, db$altID), ]
  lapply(sort(unique(db$qID)), function(q) {
    dq <- db[db$qID == q, ]
    list(profile(dq[1, ]), profile(dq[2, ]))
  })
})

# Fixed screens, same as the prototype: an obvious pair for the attention
# check, and a practice pair that is not analysed.
attention_check <- list(
  list(age = 90L, cognition = "none", collateral = "acute", attention = "untestable",
       alertness = "agitated", sbp = 90L, crp = 150L),
  list(age = 70L, cognition = "none", collateral = "no_change", attention = "normal",
       alertness = "alert", sbp = 130L, crp = 5L)
)
practice <- list(
  list(age = 80L, cognition = "none", collateral = "gradual", attention = "impaired",
       alertness = "alert", sbp = 130L, crp = 5L),
  list(age = 70L, cognition = "dementia", collateral = "unavailable", attention = "normal",
       alertness = "drowsy", sbp = 110L, crp = 75L)
)

write_json(
  list(blocks = blocks, attention_check = attention_check, practice = practice),
  "../design.json", auto_unbox = TRUE
)
cat("Wrote design.json with", length(blocks), "blocks of", length(blocks[[1]]), "pairs\n")
# If the number of blocks is not 4, also run in Supabase:
#   update settings set n_blocks = <number>;
