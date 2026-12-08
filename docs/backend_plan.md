# Silicon-sampling backend: build plan

> This is the design document written before and during the build. It is kept as a record of the decisions; file names and paths in it may predate the final layout described in the main README. The simulated-data script mentioned below (`analysis/00_simulate_data.R`) is not part of the released code.

How to build the system that turns the Hill et al. (2024) vignette experiment into API calls, runs them across several LLM vendors, and returns one analysis-ready dataset. Costs for every option are in [pricing/API_pricing.md](pricing/API_pricing.md); the token counts used there come from the prompt design in this plan.

Status (2026-12-04): built through step 8 of the checklist (section 12). Both waves of student data are cleaned and used as personas and as the human comparison group; the real-student pilot ran and **the prompt is frozen**. Main and robustness runs not started. Prices verified 2026-12-01; token counts in the pricing docs are measured from the smoke test.

## 0. What changed while building (read this first)

- **The survey has six questions per topic, not three.** `survey_qs.pdf` shows, after each vignette: the 0-100 confidence slider, a counterfactual question ("Think about... if they had not..."), a "best explanation" multiple choice, know, care, and "would you in retrospect change any of your other answers?". All six are asked, in the survey's order. Know/care are therefore **model outputs** (D1 option 2); the analysis keeps them out of the main model and adds them in a sensitivity model.
- **Answer options were randomized** in the original (their order differs across survey blocks). The prompt builder shuffles the counterfactual and explanation options per persona with a stored seed; the parser maps the displayed number back to the canonical option.
- **Wave 2 questions are now verbatim from the Wave 2 export** (replacing the drafts written before it arrived). Unlike Wave 1, Wave 2's confidence question asks whether the treatment "increases"/"decreases" the outcome rather than whether it "made" it happen, and the supplements topic offers no confounding explanation (its non-causal option restates the association; coded `association`). Wave 2 vignette texts come from the paper's Appendix A; the slider end labels are assumed to match Wave 1.
- **Mistral Large 4 can't turn reasoning off** (it rejects `reasoning_effort: none`) and wrote ~1,400 reasoning tokens per page at `low`. It no longer fits the Mistral credit and is out of the recommended panel.
- **Mistral's Batch API is not available on your account** without pay-as-you-go billing (HTTP 402). Mistral models run in sync mode; the budget plan already assumed Standard prices for them.
- **Measured prompts are ~2.5x longer than first estimated** (every page lists all answer options, and history is resent), roughly doubling the cost estimates. The pricing docs now use the measured numbers; the recommended plan still fits the Gemini and Mistral credits.
- **The Wave 1 student data arrived (2026-12-03).** `data/source/msu_survey_data_w1.csv` is the raw Qualtrics export: 724 responses, 664 consenting. It matches the paper's Table 1, and our analysis of it reproduces the paper's Wave 1 condition effects (Figure 3) to within ~0.5 points. **Wave 2 data arrived the same day** (`data/source/msu_survey_data_w2.csv`): 505 rows, 473 finished, matching the paper's Table 1 and Wave 2 condition effects. It contains **IP addresses for every row** and locations for 473; it is gitignored like Wave 1. It also gives the real Wave 2 question wording (replacing our drafts) and a Wave 2-only covariate: a previous course in causal inference, econometrics or program evaluation (81 of 473).
- **Personas are the real students in both waves** (D3 resolved): one persona per kept student (664 in Wave 1, 473 in Wave 2), keeping that student's own randomized condition, with persona ID = student ID. Each model is then compared with the students it mirrors, person by person. Wave 2 personas also say whether the student had taken a course in causal inference, econometrics or program evaluation (asked only in Wave 2). Our analysis of both waves of student data reproduces the paper's Figure 3 contrasts to within ~0.5 points.
- **The raw file contains respondent locations (latitude/longitude) and timestamps.** It, the cleaned student tables, manifests and model outputs (which carry student covariates) are all gitignored: `data/source/`, `data/human/`, `data/manifests/`, `data/clean/`.

### Open questions from the data

1. **Topic labels disagree with the paper's Figure 1 in both waves.** Wave 1: yoga (median 71) and study abroad (50) are swapped. Wave 2: all four topics are rotated (data: meditation 70, game-based learning 62, supplements 60, science fiction 56; paper: game-based 70, science fiction 62, meditation 60, nutrition 56). Condition effects match the paper in both waves, so the figure's topic labels look wrong rather than the data. Each block's follow-up answers mention its own topic, so the data look internally consistent. Ask the authors which is right before writing about topic effects (RQ2).
2. **664 consenting vs the paper's 661.** The paper dropped 3 cases for an unstated reason. 17 students give an age more than a year off their birth year (flagged in `age_birthyear_mismatch`, not dropped); the paper says none did.
3. **Every row's Qualtrics status is "Survey Preview"**, which normally marks test responses. Probably an export quirk, given the Table 1 match; worth confirming.
4. **Data use:** the persona prompts send each student's age, gender, first language and prior statistics course to the API vendors (no names, IDs, locations or answers). Confirm the data agreement allows this before the pilot. Until then, test with `--source marginals` (placeholder personas).

## Production runs: prompt frozen 2026-12-04

**Frozen prompt version `595ec25e66`** (`config/frozen.yaml`). `scripts/run.py` refuses to run if the templates or survey text change, unless given `--allow-unfrozen` (tests only). Changing the prompt from here on means a new pilot and a new freeze.

**Real-student pilot (`pilot_v2`, 120 students x 3 models):** 1,440/1,440 valid pages, no retries, $1.01. No prompt problems. Compared with the same students, all three models:
- exaggerate explicit causal wording: "Caused" vs "Skeptics argue" is +20 to +29 points in Wave 1 and +11 to +52 in Wave 2, vs +8 / +10 for the students (condition x model, p < 0.0001 both waves). Gemini and DeepSeek respond mainly to "caused"/"led to"; Haiku in Wave 1 treats nearly every wording as causal.
- answer lower (by 8-22 points on average) and far less variably (SD 9-22 vs 25-27; ~95% multiples of 5).
- barely depend on the persona: person-to-person SD 2-8 vs 12-16 for students; correlation with the mirrored student 0.12-0.47.
- prefer the confounding explanation (50-71% vs 25%) and almost never say they would change their answers.
These are RQ3 findings, not prompt bugs, and were deliberately not tuned away.

**Gemini hang (fixed):** on 2026-12-03 one Gemini request was never answered and the run stalled for 20+ minutes. All adapters now time out after 2 minutes (counted as a failed attempt and retried), and results are saved as they arrive.

**Production runs** (decided 2026-12-04). Each model answers every student three times:

| Run | Manifest | What differs from the main run | Purpose |
|----|----|----|----|
| `main_v1` | `main.jsonl` | n/a | the paper's estimates |
| `main_rep1` | `main.jsonl` (identical prompts) | nothing (fresh draw from the model) | run-to-run stability; averaging; tells whether the robustness difference exceeds ordinary noise |
| `robust_v1` | `robustness.jsonl`, derived from `main.jsonl` with `--from main` | **only** topic order (shuffled for 1,085 of 1,137 students); conditions and answer-option orders identical | topic-order effects (the original authors' proposed fix) |

Haiku and Gemini run in batch mode (half price). DeepSeek runs as normal requests because Mistral's Batch API returns 402 "You do not have access to this service. You can enable billing via the console." Per Mistral's billing docs, plans include a monthly API allowance, and usage beyond it needs prepaid pay-as-you-go credit; batch appears not to be covered by the allowance (re-tested 2026-12-04, inline and file-based).

```bash
.venv/bin/python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models haiku-5-5,gemini-3-8-flash --mode batch
.venv/bin/python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_v1 --models deepseek-v4-1-flash
.venv/bin/python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_rep1 --models haiku-5-5,gemini-3-8-flash --mode batch
.venv/bin/python scripts/run.py --manifest data/manifests/main.jsonl --run-id main_rep1 --models deepseek-v4-1-flash
.venv/bin/python scripts/run.py --manifest data/manifests/robustness.jsonl --run-id robust_v1 --models haiku-5-5,gemini-3-8-flash --mode batch
.venv/bin/python scripts/run.py --manifest data/manifests/robustness.jsonl --run-id robust_v1 --models deepseek-v4-1-flash
```

Estimated from pilot spend (4,548 pages per model per run): Haiku $0.49, Gemini $3.74, DeepSeek $1.08 per run, about $5.30 for all three models; three runs about $16. Vendor totals including everything spent so far: Anthropic ~$1.60 (cap $14), Gemini ~$12 (cap $20; ~$40 of credit), Mistral ~$3.60 (cap $9.50). **Finish Gemini before 2027-01-01**, when its price doubles.

**Local model (added 2026-12-05):** `qwen4-35b-a3b` (unsloth Qwen4-35B-A3B-GGUF, UD-Q4_K_M) runs in LM Studio through `adapters/local_adapter.py` (OpenAI-compatible, sync only, no cost, student covariates never leave the machine). Start it with `scripts/local_server.ps1`, then use the same commands as the DeepSeek runs with `--models qwen4-35b-a3b`. No sampling parameters are sent, like every other model, so LM Studio's own defaults apply (state them in the methods). Reasoning is turned off with `reasoning_effort: "none"`; LM Studio ignores `chat_template_kwargs.enable_thinking` (the model still reasoned 60-880 tokens per page). Smoke test 9/9 valid pages, 0 thinking tokens. Measured with 4 parallel requests: about 1.7 s per request over a full run (main_v1 2 h 11 min, main_rep1 2 h 14 min per 4,548-page run; per-turn time rises from ~1 s per request in turn 1 to ~2.4 s in turn 4 as the conversation grows); the 32.8 GB file does not fit in 24 GB of VRAM, so keep other GPU and RAM-heavy programs closed during runs.

When several runs of the same model are analyzed together, `analysis/01_analysis.R` keeps them apart as `<model> [<run>]` and writes `00_run_to_run_stability.csv` (share of identical answers, mean absolute difference and correlation per page; `same_position = FALSE` rows are the main vs robustness comparison).

## How to run (code built so far)

```bash
uv venv --python 3.12 .venv && uv pip install --python .venv/bin/python -r requirements.txt
.venv/bin/python scripts/smoke_test.py                       # ~$0.01: one page per model + 4-turn checks
.venv/bin/python scripts/show_prompts.py                     # writes docs/example_conversations.md
.venv/bin/python scripts/clean_student_data.py               # data/source -> data/human (de-identified)
.venv/bin/python scripts/build_manifest.py --name pilot --n1 60 --n2 60 --seed 101
.venv/bin/python scripts/build_manifest.py --name main --n1 all --n2 all --seed 202
.venv/bin/python scripts/build_manifest.py --name robustness --n1 all --n2 all --seed 303 --randomize-topic-order
.venv/bin/python scripts/run.py --manifest data/manifests/pilot.jsonl --run-id pilot_v1 \
    --models haiku-5-5,gemini-3-8-flash,deepseek-v4-1-flash [--mode batch] [--limit 3]
Rscript analysis/00_simulate_data.R                          # fake data with the real columns
Rscript analysis/01_analysis.R data/human/students_wave1_responses.csv data/clean/pilot_v1_responses.csv
```

The analysis stacks every file it is given; the students appear as `model = "students"` and are the reference level in the RQ3 comparison. `06_paired_vs_students.csv` compares each model with the student each persona mirrors (Wave 1).

| Piece | File |
|----|----|
| Vignettes, questions, answer codes | `config/vignettes.yaml` |
| Models, thinking settings, prices, budget caps, concurrency | `config/models.yaml` |
| Prompt templates | `config/prompts/{shared,wave1,wave2,persona}.txt` |
| Prompt rendering, answer schema and validation, prompt version hash | `src/silicon/prompts.py` |
| Placeholder personas, randomization, manifests | `src/silicon/personas.py` |
| Vendor adapters (sync + batch) | `src/silicon/adapters/` |
| Runner: state DB, resume, retries, budget guard, raw logs | `src/silicon/runner.py` |
| Parser to the clean long table | `src/silicon/parse.py` |
| Analysis (descriptives, OLS, multilevel, moderation, RQ3) | `analysis/01_analysis.R` |

Everything under `data/` except the folder layout is gitignored (`source/`, `human/`, `manifests/`, `clean/`, `raw/`, `state/`, `smoke/`), as is `analysis/output/` (tables per analysis folder, figures under `analysis/output/figs/`; see its README). All of it can be rebuilt from `data/source/` and the seeds in the commands above.

------------------------------------------------------------------------

## 1. What the backend must produce

One long-format table, one row per **model × wave × persona × topic**, with the same variables as the original study, so the R analysis can treat it like the student data:

| Column | Source |
|----|----|
| `model`, `vendor`, `model_version_returned` | run config; the model ID echoed in the API response |
| `wave` (1, 2), `persona_id`, `topic`, `topic_position` (1-4) | design |
| `condition` (Caused, Led to, Increased/decreased, Higher/lower, Possible that, Skeptics argue) | randomized assignment |
| `causal_attribution` (0-100) | **primary outcome**, model's answer |
| `know`, `care` (1-5) | persona input or model's answer (see decision D1) |
| `age`, `gender`, `english_l1`, `prior_stats` | persona covariates |
| `prompt_version`, `run_id`, `status`, `n_attempts`, token usage, cost | run metadata |

Missing answers stay in the table with a `status` (refused, unparseable, error) so differential missingness by condition can be checked.

## 2. The experiment being simulated

From Hill et al. (2024), Section 3 and Appendix A:

- **Two waves**, analyzed separately. Wave 1 (start of semester, n = 721): vaping/anxiety, afterschool reading program/reading scores, yoga/falls, study abroad/on-time graduation. Wave 2 (week 14, n = 473): supplements/muscle mass, meditation/anxiety, science fiction/STEM major, game-based learning/math skills.
- **Six wording conditions** from explicitly causal to explicitly non-causal. Each respondent gets **one condition for all four topics** in a wave.
- **Outcome:** "Based on these findings, how confident are you that [X] made [Y]?" on a 0-100 slider. The word "cause" is deliberately avoided (demand characteristics); keep that.
- **Follow-ups per topic:** "How much do you know about...?" and "How much do you care about...?", five-point scale, "not at all" to "a great deal".
- **Covariates:** age, gender identity, English as first language, prior statistics course.
- **Topic order was fixed** in the original; the authors list randomizing it as future work. The main run keeps the original order; the robustness run randomizes it (section 9).

All 48 vignette texts (2 waves × 4 topics × 6 conditions) are in Appendix A of the paper. Transcribe them once into `config/vignettes.yaml` and check each against the PDF; they are the treatment, so a typo is a treatment error.

## 3. Architecture

```
config/ (YAML)          personas.py            assign.py
 models, waves,  ──▶   sample personas  ──▶   randomize condition,  ──▶  manifest.jsonl
 vignettes, prompts     from covariate data    topic order (seeded)       (one line per persona × wave)
                                                                                 │
                                                                                 ▼
 data/raw/ (gzip JSONL, append-only)  ◀──  runner.py  ◀──  adapters/{anthropic,gemini,mistral}.py
  request + response + usage                │  state in SQLite (pending/submitted/done/failed)
                                            │  budget guard, retries, rate limits
                                            ▼
                               parse.py ──▶ validate ──▶ data/clean/responses.parquet / .csv ──▶ R analysis
```

- **Python for the API layer** (official SDKs: `anthropic`, `google-genai`, `mistralai`; each has a batch API). **R for persona sampling checks and all analysis**, matching the course.
- **Everything is driven by config files and seeds**, so a run is fully described by `config/` + `prompt_version` + `run_id`.

### Proposed repo layout

```
config/       models.yaml, waves.yaml, vignettes.yaml, prompts/ (versioned templates)
data/         source/ (original covariate data; gitignored if restricted), raw/, clean/
src/          personas.py, assign.py, prompts.py, adapters/, runner.py, parse.py, budget.py
scripts/      01_build_personas.R, 02_pilot.py, 03_run.py, 04_parse.py, 05_analysis.R
docs/
.env          API keys (gitignored)
```

## 4. Personas

- **Sampling (as built):** one persona per real student in each wave, no resampling, so every covariate combination is one that occurred. The original plan to bootstrap rows is only needed if a larger N than the original study is wanted (the large-N run).
- **IDs:** `w1_p0001`... Each persona exists only within one wave, as in the original (no linking across waves).
- **Persona block** (about 150 tokens), written in second person, for example: *"You are a 19-year-old woman in your first year at a large public university in the western United States. English is your first language. You have not taken a statistics course before. You are enrolled in an introductory statistics course."*
- **Same personas across models.** Every model receives the identical persona × condition × topic-order manifest, so model differences (RQ3) are paired comparisons, not sampling noise.

**Decision D1, know/care:** the README plans to put know/care in the persona. The paper warns they were measured *after* treatment and might respond to the wording. Two options:
1. *As persona inputs* (README plan): topic-specific, drawn with the persona row. Keeps the covariate structure, but treats a possibly post-treatment variable as fixed.
2. *As model outputs* (recommended): ask both questions after each vignette, exactly as the survey did, and compare the model's distribution with the students'. Costs about 0 extra (already in the answer format) and mirrors the original measurement.

## 5. Randomization

- **Complete randomization within wave:** shuffle a vector with an equal number of each of the 6 conditions (721 is not divisible by 6, so the remainder is assigned at random). Seed stored in config.
- Assignment is done **once, before any API call**, and written to the manifest. Retries never re-draw the condition.
- Balance table (conditions × covariates) produced by `assign.py` for the paper's diagnostics section.

## 6. Prompt design

Order matters for caching: **stable content first, persona-specific content later.**

| Layer | Content | Tokens (est.) | Cached? |
|----|----|----|----|
| System, shared | Role-play rules (answer as this student, no meta-commentary, don't mention being an AI), survey framing, answer format | ~550 | yes |
| System, wave block | W1: "It is the second week of the semester; you have not yet covered study design." W2: course-material primer, ~1,200 tokens summarizing what the course taught by week 14 (scope of inference, observational studies vs randomized experiments, confounding) | ~100 / ~1,300 | yes |
| System, persona | Persona block (section 4) | ~150 | no |
| User turn k (k = 1-4) | Vignette text for topic k in the assigned condition + the three questions | ~160 | no |
| Assistant turn k | JSON answer | ~40 | no |

- **One conversation per persona-wave, four turns** (one request per topic, earlier turns resent). This keeps "the same student answering four vignettes in a row", which matches the survey and lets order effects exist as they did for students. A cheaper stateless alternative (one request per topic, no history) halves the non-cached input tokens; keep it as a fallback.
- **Structured output** for the answer: `{"causal_attribution": 0-100 integer, "know": 1-5, "care": 1-5}`, enforced through each vendor's JSON schema feature (Claude `output_config.format`, Gemini `response_schema`, Mistral `response_format` JSON schema). Answer labels shown in the prompt use the survey's wording ("0 = not confident, 100 = most confident").
- **Wave 2 instruction simulation (Decision D2):** the default is the in-prompt course primer above. Alternatives for the paper's discussion: a longer primer built from the course textbook (Hancock et al., 2021, Ch. 1-2) at ~5,000 tokens, which would also switch on Gemini's implicit caching (minimum 4,096 tokens); or fine-tuning, which is out of budget and not supported for most of these models. Whatever is chosen, the wave 2 contrast is "primer vs. no primer", not real learning; say so in the limitations.
- **Prompt versions:** every template change gets a new `prompt_version` (hash of the rendered templates). Prompt development uses pilot-sized runs only; freeze the prompt before the main run and do not tune on treatment effects.

## 7. Sampling settings and thinking

- **Temperature is no longer available on Claude** (the current API version rejects `temperature`, `top_p`, `top_k` on every model) **or on Gemini 3.8 Flash** (deprecated and ignored). To keep models comparable, **don't set sampling parameters on any model**; use each vendor's default sampling. Respondent-to-respondent variation then comes from (a) persona differences and (b) the model's default sampling noise. Report this in the data section; it is a real difference from older silicon-sampling papers that tuned temperature.
- **Within-persona noise check:** for a 10% subsample, send the identical conversation twice. The spread between the two answers measures pure sampling noise, which helps interpret the persona random-effect variance.
- **Thinking off where possible** (Claude Haiku 5.5: disabled; Sonnet 5.5: `between_tools`; Gemini 3.1 Flash-Lite: `MINIMAL`; Mistral/GLM/DeepSeek: non-reasoning mode). Where it can't be turned off (Gemini 3.8 Flash, Opus 5.5, Fable 5.2), use the lowest level and record thinking tokens. A survey respondent reacts quickly; long deliberation is a different construct.

## 8. Managing the API calls

### 8.1 Provider adapters
One small class per vendor with the same interface:

```
build_request(conversation_state) -> vendor payload
submit_batch(requests) -> batch_id          # Batch where available
poll(batch_id) / fetch_results(batch_id)
call_one(request) -> response               # synchronous fallback (Standard mode)
parse(response) -> {answer, usage, stop_reason, model_returned}
```

The runner only talks to this interface, so adding a model is a config line plus, at most, a new adapter.

### 8.2 Batching the four turns
Turn k needs the answer to turn k-1, so each wave runs as **four sequential batches per model**: submit turn 1 for all personas, wait, append answers, submit turn 2, and so on. With Claude, use the 1-hour cache so the shared prefix stays warm across a batch. Batch APIs return results in any order: key everything by `custom_id = run|model|wave|persona|turn`, never by position.

| Vendor | Batch | Discount | Notes |
|----|----|----|----|
| Anthropic | Message Batches API | 50% | Up to 100,000 requests per batch; usually done within an hour, max 24 h |
| Google | Batch mode | 50% | Free tier is Standard (online) only |
| Mistral | Batch API | 50% (stated for the API; per-model eligibility for hosted GLM/DeepSeek not documented) | Run hosted models in Standard mode until eligibility is confirmed |

### 8.3 State, resumability, idempotency
- A SQLite table holds one row per `custom_id` with status `pending → submitted → done | failed`, batch ID, attempts and timestamps. The runner can be killed and restarted at any point and picks up where it stopped; nothing already `done` is re-sent.
- **Raw responses are append-only** gzip JSONL under `data/raw/run_id/`: request payload, full response, usage, timestamps. Parsing reads from here, so the parser can be fixed and re-run without new API calls.

### 8.4 Errors, retries, rate limits
- Use the SDKs' built-in retries for 429/5xx/connection errors (exponential backoff, honoring `retry-after`), plus a client-side concurrency cap per vendor for Standard mode.
- **Content-level failures** (unparseable JSON, out-of-range value, `stop_reason: "refusal"` on Claude, `SAFETY` finish reason on Gemini): retry up to 2 times with the same prompt, then mark the cell missing with its reason. The cost model budgets 3% retries.
- Report missingness by condition × topic × model. Unequal refusal rates across conditions would bias the effect estimates.

### 8.5 Budget guard
- Before each submission, estimate its cost from token counts (vendor token-count endpoints during the pilot, then measured averages) and the price table in `cost_model.R`.
- **Hard cap per vendor** in config (e.g. Mistral \$9.50, Gemini \$9.50, Anthropic the amount purchased). The runner refuses to submit a batch that would cross it.
- After each batch, add up actual `usage` from the responses and log spend per model; reconcile weekly with each vendor's billing console.

### 8.6 Secrets and reproducibility
- API keys in `.env` (gitignored), loaded with `python-dotenv`; never in config or code.
- Pin SDK versions (`requirements.txt` or `uv.lock`). Store the model ID the API echoes back in every row, since aliases (`-latest`) can change underneath a run. Prefer fixed model IDs over aliases.
- Set and log seeds for persona sampling, assignment and topic order.

## 9. Run plan

| Stage | Personas | Purpose | Gate to the next stage |
|----|----|----|----|
| 0. Smoke test | 2 per wave, one model per vendor | Adapters, parsing, cache hits show up in `usage` | All 3 vendors round-trip |
| 1. Pilot | 10 per condition per wave (120) | Parse/refusal rates, answer distributions, token counts | Parse rate ≥ 97%; answers not degenerate (not all 50 or all 100); re-run `cost_model.R` with measured tokens |
| 2. Prompt development | up to 3 × 120 | Fix role-play leaks, format errors | Prompt frozen and versioned |
| 3. Main run | 721 + 473, every panel model | Main analysis | Missingness and balance checked |
| 4. Robustness run | 721 + 473 | Randomized topic order (the original authors' proposed fix) | n/a |
| 5. Optional large-N | 1,000 per condition per wave | Precision on one or two cheap models | Budget allows |

Pilot and prompt development on Gemini can use the free tier. Run Gemini 3.8 Flash before 2027-01-01, when its price doubles.

**Recommended model panel for RQ3** (costs in the pricing doc): Claude Haiku 5.5 and Sonnet 5.5; Gemini 3.1 Flash-Lite and 3.8 Flash; Mistral Small 4 and Large 4; GLM 5.3 Flash and DeepSeek V4.1 Flash hosted by Mistral. That covers three vendors, small vs. larger models, and two open-weight-family models, It fits the ~\$10 Mistral and ~\$10 Gemini credits if Mistral Large 4 and Gemini 3.8 Flash skip the robustness run (see "What fits in your credits" in the pricing doc), plus about \$15 of Anthropic credit.

## 10. Hand-off to the analysis

`data/clean/responses.csv` feeds the R scripts for the paper's methods: boxplots by topic and condition per wave and model, the multilevel model with persona and topic random effects (lme4 / brms), moderation by topic and prior statistics, and the required vanilla linear regression for comparison. For RQ3, stack models with `model` as a factor, and compare each model's condition effects with the published student estimates.

## 11. Decisions needed from you

- **D1** ~~know/care as persona inputs or model outputs~~ **Decided:** model outputs (the survey asks them after each vignette).
- **D2** wave 2 simulation: short primer (default) or longer textbook-based primer?
- **D3** ~~access to individual-level data~~ **Resolved:** personas are the 664 Wave 1 and 473 Wave 2 students.
- **D4** model panel: **Claude Haiku 5.5, Gemini 3.8 Flash, DeepSeek V4.1 Flash** (third model chosen by the 2026-12-03 pilot, 120 placeholder personas each). Both DeepSeek and GLM 5.3 Flash answered 480/480 pages with no retries, but GLM reasoned on 39% of pages at its lowest setting, and how often depended on the wording condition (60% under "Caused", 21% under "Skeptics argue"), with higher causal attribution on reasoning pages. DeepSeek never reasoned. GLM was somewhat closer to the students' answer distributions, but its reasoning would mix into the treatment effect.
- **D5** buy Anthropic credit (\$15 covers Haiku + Sonnet), or drop Claude from the panel.
- **D6** confirm the data agreement allows sending de-identified student covariates (age, gender, first language, prior statistics) to API vendors.

## 12. Build order (checklist)

1. [x] Transcribe vignettes and survey questions into `config/vignettes.yaml`: Wave 1 from `survey_qs.pdf`, Wave 2 questions from the Wave 2 export, all checked automatically against every student answer.
2. [x] Student data cleaner (`scripts/clean_student_data.py`, both waves) and persona builder from the real students of both waves.
3. [x] Condition, topic-order and option-order assignment; manifests (`scripts/build_manifest.py`); balance table in the R analysis.
4. [x] Prompt templates + renderer; example conversations in `docs/example_conversations.md`. **Read them before the pilot.**
5. [x] Adapters (Anthropic, Gemini, Mistral), sync and batch; smoke test passed on all 8 panel models.
6. [x] Runner: SQLite state, resume, retries, budget guard, raw logging. Tested in sync mode on all three vendors; batch tested on Anthropic and Gemini (Mistral batch blocked by billing).
7. [x] Parser → clean long table, including unanswered rows.
8. [x] Pilot on real students (`pilot_v2`); prompt frozen as `595ec25e66` (2026-12-04).
9. [ ] Main run, robustness run, optional large-N.
10. [x] Analysis skeleton in R (`analysis/00_simulate_data.R`, `analysis/01_analysis.R`), checked on simulated data.
