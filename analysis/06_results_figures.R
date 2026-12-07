# 06_results_figures.R
# Results figures for the research questions not covered by 05_bayesian_figures.R:
#   R1_topic_means.png             RQ2: mean causal attribution by vignette topic, students and each LLM
#   R2_deviation_from_students.png RQ4: LLM minus students difference in each wording effect (posterior)
#
#   Rscript analysis/06_results_figures.R
# Needs the clean data (main_v1 + students) and output/bayesian/B4_vs_students.csv from 03_bayesian.R.

suppressPackageStartupMessages({ library(dplyr); library(readr); library(ggplot2) })
FIGS <- file.path("analysis", "output", "figs", "results")
dir.create(FIGS, recursive = TRUE, showWarnings = FALSE)
source("analysis/palette.R")  # NICE labels and MODEL_COL colours shared by all figures
LAB <- c(possible_that = "Possible that", higher_lower = "Higher/lower", increased_decreased = "Increased/decreased",
         led_to = "Led to", caused = "Caused")
TOPIC <- c(reading = "Afterschool reading", yoga = "Yoga for seniors", study_abroad = "Study abroad", vaping = "Vaping",
           supplements = "Supplements", meditation = "Meditation", science_fiction = "Science fiction",
           game_based_learning = "Game-based learning")
th <- theme_minimal(base_size = 10) + theme(strip.text = element_text(size = 8))
rd <- function(f) read_csv(f, show_col_types = FALSE,
                           col_types = cols(prompt_version = col_character(), model_returned = col_character(),
                                            error = col_character(), .default = col_guess()))
d <- bind_rows(rd("data/human/students_wave1_responses.csv"), rd("data/human/students_wave2_responses.csv"),
               rd("data/clean/main_v1_responses.csv")) |>
  filter(status == "done", !is.na(causal_attribution))

# ---- Data section: boxplots by wording condition and by topic (paper Figures 1-2, all respondent types)
CLAB <- c(skeptics_argue = "Skeptics argue", possible_that = "Possible that", higher_lower = "Higher/lower",
          increased_decreased = "Increased/decreased", led_to = "Led to", caused = "Caused")
bx <- d |> mutate(model = factor(NICE[model], levels = NICE), wave = paste("Wave", wave),
                  condition = factor(CLAB[condition], levels = CLAB), topic = TOPIC[topic])
ggsave(file.path(FIGS, "R0_boxplot_by_condition.png"),
       ggplot(bx, aes(causal_attribution, condition)) + geom_boxplot(aes(colour = model, fill = model), alpha = .35, outlier.size = .3, linewidth = .3) +
         scale_colour_model(guide = "none") + scale_fill_model(guide = "none") +
         facet_grid(model ~ wave) + th + theme(strip.text.y = element_text(size = 6.5)) +
         labs(x = "Causal attribution (0–100)", y = NULL,
              title = "Causal attribution by wording condition"),
       width = 7, height = 7.5, dpi = 200)
# Each wave has its own four topics, so the two waves are drawn as separate panels side by side;
# within a wave, topics are ordered by the students' mean (highest at the top).
topic_panel <- function(w, strip) {
  b <- bx |> filter(wave == w)
  ord <- b |> filter(model == "Students") |> group_by(topic) |> summarise(m = mean(causal_attribution)) |> arrange(m)
  ggplot(b |> mutate(topic = factor(topic, levels = ord$topic)), aes(causal_attribution, topic)) +
    geom_boxplot(aes(colour = model, fill = model), alpha = .35, outlier.size = .3, linewidth = .3) +
         scale_colour_model(guide = "none") + scale_fill_model(guide = "none") + facet_grid(model ~ wave) + th +
    theme(strip.text.y = if (strip) element_text(size = 6.5) else element_blank()) +
    labs(x = "Causal attribution (0–100)", y = NULL)
}
ggsave(file.path(FIGS, "R0_boxplot_by_topic.png"),
       patchwork::wrap_plots(topic_panel("Wave 1", FALSE), topic_panel("Wave 2", TRUE), nrow = 1) +
         patchwork::plot_annotation(title = "Causal attribution by vignette topic"),
       width = 7, height = 7, dpi = 200)

# ---- RQ2: topic means (all wordings pooled; wording is balanced across topics within a persona)
tm <- d |> group_by(model, wave, topic) |>
  summarise(m = mean(causal_attribution), se = sd(causal_attribution) / sqrt(n()), .groups = "drop") |>
  mutate(model = factor(NICE[model], levels = rev(NICE)), topic = TOPIC[topic], wave = paste("Wave", wave))
ggsave(file.path(FIGS, "R1_topic_means.png"),
       ggplot(tm, aes(m, model, colour = model, shape = topic)) +
         geom_pointrange(aes(xmin = m - 1.96 * se, xmax = m + 1.96 * se), position = position_dodge(width = .6), size = .25) +
         facet_wrap(~ wave) + xlim(0, 100) + th + theme(legend.position = "bottom") +
         scale_colour_model(guide = "none") + scale_shape_manual(values = c(16, 1, 17, 2, 15, 0, 18, 5)) +
         guides(shape = guide_legend(nrow = 2)) +
         labs(x = "Mean causal attribution (0–100), with 95% interval", y = NULL, shape = NULL,
              title = "Causal attribution by vignette topic"),
       width = 7, height = 4, dpi = 200)

# ---- RQ4: deviation of each LLM's wording effect from the students' (posterior mean and 95% interval)
b4 <- read_csv("analysis/output/bayesian/B4_vs_students.csv", show_col_types = FALSE) |>
  mutate(model = factor(NICE[model], levels = NICE[-1]), condition = factor(LAB[condition], levels = rev(LAB)),
         wave = paste("Wave", wave))
ggsave(file.path(FIGS, "R2_deviation_from_students.png"),
       ggplot(b4, aes(diff_mean, condition, colour = model, shape = wave)) +
         geom_vline(xintercept = 0, linetype = "dashed", linewidth = .3) +
         geom_pointrange(aes(xmin = lo95, xmax = hi95), position = position_dodge(width = .6), size = .25) +
         facet_wrap(~ model, ncol = 3) + th + theme(legend.position = "bottom") +
         scale_colour_model(guide = "none") + scale_shape_manual(values = c("Wave 1" = 16, "Wave 2" = 1)) +
         labs(x = "LLM minus students: difference in wording effect (95% credible interval)",
              y = NULL, shape = NULL, title = "Deviation of each LLM's wording effects from the students'"),
       width = 7, height = 4.6, dpi = 200)
cat("Done.\n")
