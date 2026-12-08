# LLMs "Learn" More from Causal Instruction than Students but Struggle with Inconsistency

Code for a silicon-sampling replication of Hill, Perrett, Hancock, Win and Bergner (2024), *Causal Language and Statistics Instruction: Evidence from a Randomized Experiment* (Statistics Education Research Journal, 23(1)). The write-up is [`report/report.pdf`](report/report.pdf), built from `report/report.Rmd`.

Each of five LLMs answers the original survey as one of the original students. It uses that student's covariates, their randomized wording condition and the course context of their wave (Wave 1, the start of the semester, or Wave 2, week 14).

| Model | Access |
|---|---|
| Claude Haiku 5.5 | Anthropic Batch API |
| Gemini 3.8 Flash | Google AI Studio Batch API, in chunks of 500 requests |
| DeepSeek V4.1 Flash 1017 | Mistral AI API |
| Mistral Small 4 | Mistral AI API |
| Qwen4 35B A3B | Run locally in LM Studio (Q4_K_M quantization) |

Reasoning or thinking was set to none for every model, except Gemini 3.8 Flash, whose minimum setting is low.

## Research questions

1. Does the choice of wording when describing study results affect LLMs' level of causal attribution?
2. Is the topic of the study results associated with LLMs' level of causal attribution?
3. Is variation in causal effects by wording condition moderated by vignette topic for LLMs?
4. How much do these results differ from the findings on human students, and how does the deviation break down across models?

## Design

- **Sample.** The analytical sample is 1,137 introductory statistics students: 664 in Wave 1 and 473 in Wave 2. Each student becomes one synthetic persona per model.
- **Treatment.** Each persona sees one of six wordings across all four of its wave's vignette topics:
  - "Caused"
  - "Led to"
  - "Increased/decreased"
  - "Higher/lower"
  - "Possible that"
  - "Skeptics argue" (the reference)
- **Outcome.** Causal attribution on a 0–100 scale.
- **Covariates.** Age, gender, English as first language and prior statistics course. The knowledge and concern items were measured after treatment, so they stay out of the main models.
- **Runs.** Each model ran three times on the same personas:
  - `main_v1`: the primary run;
  - `main_rep1`: an identical replicate;
  - `robust_v1`: a robustness run with the vignette topic order shuffled for 1,085 of 1,137 students.
- **Methods.** The main model is a Bayesian multilevel linear model, fit with brms/Stan. It has persona and topic random intercepts, plus the covariates, and uses 10 chains of 1,000 warm-up and 1,000 kept draws, as in the original paper. A standard linear regression with topic fixed effects serves as the comparison. Moderation by topic (research question 3) is tested with a wording-by-topic interaction compared by leave-one-out cross-validation. Research question 4 subtracts the students' posterior draws from each LLM's.

## Repository layout

| Path | Contents |
|---|---|
| `config/models.yaml` | Model IDs, thinking settings, prices and per-vendor budget caps |
| `config/prompts/` | System-prompt templates: shared instructions, persona context, Wave 1 and Wave 2 course context |
| `config/vignettes.yaml` | The survey: vignettes, the six wordings and the question pages |
| `config/frozen.yaml` | The frozen prompt version used for all production runs |
| `src/silicon/` | Sampling backend: personas, prompt construction, vendor adapters, runner, answer parsing |
| `scripts/clean_student_data.py` | Cleans the original survey files into de-identified response and persona tables |
| `scripts/build_manifest.py` | Assigns personas, wordings, topic order and option order for a run |
| `scripts/run.py` | Sends a manifest through the models (resumable, budget-capped) and writes the clean table |
| `scripts/local_server.ps1` | Loads Qwen4 35B A3B in LM Studio and starts its local server (settings tuned for one RTX 4090 machine) |
| `scripts/smoke_test.py` | One survey page on every model plus a full conversation on the cheapest model per vendor (under $0.10) |
| `scripts/show_prompts.py` | Prints full example conversations exactly as the models see them |
| `analysis/01_analysis.R` | Balance, linear regression and REML multilevel fits, run-to-run stability |
| `analysis/02_diagnostics.R` | Section 7: balance tables, residual diagnostics, stability across runs |
| `analysis/03_bayesian.R` | Bayesian multilevel models (research questions 1, 2 and 4) |
| `analysis/04_bayesian_moderation.R` | Bayesian moderation by topic (research question 3) |
| `analysis/05_bayesian_figures.R` | Wording-effect, trace-plot, posterior predictive and by-topic figures |
| `analysis/06_results_figures.R` | Boxplots, topic means and deviation-from-students figures |
| `analysis/palette.R` | Shared model names and colours for all figures |
| `report/` | The report (`report.Rmd`, the knitted `report.pdf`, `references.txt`) |
| `docs/backend_plan.md` | Design document for the sampling backend, with the decisions made during the build |
| `docs/example_conversations.md` | Example prompts for the frozen prompt version, generated by `scripts/show_prompts.py` |
| `docs/pricing/` | API price sheets and the cost model (`cost_model.R`) used to budget the runs |
| `data/README.md` | What each data folder holds and which script writes it |

The data are not included. The original survey files contain respondent locations and timestamps, and the cleaned student tables and model runs are derived from them; access to the original data is through the authors of the original study. All data folders and `analysis/output/` are excluded from version control (see [`data/README.md`](data/README.md)).

Model names, IDs and prices in `config/models.yaml` and `docs/pricing/` are as of December 2026, when the runs were made.

## Reproducing the results

Requirements:

- **Python 3.10+:** `pip install -r requirements.txt` (the exact versions used for the runs). `pip install -e .` also works and installs the `silicon` package.
- **R 4.5** with dplyr, tidyr, readr, ggplot2, forcats, lme4, brms, posterior, patchwork, knitr and rmarkdown. cmdstanr is optional; the scripts fall back to rstan.
- **TeX** with xelatex, and the Times New Roman font, to knit the report.
- **API keys** in a `.env` file in the project root: copy `.env.example` to `.env` and fill in `ANTHROPIC_API_KEY`, `GEMINI_API_KEY` and `MISTRAL_API_KEY`.
- **LM Studio** for the local model (Qwen4 35B A3B); see `scripts/local_server.ps1`.

Run every command from the project root; all paths are relative to it.

### 1. Clean the student data and build the run manifests

The original survey files go in `data/source/`.

```
python scripts/clean_student_data.py
python scripts/build_manifest.py --name main --n1 all --n2 all --seed 202
python scripts/build_manifest.py --name robustness --from main --seed 303
```

### 2. Run the models

Repeat each command for the three runs:

- `--run-id main_v1` with `main.jsonl`;
- `--run-id main_rep1` with `main.jsonl`;
- `--run-id robust_v1` with `robustness.jsonl`.

```
python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models haiku-5-5,gemini-3-8-flash --mode batch
python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models deepseek-v4-1-flash,mistral-small-4
powershell -File scripts/local_server.ps1
python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models qwen4-35b-a3b
```

`run.py` refuses to run if the prompts differ from the frozen version. Re-running the same command resumes an interrupted run. Clean tables are written to `data/clean/<run-id>_responses.csv`.

### 3. Run the analysis, in this order

```
OUT_LABEL=llm_main_replicate_robustness Rscript analysis/01_analysis.R data/clean/main_v1_responses.csv data/clean/main_rep1_responses.csv data/clean/robust_v1_responses.csv
OUT_LABEL=students_only Rscript analysis/01_analysis.R data/human/students_wave1_responses.csv data/human/students_wave2_responses.csv
Rscript analysis/02_diagnostics.R
Rscript analysis/03_bayesian.R
Rscript analysis/04_bayesian_moderation.R
Rscript analysis/05_bayesian_figures.R
Rscript analysis/06_results_figures.R
```

`02`, `03` and `05` read the `01_analysis.R` outputs, and `06` reads the output of `03`. In PowerShell, set the label first instead of prefixing it: `$env:OUT_LABEL = "students_only"`.

### 4. Knit the report

```
Rscript -e 'rmarkdown::render("report/report.Rmd")'
```

## Reference

Hill, J., Perrett, G., Hancock, S. A., Win, L., & Bergner, Y. (2024). Causal language and statistics instruction: Evidence from a randomized experiment. *Statistics Education Research Journal*, *23*(1), Article 6. https://doi.org/10.52041/serj.v23i1.673

## License

Code: [MIT](LICENSE). Report (`report/`): [CC BY 4.0](report/LICENSE). If you use this work, please also cite the original study; see [`CITATION.cff`](CITATION.cff).
