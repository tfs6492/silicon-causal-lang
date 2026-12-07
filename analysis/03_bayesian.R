# 03_bayesian.R
# Bayesian multilevel linear regressions (the paper's method), fit with brms/Stan.
# 01_analysis.R fits the same model by restricted maximum likelihood (lme4); this script
# is the genuinely Bayesian version used in the write-up.
#
#   Rscript analysis/03_bayesian.R
#
# Model per wave and per respondent type (students, then each LLM; primary run main_v1):
#   attribution ~ condition + age + English + gender + prior statistics
#                 + (1 | persona) + (1 | topic)
# "Skeptics argue" is the reference. Know/care are left out (post-treatment, see 01_analysis.R).
#
# Settings follow Hill et al. (2024): 10 chains, 1,000 warm-up + 1,000 kept draws, no thinning,
# R-hat to check convergence. They used rstanarm's default weakly informative priors; rstanarm
# is not installed here, so the priors are set explicitly to comparable weakly informative
# ones (scaled to the spread of the outcome sd_y):
#   intercept ~ Normal(mean_y, 2.5 sd_y); coefficients ~ Normal(0, 2.5 sd_y);
#   random-effect SDs and residual SD ~ Exponential(1 / sd_y).
#
# Outputs (tables) analysis/output/bayesian/:
#   B1_condition_effects.csv   posterior mean, SD, 95% credible interval, R-hat, bulk ESS
#   B2_convergence.csv         max R-hat, min ESS, divergent transitions, run time per fit
#   B3_variance_components.csv posterior means of persona / topic / residual SDs
#   B4_vs_students.csv         LLM minus students difference in each wording effect (posterior)
#   B5_method_comparison.csv   Bayesian vs lme4 vs OLS point estimates and interval widths
#   draws/<fit>.rds            posterior draws of the fixed effects and SDs
# Figure: analysis/output/figs/bayesian/B_contrasts_vs_skeptics.png

suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(readr); library(ggplot2); library(brms); library(posterior)
})
OUT <- file.path("analysis", "output", "bayesian")
FIGS <- file.path("analysis", "output", "figs", "bayesian")
for (p in c(OUT, file.path(OUT, "draws"), FIGS)) dir.create(p, recursive = TRUE, showWarnings = FALSE)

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

backend <- if (requireNamespace("cmdstanr", quietly = TRUE) && !is.null(tryCatch(cmdstanr::cmdstan_path(), error = function(e) NULL)))
  "cmdstanr" else "rstan"
cat("Backend:", backend, "\n")

est <- list(); conv <- list(); vcs <- list(); draws_list <- list()
for (mod in models) for (w in c(1, 2)) {
  key <- paste0(mod, "_w", w)
  dd <- d |> filter(model == mod, wave == w) |> droplevels() |>
    mutate(gender = forcats::fct_lump_min(gender, min = 20, other_level = "Other/undisclosed"))
  sdy <- sd(dd$causal_attribution); my <- mean(dd$causal_attribution)
  pri <- c(set_prior(sprintf("normal(%f, %f)", my, 2.5 * sdy), class = "Intercept"),
           set_prior(sprintf("normal(0, %f)", 2.5 * sdy), class = "b"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sd"),
           set_prior(sprintf("exponential(%f)", 1 / sdy), class = "sigma"))
  t0 <- Sys.time()
  fit <- brm(causal_attribution ~ condition + age + english_primary + gender + prior_stats +
               (1 | persona_id) + (1 | topic),
             data = dd, family = gaussian(), prior = pri, chains = 10, iter = 2000, warmup = 1000,
             cores = 10, seed = 2012, refresh = 0, backend = backend, silent = 2,
             control = list(adapt_delta = 0.99, max_treedepth = 12))   # first pass at the default 0.8 gave 1-3% divergent draws
  secs <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
  dr <- as_draws_df(fit)
  keep <- grep("^b_condition|^sd_|^sigma$", names(dr), value = TRUE)
  saveRDS(dr[, c(keep, ".chain", ".iteration", ".draw")], file.path(OUT, "draws", paste0(key, ".rds")))
  draws_list[[key]] <- dr[, keep]

  sm <- summarise_draws(dr[, grep("^b_condition", names(dr), value = TRUE)],
                        mean, sd, ~quantile2(.x, c(.025, .975)), rhat, ess_bulk)
  est[[key]] <- sm |> mutate(model = mod, wave = w, condition = sub("^b_condition", "", variable))
  np <- nuts_params(fit)
  allsm <- summarise_draws(dr[, !grepl("^\\.|^r_|^lp__|^lprior|^Intercept", names(dr))], rhat, ess_bulk)
  conv[[key]] <- tibble(model = mod, wave = w, n_obs = nrow(dd), max_rhat = round(max(allsm$rhat, na.rm = TRUE), 4),
                        min_ess_bulk = round(min(allsm$ess_bulk, na.rm = TRUE)),
                        divergent = sum(np$Parameter == "divergent__" & np$Value == 1), seconds = round(secs))
  vcs[[key]] <- tibble(model = mod, wave = w,
                       sd_persona = mean(dr$sd_persona_id__Intercept), sd_topic = mean(dr$sd_topic__Intercept),
                       sd_residual = mean(dr$sigma))
  cat(sprintf("%s done in %d s (max Rhat %.3f, divergent %d)\n", key, round(secs),
              conv[[key]]$max_rhat, conv[[key]]$divergent))
}

B1 <- bind_rows(est) |>
  transmute(model, wave, condition, label = LAB[condition], mean = round(mean, 2), sd = round(sd, 2),
            lo95 = round(q2.5, 2), hi95 = round(q97.5, 2), rhat = round(rhat, 4), ess_bulk = round(ess_bulk))
write_csv(B1, file.path(OUT, "B1_condition_effects.csv"))
write_csv(bind_rows(conv), file.path(OUT, "B2_convergence.csv"))
write_csv(bind_rows(vcs) |> mutate(across(starts_with("sd_"), ~ round(.x, 2))), file.path(OUT, "B3_variance_components.csv"))

# LLM minus students, wording effect by wording effect (independent fits: draws are paired by index)
b4 <- list()
for (mod in setdiff(models, "students")) for (w in c(1, 2)) {
  a <- draws_list[[paste0(mod, "_w", w)]]; s <- draws_list[[paste0("students_w", w)]]
  n <- min(nrow(a), nrow(s))
  for (cn in grep("^b_condition", names(a), value = TRUE)) {
    dif <- a[[cn]][seq_len(n)] - s[[cn]][seq_len(n)]
    b4[[length(b4) + 1]] <- tibble(model = mod, wave = w, condition = sub("^b_condition", "", cn),
                                   diff_mean = mean(dif), lo95 = quantile(dif, .025), hi95 = quantile(dif, .975),
                                   prob_llm_larger = mean(dif > 0))
  }
}
write_csv(bind_rows(b4) |> mutate(label = LAB[condition], across(where(is.numeric), ~ round(.x, 2))),
          file.path(OUT, "B4_vs_students.csv"))

# Bayesian vs frequentist vs OLS (main_v1 rows of 04_coefficients.csv)
co <- read_csv("analysis/output/llm_main_replicate_robustness/04_coefficients.csv", show_col_types = FALSE)
co_s <- NULL
sp <- "analysis/output/students_only/04_coefficients.csv"
if (file.exists(sp)) co_s <- read_csv(sp, show_col_types = FALSE)
freq <- bind_rows(co |> filter(grepl("\\[main_v1\\]", model)) |> mutate(model = sub(" \\[main_v1\\]", "", model)), co_s) |>
  filter(grepl("^condition", term), model_type %in% c("OLS", "multilevel")) |>
  transmute(model = ifelse(model == "students", "students", model), wave, condition = sub("^condition", "", term),
            model_type, estimate, width95 = hi - lo) |>
  pivot_wider(names_from = model_type, values_from = c(estimate, width95))
B5 <- B1 |> transmute(model, wave, condition, bayes_mean = mean, bayes_width95 = round(hi95 - lo95, 2)) |>
  left_join(freq, by = c("model", "wave", "condition")) |>
  mutate(diff_bayes_vs_lme4 = round(bayes_mean - estimate_multilevel, 2),
         across(where(is.numeric), ~ round(.x, 2)))
write_csv(B5, file.path(OUT, "B5_method_comparison.csv"))

p <- B1 |> mutate(label = factor(label, levels = rev(LAB[-1])), wave_label = paste("Wave", wave),
                  model = factor(model, levels = models)) |>
  ggplot(aes(mean, label, colour = wave_label)) +
  geom_vline(xintercept = 0, linetype = "dashed") +
  geom_pointrange(aes(xmin = lo95, xmax = hi95), position = position_dodge(width = .6), size = .3) +
  facet_wrap(~ model) + scale_colour_manual(values = c("Wave 1" = "black", "Wave 2" = "grey55")) +
  labs(x = "Difference in causal attribution vs. 'Skeptics argue' (posterior mean, 95% credible interval)",
       y = NULL, colour = NULL, title = "Effect of wording condition (Bayesian multilevel model)") +
  theme_minimal(base_size = 11)
ggsave(file.path(FIGS, "B_contrasts_vs_skeptics.png"), p, width = 10, height = 6, dpi = 150)
cat("Done.\n")
