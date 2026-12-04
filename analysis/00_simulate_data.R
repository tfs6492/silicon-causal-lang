# 00_simulate_data.R
# Simulates a dataset with exactly the columns of data/clean/<run_id>_responses.csv
# (written by src/silicon/parse.py), so 01_analysis.R can be built and checked
# before any real API run. Effect sizes are loosely based on Hill et al. (2024):
# baseline ("skeptics argue") around 54-59, small wording effects, large topic
# differences. THE NUMBERS ARE INVENTED; nothing here is a result.
#
#   Rscript analysis/00_simulate_data.R   ->  data/clean/simulated_responses.csv

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
})
set.seed(2012)

conditions <- tibble::tribble(
  ~condition,            ~condition_label,        ~implied_causality,      ~effect,
  "caused",              "Caused",                "explicitly causal",       8,
  "led_to",              "Led to",                "explicitly causal",       7,
  "increased_decreased", "Increased/decreased",   "implied",                 5,
  "higher_lower",        "Higher/lower",          "implied",                 4,
  "possible_that",       "Possible that",         "explicitly non-causal",   1,
  "skeptics_argue",      "Skeptics argue",        "explicitly non-causal",   0
)
topics <- tibble::tribble(
  ~wave, ~topic,                ~topic_effect,
  1,     "reading",             -10,
  1,     "yoga",                 -8,
  1,     "study_abroad",          6,
  1,     "vaping",               10,
  2,     "supplements",           2,
  2,     "meditation",            1,
  2,     "science_fiction",      -3,
  2,     "game_based_learning",   0
)
# Model-level differences for RQ3 (invented): intercept shift, how strongly the
# model reacts to wording, and its noise.
models <- tibble::tribble(
  ~model,                   ~vendor,     ~shift, ~wording_scale, ~noise,
  "haiku-5-5",              "anthropic",   -15,     2.0,          10,
  "gemini-3-1-flash-lite",  "gemini",       -5,     1.5,          12,
  "mistral-small-4",        "mistral",      -8,     1.2,          14
)

n_wave <- c(`1` = 721, `2` = 473)
baseline <- c(`1` = 54, `2` = 59)

personas <- bind_rows(lapply(1:2, function(w) {
  n <- n_wave[[as.character(w)]]
  tibble(
    wave = w,
    persona_id = sprintf("w%d_p%04d", w, seq_len(n)),
    persona_source = "simulated",
    age = 18L + as.integer(round(abs(rnorm(n, 0, ifelse(w == 1, 2.6, 3.8))))),
    gender = sample(c("Female", "Male", "Non-binary / third gender", "Other", "Prefer not to say"),
                    n, replace = TRUE, prob = c(.46, .51, .02, .005, .005)),
    english_primary = rbinom(n, 1, .97),
    prior_stats = rbinom(n, 1, ifelse(w == 1, .30, .34)),
    condition = sample(rep(conditions$condition, length.out = n)),
    persona_re = rnorm(n, 0, 12)
  )
}))

sim <- personas |>
  inner_join(topics, by = "wave", relationship = "many-to-many") |>
  group_by(persona_id) |> mutate(topic_position = sample(4)) |> ungroup() |>
  tidyr::crossing(models) |>
  left_join(conditions, by = "condition") |>
  mutate(
    mu = baseline[as.character(wave)] + shift + wording_scale * effect + topic_effect +
      persona_re - 3 * prior_stats - ifelse(wave == 2, 2 * effect / 8, 0),
    causal_attribution = as.integer(pmin(100, pmax(0, round((mu + rnorm(n(), 0, noise)) / 5) * 5))),
    know = sample(1:5, n(), TRUE, prob = c(.25, .35, .25, .1, .05)),
    care = sample(1:5, n(), TRUE, prob = c(.1, .25, .35, .2, .1)),
    status = ifelse(runif(n()) < .01, "failed", "done")
  )

know_lab <- c("Not knowledgeable at all", "Slightly knowledgeable", "Moderately knowledgeable",
              "Very knowledgeable", "Extremely knowledgeable")
care_lab <- c("None at all", "A little", "A moderate amount", "A lot", "A great deal")

out <- sim |>
  mutate(
    run_id = "simulated", model_returned = model, prompt_version = "simulated",
    attempts = ifelse(status == "done", 1L, 3L), error = ifelse(status == "done", NA, "unparseable"),
    counterfactual_code = sample(c("causal", "no_effect", "opposite", "not_enough_info"), n(), TRUE,
                                 prob = c(.4, .2, .05, .35)),
    counterfactual_text = NA_character_,
    explanation_code = sample(c("causal", "confounding", "different", "not_enough_info"), n(), TRUE,
                              prob = c(.3, .4, .1, .2)),
    explanation_text = NA_character_,
    know_label = know_lab[know], care_label = care_lab[care],
    change_answers = sample(c("Yes", "No"), n(), TRUE, prob = c(.1, .9)),
    input_tokens = NA, cache_read_tokens = NA, cache_write_tokens = NA, output_tokens = NA, cost_usd = 0
  ) |>
  mutate(across(c(causal_attribution, know, care, counterfactual_code, explanation_code, know_label,
                  care_label, change_answers), ~ ifelse(status == "done", .x, NA))) |>
  select(run_id, model, vendor, model_returned, prompt_version, status, attempts, error,
         wave, persona_id, persona_source, age, gender, english_primary, prior_stats,
         condition, condition_label, implied_causality, topic, topic_position,
         causal_attribution, counterfactual_code, counterfactual_text, explanation_code,
         explanation_text, know, know_label, care, care_label, change_answers,
         input_tokens, cache_read_tokens, cache_write_tokens, output_tokens, cost_usd)

dir.create("data/clean", recursive = TRUE, showWarnings = FALSE)
write_csv(out, "data/clean/simulated_responses.csv", na = "")
cat(sprintf("wrote %s rows to data/clean/simulated_responses.csv\n", format(nrow(out), big.mark = ",")))
