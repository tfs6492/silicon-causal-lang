# 01_analysis.R
# Analyses for the silicon-sampling replication of Hill et al. (2024), run on the
# clean long table written by src/silicon/parse.py (one row per model x wave x
# persona x topic). Mirrors the paper, separately for each wave and each model:
#   1. data checks: missingness and covariate balance by condition
#   2. descriptives: boxplots by topic (paper Fig. 1) and by condition (Fig. 2)
#   3. vanilla linear regression (required by the course as a comparison)
#   4. multilevel model: condition fixed effects, persona and topic random
#      effects, covariates (paper Section 4.3); contrasts vs "skeptics argue" (Fig. 3)
#   5. moderation: condition x topic and condition x prior statistics course
#   6. RQ3: models stacked, condition x model interaction
#
#   Rscript analysis/01_analysis.R [file.csv ...]
#   e.g. Rscript analysis/01_analysis.R data/human/students_wave1_responses.csv data/clean/pilot_v1_responses.csv
#   (default: data/clean/simulated_responses.csv; run 00_simulate_data.R first)
#
# Several files are stacked: the real students (model = "students", from
# scripts/clean_student_data.py) are then analyzed exactly like each LLM and
# enter the RQ3 comparison as one more level of `model`. Persona IDs
# equal student IDs, so each model is paired with the students it mirrors.
#
# Outputs: tables to analysis/output/<label>/, figures to analysis/output/figs/<label>/.
# <label> is the OUT_LABEL environment variable if set (e.g. students_vs_llm_main, see
# analysis/output/README.md), otherwise the run ids joined by "+".

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(ggplot2)
  library(lme4)
})
# All mixed models use the bobyqa optimizer: the default flagged a spurious
# convergence warning (Gemini, Wave 1, know/care model) with identical estimates.
lmer <- function(...) lme4::lmer(..., control = lmerControl(optimizer = "bobyqa"))

# ---------------------------------------------------------------- settings
args <- commandArgs(trailingOnly = TRUE)
INPUT <- if (length(args)) args else "data/clean/simulated_responses.csv"
# The paper adjusts for know/care, which were measured after treatment. Under
# decision D1 they are model outputs here, so they are post-treatment too; the
# main model leaves them out and a sensitivity model adds them.
ADJUST_KNOW_CARE_SENSITIVITY <- TRUE
RUN_BRMS <- FALSE   # TRUE fits the Bayesian version with brms (slow: minutes per model)

COND_LEVELS <- c("skeptics_argue", "possible_that", "higher_lower", "increased_decreased", "led_to", "caused")
COND_LABELS <- c("Skeptics argue", "Possible that", "Higher/lower", "Increased/decreased", "Led to", "Caused")

d_all <- bind_rows(lapply(INPUT, read_csv, show_col_types = FALSE,
                          col_types = cols(prompt_version = col_character(), model_returned = col_character(),
                                           error = col_character(), .default = col_guess())))
run_id <- paste(unique(d_all$run_id), collapse = "+")
label <- Sys.getenv("OUT_LABEL", unset = run_id)
OUT <- file.path("analysis", "output", label)
FIGS <- file.path("analysis", "output", "figs", label)
dir.create(OUT, recursive = TRUE, showWarnings = FALSE)
dir.create(FIGS, recursive = TRUE, showWarnings = FALSE)
cat(sprintf("Input: %s (%s rows, runs %s)\nOutput: %s\n", paste(INPUT, collapse = ", "),
            format(nrow(d_all), big.mark = ","), run_id, OUT))
llm_versions <- unique(na.omit(d_all$prompt_version[d_all$model != "students"]))
if (length(llm_versions) > 1)
  warning("More than one prompt_version among the model runs; results mix prompt versions.")

# Run-to-run stability: a model answering the same personas in more than one run
# (e.g. main_v1 and its replicate main_rep1) is compared page by page, and its
# runs are kept apart as "<model> [<run>]" so they are never silently pooled.
runs_per_model <- d_all |> filter(model != "students") |> distinct(model, run_id) |> count(model)
repeated <- runs_per_model$model[runs_per_model$n > 1]
retest <- NULL
if (length(repeated)) {
  rr <- d_all |> filter(model %in% repeated, status == "done") |>
    select(model, run_id, wave, persona_id, topic, topic_position, causal_attribution)
  retest <- rr |> inner_join(rr, by = c("model", "wave", "persona_id", "topic"), suffix = c("_a", "_b"),
                             relationship = "many-to-many") |>
    filter(run_id_a < run_id_b) |>
    mutate(same_position = topic_position_a == topic_position_b) |>
    group_by(model, run_a = run_id_a, run_b = run_id_b, wave, same_position) |>
    summarise(n_pages = n(), identical = round(mean(causal_attribution_a == causal_attribution_b), 2),
              mean_abs_diff = round(mean(abs(causal_attribution_a - causal_attribution_b)), 1),
              correlation = round(cor(causal_attribution_a, causal_attribution_b), 2), .groups = "drop")
  d_all <- d_all |> mutate(model = ifelse(model %in% repeated, paste0(model, " [", run_id, "]"), model))
}

# Students first, so they are the reference level in the RQ3 model.
model_levels <- c(intersect("students", unique(d_all$model)), setdiff(sort(unique(d_all$model)), "students"))
d_all <- d_all |>
  mutate(condition = factor(condition, levels = COND_LEVELS),
         condition_label = factor(condition_label, levels = COND_LABELS),
         gender = factor(gender), topic = factor(topic), model = factor(model, levels = model_levels),
         wave_label = paste("Wave", wave))

save_csv <- function(x, name) write_csv(x, file.path(OUT, name), na = "")
if (!is.null(retest)) save_csv(retest, "00_run_to_run_stability.csv")
save_png <- function(p, name, w = 9, h = 6) ggsave(file.path(FIGS, name), p, width = w, height = h, dpi = 150)

# ---------------------------------------------------------------- 1. data checks
missing_tbl <- d_all |>
  group_by(model, wave, condition) |>
  summarise(n = n(), answered = sum(status == "done"), pct_missing = round(100 * mean(status != "done"), 1),
            .groups = "drop")
save_csv(missing_tbl, "01_missingness_by_condition.csv")
cat("\nMissingness (share of pages without a valid answer), by model and wave:\n")
print(missing_tbl |> group_by(model, wave) |> summarise(pct_missing = round(mean(pct_missing), 1), .groups = "drop"))

# Covariate balance across conditions (one row per persona; identical across models)
personas <- d_all |> distinct(wave, persona_id, condition, age, gender, english_primary, prior_stats, persona_source)
balance <- personas |>
  group_by(wave, condition) |>
  summarise(n = n(), mean_age = round(mean(age), 1), pct_female = round(100 * mean(gender == "Female"), 1),
            pct_english = round(100 * mean(english_primary), 1), pct_prior_stats = round(100 * mean(prior_stats), 1),
            .groups = "drop")
save_csv(balance, "01_balance_by_condition.csv")

# Descriptive table for the paper's data section (like Table 1)
desc <- personas |>
  group_by(wave, persona_source) |>
  summarise(n = n(), age_mean = round(mean(age), 1), age_sd = round(sd(age), 1),
            english_first = sprintf("%d (%.1f%%)", sum(english_primary), 100 * mean(english_primary)),
            prior_stats = sprintf("%d (%.1f%%)", sum(prior_stats), 100 * mean(prior_stats)),
            female = sprintf("%d (%.1f%%)", sum(gender == "Female"), 100 * mean(gender == "Female")),
            male = sprintf("%d (%.1f%%)", sum(gender == "Male"), 100 * mean(gender == "Male")))
save_csv(desc, "01_descriptives_table1.csv")

d <- d_all |> filter(status == "done", !is.na(causal_attribution))

# ---------------------------------------------------------------- 2. descriptives
p_topic <- ggplot(d, aes(x = causal_attribution, y = reorder(topic, causal_attribution, FUN = mean))) +
  geom_boxplot(outlier.size = .5) +
  facet_grid(wave_label ~ model, scales = "free_y") +
  labs(x = "Causal attribution (0-100)", y = NULL, title = "Causal attribution by vignette topic") +
  theme_minimal(base_size = 11)
save_png(p_topic, "02_boxplot_by_topic.png")

p_cond <- ggplot(d, aes(x = causal_attribution, y = condition_label)) +
  geom_boxplot(outlier.size = .5) +
  facet_grid(wave_label ~ model) +
  labs(x = "Causal attribution (0-100)", y = NULL,
       title = "Causal attribution by wording condition (most to least causal, top to bottom)") +
  scale_y_discrete(limits = rev(COND_LABELS)) +
  theme_minimal(base_size = 11)
save_png(p_cond, "02_boxplot_by_condition.png")

save_csv(d |> group_by(model, wave, condition) |>
           summarise(n = n(), mean = round(mean(causal_attribution), 1), sd = round(sd(causal_attribution), 1),
                     median = median(causal_attribution), .groups = "drop"),
         "02_means_by_condition.csv")

# ---------------------------------------------------------------- 3 & 4. per model x wave models
coef_rows <- function(est, se, model_type, mod, w) {
  tibble(term = names(est), estimate = unname(est), se = unname(se),
         lo = estimate - 1.96 * se, hi = estimate + 1.96 * se,
         model_type = model_type, model = mod, wave = w)
}
covars <- "age + english_primary + gender + prior_stats"
fits <- list()
results <- list()
for (mod in levels(d$model)) for (w in sort(unique(d$wave))) {
  dd <- d |> filter(model == mod, wave == w) |> droplevels()
  if (nrow(dd) < 50) next
  # Gender categories with very few personas make the design singular: pool them.
  dd <- dd |> mutate(gender = forcats::fct_lump_min(gender, min = 20, other_level = "Other/undisclosed"))

  # 3. Vanilla OLS: condition + topic fixed effects + covariates (SEs ignore clustering).
  ols <- lm(as.formula(paste("causal_attribution ~ condition + topic +", covars)), data = dd)
  s <- summary(ols)$coefficients
  results[[length(results) + 1]] <- coef_rows(s[, 1], s[, 2], "OLS", mod, w)

  # 4. Multilevel: persona and topic random intercepts (paper Section 4.3).
  ml <- lmer(as.formula(paste("causal_attribution ~ condition +", covars, "+ (1 | persona_id) + (1 | topic)")),
             data = dd, REML = TRUE)
  results[[length(results) + 1]] <- coef_rows(fixef(ml), sqrt(diag(as.matrix(vcov(ml)))), "multilevel", mod, w)
  fits[[paste(mod, w)]] <- ml

  if (ADJUST_KNOW_CARE_SENSITIVITY) {
    mk <- lmer(as.formula(paste("causal_attribution ~ condition +", covars,
                                "+ know + care + (1 | persona_id) + (1 | topic)")), data = dd, REML = TRUE)
    results[[length(results) + 1]] <- coef_rows(fixef(mk), sqrt(diag(as.matrix(vcov(mk)))),
                                                "multilevel + know/care", mod, w)
  }

  if (RUN_BRMS) {
    library(brms)
    b <- brm(as.formula(paste("causal_attribution ~ condition +", covars, "+ (1 | persona_id) + (1 | topic)")),
             data = dd, chains = 4, iter = 2000, cores = 4, refresh = 0, seed = 2012)
    fe <- fixef(b)
    results[[length(results) + 1]] <- tibble(term = rownames(fe), estimate = fe[, "Estimate"], se = fe[, "Est.Error"],
                                             lo = fe[, "Q2.5"], hi = fe[, "Q97.5"], model_type = "brms",
                                             model = mod, wave = w)
  }
}
coefs <- bind_rows(results)
save_csv(coefs |> mutate(across(c(estimate, se, lo, hi), ~ round(.x, 2))), "04_coefficients.csv")

# Random-effect variances and residual SD per fit (persona vs topic vs noise)
vc <- bind_rows(lapply(names(fits), function(k) {
  v <- as.data.frame(VarCorr(fits[[k]]))
  tibble(fit = k, group = v$grp, sd = round(v$sdcor, 2))
}))
save_csv(vc, "04_variance_components.csv")

# Contrasts vs "skeptics argue" (paper Fig. 3), OLS vs multilevel side by side
contr <- coefs |>
  filter(grepl("^condition", term), model_type %in% c("OLS", "multilevel")) |>
  mutate(condition = factor(sub("^condition", "", term), levels = COND_LEVELS, labels = COND_LABELS),
         wave_label = paste("Wave", wave))
p_contr <- ggplot(contr, aes(x = estimate, y = condition, colour = wave_label, shape = model_type)) +
  geom_vline(xintercept = 0, linetype = "dashed") +
  geom_pointrange(aes(xmin = lo, xmax = hi), position = position_dodge(width = .6)) +
  facet_wrap(~ model) +
  scale_y_discrete(limits = rev(COND_LABELS[-1])) +
  scale_colour_manual(values = c("Wave 1" = "black", "Wave 2" = "grey55")) +
  labs(x = "Difference in causal attribution vs. 'Skeptics argue' (95% interval)", y = NULL,
       colour = NULL, shape = NULL, title = "Effect of wording condition") +
  theme_minimal(base_size = 11)
save_png(p_contr, "04_contrasts_vs_skeptics.png", w = 10, h = 5)

# ---------------------------------------------------------------- 5. moderation
mod_rows <- list()
for (mod in levels(d$model)) for (w in sort(unique(d$wave))) {
  dd <- d |> filter(model == mod, wave == w) |> droplevels()
  if (nrow(dd) < 50) next
  # Condition x topic: topic as fixed effect so its interaction with condition is estimable.
  m_topic <- lmer(causal_attribution ~ condition * topic + (1 | persona_id), data = dd, REML = FALSE)
  m_base  <- lmer(causal_attribution ~ condition + topic + (1 | persona_id), data = dd, REML = FALSE)
  m_stats <- lmer(causal_attribution ~ condition * prior_stats + topic + (1 | persona_id), data = dd, REML = FALSE)
  m_stats0 <- lmer(causal_attribution ~ condition + prior_stats + topic + (1 | persona_id), data = dd, REML = FALSE)
  a1 <- anova(m_base, m_topic); a2 <- anova(m_stats0, m_stats)
  mod_rows[[length(mod_rows) + 1]] <- tibble(
    model = mod, wave = w,
    moderator = c("topic", "prior statistics course"),
    lr_chisq = round(c(a1$Chisq[2], a2$Chisq[2]), 2), df = c(a1$Df[2], a2$Df[2]),
    p_value = signif(c(a1$`Pr(>Chisq)`[2], a2$`Pr(>Chisq)`[2]), 3))
}
moderation <- bind_rows(mod_rows)
save_csv(moderation, "05_moderation_tests.csv")

cell_means <- d |> group_by(model, wave, topic, condition_label) |>
  summarise(mean = mean(causal_attribution), .groups = "drop")
p_mod <- ggplot(cell_means, aes(x = condition_label, y = mean, group = topic, colour = topic)) +
  geom_line() + geom_point() +
  facet_grid(wave ~ model, labeller = label_both) +
  labs(x = NULL, y = "Mean causal attribution", title = "Condition effects by topic (moderation)") +
  theme_minimal(base_size = 10) + theme(axis.text.x = element_text(angle = 35, hjust = 1))
save_png(p_mod, "05_condition_by_topic.png", w = 11, h = 6)

# ---------------------------------------------------------------- 6. RQ3: across models
rq3 <- list()
if (nlevels(d$model) > 1) for (w in sort(unique(d$wave))) {
  dd <- d |> filter(wave == w) |> droplevels()
  if (nlevels(dd$model) < 2) next
  # Personas are the students (both waves), so persona is a crossed random effect
  # shared by the students and every model that mirrors them.
  m <- lmer(causal_attribution ~ condition * model + topic + (1 | persona_id), data = dd, REML = FALSE)
  m0 <- lmer(causal_attribution ~ condition + model + topic + (1 | persona_id), data = dd, REML = FALSE)
  a <- anova(m0, m)
  rq3[[length(rq3) + 1]] <- tibble(wave = w, test = "condition x model", lr_chisq = round(a$Chisq[2], 2),
                                   df = a$Df[2], p_value = signif(a$`Pr(>Chisq)`[2], 3))
  # How far each model's condition effects are from the reference level
  # (the students when they are in the data): the condition:model terms.
  fe <- fixef(m); se <- sqrt(diag(as.matrix(vcov(m))))
  k <- grepl("^condition.*:model", names(fe))
  rq3[[length(rq3) + 1]] <- tibble(wave = w, test = names(fe)[k], estimate = round(fe[k], 2),
                                   lo = round(fe[k] - 1.96 * se[k], 2), hi = round(fe[k] + 1.96 * se[k], 2))
}
if (length(rq3)) save_csv(bind_rows(rq3), "06_rq3_condition_by_model.csv")

# Paired comparison (both waves): each model vs the student it mirrors, same topic.
if ("students" %in% levels(d$model) && nlevels(d$model) > 1) {
  paired <- d |>
    select(wave, model, persona_id, topic, condition_label, causal_attribution) |>
    pivot_wider(names_from = model, values_from = causal_attribution) |>
    pivot_longer(-c(wave, persona_id, topic, condition_label, students), names_to = "model", values_to = "llm") |>
    filter(!is.na(llm), !is.na(students))
  if (nrow(paired)) {
    save_csv(paired |> group_by(model, wave) |>
               summarise(n_pairs = n(), mean_llm_minus_student = round(mean(llm - students), 1),
                         mean_abs_diff = round(mean(abs(llm - students)), 1),
                         correlation = round(cor(llm, students), 2), .groups = "drop"),
             "06_paired_vs_students.csv")
  }
}

# Published Wave 1/2 baselines, for checking the student data against the paper.
published <- tibble(wave = c(1, 2), skeptics_baseline_mean = c(54.3, 58.7),
                    model = "students (published, covariate-adjusted)", source = "Hill et al. (2024), p. 14")
baseline <- d |> filter(condition == "skeptics_argue") |> group_by(model, wave) |>
  summarise(skeptics_baseline_mean = round(mean(causal_attribution), 1), .groups = "drop") |>
  mutate(model = as.character(model), source = "raw mean, this data")
save_csv(bind_rows(published, baseline), "06_baseline_vs_students.csv")

cat("\nDone. Files written:\n")
cat(paste(" ", list.files(OUT), collapse = "\n"), "\n")
