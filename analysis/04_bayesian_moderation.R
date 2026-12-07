# 04_bayesian_moderation.R
# Bayesian moderation analysis: does the wording effect differ by vignette topic?
# (research question 3). Same weakly informative priors and outcome as 03_bayesian.R.
#
#   Rscript analysis/04_bayesian_moderation.R
#
# Per wave and respondent type (students, five LLMs; primary run main_v1) two models:
#   base:        attribution ~ condition + topic + covariates + (1 | persona)
#   interaction: attribution ~ condition * topic + covariates + (1 | persona)
# Topic is a fixed effect here so that its interaction with wording is estimable.
# 4 chains x (1,000 warm-up + 1,000 kept draws) per model (03_bayesian.R used 10 chains);
# adapt_delta 0.99 because the first pass of 03_bayesian.R produced divergent draws.
#
# Outputs, analysis/output/bayesian/:
#   M1_topic_specific_effects.csv  wording effect vs "Skeptics argue" within each topic (posterior)
#   M2_heterogeneity.csv           spread (SD) of the wording effect across the four topics, per wording
#                                  and averaged over wordings (posterior mean and 95% interval)
#   M3_model_comparison.csv        leave-one-out comparison, interaction vs base model
#   M4_convergence.csv             max R-hat, min ESS, divergent draws of the interaction fits

suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(readr); library(brms); library(posterior)
})
OUT <- file.path("analysis", "output", "bayesian")
dir.create(OUT, recursive = TRUE, showWarnings = FALSE)
COND <- c("skeptics_argue", "possible_that", "higher_lower", "increased_decreased", "led_to", "caused")
LAB <- c(skeptics_argue = "Skeptics argue", possible_that = "Possible that", higher_lower = "Higher/lower",
         increased_decreased = "Increased/decreased", led_to = "Led to", caused = "Caused")
rd <- function(f) read_csv(f, show_col_types = FALSE,
                           col_types = cols(prompt_version = col_character(), model_returned = col_character(),
                                            error = col_character(), .default = col_guess()))
d <- bind_rows(rd("data/human/students_wave1_responses.csv"), rd("data/human/students_wave2_responses.csv"),
               rd("data/clean/main_v1_responses.csv")) |>
  filter(status == "done", !is.na(causal_attribution)) |>
  mutate(condition = factor(condition, levels = COND), gender = factor(gender), topic = factor(topic))
models <- c("students", sort(setdiff(unique(d$model), "students")))
backend <- if (requireNamespace("cmdstanr", quietly = TRUE) &&
               !is.null(tryCatch(cmdstanr::cmdstan_path(), error = function(e) NULL))) "cmdstanr" else "rstan"

fit_one <- function(f, dd, pri) brm(f, data = dd, family = gaussian(), prior = pri, chains = 4, iter = 2000,
                                    warmup = 1000, cores = 4, seed = 2012, refresh = 0, backend = backend,
                                    silent = 2, control = list(adapt_delta = 0.99, max_treedepth = 12))
covs <- "age + english_primary + gender + prior_stats + (1 | persona_id)"
topic_rows <- list(); het_rows <- list(); loo_rows <- list(); conv_rows <- list()

for (mod in models) for (w in c(1, 2)) {
  dd <- d |> filter(model == mod, wave == w) |> droplevels() |>
    mutate(gender = forcats::fct_lump_min(gender, min = 20, other_level = "Other/undisclosed"))
  sdy <- sd(dd$causal_attribution); my <- mean(dd$causal_attribution)
  pri <- c(set_prior(sprintf("normal(%f, %f)", my, 2.5 * sdy), class = "Intercept"),
           set_prior(sprintf("normal(0, %f)", 2.5 * sdy), class = "b"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sd"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sigma"))
  fb <- fit_one(bf(as.formula(paste("causal_attribution ~ condition + topic +", covs))), dd, pri)
  fi <- fit_one(bf(as.formula(paste("causal_attribution ~ condition * topic +", covs))), dd, pri)

  dr <- as_draws_df(fi)
  tops <- levels(dd$topic); ref <- tops[1]
  conds <- setdiff(COND, "skeptics_argue")
  eff <- list()
  for (z in conds) for (t in tops) {
    v <- dr[[paste0("b_condition", z)]]
    if (t != ref) v <- v + dr[[paste0("b_condition", z, ":topic", t)]]
    eff[[paste(z, t)]] <- tibble(condition = z, topic = t, draw = seq_along(v), value = v)
  }
  eff <- bind_rows(eff)
  topic_rows[[length(topic_rows) + 1]] <- eff |> group_by(condition, topic) |>
    summarise(mean = mean(value), sd = sd(value), lo95 = quantile(value, .025), hi95 = quantile(value, .975),
              .groups = "drop") |> mutate(model = mod, wave = w)
  het <- eff |> group_by(condition, draw) |> summarise(sd_topics = sd(value), .groups = "drop")
  het_all <- het |> group_by(draw) |> summarise(sd_topics = mean(sd_topics), .groups = "drop") |>
    mutate(condition = "average over wordings")
  het_rows[[length(het_rows) + 1]] <- bind_rows(het, het_all) |> group_by(condition) |>
    summarise(sd_mean = mean(sd_topics), lo95 = quantile(sd_topics, .025), hi95 = quantile(sd_topics, .975),
              .groups = "drop") |> mutate(model = mod, wave = w)

  pw_b <- loo(fb)$pointwise[, "elpd_loo"]; pw_i <- loo(fi)$pointwise[, "elpd_loo"]
  dif <- pw_i - pw_b      # > 0 favours the interaction model
  loo_rows[[length(loo_rows) + 1]] <- tibble(model = mod, wave = w, elpd_diff_interaction_minus_base = sum(dif),
                                             se_diff = sqrt(length(dif) * var(dif)))
  sm <- summarise_draws(dr[, grep("^b_|^sd_|^sigma$", names(dr))], rhat, ess_bulk)
  np <- nuts_params(fi)
  conv_rows[[length(conv_rows) + 1]] <- tibble(model = mod, wave = w, max_rhat = round(max(sm$rhat), 4),
    min_ess_bulk = round(min(sm$ess_bulk)), divergent = sum(np$Parameter == "divergent__" & np$Value == 1))
  cat(sprintf("%s wave %d done\n", mod, w))
}
rnd <- function(x) mutate(x, across(where(is.numeric), ~ round(.x, 2)))
write_csv(bind_rows(topic_rows) |> mutate(label = LAB[condition]) |> rnd(), file.path(OUT, "M1_topic_specific_effects.csv"))
write_csv(bind_rows(het_rows) |> rnd(), file.path(OUT, "M2_heterogeneity.csv"))
write_csv(bind_rows(loo_rows) |> rnd(), file.path(OUT, "M3_model_comparison.csv"))
write_csv(bind_rows(conv_rows), file.path(OUT, "M4_convergence.csv"))
cat("Done.\n")
