# 05_bayesian_figures.R
# Figures for the Bayesian analysis, with paper-ready labels (no code names):
#   B_contrasts_with_ols.png     wording effects: Bayesian credible intervals next to OLS confidence intervals
#   B_trace_plots.png            MCMC trace plots (all 10 chains) for key parameters, two representative fits
#   B_posterior_predictive.png   posterior predictive check: observed outcome vs 50 simulated data sets
#   B_effects_by_topic_wave{1,2}.png   wording effect within each topic (needs 04_bayesian_moderation.R output)
#
#   Rscript analysis/05_bayesian_figures.R
# Needs 03_bayesian.R (posterior draws in output/bayesian/draws, tables B1) and 01_analysis.R output (OLS).

suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(readr); library(ggplot2); library(brms); library(patchwork)
})
OUT <- file.path("analysis", "output", "bayesian"); FIGS <- file.path("analysis", "output", "figs", "bayesian")
dir.create(FIGS, recursive = TRUE, showWarnings = FALSE)
source("analysis/palette.R")  # NICE labels and MODEL_COL colours shared by all figures
LAB <- c(possible_that = "Possible that", higher_lower = "Higher/lower", increased_decreased = "Increased/decreased",
         led_to = "Led to", caused = "Caused")
TOPIC <- c(reading = "Afterschool reading", yoga = "Yoga for seniors", study_abroad = "Study abroad", vaping = "Vaping",
           supplements = "Supplements", meditation = "Meditation", science_fiction = "Science fiction",
           game_based_learning = "Game-based learning")
th <- theme_minimal(base_size = 10) + theme(strip.text = element_text(size = 8), strip.text.y = element_text(size = 6.5))

# ---- 1. Bayesian vs OLS contrasts
B1 <- read_csv(file.path(OUT, "B1_condition_effects.csv"), show_col_types = FALSE) |>
  transmute(model, wave, condition, estimate = mean, lo = lo95, hi = hi95, method = "Bayesian multilevel (95% credible interval)")
co <- bind_rows(
  read_csv("analysis/output/llm_main_replicate_robustness/04_coefficients.csv", show_col_types = FALSE) |>
    filter(grepl("\\[main_v1\\]", model)) |> mutate(model = sub(" \\[main_v1\\]", "", model)),
  read_csv("analysis/output/students_only/04_coefficients.csv", show_col_types = FALSE)) |>
  filter(model_type == "OLS", grepl("^condition", term)) |>
  transmute(model, wave, condition = sub("^condition", "", term), estimate, lo, hi,
            method = "Linear regression (95% confidence interval)")
dat <- bind_rows(B1, co) |>
  mutate(model = factor(NICE[model], levels = NICE), condition = factor(LAB[condition], levels = rev(LAB)),
         wave = paste("Wave", wave))
p <- ggplot(dat, aes(estimate, condition, colour = model, shape = method, linetype = method)) +
  geom_vline(xintercept = 0, linetype = "dashed", linewidth = .3) +
  geom_pointrange(aes(xmin = lo, xmax = hi), position = position_dodge(width = .7), size = .25) +
  facet_grid(model ~ wave) +
  scale_colour_model(guide = "none") + scale_shape_manual(values = c(16, 2)) +
  scale_linetype_manual(values = c("solid", "22")) +
  labs(x = "Difference in causal attribution vs. “Skeptics argue” (points on the 0–100 scale)", y = NULL,
       shape = NULL, linetype = NULL) +
  th + theme(legend.position = "bottom", panel.spacing.x = unit(.6, "lines"))
ggsave(file.path(FIGS, "B_contrasts_with_ols.png"), p, width = 7, height = 7.5, dpi = 200)

# ---- 2. Trace plots (draws saved by 03_bayesian.R)
trace_one <- function(key, title) {
  dr <- readRDS(file.path(OUT, "draws", paste0(key, ".rds")))
  pars <- c(b_conditioncaused = "Effect of “Caused”", b_conditionled_to = "Effect of “Led to”",
            sd_persona_id__Intercept = "Spread between personas", sd_topic__Intercept = "Spread between topics")
  as.data.frame(dr) |> select(.chain, .iteration, all_of(names(pars))) |>
    pivot_longer(-c(.chain, .iteration)) |> mutate(name = factor(pars[name], levels = pars), fit = title)
}
tr <- bind_rows(trace_one("students_w2", "Students, Wave 2"), trace_one("haiku-5-5_w1", "Claude Haiku 5.5, Wave 1"))
ggsave(file.path(FIGS, "B_trace_plots.png"),
       ggplot(tr, aes(.iteration, value, colour = factor(.chain))) + geom_line(linewidth = .15, alpha = .8) +
         facet_grid(name ~ fit, scales = "free_y") + guides(colour = "none") + th +
         labs(x = "Iteration (after warm-up)", y = "Parameter value", title = "MCMC trace plots, 10 chains"),
       width = 7, height = 5.5, dpi = 200)

# ---- 3. Posterior predictive check: refit the Wave 1 model for every respondent type (4 chains, same priors/settings)
COND <- c("skeptics_argue", "possible_that", "higher_lower", "increased_decreased", "led_to", "caused")
rd <- function(f) read_csv(f, show_col_types = FALSE,
                           col_types = cols(prompt_version = col_character(), model_returned = col_character(),
                                            error = col_character(), .default = col_guess()))
d <- bind_rows(rd("data/human/students_wave1_responses.csv"), rd("data/clean/main_v1_responses.csv")) |>
  filter(status == "done", !is.na(causal_attribution), wave == 1) |>
  mutate(condition = factor(condition, levels = COND), gender = factor(gender), topic = factor(topic))
backend <- if (requireNamespace("cmdstanr", quietly = TRUE) &&
               !is.null(tryCatch(cmdstanr::cmdstan_path(), error = function(e) NULL))) "cmdstanr" else "rstan"
# The refits are slow, so the observed answers and 50 simulated data sets are cached in
# output/bayesian/ppc_cache.rds; delete that file to refit.
PPC_CACHE <- file.path(OUT, "ppc_cache.rds")
ppc_sim <- function(mod) {
  dd <- d |> filter(model == mod) |> droplevels() |>
    mutate(gender = forcats::fct_lump_min(gender, min = 20, other_level = "Other/undisclosed"))
  sdy <- sd(dd$causal_attribution)
  pri <- c(set_prior(sprintf("normal(%f, %f)", mean(dd$causal_attribution), 2.5 * sdy), class = "Intercept"),
           set_prior(sprintf("normal(0, %f)", 2.5 * sdy), class = "b"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sd"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sigma"))
  f <- brm(causal_attribution ~ condition + age + english_primary + gender + prior_stats + (1 | persona_id) + (1 | topic),
           data = dd, prior = pri, chains = 4, iter = 2000, warmup = 1000, cores = 4, seed = 2012, refresh = 0,
           backend = backend, silent = 2, control = list(adapt_delta = 0.99, max_treedepth = 12))
  set.seed(2012)
  list(y = dd$causal_attribution, yrep = posterior_predict(f, ndraws = 50))
}
sims <- if (file.exists(PPC_CACHE)) readRDS(PPC_CACHE) else {
  s <- setNames(lapply(names(NICE), ppc_sim), names(NICE)); saveRDS(s, PPC_CACHE); s
}
# Observed density in the model's colour, the 50 simulated data sets in light grey
ppc_plot <- function(mod) {
  yrep <- sims[[mod]]$yrep
  rep_long <- tibble(draw = rep(seq_len(nrow(yrep)), times = ncol(yrep)), value = as.vector(yrep))
  ggplot() + geom_density(data = rep_long, aes(value, group = draw), colour = "grey75", linewidth = .2) +
    geom_density(data = tibble(value = sims[[mod]]$y), aes(value), colour = MODEL_COL[[NICE[[mod]]]], linewidth = .7) +
    coord_cartesian(xlim = c(-30, 130)) + th + theme(axis.text.y = element_blank(), plot.title = element_text(size = 9)) +
    labs(title = NICE[[mod]], x = "Causal attribution (0–100)", y = NULL)
}
ggsave(file.path(FIGS, "B_posterior_predictive.png"),
       wrap_plots(lapply(names(NICE), ppc_plot), ncol = 3) +
         plot_annotation(subtitle = "Coloured line: observed answers (Wave 1). Grey lines: 50 data sets simulated from the fitted model."),
       width = 7, height = 4.6, dpi = 200)

# ---- 4. Effects by topic (after 04_bayesian_moderation.R)
mf <- file.path(OUT, "M1_topic_specific_effects.csv")
if (file.exists(mf)) {
  m1 <- read_csv(mf, show_col_types = FALSE) |>
    mutate(model = factor(NICE[model], levels = NICE), condition = factor(LAB[condition], levels = rev(LAB)),
           topic = TOPIC[topic])
  for (w in 1:2) ggsave(file.path(FIGS, sprintf("B_effects_by_topic_wave%d.png", w)),
    ggplot(m1 |> filter(wave == w), aes(mean, condition, colour = model, shape = topic)) +
      geom_vline(xintercept = 0, linetype = "dashed", linewidth = .3) +
      geom_pointrange(aes(xmin = lo95, xmax = hi95), position = position_dodge(width = .8), size = .2) +
      facet_wrap(~ model, ncol = 3) + th + theme(legend.position = "bottom") +
      scale_colour_model(guide = "none") + scale_shape_manual(values = c(16, 1, 17, 0)) +
      labs(x = "Difference vs. “Skeptics argue” within the topic (95% credible interval)", y = NULL, shape = NULL,
           title = sprintf("Wording effect by vignette topic, Wave %d", w)),
    width = 7, height = 5, dpi = 200)
}
cat("Done.\n")
