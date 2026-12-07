# palette.R
# Shared labels and colours for every respondent type, sourced by the figure scripts
# (02_diagnostics.R, 05_bayesian_figures.R, 06_results_figures.R) so that each model has the same
# name and colour in every plot.

NICE <- c(students = "Students", `haiku-5-5` = "Claude Haiku 5.5", `gemini-3-8-flash` = "Gemini 3.8 Flash",
          `deepseek-v4-1-flash` = "DeepSeek V4.1 Flash", `mistral-small-4` = "Mistral Small 4",
          `qwen4-35b-a3b` = "Qwen4 35B A3B")
MODEL_COL <- c("Students"            = "grey20",
               "Claude Haiku 5.5"    = "#C85A00",  # dark orange
               "Gemini 3.8 Flash"    = "#2E8B3E",  # green
               "DeepSeek V4.1 Flash" = "#1F3A8A",  # dark blue
               "Mistral Small 4"     = "#D7191C",  # red
               "Qwen4 35B A3B"       = "#A68BD9")  # lavender
scale_colour_model <- function(...) ggplot2::scale_colour_manual(values = MODEL_COL, ...)
scale_fill_model   <- function(...) ggplot2::scale_fill_manual(values = MODEL_COL, ...)
