# 02_diagnostics.R
# Diagnostics tables and figures for the write-up (Section 7), built from the clean
# long tables. Uses the primary run (main_v1) for the LLMs and the real students.
#
#   Rscript analysis/02_diagnostics.R
#
# Tables go to analysis/output/diagnostics/, figures to analysis/output/figs/diagnostics/:
#   D1_balance_by_condition.csv      covariate means/shares by condition, SMD vs "skeptics argue"
#   D2_balance_omnibus_tests.csv     joint test that each covariate is unrelated to condition
#   D3_cell_counts.csv               condition x gender and condition x prior statistics counts
#   D4_residual_summary.csv          per model x wave: residual SD by condition, heaping, bounds, singular fit
#   D5_stability_summary.csv         run-to-run stability (main vs replicate vs shuffled topic order)
#   D6_estimate_stability.csv        "Caused" vs "Skeptics argue" contrast across the three runs
#   D7_know_care_sensitivity.csv     contrast with and without the post-treatment know/care
#   F1_residuals_vs_fitted.png, F2_qq_residuals.png, F3_qq_persona_intercepts.png,
#   F4_residual_sd_by_condition.png, F5_estimate_stability.png, F6_outcome_histograms.png
#   (all figures show the students and all five LLMs)

suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(readr); library(ggplot2); library(lme4)
})
lmer <- function(...) lme4::lmer(..., control = lmerControl(optimizer = "bobyqa"))

OUT <- file.path("analysis", "output", "diagnostics")
FIGS <- file.path("analysis", "output", "figs", "diagnostics")
for (p in c(OUT, FIGS)) dir.create(p, recursive = TRUE, showWarnings = FALSE)
COND <- c("skeptics_argue", "possible_that", "higher_lower", "increased_decreased", "led_to", "caused")
rd <- function(f) read_csv(f, show_col_types = FALSE,
                           col_types = cols(prompt_version = col_character(), model_returned = col_character(),
                                            error = col_character(), .default = col_guess()))

students <- bind_rows(rd("data/human/students_wave1_responses.csv"), rd("data/human/students_wave2_responses.csv"))
main <- rd("data/clean/main_v1_responses.csv")
d <- bind_rows(students, main) |>
  filter(status == "done", !is.na(causal_attribution)) |>
  mutate(condition = factor(condition, levels = COND),
         gender = factor(gender), topic = factor(topic))
models <- c("students", sort(setdiff(unique(d$model), "students")))

# ------------------------------------------------ D1-D3: balance and overlap (persona level)
personas <- students |>
  distinct(wave, persona_id, condition, age, gender, english_primary, prior_stats) |>
  mutate(condition = factor(condition, levels = COND),
         female = as.integer(gender == "Female"), male = as.integer(gender == "Male"))
covs <- c(age = "Age (years)", female = "Female", male = "Male",
          english_primary = "English primary language", prior_stats = "Prior statistics course")

smd <- function(x, g, ref) {   # standardized difference vs reference group (pooled SD)
  sapply(levels(g), function(l) {
    a <- x[g == l]; b <- x[g == ref]
    (mean(a) - mean(b)) / sqrt((var(a) + var(b)) / 2)
  })
}
bal <- bind_rows(lapply(sort(unique(personas$wave)), function(w) {
  p <- personas |> filter(wave == w)
  bind_rows(lapply(names(covs), function(v) {
    s <- smd(p[[v]], p$condition, "skeptics_argue")
    tibble(wave = w, covariate = covs[[v]], condition = levels(p$condition),
           n = as.integer(table(p$condition)),
           value = as.numeric(tapply(p[[v]], p$condition, mean)[levels(p$condition)]) * ifelse(v == "age", 1, 100),
           smd_vs_skeptics = round(unname(s), 2))
  }))
})) |> mutate(value = round(value, 1))
write_csv(bal, file.path(OUT, "D1_balance_by_condition.csv"))

omni <- bind_rows(lapply(sort(unique(personas$wave)), function(w) {
  p <- personas |> filter(wave == w)
  bind_rows(lapply(names(covs), function(v) {
    f <- anova(lm(p[[v]] ~ p$condition))   # joint F test across the six conditions
    tibble(wave = w, covariate = covs[[v]], F = round(f$`F value`[1], 2), df = f$Df[1],
           p_value = round(f$`Pr(>F)`[1], 3))
  }))
}))
write_csv(omni, file.path(OUT, "D2_balance_omnibus_tests.csv"))

cells <- bind_rows(
  personas |> count(wave, condition, level = as.character(gender)) |> mutate(variable = "Gender"),
  personas |> count(wave, condition, level = ifelse(prior_stats == 1, "Prior stats: yes", "Prior stats: no")) |>
    mutate(variable = "Prior statistics")) |>
  complete(wave, condition, nesting(variable, level), fill = list(n = 0L)) |>
  filter(!is.na(level)) |> select(wave, variable, level, condition, n) |>
  pivot_wider(names_from = condition, values_from = n, values_fill = 0L)
write_csv(cells, file.path(OUT, "D3_cell_counts.csv"))

# ------------------------------------------------ D4: model fits and residual diagnostics
covars <- "age + english_primary + gender + prior_stats"
rows <- list(); res_all <- list(); re_all <- list()
for (mod in models) for (w in c(1, 2)) {
  dd <- d |> filter(model == mod, wave == w) |> droplevels() |>
    mutate(gender = forcats::fct_lump_min(gender, min = 20, other_level = "Other/undisclosed"))
  ols <- lm(as.formula(paste("causal_attribution ~ condition + topic +", covars)), data = dd)
  ml <- lmer(as.formula(paste("causal_attribution ~ condition +", covars, "+ (1 | persona_id) + (1 | topic)")),
             data = dd, REML = TRUE)
  vc <- as.data.frame(VarCorr(ml))
  sds <- setNames(vc$sdcor, vc$grp)
  sd_by_cond <- tapply(resid(ols), dd$condition, sd)
  rows[[length(rows) + 1]] <- tibble(
    model = mod, wave = w, n_pages = nrow(dd),
    pct_multiple_of_5 = round(100 * mean(dd$causal_attribution %% 5 == 0), 1),
    pct_at_0_or_100 = round(100 * mean(dd$causal_attribution %in% c(0, 100)), 1),
    sd_outcome = round(sd(dd$causal_attribution), 1),
    resid_sd_min_cond = round(min(sd_by_cond), 1), resid_sd_max_cond = round(max(sd_by_cond), 1),
    sd_persona = round(sds[["persona_id"]], 1), sd_topic = round(sds[["topic"]], 1),
    sd_residual = round(sds[["Residual"]], 1),
    singular_fit = isSingular(ml), n_convergence_msgs = length(ml@optinfo$conv$lme4$messages))
  res_all[[length(res_all) + 1]] <- tibble(model = mod, wave = w, fitted = fitted(ols), resid = resid(ols),
                                           condition = dd$condition)
  re <- ranef(ml)$persona_id[, 1]
  re_all[[length(re_all) + 1]] <- tibble(model = mod, wave = w, re = re)
}
write_csv(bind_rows(rows), file.path(OUT, "D4_residual_summary.csv"))
res_all <- bind_rows(res_all); re_all <- bind_rows(re_all)

# All six respondent types, with paper-ready labels (no code names).
source("analysis/palette.R")  # NICE labels and MODEL_COL colours shared by all figures
CLAB <- c(skeptics_argue = "Skeptics argue", possible_that = "Possible that", higher_lower = "Higher/lower",
          increased_decreased = "Increased/decreased", led_to = "Led to", caused = "Caused")
wl <- function(w) factor(paste("Wave", w), levels = c("Wave 1", "Wave 2"))
show_models <- function(x) x |> mutate(model = factor(NICE[model], levels = NICE), wave_label = wl(wave))
th <- theme_minimal(base_size = 10) + theme(strip.text = element_text(size = 8), strip.text.y = element_text(size = 6.5))
ggsave(file.path(FIGS, "F1_residuals_vs_fitted.png"),
       ggplot(show_models(res_all), aes(fitted, resid, colour = model)) + geom_point(alpha = .12, size = .4) +
         geom_hline(yintercept = 0, colour = "black", linewidth = .3) + scale_colour_model(guide = "none") +
         facet_grid(model ~ wave_label) + th +
         labs(x = "Fitted causal attribution", y = "Residual", title = "Residuals vs fitted (linear regression)"),
       width = 7, height = 6.5, dpi = 200)
ggsave(file.path(FIGS, "F2_qq_residuals.png"),
       ggplot(show_models(res_all), aes(sample = resid, colour = model)) + stat_qq(size = .4, alpha = .3) +
         stat_qq_line(colour = "black", linewidth = .3) + scale_colour_model(guide = "none") +
         facet_grid(model ~ wave_label) + th + labs(x = "Normal quantiles", y = "Residual quantiles",
                                                    title = "Normal QQ plot of residuals (linear regression)"),
       width = 7, height = 6.5, dpi = 200)
ggsave(file.path(FIGS, "F3_qq_persona_intercepts.png"),
       ggplot(show_models(re_all), aes(sample = re, colour = model)) + stat_qq(size = .5, alpha = .4) +
         stat_qq_line(colour = "black", linewidth = .3) + scale_colour_model(guide = "none") +
         facet_grid(model ~ wave_label) + th + labs(x = "Normal quantiles", y = "Persona intercept (estimated)",
                                                    title = "Normal QQ plot of persona random intercepts (multilevel model)"),
       width = 7, height = 6.5, dpi = 200)
ggsave(file.path(FIGS, "F4_residual_sd_by_condition.png"),
       res_all |> mutate(wave_label = wl(wave), model = factor(NICE[model], levels = NICE),
                         condition = factor(CLAB[as.character(condition)], levels = CLAB)) |>
         group_by(model, wave_label, condition) |> summarise(sd = sd(resid), .groups = "drop") |>
         ggplot(aes(condition, sd, colour = model, group = model)) + geom_point() + geom_line() + scale_colour_model() +
         facet_wrap(~wave_label) + th + guides(colour = guide_legend(nrow = 2)) + theme(axis.text.x = element_text(angle = 35, hjust = 1), legend.position = "bottom") +
         labs(x = NULL, y = "Residual SD", colour = NULL, title = "Residual spread by wording condition (linear regression)"),
       width = 7, height = 3.8, dpi = 200)
# Outcome distribution: shows heaping on multiples of 5 and the use of the 0/100 bounds.
ggsave(file.path(FIGS, "F6_outcome_histograms.png"),
       ggplot(show_models(d), aes(causal_attribution, fill = model)) + geom_histogram(binwidth = 1, boundary = -.5) +
         scale_fill_model(guide = "none") +
         facet_grid(model ~ wave_label, scales = "free_y") + th +
         labs(x = "Causal attribution (0–100), one bar per point", y = "Answers",
              title = "Distribution of answers"),
       width = 7, height = 6.5, dpi = 200)

# ------------------------------------------------ D5-D6: stability across runs (from existing output)
base <- "analysis/output/llm_main_replicate_robustness"
st <- read_csv(file.path(base, "00_run_to_run_stability.csv"), show_col_types = FALSE) |>
  filter((run_a == "main_rep1" & run_b == "main_v1") | (run_a == "main_v1" & run_b == "robust_v1")) |>
  mutate(comparison = ifelse(run_b == "main_v1", "main vs replicate (same prompts)",
                             ifelse(same_position, "main vs shuffled run, topic order unchanged for persona",
                                    "main vs shuffled run, topic order changed"))) |>
  select(model, wave, comparison, n_pages, identical, mean_abs_diff, correlation)
write_csv(st, file.path(OUT, "D5_stability_summary.csv"))

co <- read_csv(file.path(base, "04_coefficients.csv"), show_col_types = FALSE)
est <- co |> filter(term == "conditioncaused", model_type %in% c("OLS", "multilevel")) |>
  mutate(run = sub(".*\\[(.*)\\]$", "\\1", model), model = sub(" \\[.*$", "", model)) |>
  select(model, wave, model_type, run, estimate, lo, hi) |> arrange(model, wave, model_type, run)
write_csv(est, file.path(OUT, "D6_estimate_stability.csv"))
RUNS <- c(main_v1 = "Main run", main_rep1 = "Identical replicate", robust_v1 = "Shuffled topic order")
ggsave(file.path(FIGS, "F5_estimate_stability.png"),
       est |> filter(model_type == "multilevel") |>
         mutate(model = factor(NICE[model], levels = rev(NICE)), run = factor(RUNS[run], levels = RUNS),
                wave_label = wl(wave)) |>
         ggplot(aes(estimate, model, colour = model, shape = run)) +
         geom_pointrange(aes(xmin = lo, xmax = hi), position = position_dodge(width = .7), size = .3) +
         facet_wrap(~wave_label) + th + theme(legend.position = "bottom") +
         scale_colour_model(guide = "none") + scale_shape_manual(values = c(16, 1, 17)) +
         labs(x = "Effect of “Caused” vs. “Skeptics argue” (multilevel model, 95% interval)", y = NULL, shape = NULL,
              title = "Stability of the “Caused” effect across runs"),
       width = 7, height = 3.8, dpi = 200)

# ------------------------------------------------ D7: post-treatment know/care sensitivity
sens <- co |> filter(term == "conditioncaused", model_type %in% c("multilevel", "multilevel + know/care"),
                     grepl("\\[main_v1\\]", model)) |>
  mutate(model = sub(" \\[.*$", "", model)) |> select(model, wave, model_type, estimate, lo, hi) |>
  pivot_wider(names_from = model_type, values_from = c(estimate, lo, hi))
write_csv(sens, file.path(OUT, "D7_know_care_sensitivity.csv"))

cat("Wrote:\n"); cat(paste(" ", c(list.files(OUT), file.path("figs", list.files(FIGS))), collapse = "\n"), "\n")
