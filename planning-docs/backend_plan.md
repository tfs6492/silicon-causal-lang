# Silicon-sampling backend: build plan

How to build the system that turns the Hill et al. (2024) vignette experiment into API calls, runs them across several LLM vendors, and returns one analysis-ready dataset. Costs for every option are in [api_pricing_docs/API_pricing.md](api_pricing_docs/API_pricing.md); the token counts used there come from the prompt design in this plan.

Status: plan only, nothing built yet. Prices verified 2026-12-01.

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
planning-docs/
.env          API keys (gitignored)
```

## 4. Personas

- **Sampling:** draw whole rows (bootstrap with replacement) from the original data, separately per wave, so age, gender, L1, prior stats and know/care stay jointly correlated as they were. Drawing each covariate independently would create implausible combinations. If the original microdata aren't available, request it from the authors; fallback is the Table 1 marginals, stated as a limitation.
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

- **D1** know/care: persona inputs (README) or model-reported (recommended)?
- **D2** wave 2 simulation: short primer (default) or longer textbook-based primer?
- **D3** access to the original student microdata for joint persona sampling, or Table 1 marginals only?
- **D4** model panel and whether any model gets the large-N run.
- **D5** buy Anthropic credit (\$15 covers Haiku + Sonnet), or drop Claude from the panel.

## 12. Build order (checklist)

1. [ ] Transcribe Appendix A vignettes and survey questions into `config/vignettes.yaml`; double-check against the PDF.
2. [ ] `01_build_personas.R`: persona tables per wave + covariate comparison with Table 1.
3. [ ] `assign.py`: condition and topic-order assignment, balance table, manifest.
4. [ ] Prompt templates + renderer; print 5 full example conversations and read them.
5. [ ] Adapters (Anthropic, Gemini, Mistral) with synchronous mode; smoke test.
6. [ ] Runner: SQLite state, batch mode, retries, budget guard, raw logging.
7. [ ] Parser/validator → clean dataset; missingness report.
8. [ ] Pilot; update `cost_model.R` with measured tokens; prompt development; freeze.
9. [ ] Main run, robustness run, optional large-N.
10. [ ] Analysis scripts in R.
